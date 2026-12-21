#!/bin/bash
set -euo pipefail

source_dir="$(cd "$(dirname "$0")" && pwd)"
chezmoi_bin="$(command -v chezmoi)"
tmpdir="$(mktemp -d /tmp/dotfiles-bootstrap-test.XXXXXX)"
trap 'rm -rf "$tmpdir"' EXIT
fakebin="$tmpdir/bin"
logdir="$tmpdir/log"
mkdir -p "$fakebin" "$logdir"

render_bootstrap() {
    local bootstrap=$1 android=$2 output=$3
    local config="$tmpdir/config-$bootstrap-$android.yaml"
    cp "$source_dir/.chezmoi.yaml.example" "$config"
    cat >>"$config" <<EOF
  bootstrap_packages: $bootstrap
  enable_android: $android
EOF
    "$chezmoi_bin" --source "$source_dir" --config "$config" execute-template --file \
        "$source_dir/run_once_install-packages.sh.tmpl" >"$output"
    bash -n "$output"
}

cat >"$fakebin/curl" <<'EOF'
#!/bin/bash
if [ "${1:-}" = "-s" ]; then exit 0; fi
printf '%s\n' "$*" >> "$TEST_LOG/downloads"
printf '%s\n' '#!/bin/bash'
EOF
cat >"$fakebin/git" <<'EOF'
#!/bin/bash
exit 0
EOF
cat >"$fakebin/brew" <<'EOF'
#!/bin/bash
if [ "$1" = shellenv ]; then
    echo "export PATH=$BREW_FIXTURE_BIN:$PATH"
    exit 0
fi
printf '%s\n' "$*" >>"$TEST_LOG/brew.args"
for arg in "$@"; do case "$arg" in --file=*) cp "${arg#--file=}" "$TEST_LOG/Brewfile.used";; esac; done
if [ "${FAKE_BREW_FAIL:-0}" = 1 ] && [ "${1:-}" = bundle ]; then exit 7; fi
exit 0
EOF
cat >"$fakebin/mise" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$TEST_LOG/mise.args"
[ "${FAKE_MISE_FAIL:-0}" = 1 ] && [ "${1:-}" = install ] && exit 8
exit 0
EOF
cat >"$fakebin/git-lfs" <<'EOF'
#!/bin/bash
exit 0
EOF
# The Linux branch must not reach a real shell or package installer.
ln -s /bin/sh "$fakebin/zsh"
chmod +x "$fakebin/curl" "$fakebin/git" "$fakebin/brew" "$fakebin/mise" "$fakebin/git-lfs"

render_bootstrap false false "$tmpdir/bootstrap-false.sh"
mkdir -p "$tmpdir/home-false"
TEST_LOG="$logdir" HOME="$tmpdir/home-false" PATH="$fakebin:/usr/bin:/bin" SHELL=/bin/zsh \
    bash "$tmpdir/bootstrap-false.sh" >"$logdir/false.out"
[ ! -e "$logdir/brew.args" ] && [ ! -e "$logdir/mise.args" ]

render_bootstrap true false "$tmpdir/bootstrap-true.sh"
mkdir -p "$tmpdir/home-true"
if TEST_LOG="$logdir" HOME="$tmpdir/home-true" PATH="$fakebin:/usr/bin:/bin" SHELL=/bin/zsh FAKE_BREW_FAIL=1 \
    bash "$tmpdir/bootstrap-true.sh" >"$logdir/brew-failure.out" 2>&1; then
    echo "expected failed Brew bootstrap to return non-zero" >&2; exit 1
fi
grep -q -- '--no-upgrade' "$logdir/brew.args"
! grep -q 'android-commandlinetools' "$logdir/Brewfile.used" || exit 1

rm -f "$logdir/brew.args" "$logdir/mise.args"
if TEST_LOG="$logdir" HOME="$tmpdir/home-true" PATH="$fakebin:/usr/bin:/bin" SHELL=/bin/zsh FAKE_MISE_FAIL=1 \
    bash "$tmpdir/bootstrap-true.sh" >"$logdir/mise-failure.out" 2>&1; then
    echo "expected failed Mise bootstrap to return non-zero" >&2; exit 1
fi
grep -qx 'install' "$logdir/mise.args"

# Simulate a standard Homebrew prefix not yet loaded by the login shell.
# Redirect both standard locations to the fixture, including on Intel and Linux.
prefix="$tmpdir/prefix/bin"
mkdir -p "$prefix"
mv "$fakebin/brew" "$prefix/brew"
sed -e "s|/opt/homebrew/bin/brew|$prefix/brew|g" \
    -e "s|/usr/local/bin/brew|$prefix/brew|g" \
    -e "s|/home/linuxbrew/.linuxbrew/bin/brew|$prefix/brew|g" \
    "$tmpdir/bootstrap-true.sh" >"$tmpdir/prefix.sh"
rm -f "$logdir/brew.args"
TEST_LOG="$logdir" HOME="$tmpdir/home-true" PATH="$fakebin:/usr/bin:/bin" SHELL=/bin/zsh \
    BREW_FIXTURE_BIN="$prefix" bash "$tmpdir/prefix.sh" >"$logdir/prefix.out"
grep -q '^bundle --no-upgrade' "$logdir/brew.args"
[ ! -s "$logdir/downloads" ] || { echo 'existing Homebrew triggered a download' >&2; exit 1; }

# A real chezmoi apply in an isolated source/destination must back up the
# pre-existing file before it is replaced, and the run-once script must not
# create another backup on a second apply.
backup_source="$tmpdir/backup-source"
backup_home="$tmpdir/backup-home"
backup_state="$tmpdir/backup-state"
backup_config_home="$tmpdir/backup-xdg-config"
backup_cache_home="$tmpdir/backup-xdg-cache"
backup_persistent_state="$tmpdir/backup-persistent-state.db"
backup_config="$tmpdir/backup-config.yaml"
mkdir -p "$backup_source" "$backup_home" "$backup_state" "$backup_config_home" "$backup_cache_home"
cp "$source_dir/run_once_before_00-backup-config.sh.tmpl" "$backup_source/"
printf '%s\n' 'managed configuration' >"$backup_source/dot_zshrc"
printf '%s\n' 'original configuration' >"$backup_home/.zshrc"
: >"$backup_config"
HOME="$backup_home" XDG_CONFIG_HOME="$backup_config_home" XDG_CACHE_HOME="$backup_cache_home" XDG_STATE_HOME="$backup_state" \
    "$chezmoi_bin" --source "$backup_source" --destination "$backup_home" --config "$backup_config" --persistent-state "$backup_persistent_state" apply
[ "$(cat "$backup_home/.zshrc")" = 'managed configuration' ]
backup_dir="$(find "$backup_state/chezmoi-backups/pre-apply" -mindepth 1 -maxdepth 1 -type d -print -quit)"
[ -n "$backup_dir" ]
[ "$(cat "$backup_dir/.zshrc")" = 'original configuration' ]
python3 - "$backup_dir" <<'PY'
import os
import stat
import sys
assert stat.S_IMODE(os.stat(sys.argv[1]).st_mode) == 0o700
PY
backup_count="$(find "$backup_state/chezmoi-backups/pre-apply" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')"
HOME="$backup_home" XDG_CONFIG_HOME="$backup_config_home" XDG_CACHE_HOME="$backup_cache_home" XDG_STATE_HOME="$backup_state" \
    "$chezmoi_bin" --source "$backup_source" --destination "$backup_home" --config "$backup_config" --persistent-state "$backup_persistent_state" apply
[ "$(find "$backup_state/chezmoi-backups/pre-apply" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" = "$backup_count" ]

# If a timestamp collides, an existing backup is retained and the new one gets
# a suffix instead of overwriting it.
collision_name='20000101T000000Z'
collision_dir="$backup_state/chezmoi-backups/pre-apply/$collision_name"
mkdir -p -m 700 "$collision_dir"
printf '%s\n' 'keep this backup' >"$collision_dir/sentinel"
cat >"$fakebin/date" <<'EOF'
#!/bin/bash
printf '%s\n' 20000101T000000Z
EOF
chmod +x "$fakebin/date"
HOME="$backup_home" XDG_STATE_HOME="$backup_state" PATH="$fakebin:/usr/bin:/bin" bash "$source_dir/run_once_before_00-backup-config.sh.tmpl" >"$logdir/backup-collision.out"
[ "$(cat "$collision_dir/sentinel")" = 'keep this backup' ]
[ -d "$collision_dir-1" ]
rm -f "$fakebin/date"

# The backup allowlist keeps every handwritten managed entry, including a
# dangling symlink, without recursively copying runtime/cache directories.
allowlist_home="$tmpdir/allowlist-home"
allowlist_state="$tmpdir/allowlist-state"
mkdir -p "$allowlist_home/.zsh" "$allowlist_home/.config/yazi/scripts" \
    "$allowlist_home/.config/yazi/flavors/codex-night.yazi" \
    "$allowlist_home/.config/yazi/cache" "$allowlist_home/.local/bin"
printf '%s\n' 'brewfile' >"$allowlist_home/.Brewfile"
printf '%s\n' 'zsh module' >"$allowlist_home/.zsh/ai-tools.zsh"
printf '%s\n' 'yazi script' >"$allowlist_home/.config/yazi/scripts/clip.sh"
printf '%s\n' 'yazi flavor' >"$allowlist_home/.config/yazi/flavors/codex-night.yazi/flavor.toml"
printf '%s\n' 'wake command' >"$allowlist_home/.local/bin/wake"
printf '%s\n' 'runtime cache' >"$allowlist_home/.config/yazi/cache/keep-out"
ln -s /nonexistent/managed-stop "$allowlist_home/.local/bin/stop"
HOME="$allowlist_home" XDG_STATE_HOME="$allowlist_state" PATH="/usr/bin:/bin" \
    bash "$source_dir/run_once_before_00-backup-config.sh.tmpl" >"$logdir/backup-allowlist.out"
allowlist_backup="$(find "$allowlist_state/chezmoi-backups/pre-apply" -mindepth 1 -maxdepth 1 -type d -print -quit)"
[ "$(cat "$allowlist_backup/.Brewfile")" = 'brewfile' ]
[ "$(cat "$allowlist_backup/.zsh/ai-tools.zsh")" = 'zsh module' ]
[ "$(cat "$allowlist_backup/.config/yazi/scripts/clip.sh")" = 'yazi script' ]
[ "$(cat "$allowlist_backup/.config/yazi/flavors/codex-night.yazi/flavor.toml")" = 'yazi flavor' ]
[ "$(cat "$allowlist_backup/.local/bin/wake")" = 'wake command' ]
[ -L "$allowlist_backup/.local/bin/stop" ]
[ "$(readlink "$allowlist_backup/.local/bin/stop")" = /nonexistent/managed-stop ]
[ ! -e "$allowlist_backup/.config/yazi/cache/keep-out" ]

# A same-named directory must stop the backup rather than being copied
# recursively into the pre-apply snapshot.
reject_home="$tmpdir/reject-directory-home"
reject_state="$tmpdir/reject-directory-state"
mkdir -p "$reject_home/.local/bin/wake"
if HOME="$reject_home" XDG_STATE_HOME="$reject_state" PATH="/usr/bin:/bin" \
    bash "$source_dir/run_once_before_00-backup-config.sh.tmpl" >"$logdir/backup-directory.out" 2>&1; then
    echo "expected same-named directory backup to fail" >&2; exit 1
fi
grep -Fq 'refusing to recursively back up directory' "$logdir/backup-directory.out"
reject_backup="$(find "$reject_state/chezmoi-backups/pre-apply" -mindepth 1 -maxdepth 1 -type d -print -quit)"
[ ! -e "$reject_backup/.local/bin/wake" ]

# A failed copy must stop the apply before an existing file can be replaced.
failed_home="$tmpdir/failed-home"
failed_state="$tmpdir/failed-state"
failed_config_home="$tmpdir/failed-xdg-config"
failed_cache_home="$tmpdir/failed-xdg-cache"
failed_persistent_state="$tmpdir/failed-persistent-state.db"
mkdir -p "$failed_home" "$failed_state" "$failed_config_home" "$failed_cache_home"
printf '%s\n' 'original must survive' >"$failed_home/.zshrc"
cat >"$fakebin/cp" <<'EOF'
#!/bin/bash
exit 29
EOF
chmod +x "$fakebin/cp"
if HOME="$failed_home" XDG_CONFIG_HOME="$failed_config_home" XDG_CACHE_HOME="$failed_cache_home" XDG_STATE_HOME="$failed_state" PATH="$fakebin:/usr/bin:/bin" \
    "$chezmoi_bin" --source "$backup_source" --destination "$failed_home" --config "$backup_config" --persistent-state "$failed_persistent_state" apply >"$logdir/backup-failure.out" 2>&1; then
    echo "expected failed pre-apply backup to stop chezmoi apply" >&2; exit 1
fi
[ "$(cat "$failed_home/.zshrc")" = 'original must survive' ]
rm -f "$fakebin/cp"

# A failed curl must make quick-install fail and must never print its success
# message. The mock also ensures this test has no network side effect.
cat >"$fakebin/uname" <<'EOF'
#!/bin/bash
printf '%s\n' Linux
EOF
cat >"$fakebin/curl" <<'EOF'
#!/bin/bash
exit 22
EOF
chmod +x "$fakebin/uname" "$fakebin/curl"
quick_home="$tmpdir/quick-home"
mkdir -p "$quick_home"
if HOME="$quick_home" PATH="$fakebin:/usr/bin:/bin" bash "$source_dir/quick-install.sh" >"$logdir/quick-failure.out" 2>&1; then
    echo "expected quick-install to fail when curl fails" >&2; exit 1
fi
! grep -q '安装完成' "$logdir/quick-failure.out" || exit 1

# New test files, CI metadata and caches must stay out of the target tree,
# including untracked Python bytecode from local checks in the source directory.
ignore_src="$tmpdir/ignore-source"
ignore_home="$tmpdir/ignore-home"
mkdir -p "$ignore_src/dot_local/bin/__pycache__" "$ignore_src/__pycache__" "$ignore_src/.github/workflows" "$ignore_home"
cp "$source_dir/.chezmoiignore" "$source_dir/.gitignore" "$ignore_src/"
touch "$ignore_src/test-new.sh" "$ignore_src/dot_local/bin/__pycache__/wake.pyc" \
      "$ignore_src/dot_local/bin/loose.pyc" "$ignore_src/__pycache__/example.pyc" \
      "$ignore_src/.github/workflows/test.yml" "$ignore_src/dot_local/bin/executable_example"
HOME="$ignore_home" "$chezmoi_bin" --source "$ignore_src" --destination "$ignore_home" \
    --config "$backup_config" --persistent-state "$tmpdir/ignore.db" managed --include=files,dirs > "$logdir/managed"
grep -Fxq '.local/bin/example' "$logdir/managed"
if grep -E '(__pycache__|\.pyc$|test-new\.sh|\.github|\.gitignore)' "$logdir/managed"; then
    echo 'repository metadata reached the managed tree' >&2
    exit 1
fi

echo "bootstrap and installer checks passed"
