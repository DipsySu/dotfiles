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
| 首次安装任务启用 | 先从 PATH 和标准路径查找 Homebrew，再用 `bundle --no-upgrade` 补齐缺失包。mise 安装声明的运行时 |
| 原生 CLI 检查 | 每次 apply 只检查 `ai_clis` 选中的工具，补装缺失项，保留已有版本 |
| Yazi 插件检查 | 缺少 `ya` 时跳过。清单变化、插件缺少 `main.lua` 或 mime-ext 缺少 `local.lua`、`remote.lua` 时重试安装 |

首次配置备份由 `run_once_before_00-backup-config.sh.tmpl` 在覆盖文件**之前**执行，保留相对目录结构并限制备份权限；失败会阻止后续 apply。备份清单包括 Brewfile、Git、Zsh 模块、mise、Starship、Yazi 配置与主题，以及 `wake`、`stop`、`rundesk`。软链接按原样保存，遇到同名目录会停止。脚本按 chezmoi 的 run_once 规则执行，重要批量更新前仍应自行备份。

`latest`、`lts`、`3.11` 等是版本范围。同步同一配置不会强制两台机器使用完全相同的已安装版本，也不会在关闭 bootstrap 后后台安装所有运行时。需要相同版本时，在各自 `local.toml` 中写完整版本号，然后显式安装。

mise 2026.8.4 及以上写入 `upgrade.auto_prune = false`，保留升级前的旧运行时；模板通过离线 `--version` 判断兼容性。旧版不写入不支持的字段，应使用显式 `mise install <工具>@<版本>` 补装，避免执行会删除旧版本的 `mise upgrade`。已有延迟删除计划需要另外检查；关闭自动删除不撤回过去已安排的删除。

## 机器差异

```toml
# local.toml 顶层
bootstrap_packages = false
ai_clis = ["codex", "claude"]
enable_android = false
disabled_mise_tools = ["rust"]

[extra_mise_tools]
"npm:@google/gemini-cli" = "latest"
```

`false`、空字符串、空数组均能覆盖旧值。`extra_mise_tools` 整表替换；空表表示不添加额外工具。`disabled_mise_tools` 对内置和额外工具都生效，按工具全名取消声明。已安装的版本会保留。关闭 Android 会跳过其 shell 模块和安装项；已有机器的旧模块应先备份再手动移出加载目录。

- `~/.zshrc.local` 最后加载，适合 iTerm2 Shell Integration、快捷键、本机路径及代理。
- `~/.gitconfig.local` 最后 include。已有机器首次同步前，将本机的 `user.signingkey`、`gpg.format`、`gpg.ssh.program`、`commit.gpgsign` 及本机代理等设置放在这里。受管的 `~/.gitconfig` 权限为 `0600`。
- 上述私有文件不会被 apply 覆盖。
- Git 默认使用项目自己的 hooks；`~/.git-hooks/commit-msg` 仅为可选的署名过滤脚本，不再通过全局 `core.hooksPath` 接管项目。它保留人类合作者署名。
- Zinit 优先加载 Homebrew 版本，其次读取已有的用户目录版本；缺失时 shell 启动不再自动 clone 管理器。显式执行 `brew install zinit` 可补装。

## 原生 CLI 与 Grok 代理

在 `~/.config/chezmoi/local.toml` 顶层设置 `ai_clis`，然后运行 `chezmoi init` 和 `chezmoi apply`。旧配置未指定此项时默认管理全部四个工具。可选名称为 `codex`、`claude`、`agy`、`grok`。

- `ai_clis = ["codex", "claude", "agy"]` 会跳过 Grok 的安装和链接检查。
- `ai_clis = []` 会跳过全部原生 CLI 安装和检查，已有工具和链接会保留。
- 这个选项独立于 `bootstrap_packages`。选中的工具安装失败时，apply 仍会报告失败。

| 工具 | 入口 |
| --- | --- |
| Codex CLI | `~/.local/bin/codex` |
| Claude Code | `~/.local/bin/claude` |
| Antigravity CLI | `~/.local/bin/agy` |
| Grok Build | `~/.grok/bin/grok`、`~/.grok/bin/agent`，并链接到 `~/.local/bin` |

实现位于 `scripts/ensure-ai-clis.sh`。缺失工具使用官方安装器；已有工具不升级。缺失或损坏的 Grok 软链接可以修复，有效用户入口保留。若只缺少 Grok 主程序且 `~/.grok/bin/agent` 已被占用，安装会停止并报告冲突。同名目录也会被拒绝。安装不包含登录或模型请求。`agy` 是 CLI，Antigravity IDE 需单独安装。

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
| Grok | `grokp` | `grokpr` | 使用 `-r`，省略会话 ID 时继续最近一次会话 |

别名由 `~/.zsh/ai-tools.zsh` 定义。应用 dotfiles 后，新终端会自动加载。已有终端执行 `source ~/.zsh/ai-tools.zsh` 即可使用。运行 `myhelp codex` 查看速查，运行 `aiup` 更新工具本身。

## SSH 与非交互命令

使用 zsh 的远端账号可以直接执行 `ssh user@host 'codex --version'` 或 `ssh user@host 'go version'`。非交互 shell 通过 `.zshenv` 保留已激活的 `$VIRTUAL_ENV/bin` 在最前，随后依次查找原生 CLI、继承的其他工具路径、mise shims、Homebrew 和系统目录。mise shims 遵循 `MISE_SHIMS_DIR`、`MISE_DATA_DIR` 和 `XDG_DATA_HOME` 的设置。

非交互登录 shell 会在 `.zprofile` 中再次恢复该顺序，避免 macOS 的 `path_helper` 使系统 Java 入口抢先。初始化只使用 shell 内建命令设置路径，不加载 `.zshrc`、终端主题或插件，也不运行安装和更新。

交互式登录仍使用原有配置，登录后可运行 `aiup` 更新独立安装的 CLI。`aiup` 是交互式 shell 函数；直接执行远程程序时使用对应 CLI 名称，例如 `ssh user@host 'codex exec ...'`。SSH 登录凭据与各 CLI 的账号登录需要分别配置。

macOS 交互式 SSH 登录后可运行 `unlock`，按系统提示输入密码，解锁当前用户的 `~/Library/Keychains/login.keychain-db`；随后在同一会话中使用需要钥匙串的程序。新终端自动加载该指令，已打开的终端可先执行 `source ~/.zsh_functions`。

已验证的 agy 1.5.9 兼容处理仅在 macOS 交互式 SSH 会话、且原生 `~/.local/bin/agy` 存在时生效：先执行 `unlock`，再执行 `agy`。包装器只让该命令进程及其子进程不携带 `SSH_TTY`、`SSH_CLIENT` 和 `SSH_CONNECTION`，不会修改父 shell 环境，也不会自动解锁或接收密码。`command agy` 可跳过包装器并恢复原有 SSH 行为；本机终端不会定义该包装器。其他 agy 版本未作兼容性承诺。

同一 SSH 会话中，`agyp` 会以 `--dangerously-skip-permissions` 免逐项确认启动；`agypr` 在此基础上加上 `--continue`，继续最近一次会话。

### 从 WSL 让 Mac 保持唤醒并启动 RustDesk

在 Mac 上应用 dotfiles 后，从 WSL 执行下面两条命令。把 `user@mac` 换成 Mac 的登录名和主机名。

```sh
ssh user@mac wake   # 开工时启动并检查 RustDesk，保持屏幕活跃，内屏亮度降到最低
ssh user@mac stop   # 需要提前结束时，撤销保活并恢复原亮度
```

一次 `wake` 保活 2 小时，到期自动恢复原亮度。再次执行 `wake` 会从当前时刻续期 2 小时，保留首次唤醒前的亮度，续期时不会先调亮屏幕。SSH 或 RustDesk 断开不影响计时。平时只需执行 `wake`，不必手动收尾。`stop` 只结束这次保活，保留 RustDesk 连接，不会强制让 Mac 休眠。之后何时熄屏或休眠由 macOS 的电源设置和其他应用决定。

Mac 须能响应 SSH，用户已登录图形桌面，且 RustDesk 已启用直接 IP 访问。若 Mac 已睡眠且网络不可达，SSH 命令无法执行，需要先用其他方式唤醒。脚本先调用 `rundesk` 检查 RustDesk 的本机直连端口（默认 `21118`），通过后再调节亮度。Linux 和 WSL 客户端无需安装这些命令。

`wake` 只调节内置屏幕。亮度为 0 时，本地屏幕看起来可能全黑，电脑仍可运行。自动亮度和手动调节仍会影响亮度。原亮度和截止时间保存在本机的 `~/.local/state/air-wake/`。后台进程异常退出时，launchd 会尝试重启并沿用原记录。正常到期后保活结束。合盖或内屏离线时，`wake` 仍可启动 RustDesk 并保活。若到期或执行 `stop` 时无法恢复亮度，系统会保留原亮度记录。内屏重新可用后再执行一次 `stop`，或等下一次保活结束时恢复。

脚本使用 macOS 的 `/usr/bin/python3`（需 Xcode 或命令行工具）、`caffeinate` 和系统私有的 DisplayServices 接口。不支持调光或无法读取原亮度时，脚本会提示并保留正常亮度。锁屏时 macOS 仍可能短暂熄屏，脚本会每隔约 5 秒重新请求显示活动。

## 平台差异

- `mac_check`、`mac_cpu`、`mac_mem` 和 `mac_monitor` 等诊断命令只在 macOS 上提供。CPU 排行按占用率降序，内存排行按常驻内存大小降序，以 MiB 显示。
- `localip` 在 macOS 上查 en0，Linux 和 WSL 取 `hostname -I` 的第一个地址。设置 NAS 目标后，`myhelp` 才显示相应的连接和挂载命令。
- WSL 的 `wsl.win_home` 填写 Linux 可见的 Windows 用户目录。Yazi 的 `gw`、`gd`、`gD`、`gv` 分别跳到用户目录、下载、桌面和 Obsidian Vault，支持用户名中的空格和单引号。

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

[GitHub Actions](.github/workflows/test.yml) 在推送、拉取请求和手动触发时分别使用 macOS 和 Ubuntu 运行同一套测试。CI 下载固定版本的 chezmoi 并核对 SHA-256。`.chezmoi.yaml.example` 仅供测试使用。新增的 `test-*.sh`、CI 文件和 Python 缓存都不会部署到家目录。

更多日常操作见 [TIPS.md](TIPS.md)。

## 许可证

MIT License。
