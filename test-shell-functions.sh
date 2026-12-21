#!/usr/bin/env bash
# Isolated regression checks for dot_zsh_functions.tmpl. No real external actions.
set -euo pipefail
repo_dir=$(cd "$(dirname "$0")" && pwd)
chezmoi_bin=${CHEZMOI_BIN:-$(command -v chezmoi)}
[ -n "$chezmoi_bin" ] || { echo 'chezmoi is required for this test' >&2; exit 1; }
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT
mkdir -p "$tmp_dir/source" "$tmp_dir/bin"
python_bin=$(command -v python3)
[ -n "$python_bin" ] || { echo 'python3 is required for this test' >&2; exit 1; }
ln -s "$python_bin" "$tmp_dir/bin/python3"
printf '%s\n' '{"data":{"aws":{"profiles":[{"name":"audit_profile","region":"us-east-1","sso":false,"codeartifact":false}]},"home":{"tailscale_path":"","ssh_host":"example.invalid","pc_ip":"192.0.2.1"}}}' >"$tmp_dir/config.json"
"$chezmoi_bin" --override-data '{"chezmoi":{"os":"darwin"}}' --source "$tmp_dir/source" --config "$tmp_dir/config.json" execute-template <"$repo_dir/dot_zsh_functions.tmpl" >"$tmp_dir/functions.zsh"
/bin/zsh -n "$tmp_dir/functions.zsh"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

# macOS helpers are deliberately rendered under an explicit override, so this
# remains testable on Linux. They must not be emitted for non-Darwin targets.
"$chezmoi_bin" --override-data '{"chezmoi":{"os":"linux"}}' --source "$tmp_dir/source" --config "$tmp_dir/config.json" execute-template <"$repo_dir/dot_zsh_functions.tmpl" >"$tmp_dir/functions-linux.zsh"
! grep -F 'mac_check()' "$tmp_dir/functions-linux.zsh" >/dev/null || fail 'macOS helpers rendered for Linux'
grep -F 'function gpullall()' "$tmp_dir/functions-linux.zsh" >/dev/null || fail 'cross-platform Git helpers were omitted on Linux'
/bin/zsh -f -c "source '$tmp_dir/functions.zsh'; typeset -p ts_path >/dev/null 2>&1" && fail 'Tailscale discovery leaked ts_path globally'

# User-provided home endpoints are rendered as shell literals. Host aliases,
# user@host, IPv4, IPv6, and empty values remain valid; unsafe syntax fails.
quoted_home='{"data":{"home":{"tailscale_path":"/tmp/O'"'"'Neil Tools/tailscale","ssh_host":"user@router_alias","pc_ip":"2001:db8::1"}}}'
printf '%s\n' "$quoted_home" >"$tmp_dir/quoted-home.json"
"$chezmoi_bin" --source "$tmp_dir/source" --config "$tmp_dir/quoted-home.json" execute-template <"$repo_dir/dot_zsh_functions.tmpl" >"$tmp_dir/quoted-home.zsh"
/bin/zsh -f -c "source '$tmp_dir/quoted-home.zsh'; [[ \$TAILSCALE_EXE == \"/tmp/O'Neil Tools/tailscale\" ]]" || fail 'tailscale path with quote or space was not preserved'
for home_json in \
  '{"data":{"home":{"tailscale_path":"","ssh_host":"","pc_ip":""}}}' \
  '{"data":{"home":{"tailscale_path":"","ssh_host":"router_alias","pc_ip":"192.0.2.1"}}}' \
  '{"data":{"home":{"tailscale_path":"","ssh_host":"user@[2001:db8::1]","pc_ip":"[2001:db8::2]"}}}'; do
  printf '%s\n' "$home_json" >"$tmp_dir/home.json"
  "$chezmoi_bin" --source "$tmp_dir/source" --config "$tmp_dir/home.json" execute-template <"$repo_dir/dot_zsh_functions.tmpl" >/dev/null || fail 'valid home endpoint value was rejected'
done
printf '%s\n' '{"data":{"home":{"tailscale_path":"","ssh_host":"not a valid hostname","pc_ip":"192.0.2.1"}}}' >"$tmp_dir/invalid-home.json"
if "$chezmoi_bin" --source "$tmp_dir/source" --config "$tmp_dir/invalid-home.json" execute-template <"$repo_dir/dot_zsh_functions.tmpl" >/dev/null 2>&1; then fail 'invalid home.ssh_host rendered'; fi

# A malicious-looking name is data; a .git file identifies a worktree.
mkdir -p "$tmp_dir/repos/repo\$(touch PWNED)" "$tmp_dir/repos/worktree"
: >"$tmp_dir/repos/repo\$(touch PWNED)/.git"
: >"$tmp_dir/repos/worktree/.git"
cat >"$tmp_dir/bin/git" <<'EOF'
#!/bin/sh
case "$*" in *rev-parse*) exit 0;; *pull*) printf 'mock pull\n'; exit 7;; esac
EOF
chmod 700 "$tmp_dir/bin/git"
set +e
( cd "$tmp_dir/repos"; PATH="$tmp_dir/bin:/usr/bin:/bin" /bin/zsh -f -c "source '$tmp_dir/functions.zsh'; gpullall" ) >"$tmp_dir/gpull.out" 2>&1
pull_status=$?
set -e
[ ! -e "$tmp_dir/repos/PWNED" ] || fail 'gpullall executed a directory name'
[ "$pull_status" -ne 0 ] || fail 'gpullall hid a failed pull'
grep -F 'repo$(touch PWNED)' "$tmp_dir/gpull.out" >/dev/null || fail 'gpullall skipped a valid repository'
grep -F 'worktree' "$tmp_dir/gpull.out" >/dev/null || fail 'gpullall did not support a .git file'

# gscan accepts linked-worktree markers, reports Git failures as Unknown, and
# returns nonzero only when it encountered one.  An empty directory is fine.
cat >"$tmp_dir/bin/git" <<'EOF'
#!/bin/sh
case "$*" in
  *broken*branch*) exit 9;;
  *broken*status*) exit 9;;
  *branch*) printf '%s\n' main;;
  *status*) exit 0;;
esac
EOF
chmod 700 "$tmp_dir/bin/git"
mkdir -p "$tmp_dir/scan/worktree" "$tmp_dir/scan/broken"
: >"$tmp_dir/scan/worktree/.git"
: >"$tmp_dir/scan/broken/.git"
if ( cd "$tmp_dir/scan"; PATH="$tmp_dir/bin:/usr/bin:/bin" /bin/zsh -f -c "source '$tmp_dir/functions.zsh'; gscan" ) >"$tmp_dir/gscan.out" 2>&1; then fail 'gscan hid a Git failure'; fi
grep -F 'worktree' "$tmp_dir/gscan.out" >/dev/null || fail 'gscan skipped a .git-file worktree'
grep -F '❓ Unknown' "$tmp_dir/gscan.out" >/dev/null || fail 'gscan did not mark Git failure unknown'
mkdir -p "$tmp_dir/scan-empty"
( cd "$tmp_dir/scan-empty"; PATH="$tmp_dir/bin:/usr/bin:/bin" /bin/zsh -f -c "source '$tmp_dir/functions.zsh'; gscan" ) >/dev/null || fail 'gscan failed in an empty directory'

# A failed credential export leaves the original session untouched.
cat >"$tmp_dir/aws-failure.zsh" <<EOF
source '$tmp_dir/functions.zsh'
aws() { return 42; }
export AWS_PROFILE=old AWS_REGION=old-region AWS_DEFAULT_REGION=old-region
export AWS_ACCESS_KEY_ID=OLD AWS_SECRET_ACCESS_KEY=OLD_SECRET AWS_SESSION_TOKEN=OLD_TOKEN
audit_profile >/dev/null 2>&1
[[ \$? -ne 0 && \$AWS_PROFILE == old && \$AWS_REGION == old-region && \$AWS_ACCESS_KEY_ID == OLD && \$AWS_SECRET_ACCESS_KEY == OLD_SECRET && \$AWS_SESSION_TOKEN == OLD_TOKEN ]]
EOF
/bin/zsh -f "$tmp_dir/aws-failure.zsh" || fail 'failed AWS switch changed the previous session'

# process-format JSON is parsed as data, including success and malformed/error
# cases. CodeArtifact and directory preparation must also finish before commit.
render_profile() {
  printf '%s\n' "$1" >"$tmp_dir/profile.json"
  "$chezmoi_bin" --source "$tmp_dir/source" --config "$tmp_dir/profile.json" execute-template <"$repo_dir/dot_zsh_functions.tmpl" >"$tmp_dir/profile.zsh"
}
plain_profile='{"data":{"aws":{"profiles":[{"name":"audit_profile","region":"us-east-1"}]},"home":{"tailscale_path":"","ssh_host":"x","pc_ip":"x"}}}'
render_profile "$plain_profile"
cat >"$tmp_dir/aws-json.zsh" <<EOF
set -e
source '$tmp_dir/profile.zsh'
aws() { print '{"Version":1,"AccessKeyId":"NEW","SecretAccessKey":"NEW_SECRET","Expiration":"2030-01-01T00:00:00Z"}'; }
export AWS_SESSION_TOKEN=OLD_TOKEN AWS_CREDENTIAL_EXPIRATION=old
audit_profile >/dev/null
[[ \$AWS_ACCESS_KEY_ID == NEW && \$AWS_SECRET_ACCESS_KEY == NEW_SECRET && -z \${AWS_SESSION_TOKEN-} && \$AWS_CREDENTIAL_EXPIRATION == 2030-01-01T00:00:00Z && \$AWS_PROFILE == audit_profile ]]
EOF
/bin/zsh -f "$tmp_dir/aws-json.zsh" || fail 'successful AWS JSON switch was incorrect'
cat >"$tmp_dir/aws-malformed.zsh" <<EOF
source '$tmp_dir/profile.zsh'
aws() { print '{"AccessKeyId":"NEW"}'; }
export AWS_ACCESS_KEY_ID=OLD AWS_SECRET_ACCESS_KEY=OLD_SECRET AWS_PROFILE=old
audit_profile >/dev/null 2>&1
[[ \$? -ne 0 && \$AWS_ACCESS_KEY_ID == OLD && \$AWS_SECRET_ACCESS_KEY == OLD_SECRET && \$AWS_PROFILE == old ]]
EOF
/bin/zsh -f "$tmp_dir/aws-malformed.zsh" || fail 'malformed AWS JSON changed the previous session'
cat >"$tmp_dir/aws-nonzero.zsh" <<EOF
source '$tmp_dir/profile.zsh'
aws() { print '{"Version":1,"AccessKeyId":"NEW","SecretAccessKey":"NEW_SECRET"}'; return 42; }
export AWS_ACCESS_KEY_ID=OLD AWS_SECRET_ACCESS_KEY=OLD_SECRET AWS_PROFILE=old
audit_profile >/dev/null 2>&1
[[ \$? -ne 0 && \$AWS_ACCESS_KEY_ID == OLD && \$AWS_SECRET_ACCESS_KEY == OLD_SECRET && \$AWS_PROFILE == old ]]
EOF
/bin/zsh -f "$tmp_dir/aws-nonzero.zsh" || fail 'nonzero AWS export changed the previous session'
unsafe_profile='{"data":{"aws":{"profiles":[{"name":"bad profile","region":"us-east-1"}]},"home":{"tailscale_path":"","ssh_host":"x","pc_ip":"x"}}}'
if render_profile "$unsafe_profile" >/dev/null 2>&1; then fail 'unsafe AWS function name rendered'; fi
code_profile='{"data":{"aws":{"codeartifact_domain":"example","profiles":[{"name":"audit_code","region":"us-east-1","codeartifact":true}]},"home":{"tailscale_path":"","ssh_host":"x","pc_ip":"x"}}}'
render_profile "$code_profile"
cat >"$tmp_dir/aws-code-failure.zsh" <<EOF
source '$tmp_dir/profile.zsh'
aws() { [[ \$* == *codeartifact* ]] && return 42; print '{"Version":1,"AccessKeyId":"NEW","SecretAccessKey":"NEW_SECRET"}'; }
export AWS_ACCESS_KEY_ID=OLD AWS_SECRET_ACCESS_KEY=OLD_SECRET AWS_PROFILE=old
audit_code >/dev/null 2>&1
[[ \$? -ne 0 && \$AWS_ACCESS_KEY_ID == OLD && \$AWS_SECRET_ACCESS_KEY == OLD_SECRET && \$AWS_PROFILE == old ]]
EOF
/bin/zsh -f "$tmp_dir/aws-code-failure.zsh" || fail 'CodeArtifact failure changed the previous session'
mkdir -p "$tmp_dir/not-a-home"; : >"$tmp_dir/not-a-home-file"
cat >"$tmp_dir/aws-mkdir-failure.zsh" <<EOF
source '$tmp_dir/profile.zsh'
aws() { [[ \$* == *codeartifact* ]] && { print token; return 0; }; print '{"Version":1,"AccessKeyId":"NEW","SecretAccessKey":"NEW_SECRET"}'; }
export AWS_ACCESS_KEY_ID=OLD AWS_SECRET_ACCESS_KEY=OLD_SECRET AWS_PROFILE=old HOME='$tmp_dir/not-a-home-file'
audit_code >/dev/null 2>&1
[[ \$? -ne 0 && \$AWS_ACCESS_KEY_ID == OLD && \$AWS_SECRET_ACCESS_KEY == OLD_SECRET && \$AWS_PROFILE == old ]]
EOF
/bin/zsh -f "$tmp_dir/aws-mkdir-failure.zsh" || fail 'CodeArtifact mkdir failure changed the previous session'

# Only JSON BackendState=Running is accepted. Starting must refresh.
cat >"$tmp_dir/bin/tailscale" <<'EOF'
#!/bin/sh
state_file=${TAILSCALE_TEST_STATE:?}; count=$(cat "$state_file" 2>/dev/null || printf 0)
count=$((count + 1)); printf '%s' "$count" >"$state_file"
case "${TAILSCALE_TEST_MODE:?}" in
  loggedout) exit 1;;
  needslogin) printf '%s\n' '{"BackendState":"NeedsLogin"}';;
  malformed) printf '%s\n' '{not json';;
  starting) printf '%s\n' '{"BackendState":"Starting"}';;
  starting_then_running) [ "$count" -eq 1 ] && printf '%s\n' '{"BackendState":"Starting"}' || printf '%s\n' '{"BackendState":"Running"}';;
esac
EOF
chmod 700 "$tmp_dir/bin/tailscale"
for mode in loggedout needslogin malformed starting; do
  : >"$tmp_dir/state"
  if TAILSCALE_TEST_MODE="$mode" TAILSCALE_TEST_STATE="$tmp_dir/state" PATH="$tmp_dir/bin:/usr/bin:/bin" /bin/zsh -f -c "source '$tmp_dir/functions.zsh'; TAILSCALE_EXE='$tmp_dir/bin/tailscale'; _ensure_tailscale" >/dev/null 2>&1; then fail "tailscale $mode was accepted"; fi
done
: >"$tmp_dir/state"
TAILSCALE_TEST_MODE=starting_then_running TAILSCALE_TEST_STATE="$tmp_dir/state" PATH="$tmp_dir/bin:/usr/bin:/bin" /bin/zsh -f -c "source '$tmp_dir/functions.zsh'; TAILSCALE_EXE='$tmp_dir/bin/tailscale'; sleep() { :; }; _ensure_tailscale" >/dev/null || fail 'tailscale did not refresh Starting state'

# Home helpers must not claim success or mask failures from Tailscale, sudo, or SSH.
cat >"$tmp_dir/bin/ssh" <<'EOF'
#!/bin/sh
exit "${SSH_TEST_STATUS:-0}"
EOF
cat >"$tmp_dir/bin/sudo" <<'EOF'
#!/bin/sh
exit "${SUDO_TEST_STATUS:-0}"
EOF
cat >"$tmp_dir/bin/memory_pressure" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod 700 "$tmp_dir/bin/ssh" "$tmp_dir/bin/sudo" "$tmp_dir/bin/memory_pressure"
for helper in wake_home sleep_home check_home ssh_istore; do
  if TAILSCALE_TEST_MODE=loggedout TAILSCALE_TEST_STATE="$tmp_dir/state" PATH="$tmp_dir/bin:/usr/bin:/bin" /bin/zsh -f -c "source '$tmp_dir/functions.zsh'; TAILSCALE_EXE='$tmp_dir/bin/tailscale'; $helper" >/dev/null 2>&1; then fail "$helper hid a Tailscale failure"; fi
  if TAILSCALE_TEST_MODE=starting_then_running TAILSCALE_TEST_STATE="$tmp_dir/state" SSH_TEST_STATUS=23 PATH="$tmp_dir/bin:/usr/bin:/bin" /bin/zsh -f -c "source '$tmp_dir/functions.zsh'; TAILSCALE_EXE='$tmp_dir/bin/tailscale'; sleep() { :; }; $helper" >/dev/null 2>&1; then fail "$helper hid an SSH failure"; fi
done
# wake_home's probe is a pipeline; an unsuccessful probe must not turn into a
# successful wake merely because the preceding SSH command happened to exit 0.
if TAILSCALE_TEST_MODE=starting_then_running TAILSCALE_TEST_STATE="$tmp_dir/state" SSH_TEST_STATUS=0 PATH="$tmp_dir/bin:/usr/bin:/bin" /bin/zsh -f -c "source '$tmp_dir/functions.zsh'; TAILSCALE_EXE='$tmp_dir/bin/tailscale'; sleep() { :; }; wake_home" >/dev/null 2>&1; then fail 'wake_home hid a failed probe'; fi
if SUDO_TEST_STATUS=31 PATH="$tmp_dir/bin:/usr/bin:/bin" /bin/zsh -f -c "source '$tmp_dir/functions.zsh'; mac_purge" >"$tmp_dir/purge.out" 2>&1; then fail 'mac_purge hid sudo failure'; fi
! grep -F '内存缓存已清理' "$tmp_dir/purge.out" >/dev/null || fail 'mac_purge reported success after sudo failure'

# mac_clean remains read-only; mocks record any accidental destructive call.
for command_name in rm sudo tmutil docker; do
  printf '%s\n' '#!/bin/sh' 'printf "%s %s\\n" "$(basename "$0")" "$*" >>"$SHELL_SAFETY_LOG"' 'exit 0' >"$tmp_dir/bin/$command_name"
  chmod 700 "$tmp_dir/bin/$command_name"
done
export SHELL_SAFETY_LOG="$tmp_dir/commands.log"
PATH="$tmp_dir/bin:/usr/bin:/bin" HOME="$tmp_dir" /bin/zsh -f -c "source '$tmp_dir/functions.zsh'; mac_clean" >/dev/null
! grep -E '^(rm|sudo) ' "$tmp_dir/commands.log" >/dev/null 2>&1 || fail 'mac_clean invoked a destructive command'
! grep -E 'tmutil .*delete|docker .*prune' "$tmp_dir/commands.log" >/dev/null 2>&1 || fail 'mac_clean attempted data deletion'

# Both page sizes yield 4 GiB used from the same vm_stat counters.
check_page_size() {
  local page_size=$1 pages=$2
  cat >"$tmp_dir/mac-check.zsh" <<EOF
source '$tmp_dir/functions.zsh'
docker() { return 1; }
system_profiler() { print 'Model Name: Test\nChip: Test\nMemory: 8 GB'; }; uptime() { print 'up 1 day, 1 user, load averages: 0.00 0.00 0.00'; }; diskutil() { print 'Disk Size: 8 GB'; }
vm_stat() { print 'Mach Virtual Memory Statistics: (page size of $page_size bytes)'; print 'Pages free: $pages.'; print 'Pages active: $pages.'; print 'Pages inactive: $pages.'; print 'Pages wired down: $pages.'; print 'Pages occupied by compressor: $pages.'; print 'Pages swapped out: 0.'; }
sysctl() { print 8589934592; }; memory_pressure() { print 'System-wide memory free percentage: 50%'; }; ps() { print 'USER PID %CPU %MEM COMMAND'; }
mac_check
EOF
  /bin/zsh -f "$tmp_dir/mac-check.zsh" | grep -F '已用: 4.0 GB' >/dev/null || fail "vm_stat page size $page_size was calculated incorrectly"
}
check_page_size 4096 262144
check_page_size 16384 65536

# Structured ps output has no header. Verify CPU and RSS ranks use numeric
# fields, RSS is displayed in MiB, and per-user CPU totals are sorted too.
cat >"$tmp_dir/mac-processes.zsh" <<EOF
source '$tmp_dir/functions.zsh'
docker() { return 1; }
system_profiler() { print 'Model Name: Test\nChip: Test\nMemory: 8 GB'; }; uptime() { print 'up 1 day, 1 user, load averages: 0.00 0.00 0.00'; }; diskutil() { print 'Disk Size: 8 GB'; }
vm_stat() { print 'Mach Virtual Memory Statistics: (page size of 4096 bytes)'; print 'Pages free: 1.'; print 'Pages active: 1.'; print 'Pages inactive: 1.'; print 'Pages wired down: 1.'; print 'Pages occupied by compressor: 1.'; print 'Pages swapped out: 0.'; }
sysctl() { print 8589934592; }; memory_pressure() { print 'System-wide memory free percentage: 50%'; }
top() { :; }; clear() { :; }
ps() {
  case "\$*" in
    *user=,pid=,pcpu=,pmem=,rss=,comm=*)
      print 'alice 101 9.8 1.0 9728 App Name'
      print 'bob 102 100.2 0.5 2048 highcpu'
      print 'carol 103 85.3 2.1 19456 highrss'
      print 'alice 104 4.0 0.2 512 aliceextra' ;;
    *user=,pcpu=*) print 'alice 9.8'; print 'bob 100.2'; print 'carol 85.3'; print 'alice 4.0' ;;
  esac
}
mac_check
mac_mem
mac_cpu
(sleep() { exit 0; }; mac_monitor)
EOF
/bin/zsh -f "$tmp_dir/mac-processes.zsh" >"$tmp_dir/mac-processes.out"
python3 - "$tmp_dir/mac-processes.out" <<'PY'
from pathlib import Path
import sys
lines = Path(sys.argv[1]).read_text().splitlines()
def rows(label, skip=1, count=4):
    start = next(i for i, line in enumerate(lines) if label in line) + skip
    return [line.split() for line in lines[start:start+count]]
assert [r[0] for r in rows("CPU 占用最高", 2)] == ["102", "103", "101", "104"]
for label in ("内存占用最高的 5", "内存占用最高的 15"):
    assert "RSS(MiB)" in rows(label, count=1)[0]
    ranking = rows(label, 2)
    assert [r[0] for r in ranking] == ["103", "101", "102", "104"]
    assert ranking[1][3:] == ["9.5", "App", "Name"]
assert rows("所有用户的 CPU", count=3) == [["bob", "100.2%"], ["carol", "85.3%"], ["alice", "13.8%"]]
assert [r[0] for r in rows("CPU Top 5")] == ["100.2%", "85.3%", "9.8%", "4.0%"]
assert [r[1] for r in rows("内存 Top 5")] == ["19.0", "9.5", "2.0", "0.5"]
PY
printf 'PASS: shell function safety regressions\n'
