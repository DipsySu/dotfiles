#!/bin/bash
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
tmpdir="$(mktemp -d /tmp/dotfiles-platform-test.XXXXXX)"
trap 'rm -rf "$tmpdir"' EXIT
cp "$source_dir/.chezmoi.yaml.example" "$tmpdir/config.yaml"
# Keep platform fixtures independent of the host's installed mise release.
mkdir -p "$tmpdir/bin"
cat > "$tmpdir/bin/mise" <<'EOF'
#!/bin/sh
[ "$#" = 1 ] && [ "$1" = --version ] || exit 1
printf '%s\n' '2026.9.1 fixture'
EOF
chmod +x "$tmpdir/bin/mise"
export PATH="$tmpdir/bin:$PATH"

for platform in mac-arm mac-intel linux wsl; do
    case "$platform" in
        mac-arm) os=darwin; arch=arm64; kernel=25.0.0;;
        mac-intel) os=darwin; arch=amd64; kernel=25.0.0;;
        linux) os=linux; arch=amd64; kernel=6.6.0;;
        wsl) os=linux; arch=amd64; kernel=6.6-microsoft-standard-WSL2;;
    esac
    override="{\"chezmoi\":{\"os\":\"$os\",\"arch\":\"$arch\",\"kernel\":{\"osrelease\":\"$kernel\"}}}"
    render() {
        chezmoi --source "$source_dir" --config "$tmpdir/config.yaml" --override-data "$override" \
            execute-template --file "$source_dir/$1"
    }
    actual=$(chezmoi --source "$source_dir" --config "$tmpdir/config.yaml" --override-data "$override" \
        execute-template '{{ .chezmoi.os }}/{{ .chezmoi.arch }}/{{ .chezmoi.kernel.osrelease }}')
    [ "$actual" = "$os/$arch/$kernel" ]
    test_home="$tmpdir/home-$platform"
    mkdir -p "$test_home"
    managed=$(chezmoi --source "$source_dir" --config "$tmpdir/config.yaml" --destination "$test_home" \
        --override-data "$override" managed --path-style=absolute)
    if [ "$os" = darwin ]; then
        for command in wake rundesk stop; do
            target="$test_home/.local/bin/$command"
            printf '%s\n' "$managed" | grep -Fx "$target"
            chezmoi --source "$source_dir" --config "$tmpdir/config.yaml" --destination "$test_home" \
                --override-data "$override" --persistent-state "$tmpdir/state-$platform.boltdb" \
                --exclude scripts apply --parent-dirs "$target"
            [ -x "$target" ]
            if [ "$command" = wake ]; then
                python3 -c 'import sys; compile(open(sys.argv[1], "rb").read(), sys.argv[1], "exec")' "$target"
            elif [ "$command" = stop ]; then
                [ -L "$target" ]
                [ "$(readlink "$target")" = wake ]
            else
                zsh -n "$target"
            fi
        done
    else
        for command in wake rundesk stop; do
            if printf '%s\n' "$managed" | grep -Fqx "$test_home/.local/bin/$command"; then
                exit 1
            fi
        done
    fi
    for f in dot_zshrc.tmpl dot_zsh_functions.tmpl dot_zsh_aliases.tmpl "$source_dir"/dot_zsh/*.tmpl; do
        f=${f#"$source_dir/"}
        render "$f" > "$tmpdir/rendered.zsh"
        zsh -n "$tmpdir/rendered.zsh"
    done
    render dot_zsh_aliases.tmpl > "$tmpdir/aliases-$platform.zsh"
    if [ "$os" = darwin ]; then
        zsh -f -c 'source "$1"; [[ ${aliases[localip]} == "ipconfig getifaddr en0" ]]' _ "$tmpdir/aliases-$platform.zsh"
    else
        zsh -f -c 'source "$1"; [[ ${aliases[localip]} == "hostname -I | awk '\''{print \$1}'\''" ]]' _ "$tmpdir/aliases-$platform.zsh"
    fi
    for f in "$source_dir"/run*.tmpl; do
        render "${f#"$source_dir/"}" > "$tmpdir/rendered.sh"
        bash -n "$tmpdir/rendered.sh"
    done
    render private_dot_gitconfig.tmpl > "$tmpdir/gitconfig"
    git config --file "$tmpdir/gitconfig" --list >/dev/null
    ! git config --file "$tmpdir/gitconfig" --get core.hooksPath || exit 1
    ! git config --file "$tmpdir/gitconfig" --get http.proxy || exit 1
    render dot_config/mise/config.toml.tmpl > "$tmpdir/mise.toml"
    python3 - "$tmpdir/mise.toml" <<'PY'
import sys, tomllib
with open(sys.argv[1], 'rb') as f:
    cfg = tomllib.load(f)
assert cfg['settings']['upgrade']['auto_prune'] is False
assert cfg['tools']['flutter'] == '3.35.3'
PY
    render dot_zshrc.tmpl > "$tmpdir/zshrc"
    if [ "$os" = darwin ]; then
        grep -q '/opt/homebrew/bin/brew /usr/local/bin/brew' "$tmpdir/zshrc"
    else
        grep -q '/home/linuxbrew/.linuxbrew/bin/brew /usr/local/bin/brew' "$tmpdir/zshrc"
    fi
    render dot_zsh/wsl.zsh.tmpl > "$tmpdir/wsl.zsh"
    if [ "$platform" = wsl ]; then
        env http_proxy=existing-http https_proxy=existing-https all_proxy=existing-all \
            zsh -f -c '
                set -e
                source "$1"
                [[ $http_proxy == existing-http && $https_proxy == existing-https && $all_proxy == existing-all ]]
                WSL_PROXY_PORT=7890 proxy_on --quiet
                [[ $http_proxy == http://127.0.0.1:7890 && $all_proxy == socks5://127.0.0.1:7890 ]]
                WSL_PROXY_PORT=70000 proxy_on --quiet && exit 1
                [[ $http_proxy == http://127.0.0.1:7890 ]]
            ' _ "$tmpdir/wsl.zsh"
    else
        ! grep -q '[^[:space:]]' "$tmpdir/wsl.zsh" || exit 1
    fi
    render dot_zsh/help.zsh.tmpl > "$tmpdir/help.zsh"
    ! grep -Eq 'sshnas|mountnas' "$tmpdir/help.zsh" || exit 1
    if [ "$os" = darwin ]; then
        grep -Fq 'macOS 系统诊断' "$tmpdir/help.zsh"
        grep -Fq '局域网 IP (en0)' "$tmpdir/help.zsh"
    else
        ! grep -Fq 'macOS 系统诊断' "$tmpdir/help.zsh" || exit 1
        grep -Fq '局域网 IP（首个地址）' "$tmpdir/help.zsh"
    fi
    echo "PASS: $platform templates"
done

# Values in local.toml are user supplied.  Verify that spaces and apostrophes
# remain one shell/Yazi argument, without contacting an SSH or NFS endpoint.
export SPECIAL_NAS_SSH="ops@nas.example"
export SPECIAL_NAS_NFS="nas:/Family Photos/O'Brien/\$2026"
export SPECIAL_WIN_HOME="/mnt/c/Users/O'Brien Name"
special_override=$(python3 - <<'PY'
import json, os
print(json.dumps({
    "chezmoi": {"os": "linux", "arch": "amd64", "kernel": {"osrelease": "6.6-microsoft-standard-WSL2"}},
    "home": {"nas_ssh": os.environ["SPECIAL_NAS_SSH"], "nas_nfs": os.environ["SPECIAL_NAS_NFS"]},
    "wsl": {"win_home": os.environ["SPECIAL_WIN_HOME"]},
}))
PY
)
render_special() {
    chezmoi --source "$source_dir" --config "$tmpdir/config.yaml" --override-data "$special_override" \
        execute-template --file "$source_dir/$1"
}
render_special dot_zsh_aliases.tmpl > "$tmpdir/special-aliases.zsh"
cat > "$tmpdir/check-aliases.zsh" <<'ZSH'
set -e
ssh() { [[ $# == 1 && "$1" == "$SPECIAL_NAS_SSH" ]]; }
sudo() { [[ $# == 7 && "$1" == mount && "$6" == "$SPECIAL_NAS_NFS" && "$7" == "$HOME/NAS_Storage" ]]; }
source "$1"
sshnas
mountnas
ZSH
HOME="$tmpdir/home with spaces" zsh -f "$tmpdir/check-aliases.zsh" "$tmpdir/special-aliases.zsh"
render_special dot_zsh/wsl.zsh.tmpl > "$tmpdir/special-wsl.zsh"
zsh -efc 'source "$1"; [[ $CLAUDE_OBSIDIAN_VAULT == "$SPECIAL_WIN_HOME/Documents/Obsidian Vault" ]]' _ "$tmpdir/special-wsl.zsh"
render_special dot_zsh/help.zsh.tmpl > "$tmpdir/special-help.zsh"
zsh -f -c 'source "$1"; output=$(myhelp); [[ $output == *sshnas* && $output == *mountnas* ]]' _ "$tmpdir/special-help.zsh"
render_special dot_config/yazi/keymap.toml.tmpl > "$tmpdir/special-keymap.toml"
python3 - "$tmpdir/special-keymap.toml" <<'PY'
import sys, tomllib
with open(sys.argv[1], 'rb') as f:
    keymap = tomllib.load(f)['mgr']['keymap']
runs = {tuple(item['on']): item['run'] for item in keymap if item.get('for') == 'linux' and tuple(item['on']) in {('g', 'w'), ('g', 'd'), ('g', 'D'), ('g', 'v')}}
home = "/mnt/c/Users/O'Brien Name"
assert runs[('g', 'w')] == f'cd "{home}"'
assert runs[('g', 'd')] == f'cd "{home}/Downloads"'
assert runs[('g', 'D')] == f'cd "{home}/Desktop"'
assert runs[('g', 'v')] == f'cd "{home}/Documents/Obsidian Vault"'
PY

# A Windows directory setting must not create Windows shortcuts on native Linux.
linux_with_win='{"chezmoi":{"os":"linux","arch":"amd64","kernel":{"osrelease":"6.6.0"}},"wsl":{"win_home":"/mnt/c/Users/Example"}}'
chezmoi --source "$source_dir" --config "$tmpdir/config.yaml" --override-data "$linux_with_win" \
    execute-template --file "$source_dir/dot_config/yazi/keymap.toml.tmpl" > "$tmpdir/linux-keymap.toml"
! grep -Fq 'Windows 用户目录' "$tmpdir/linux-keymap.toml" || exit 1
grep -Fq '→ ~/Downloads' "$tmpdir/linux-keymap.toml"

# The Docker shortcut only inspects usage, even if a user retains its old name.
render dot_zsh_aliases.tmpl > "$tmpdir/aliases.zsh"
zsh -f -c 'source "$1"; [[ $aliases[dprune] == "docker system df -v" ]]' _ "$tmpdir/aliases.zsh"
python3 - "$source_dir/local.toml.example" <<'PY'
import sys, tomllib
with open(sys.argv[1], 'rb') as f:
    cfg = tomllib.load(f)
assert cfg['versions']['rust'] == '1.85.0'
assert cfg['aws']['profiles'] == []
assert cfg['disabled_mise_tools'] == []
PY
echo 'PASS: platform and safe default checks'
