#!/bin/bash
set -euo pipefail

echo "Testing chezmoi dotfiles..."

if ! command -v python3 >/dev/null 2>&1 || ! python3 -c 'import sys; assert sys.version_info >= (3, 11); import tomllib' >/dev/null 2>&1; then
    echo "Python 3.11+ is required; TOML and semantic checks must not be skipped." >&2
    exit 1
fi

if ! command -v chezmoi >/dev/null 2>&1; then
    echo "chezmoi not found"
    exit 1
fi

source_dir="$(cd "$(dirname "$0")" && pwd)"
tmpdir="$(mktemp -d /tmp/dotfiles-chezmoi-test.XXXXXX)"
trap 'rm -rf "$tmpdir"' EXIT

config_file="$tmpdir/config.yaml"
cp "$source_dir/.chezmoi.yaml.example" "$config_file"
perl -0pi -e 's/nas_ssh: ""/nas_ssh: "legacy-nas"/; s/nas_nfs: ""/nas_nfs: "legacy-nfs"/' "$config_file"
cat >> "$config_file" <<'EOF'
  enable_android: true
  bootstrap_packages: true
  ai_clis: ["grok"]
  disabled_mise_tools:
    - rust
  extra_mise_tools:
    "npm:obsolete-tool": "latest"
EOF

render() {
    local target=$1
    local output=$2
    chezmoi --source "$source_dir" --config "$config_file" cat "$target" > "$output"
}

render ~/.zshrc "$tmpdir/zshrc"
render ~/.zsh_functions "$tmpdir/zsh_functions"
render ~/.zsh_aliases "$tmpdir/zsh_aliases"
render ~/.zsh/android.zsh "$tmpdir/android.zsh"
render ~/.zsh/help.zsh "$tmpdir/help.zsh"
render ~/.gitconfig "$tmpdir/gitconfig"
render ~/.git-hooks/commit-msg "$tmpdir/commit-msg"
render ~/.config/mise/config.toml "$tmpdir/mise-config.toml"
render ~/.zsh/yazi.zsh "$tmpdir/yazi.zsh"
render ~/.zsh/ai-tools.zsh "$tmpdir/ai-tools.zsh"
render ~/.zsh/grok-proxy.zsh "$tmpdir/grok-proxy.zsh"
chezmoi --source "$source_dir" --config "$config_file" execute-template --file \
    "$source_dir/run_after_ensure-ai-clis.sh.tmpl" > "$tmpdir/ensure-ai-clis.sh"
render ~/.zsh/jetbrains.zsh "$tmpdir/jetbrains.zsh"
render ~/.config/yazi/keymap.toml "$tmpdir/yazi-keymap.toml"

zsh -n "$tmpdir/zshrc"
zsh -n "$tmpdir/zsh_functions"
zsh -n "$tmpdir/zsh_aliases"
zsh -n "$tmpdir/android.zsh"
zsh -n "$tmpdir/help.zsh"
zsh -n "$tmpdir/yazi.zsh"
zsh -n "$tmpdir/ai-tools.zsh"
zsh -n "$tmpdir/grok-proxy.zsh"
zsh -efc '
    source "$1"
    source "$2"
    [[ ${aliases[codexp]-} == "codex --dangerously-bypass-approvals-and-sandbox" ]]
    [[ ${aliases[codexpr]-} == "codex resume --last --dangerously-bypass-approvals-and-sandbox" ]]
    (( ! ${+aliases[codex]} ))
    listing=$(myhelp codex)
    grep -Eq "codexp([^[:alnum:]_]|$)" <<< "$listing"
    grep -Eq "codexpr([^[:alnum:]_]|$)" <<< "$listing"
' zsh "$tmpdir/ai-tools.zsh" "$tmpdir/help.zsh"
bash -n "$tmpdir/ensure-ai-clis.sh"
zsh -n "$tmpdir/jetbrains.zsh"
sh -n "$tmpdir/commit-msg"
git config --file "$tmpdir/gitconfig" --list >/dev/null
if command -v ruby >/dev/null 2>&1; then
    ruby -c "$source_dir/dot_Brewfile" >/dev/null
else
    echo "skip: ruby not found, Brewfile syntax not checked"
fi
{
    for f in "$tmpdir/mise-config.toml" "$tmpdir/yazi-keymap.toml"; do
        python3 -c "import tomllib,sys; tomllib.load(open(sys.argv[1],'rb'))" "$f"
    done
    python3 - "$tmpdir/mise-config.toml" <<'PY'
import sys, tomllib
with open(sys.argv[1], 'rb') as f:
    config = tomllib.load(f)
assert config['settings'].get('upgrade', {}).get('auto_prune', False) is False
PY
}

# Machine overrides must survive init without becoming nested in another table.
fixture_home="$tmpdir/home"
mkdir -p "$fixture_home/.config/chezmoi"
cat > "$fixture_home/.config/chezmoi/local.toml" <<'EOF'
enable_android = false
bootstrap_packages = false
ai_clis = ["codex", "agy"]
disabled_mise_tools = []
[extra_mise_tools]
"npm:@google/gemini-cli" = "latest"
[aws]
profiles = []
[home]
nas_ssh = ""
nas_nfs = ""
[shell]
enable_starship = false
[scriptEnv]
CODEX_INSTALLER_USE_RELEASES_OPENAI_COM = "0"
EOF
HOME="$fixture_home" chezmoi --source "$source_dir" --config "$config_file" \
    execute-template --init --file "$source_dir/.chezmoi.toml.tmpl" > "$tmpdir/initialized.toml"
HOME="$fixture_home" chezmoi --source "$source_dir" --config "$tmpdir/initialized.toml" \
    execute-template --file "$source_dir/dot_config/mise/config.toml.tmpl" > "$tmpdir/mise-override.toml"
HOME="$fixture_home" chezmoi --source "$source_dir" --config "$tmpdir/initialized.toml" \
    execute-template --file "$source_dir/.chezmoiignore" > "$tmpdir/ignore-override"
HOME="$fixture_home" chezmoi --source "$source_dir" --config "$tmpdir/initialized.toml" \
    execute-template --file "$source_dir/run_once_install-packages.sh.tmpl" > "$tmpdir/install-override.sh"
HOME="$fixture_home" chezmoi --source "$source_dir" --config "$tmpdir/initialized.toml" \
    execute-template --file "$source_dir/run_after_ensure-ai-clis.sh.tmpl" > "$tmpdir/ensure-ai-clis-override.sh"
bash -n "$tmpdir/install-override.sh"
bash -n "$tmpdir/ensure-ai-clis-override.sh"
grep -Fxq 'AI_CLI_SELECTION="codex,agy"' "$tmpdir/ensure-ai-clis-override.sh"
grep -qx '.zsh/android.zsh' "$tmpdir/ignore-override"
{
    python3 - "$tmpdir/initialized.toml" "$tmpdir/mise-override.toml" <<'PY'
import sys, tomllib
with open(sys.argv[1], 'rb') as f:
    config = tomllib.load(f)
extra = {'npm:@google/gemini-cli': 'latest'}
assert config['data']['enable_android'] is False
assert config['data']['bootstrap_packages'] is False
assert config['data']['ai_clis'] == ['codex', 'agy']
assert config['data'].get('disabled_mise_tools', []) == []
assert config['data']['extra_mise_tools'] == extra
assert 'npm:obsolete-tool' not in config['data']['extra_mise_tools']
assert config['data']['aws']['profiles'] == []
assert config['data']['home']['nas_ssh'] == ''
assert config['data']['home']['nas_nfs'] == ''
assert config['data']['shell']['enable_starship'] is False
assert config['data']['versions']['go'] == 'latest'
assert config['scriptEnv'] == {'CODEX_INSTALLER_USE_RELEASES_OPENAI_COM': '0'}
with open(sys.argv[2], 'rb') as f:
    tools = tomllib.load(f)['tools']
assert tools['rust'] == '1.85.0'
assert tools['flutter'] == '3.35.3'
assert all(tools[k] == v for k, v in extra.items())
PY
}

# An explicit empty local map must remove every fallback tool from the existing config.
fixture_empty_home="$tmpdir/home-empty"
mkdir -p "$fixture_empty_home/.config/chezmoi"
cat > "$fixture_empty_home/.config/chezmoi/local.toml" <<'EOF'
ai_clis = []
[extra_mise_tools]
EOF
HOME="$fixture_empty_home" chezmoi --source "$source_dir" --config "$config_file" \
    execute-template --init --file "$source_dir/.chezmoi.toml.tmpl" > "$tmpdir/initialized-empty-extra.toml"
HOME="$fixture_empty_home" chezmoi --source "$source_dir" --config "$tmpdir/initialized-empty-extra.toml" \
    execute-template --file "$source_dir/run_after_ensure-ai-clis.sh.tmpl" > "$tmpdir/ensure-ai-clis-empty.sh"
bash -n "$tmpdir/ensure-ai-clis-empty.sh"
grep -Fxq 'AI_CLI_SELECTION=""' "$tmpdir/ensure-ai-clis-empty.sh"
mkdir -p "$tmpdir/empty-bin"
printf '%s\n' '#!/bin/bash' 'exit 99' > "$tmpdir/empty-bin/curl"
chmod +x "$tmpdir/empty-bin/curl"
HOME="$fixture_empty_home" PATH="$tmpdir/empty-bin:$PATH" /bin/bash "$tmpdir/ensure-ai-clis-empty.sh"
{
    python3 - "$tmpdir/initialized-empty-extra.toml" <<'PY'
import sys, tomllib
with open(sys.argv[1], 'rb') as f:
    config = tomllib.load(f)
assert 'extra_mise_tools' not in config['data']
assert config['data']['ai_clis'] == []
PY
}

# Validate local selections while generating the config, before a comma can be
# serialized into the helper's shell-safe list.
for invalid_ai_clis in 'ai_clis = ["codex,grok"]' 'ai_clis = [1]'; do
    invalid_home="$tmpdir/home-invalid-ai-clis-$RANDOM"
    mkdir -p "$invalid_home/.config/chezmoi"
    printf '%s\n' "$invalid_ai_clis" > "$invalid_home/.config/chezmoi/local.toml"
    if HOME="$invalid_home" chezmoi --source "$source_dir" --config "$config_file" \
        execute-template --init --file "$source_dir/.chezmoi.toml.tmpl" > "$tmpdir/invalid-ai-clis.out" 2>&1; then
        echo "invalid ai_clis unexpectedly rendered: $invalid_ai_clis" >&2
        exit 1
    fi
done

bash "$source_dir/test-ai-clis.sh"
bash "$source_dir/test-ssh-path.sh"
bash "$source_dir/test-bootstrap.sh"
bash "$source_dir/test-yazi.sh"
bash "$source_dir/test-shell-functions.sh"
bash "$source_dir/test-git-shell.sh"
python3 "$source_dir/scripts/test-wake.py"
bash "$source_dir/test-platforms.sh"
bash "$source_dir/test-mise-compat.sh"

echo "All checks passed."
