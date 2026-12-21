# Dotfiles

用 chezmoi 管理 macOS、Linux 和 WSL 的 shell、Git、mise 配置。机器差异放在私有 `local.toml`，软件安装与配置同步分别控制。

## 初始化

已有 chezmoi 时：

```sh
chezmoi init DipsySu
chezmoi diff
chezmoi apply
```

新机器可先下载并检查安装脚本，再执行：

```sh
curl --fail --show-error --location --proto '=https' \
  https://raw.githubusercontent.com/DipsySu/dotfiles/master/quick-install.sh \
  -o /tmp/dotfiles-quick-install.sh && bash /tmp/dotfiles-quick-install.sh
```

脚本会检查 macOS Command Line Tools、下载安装 chezmoi，再初始化配置。安装下载失败时返回错误，不报告安装成功。

需要跳过提问时，先把仓库中的 [local.toml.example](local.toml.example) 复制为 `~/.config/chezmoi/local.toml`，填写个人信息并设为 `chmod 600`。示例包含所有配置项；文件顶层没有 `[data]`。

```sh
mkdir -p ~/.config/chezmoi
cp ~/.local/share/chezmoi/local.toml.example ~/.config/chezmoi/local.toml
chmod 600 ~/.config/chezmoi/local.toml
# 编辑 local.toml 后：
chezmoi init
chezmoi diff
chezmoi apply
```

不要把私有邮箱、地址、凭据写回仓库示例。旧的 `profile.yaml` 没有加载逻辑，已由这个可实际使用的示例替代。

## 配置与安装的边界

| 操作 | 行为 |
| --- | --- |
| `chezmoi init` | 从私有 `local.toml` 和交互输入生成 chezmoi 配置 |
| `chezmoi apply` | 应用受管配置，并执行符合条件的安装脚本 |
| `bootstrap_packages = false` | 跳过整套 Homebrew 和 mise 首次安装任务，适合已有机器 |
| 首次安装任务启用 | Homebrew `bundle --no-upgrade` 补齐缺失包；mise 安装声明的运行时 |
| 原生 CLI 检查 | 每次 apply 检查入口；只安装缺失工具，不主动升级已有工具 |
| Yazi 插件检查 | 缺少 `ya` 时跳过；清单变化或插件缺少 `main.lua` 时重试安装 |

首次配置备份由 `run_once_before_00-backup-config.sh.tmpl` 在覆盖文件**之前**执行，保留相对目录结构并限制备份权限；失败会阻止后续 apply。它不等同于持续备份，重要批量更新前仍应自行备份。脚本执行记录按 chezmoi 的 run_once 规则保存。

`latest`、`lts`、`3.11` 等是版本范围。同步同一配置不会强制两台机器使用完全相同的已安装版本，也不会在关闭 bootstrap 后后台安装所有运行时。需要相同版本时，在各自 `local.toml` 中写完整版本号，然后显式安装。

mise 2026.8.4 及以上写入 `upgrade.auto_prune = false`，保留升级前的旧运行时；模板通过离线 `--version` 判断兼容性。旧版不写入不支持的字段，应使用显式 `mise install <工具>@<版本>` 补装，避免执行会删除旧版本的 `mise upgrade`。已有延迟删除计划需要另外检查；关闭自动删除不撤回过去已安排的删除。

## 机器差异

```toml
# local.toml 顶层
bootstrap_packages = false
enable_android = false
disabled_mise_tools = ["rust"]

[extra_mise_tools]
"npm:@google/gemini-cli" = "latest"
```

`false`、空字符串、空数组均能覆盖旧值。`extra_mise_tools` 整表替换；空表表示不添加额外工具。`disabled_mise_tools` 只取消声明，不卸载已安装版本。关闭 Android 会跳过其 shell 模块和安装项；已有机器的旧模块应先备份再手动移出加载目录。

- `~/.zshrc.local` 最后加载，适合 iTerm2 Shell Integration、快捷键、本机路径及代理。
- `~/.gitconfig.local` 最后 include，适合凭据 helper、本机 Git 代理等。
- 上述私有文件不会被 apply 覆盖。
- Git 默认使用项目自己的 hooks；`~/.git-hooks/commit-msg` 仅为可选的署名过滤脚本，不再通过全局 `core.hooksPath` 接管项目。它保留人类合作者署名。
- Zinit 优先加载 Homebrew 版本，其次读取已有的用户目录版本；缺失时 shell 启动不再自动 clone 管理器。显式执行 `brew install zinit` 可补装。

## 原生 CLI 与 Grok 代理

| 工具 | 入口 |
| --- | --- |
| Codex CLI | `~/.local/bin/codex` |
| Claude Code | `~/.local/bin/claude` |
| Antigravity CLI | `~/.local/bin/agy` |
| Grok Build | `~/.grok/bin/grok`、`~/.grok/bin/agent`，并链接到 `~/.local/bin` |

实现位于 `scripts/ensure-ai-clis.sh`。缺失工具使用官方安装器；已有工具不升级。缺失或损坏的 Grok 软链接可以修复，有效用户入口保留。安装不包含登录或模型请求。`agy` 是 CLI，Antigravity IDE 需单独安装。

安装器运行时保留 shell 配置和已有 Claude settings；恢复失败时保留备份并输出路径。Antigravity 安装器的 setup 使用 `--skip-path --skip-aliases`，布局不符合预期时停止安装。

`dot_zsh/ai-tools.zsh` 在 mise 更新 PATH 后恢复本地原生入口优先级。Grok 默认检查 `127.0.0.1:7897`，端口监听时只为本次进程设置代理；未监听时保留调用者设置。

```zsh
GROK_PROXY_PORT=7890 grok login
codex --version
claude --version
agy --version
grok --version
```

缺失安装可使用本机 `local.toml` 中的脚本环境选项：

```toml
[scriptEnv]
CODEX_INSTALLER_USE_RELEASES_OPENAI_COM = "0"
```

WSL 启动默认不设置代理。需要时手动执行 `proxy_on` / `proxy_off`；可在 `.zshrc.local` 设置 `WSL_PROXY_PORT=7890` 后调用 `proxy_on`。Git 的独立代理也应写在私有 `.gitconfig.local`。

### 交互式 zsh 快捷指令

**`codexp` 和 `codexpr` 会同时关闭命令审批和沙盒。** 仅在已有外部隔离的环境中使用。直接运行 `codex` 仍使用原有权限设置。

| 工具 | 免确认启动 | 恢复会话 | 恢复范围 |
| --- | --- | --- | --- |
| Codex | `codexp` | `codexpr` | 当前目录最近一次交互会话，使用 `resume --last` |
| Claude Code | `clp` | `clpr` | 使用 `-r` 选择历史会话 |
| Antigravity | `agyp` | `agypr` | 使用 `--continue` 继续最近一次会话 |

别名由 `~/.zsh/ai-tools.zsh` 定义。应用 dotfiles 后，新终端会自动加载。已有终端执行 `source ~/.zsh/ai-tools.zsh` 即可使用。运行 `myhelp codex` 查看速查，运行 `aiup` 更新工具本身。

## SSH 与非交互命令

使用 zsh 的远端账号可以直接执行 `ssh user@host 'codex --version'` 或 `ssh user@host 'go version'`。非交互 shell 从 `.zshenv` 设置 PATH：优先选择原生 CLI，保留继承的虚拟环境和项目工具路径，再加入 mise shims、已存在的 Homebrew 目录及系统目录。mise shims 遵循 `MISE_SHIMS_DIR`、`MISE_DATA_DIR` 和 `XDG_DATA_HOME` 的设置。

非交互登录 shell 会在 `.zprofile` 中再次恢复该顺序，避免 macOS 的 `path_helper` 使系统 Java 入口抢先。初始化只使用 shell 内建命令设置路径，不加载 `.zshrc`、终端主题或插件，也不运行安装和更新。

交互式登录仍使用原有配置，登录后可运行 `aiup` 更新独立安装的 CLI。`aiup` 是交互式 shell 函数；直接执行远程程序时使用对应 CLI 名称，例如 `ssh user@host 'codex exec ...'`。SSH 登录凭据与各 CLI 的账号登录需要分别配置。

macOS 交互式 SSH 登录后可运行 `unlock`，按系统提示输入密码，解锁当前用户的 `~/Library/Keychains/login.keychain-db`；随后在同一会话中使用需要钥匙串的程序。新终端自动加载该指令，已打开的终端可先执行 `source ~/.zsh_functions`。

已验证的 agy 1.5.9 兼容处理仅在 macOS 交互式 SSH 会话、且原生 `~/.local/bin/agy` 存在时生效：先执行 `unlock`，再执行 `agy`。包装器只让该命令进程及其子进程不携带 `SSH_TTY`、`SSH_CLIENT` 和 `SSH_CONNECTION`，不会修改父 shell 环境，也不会自动解锁或接收密码。`command agy` 可跳过包装器并恢复原有 SSH 行为；本机终端不会定义该包装器。其他 agy 版本未作兼容性承诺。

同一 SSH 会话中，`agyp` 会以 `--dangerously-skip-permissions` 免逐项确认启动；`agypr` 在此基础上加上 `--continue`，继续最近一次会话。

### 从 WSL 让 Mac 保持唤醒并启动 RustDesk

在 Mac 上应用 dotfiles 后，`wake` 和 `rundesk` 位于 `~/.local/bin`。从 WSL 或其他 SSH 客户端执行下面的命令，把 `user@mac` 换成 Mac 的登录名和可访问的主机名。

```sh
ssh user@mac wake          # 检查 RustDesk，保持屏幕活跃 2 小时，内屏亮度调至最低
ssh user@mac wake on       # 保持屏幕活跃 2 小时，不调暗内屏
ssh user@mac wake off      # 保持系统运行 2 小时，立即请求熄屏
ssh user@mac wake status   # 查看保活和 RustDesk 状态
ssh user@mac wake stop     # 停止 wake 任务并恢复原亮度，保留 RustDesk 连接
ssh user@mac rundesk       # 单独启动并检查 RustDesk
ssh user@mac rundesk status
```

Mac 需要能响应 SSH，用户已登录图形桌面，并在 RustDesk 中启用直接 IP 访问。三种启动方式都会先启动并检查 RustDesk。SSH 断开后保活继续生效，重复执行会重新计时。Mac 完全休眠且网络不可达时，需要先通过其他方式唤醒。

默认的 `wake` 仅调节内置屏幕。它先保存原亮度，再把亮度设为 0，屏幕可能看起来全黑。到期、执行 `wake stop` 或切换到 `on` / `off` 时自动恢复。若任务异常中断，可重新执行 `wake stop` 读取本机保留的记录并恢复。外接显示器的亮度不变。亮度调低不等同于锁屏，自动亮度和手动调节仍可能改变亮度。

脚本使用 macOS 的 `/usr/bin/python3`（需 Xcode 或命令行工具）、`caffeinate` 和系统私有的 DisplayServices 接口。系统不支持调光或无法读取原亮度时，脚本会提示并保留正常亮度。锁屏状态下 macOS 仍可能短暂熄屏，亮屏模式每隔约 5 秒重新请求显示活动。

`rundesk` 检查 RustDesk 是否在所有接口监听配置的端口（默认 `21118`），并从 Mac 本机测试 TCP。远端能否连接还取决于网络、权限和 RustDesk 的访问设置。脚本不会更改这些设置。Linux 和 WSL 端无需安装这两个命令。

## 数据保护与空间检查

`mac_clean` 和 `dprune` 都只显示空间使用情况，不删除缓存、容器、卷或快照。清理前应核对具体目录、软链接和引用关系，再决定要删除什么。

**`~/.local/share/mise/http-tarballs` 可能存放正在使用的 SDK。** HTTP 安装后端会让 `installs/<工具>/<版本>` 指向这里。Flutter 就可能通过这种软链接使用解压后的文件；清空目录会直接破坏安装。不能仅凭目录名或“缓存”分类判断能否删除，也不能仅凭 `installs` 下的版本目录仍在就认定工具完好。检查时应解析链接目标并运行实际可执行文件。参见 [mise HTTP 后端说明](https://mise.jdx.dev/dev-tools/backends/http.html)。

## 维护与验证

```sh
cd ~/.local/share/chezmoi
bash test-chezmoi.sh
# 检查 diff 后按需提交
# 在另一台机器获取并应用：
chezmoi update
```

测试要求 `chezmoi`、`git`、`bash`、`zsh` 和 Python 3.11+；缺少 Python 时会明确失败，不跳过 TOML 语义验证。测试覆盖 macOS ARM / Intel、Linux / WSL 模板，及安装失败、备份顺序、Git hooks、AWS 状态提交、Tailscale 状态、路径注入和插件完整性。所有安装和失败场景使用临时目录与 mock，不调用模型，也不清理真实数据。

更多日常操作见 [TIPS.md](TIPS.md)。

## 许可证

MIT License。
