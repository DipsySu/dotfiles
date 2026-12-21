# AI CLI 由官方安装器安装，这里配置 PATH、补全和交互式别名。
# mise 会在提示符和切换目录时刷新 PATH；随后恢复独立安装入口的优先级。
_ai_tools_prefer_native_bin() {
    path=("$HOME/.local/bin" $path)
}
autoload -Uz add-zsh-hook
add-zsh-hook precmd _ai_tools_prefer_native_bin
add-zsh-hook chpwd _ai_tools_prefer_native_bin
_ai_tools_prefer_native_bin

# Grok CLI
if [[ -d "$HOME/.grok/bin" ]]; then
    path=("$HOME/.grok/bin" $path)
    [[ -d "$HOME/.grok/completions/zsh" ]] && fpath=("$HOME/.grok/completions/zsh" $fpath)
fi

# Claude Code 常用别名
alias clp='claude --permission-mode bypassPermissions'
alias clpr='claude --permission-mode bypassPermissions -r'

# 仅在已有外部隔离的环境使用。这两个别名同时关闭命令审批和沙盒。
alias codexp='codex --dangerously-bypass-approvals-and-sandbox'
alias codexpr='codex resume --last --dangerously-bypass-approvals-and-sandbox'

# Antigravity CLI 常用别名：免逐项确认启动，或继续最近一次会话。
alias agyp='agy --dangerously-skip-permissions'
alias agypr='agy --dangerously-skip-permissions --continue'
