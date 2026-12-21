# AI CLI 由官方安装器安装，这里配置 PATH、补全和交互式别名。
# mise 会在提示符和切换目录时刷新 PATH；随后恢复独立安装入口的优先级。
_ai_tools_prefer_native_bin() {
    local -a preferred
    if [[ -n "${VIRTUAL_ENV-}" && -d "$VIRTUAL_ENV/bin" && ${path[(Ie)$VIRTUAL_ENV/bin]} -gt 0 ]]; then
        preferred+=("$VIRTUAL_ENV/bin")
    fi
    preferred+=("$HOME/.local/bin")
    [[ -d "$HOME/.grok/bin" ]] && preferred+=("$HOME/.grok/bin")
    typeset -gU path
    path=("${preferred[@]}" $path)
}
autoload -Uz add-zsh-hook
add-zsh-hook precmd _ai_tools_prefer_native_bin
add-zsh-hook chpwd _ai_tools_prefer_native_bin
_ai_tools_prefer_native_bin

# Grok CLI
[[ -d "$HOME/.grok/completions/zsh" ]] && fpath=("$HOME/.grok/completions/zsh" $fpath)

# Claude Code 常用别名
alias clp='claude --permission-mode bypassPermissions'
alias clpr='claude --permission-mode bypassPermissions -r'

# 仅在已有外部隔离的环境使用。这两个别名同时关闭命令审批和沙盒。
alias codexp='codex --dangerously-bypass-approvals-and-sandbox'
alias codexpr='codex resume --last --dangerously-bypass-approvals-and-sandbox'

# Antigravity CLI 常用别名：免逐项确认启动，或继续最近一次会话。
alias agyp='agy --dangerously-skip-permissions'
alias agypr='agy --dangerously-skip-permissions --continue'

# Grok CLI 常用别名：免确认启动，或恢复会话（-r 省略会话 ID 时续最近一次）。
# 两者都经过 grok()，保留本地代理逻辑。
alias grokp='grok --permission-mode bypassPermissions'
alias grokpr='grok --permission-mode bypassPermissions -r'
