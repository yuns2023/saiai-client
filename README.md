# SAIAI Client

SAIAI Client `1.1.26` 使用托管本地代理模式。Claude Code 和 VSCode 通过用户
级 `saiai` 代理访问 Gateway；`init-codex`、Codex CLI、Codex VSCode 扩展和
Desktop 使用同一套 OAuth/local-proxy 配置。客户端不创建隔离 home 或 generation。

SAIAI 服务仅支持通过官方客户端访问。绕过、伪造或复用客户端校验信息属于违规使用，可能导致账号被停用。

## 本分支的开发预览

本分支用于生成测试站专用的 Actions 预览包，不代表当前正式版本已提供这些改动：

- 1.1.44 普通 Claude/Codex 初始化使用各自的 CA 文件，保留 VSCode 编辑器设置，
  不询问或导入 Windows 根证书。编辑器整体配置通过 `--configure-vscode-editor`
  或独立的 `saiai vscode` 明确选择；Windows `--trust-vscode-ca` 是额外的用户级信任授权。
- 新增可选的 `saiai claude`，仅替换子进程的连接环境；正常 Claude/VSCode 用法不变。
- Windows 商店版 Desktop 仅复用身份、代理和证书绑定均匹配的受管实例；未知实例
  要求用户正常 `File > Quit`，不强制关闭，也不静默改写其配置。
- Desktop 仍属于实验功能。完整旧对话保全、MCP 就绪和普通 Chat 兼容性尚未完成验收；
  合成数据测试通过不等于真实用户历史兼容，测试前应备份自己的 Codex 配置和历史。

预览和正式包可能显示相同版本号，必须按源码提交、Actions run 和 manifest/文件哈希
区分。预览包不得自动替换正式站客户端，也不能复用旧开发二进制的验收结果。

## 一键配置

Codex WebUI 会生成包含当前 Gateway 地址和 API Key 的一行短命令。macOS / Linux
形式如下：

```bash
curl -fsSL https://api.saiai.top/saiai-cli/setup.sh | bash -s -- init-codex 'https://api.saiai.top/v1' 'YOUR_API_KEY'
```

PowerShell：

```powershell
irm https://api.saiai.top/saiai-cli/setup.ps1 | iex; Invoke-Saiai init-codex 'https://api.saiai.top/v1' 'YOUR_API_KEY'
```

命令会完成安装、初始化并启动用户级本地代理，可以反复执行；它会替换受管 Base URL
和 Key，清理旧的直连 provider，写入 OAuth/local-proxy `auth.json` 与 `.env`，并
保留无关配置。`.env` 的 loopback 端口始终取自当前
`~/.saiai/config.json`，不再遗留固定 `19908`。由于命令包含 Key，Key 会出现在
剪贴板、终端命令和 shell 历史中；客户端自身不会把 Key 打印到输出。WebUI 只提供
Codex CLI，不提供 WebSocket 专用页签；即使旧页面仍传入 `--websockets`，它也只是
兼容接受，代理默认同时支持 Responses HTTP 和 WebSocket。

Claude Code 仍可使用带 Base URL/Key 的兼容初始化命令。

命令默认只输出简短摘要（下载时一行 `Installing SAIAI <版本> ...`，结束时 `Done:` /
`Next:` / `Check:` 三行）；警告和错误照常显示，失败时提示如何查看每一步。在命令
末尾加 `--verbose`（PowerShell 也可用 `-Verbose`），或设置环境变量
`SAIAI_SETUP_VERBOSE=1`，显示每一步和 `saiai init` 的完整输出。

wrapper 每次只下载很小的 `manifest.json`。如果本机二进制 SHA-256 已等于
manifest 中的当前版本，就跳过二进制下载，但仍会重新应用配置。Windows
上替换新版本时，wrapper 会在下载和验证完成后停止旧代理，释放可执行文件锁，
再安装并启动新版本。

重复初始化不会无条件打断已有代理：当本次未替换二进制、Gateway/Key/监听地址/CA
等代理运行时配置未变化，且受管服务与当前 loopback 监听均健康时，CLI 只更新用户
配置文件并保留现有代理进程。配置变化、二进制替换、服务未运行或监听不可达时才会
启动或刷新服务。

## 卸载

macOS / Linux：

```bash
curl -fsSL https://api.saiai.top/saiai-cli/setup.sh | bash -s -- uninstall
```

PowerShell：

```powershell
irm https://api.saiai.top/saiai-cli/setup.ps1 | iex; Invoke-Saiai uninstall
```

已安装的客户端也可以直接运行 `saiai uninstall`。命令先列出完整计划（API Key
只显示末 4 位），在终端里输入 `y`/`yes` 才会执行；`--dry-run` 只打印计划，
`--yes` 跳过确认（无人值守或 Windows ssh 等没有人输入的场景必须加 `--yes`，
否则会一直等待确认）。wrapper 只负责找到支持卸载的客户端（找不到时按 manifest 和
SHA-256 校验下载一个临时副本），真正的删除都由客户端完成。

会删除或还原：

- 所有 SAIAI 环境的本地代理（systemd 用户服务、LaunchAgent、后台进程）；
- `~/.claude/settings.json` 里与 SAIAI 写入值完全相同的 `CLAUDE_CODE_OAUTH_TOKEN`、
  代理变量和 `NODE_EXTRA_CA_CERTS`；
- Codex `.env` 中 `# BEGIN SAIAI CODEX IDE (managed)` 受管块，以及 `auth.json` 里的
  SAIAI 占位登录；
- 带 SAIAI 标记、且值未被改动的 VSCode `http.*` 设置；
- SAIAI 导入的 CA（Windows CurrentUser\Root、Linux `~/.pki/nssdb` 中的
  `saiai-local-proxy`，指纹匹配时才删）；
- `~/.saiai`（或 `SAIAI_HOME`）中的 SAIAI 文件、`~/.claude/saiai-ca.*`，以及安装目录中的
  `saiai`、`saiai-previous` 和更新残留；Windows 默认安装目录被删除后，同时移除用户
  PATH 中的该目录。

不会改动：用户自己修改过的值、通用设置（如 `ENABLE_TOOL_SEARCH`、Codex
`model_provider = "openai"`）、`config.toml`、`~/.claude.json`、`.credentials.json`
以及所有 `.bak-*` 备份（结束时会列出）。卸载后需要重新登录 Claude Code，并运行
`codex login`。项目级环境会记录它对应的项目目录，卸载时自动清理；更早版本创建、
没有该记录的项目环境会阻止删除 SAIAI 数据和程序，请设置对应的 `CLAUDE_CONFIG_DIR` /
`CODEX_HOME` 后重新运行，或加 `--forget-unknown-environments` 放弃清理那个项目的配置。
任何一步失败时，SAIAI 数据和程序会保留，修复后重新运行 `saiai uninstall` 即可（可重复
执行）。

## Claude Code 本地代理

Claude 初始化写入用户级 `settings.json`：

- `CLAUDE_CODE_OAUTH_TOKEN`
- `http_proxy` / `https_proxy` / `all_proxy`
- `NODE_EXTRA_CA_CERTS`
- `CLAUDE_STREAM_IDLE_TIMEOUT_MS=600000`
- 当前 SAIAI 功能开关

写入时会移除会覆盖认证、provider、model、proxy 和 CA 的冲突环境变量，代理配置使用
小写环境变量名以优先于 Linux/WSL shell 中遗留的大写代理变量；移除
`.claude.json` 中的 `oauthAccount`，并在备份后删除 `.credentials.json`。其他
JSON 字段和机器本地身份值保持不变。客户端为每个用户生成独立 CA；私钥只以
用户私有权限保存在本机，不会进入 release 或日志。

代理仅监听 loopback。`api.anthropic.com:443` 和 Codex 使用的
`api.openai.com:443` 由本地代理终止 TLS 并转发到 Gateway；其他 HTTP `CONNECT`
请求（包括 Claude 更新下载 `downloads.claude.ai`）以任意目标、任意 TCP 端口建立
隧道，同样可由本机 TUN、Fake-IP 和用户自己的出站规则继续处理。

### 上游代理

本地代理自己的出站连接（到 Gateway 的 HTTPS/WebSocket、上述 CONNECT 隧道、明文 HTTP
转发）以及 `saiai doctor` 健康检查和 `saiai update` 下载，默认跟随用户网络：

- SAIAI 服务进程环境中的 `https_proxy`/`http_proxy`/`all_proxy`（及大写形式）与
  `no_proxy` 优先；指向 SAIAI 自己监听端口的值会被忽略。
- 否则使用系统代理：Windows 通过 WinHTTP 读取当前用户的 Internet 设置，包括
  例外列表、自动检测（WPAD）和自动配置脚本（PAC，按目标主机和端口求值，不含 URL
  路径；脚本无法获取或执行时报错，WPAD 未发现配置时使用手动代理设置）；macOS 读取
  `scutil --proxy` 的 HTTP/HTTPS 代理与例外列表（macOS 自动配置/PAC 暂不求值，按
  直连处理）；Linux 仅使用环境变量。
- 都没有配置时直连。

只支持 HTTP 代理（可带 Basic 认证）；SOCKS 或 HTTPS 代理会报错而不是直连（未被使用的
`ALL_PROXY=socks5://…` 不影响已设置的 `HTTP(S)_PROXY`）。例外列表中带端口的条目只匹配该端口。已配置的
代理不可用（例如 Clash 退出但系统代理未清除）时请求失败，不会静默改为直连。系统代理
每 30 秒重新读取一次，变化后新连接使用新路由，已建立的隧道和 WebSocket 保持原路由直到结束。

可用以下命令查看或固定：

```bash
saiai upstream-proxy                          # 显示设置及当前 shell 解析结果
saiai upstream-proxy http://user:pass@host:8080
saiai upstream-proxy direct                   # 始终直连
saiai upstream-proxy system                   # 恢复默认
saiai restart                                 # 让运行中的服务生效
```

也可以为服务进程设置 `SAIAI_UPSTREAM_PROXY`（取值同上，优先于配置文件）。服务启动日志
和 `saiai doctor` 会显示实际路由（不显示凭据）。旧版本写入 Claude `no_proxy` 的
`downloads.claude.ai` 会在本地代理启动时移除，使 Claude 更新同样跟随上游代理。

默认路径是 `~/.claude/settings.json`、`~/.claude.json` 和
`~/.claude/.credentials.json`、`~/.claude/saiai-ca.crt` 和
`~/.claude/saiai-ca.key`。设置 `CLAUDE_CONFIG_DIR` 时，Claude 配置、状态和
credentials 跟随该目录。默认代理配置和 Key 保留在 `~/.saiai/config.json`；
自定义配置目录对应的代理配置、Key 和 CA 保存在
`~/.saiai/environments/claude-<目录标识>/`。`CODEX_HOME` 使用同样规则，前缀为
`codex-`。`SAIAI_HOME` 可以改变整个代理配置根目录。配置完成后直接运行
`claude`，VSCode 中的 Claude Code 也读取同一份配置。

每个自定义环境独立分配端口、后台进程、服务名称、PID 文件和日志；重新初始化
一个项目不会覆盖默认环境或其他项目的 Base URL/Key。环境标识按客户端类型和
规范化配置目录生成，相对路径与符号链接指向同一目录时复用同一环境；显式指向
`~/.claude` / `~/.codex` 仍归入默认环境。环境变量为空或不是有效目录时拒绝操作。
配置目录应由调用进程通过环境变量传入；仅在项目中放置 `.env` 不会自动加载它。

`init` / `saiai claude` 选择 Claude 环境；`init-codex` / `saiai codex` 选择 Codex
环境。`start/stop/restart/status/logs/doctor` 在只设置一个自定义环境时自动选择它；
同时设置两个时须明确指定，例如 `saiai --environment codex status`，或
`saiai --environment default status` 查看默认代理。项目初始化不会导入用户 NSS
信任，也不会默认修改编辑器代理或系统证书；需要 Desktop 时使用对应启动器。

升级本身不会迁移已有配置。旧项目仍指向共享代理时，启动器验证原有代理与 CA
配置后继续复用该连接；再次初始化该项目才创建独立实例并备份、更新客户端配置。
未初始化的新项目不会自动使用默认 Key，管理命令也不会静默操作默认代理。
Unix 安装脚本的无参数 `init-codex` 在设置 `CODEX_HOME` 时要求显式输入地址和 Key，
不会从默认代理复制凭据。Windows 安装器更新共享二进制时只停止所选环境；旧客户端
不支持隔离时保留其他环境，如文件被占用则报告失败，不自动终止共享代理。

如果 shell 或系统继承了不兼容的 Base URL、认证或代理变量，可选择使用
`saiai claude`（或 `saiai claude -- <Claude 参数>`）。它仅覆盖官方 Claude
子进程的连接环境，不改写用户配置、credentials 或历史，不清除用户显式设置的
`apiKeyHelper`。正常 `claude` 和 VSCode 用法保持不变；配置文件中的显式覆盖仍生效。

常用管理命令：

```bash
saiai start
saiai stop
saiai status
saiai logs
saiai restart
saiai update
```

直接执行 `saiai` 可以前台运行代理，`saiai --verbose` 会显示请求级诊断日志。
Linux 优先使用 `systemd --user`；root、容器或无登录会话环境没有可用的 user
bus 时，`saiai start` 会自动改用脱离终端的托管后台进程。后一模式会跨 shell
持续运行，但宿主重启或进程异常退出后需要再次执行 `saiai start`。

可执行以下命令检查代理、配置和 Gateway 健康状态，Key 值不会显示：

```bash
saiai doctor
```

本地代理连接 SAIAI Gateway（HTTPS 与 WebSocket）、`saiai doctor` 的健康检查和
`saiai update` 下载同时信任内置根证书和操作系统证书库：Windows 当前用户可见的受信任
根证书（含组策略下发的公司 CA）、macOS 钥匙串信任设置、Linux 发行版 CA bundle，以及已设置的
`SSL_CERT_FILE`/`SSL_CERT_DIR`。因此公司网络做 SSL 解密（如 Palo Alto）时，只要
公司 CA 已由 IT 部署到系统证书库即可连接，无需额外配置。SAIAI 自己安装的本地代理
CA 永远不会被用来验证 Gateway。若健康检查仍失败，`saiai doctor` 会显示完整错误
原因（例如 `UnknownIssuer` 表示系统证书库里没有该代理的 CA）。

## Codex CLI

OAuth/local-proxy 模式（第一阶段）使用：

```bash
saiai codex
saiai codex -- app-server --stdio
saiai vscode
saiai desktop codex
```

`saiai codex` 只在 Codex 子进程中设置 `HTTP_PROXY`、`HTTPS_PROXY`、`ALL_PROXY` 和
`CODEX_CA_CERTIFICATE`，并通过子进程参数关闭 Codex 的
`features.respect_system_proxy`，使 Responses HTTP/WS 使用子进程代理环境，避免
WinHTTP/SystemConfiguration 返回 `DIRECT` 后绕过本地代理。Linux 没有平台代理解析，
开启它也只会回退到同一组代理变量；Codex 0.167 起会把开启的实验特性写进 `x-codex-beta-features`，
因此 Linux 也保持关闭（1.1.58 及更早版本在 Linux 写入的 `true` 由本地代理启动时改回
`false`；只迁移本地代理管理的那个 Codex 目录，其他 `CODEX_HOME` 重新运行
`init-codex` 即可）。它不会修改用户
shell、系统环境变量或把这个开关写入 `config.toml`。启动前会备份并清理
生效 `CODEX_HOME` 中的第三方 `base_url`、provider 和 WebSocket 开关，将根
provider 恢复为官方内置 `openai`，且不保留旧直连 SAIAI provider 或历史线程兼容
别名。备份文件使用同目录的 `.bak-<timestamp>` 后缀。

SAIAI 合成登录态不能认证官方 hosted Apps MCP，因此 launcher 默认仅在该 Codex
子进程中设置 `features.apps=false`，避免出现与模型请求无关的 `codex_apps` 451
启动告警。用户显式传入同名 feature 覆盖时，以用户参数为准。
Codex 默认还会向 `ab.chatgpt.com` 发送 Statsig OTEL 指标；该非模型端点在部分网络
不可达，所以 launcher 同样只对子进程设置 `otel.metrics_exporter="none"`。这不会
改变 Responses 请求，用户显式传入该配置时仍以用户值为准。

官方 Codex 默认把本机时区和日期写入发给模型的环境上下文，0.163.0 起才支持用顶层
`include_environment_context_time = false` 关闭。`init-codex`、`saiai codex`、
`saiai vscode` 和隔离 profile 的 `saiai desktop codex` 会在受管 Codex 配置中写入该键
（只改这一键，用户显式设为 `true` 时会覆盖并提示），`saiai codex` 还会对子进程传入
同名 `-c` 覆盖。Windows 商店版 Desktop 使用标准 profile，launcher 不改写它，只在未
配置时提示先运行 `saiai init-codex`。Gateway 可能拒绝仍上报
中国地区时区的请求；遇到提示时请把 Codex 升级到 0.163 或以上，重新运行
`saiai init-codex`，重启 Codex 并新开会话。`saiai doctor codex` 会检查该配置和 CLI
版本（不检查 Desktop/VS Code 内嵌后端版本）。对旧版本启用严格配置校验时，未知键可能
导致加载失败，请先升级。

第一阶段接受 `auth_mode = "chatgpt"` 或 `auth_mode = "chatgptAuthTokens"` 且存在
access-token 形状的状态；若用户从未登录，launcher 会创建只对本地代理有意义的
`chatgptAuthTokens` 占位状态，Gateway 仍是实际认证边界。该模式明确告诉 Codex
token 由外部宿主提供，Codex 不得拿合成状态访问 OpenAI OAuth refresh endpoint。
占位状态包含供本地 app-server 展示登录态所需的无签名 ID token 形状，但不能通过
OpenAI 校验；绕过本地代理时不会成为可用凭证。
已有的真实 ChatGPT 登录默认保留。`saiai init-codex` 发现其 access token 已过期（JWT
`exp` 不晚于当前时间）时，会先把原文件完整备份为 `auth.json.bak-expired-login-<时间>`，
再改用上述占位状态，避免 refresh token 已被撤销时 Desktop 停在登录页；无法读出 `exp`
的 token 不会被替换。`saiai codex`、`saiai vscode`、Windows 商店版 Desktop launcher
和 `saiai doctor codex` 只提示过期、不改文件。想继续用自己的登录时，退出 Codex 后
把备份复制回 `auth.json` 并按提示重新登录。
`OPENAI_API_KEY` 不参与认证。代理转发 Codex 的 Responses HTTP/WebSocket 请求时
保留原始路径、请求体、帧和客户端标识头，只在发往 SAIAI Gateway 的边界替换
Gateway 认证。

launcher 会直接运行 PATH 中的原生 Codex 可执行文件。Linux 官方安装器刚把
`~/.local/bin` 写入 shell profile、但当前终端尚未刷新 PATH 时，也会回退查找
`~/.local/bin/codex`。Windows 同时支持 PATH 中的原生 `codex.exe`，以及 npm 常见的
`codex.cmd` + `node_modules/@openai/codex/bin/codex.js` 布局；后者通过 `node.exe`
安全启动，不依赖 `cmd.exe` 展开参数。

`init-codex` 已为 Codex VSCode 扩展写入同一 `CODEX_HOME/.env`。若需在不重新
提供 Gateway/Key 的情况下修复或刷新扩展配置，也可以执行：

```bash
saiai vscode
```

该可选命令会应用 OAuth/local-proxy 配置和 **VSCode 整体代理**：清理同一 `CODEX_HOME` 中冲突的
provider/base URL，创建或保留本地代理 OAuth 状态，并在 Codex 专属 `.env` 中写入
当前 loopback 代理、`SSL_CERT_FILE` 和
`NO_PROXY`；同时在 Codex 配置中写入 `features.respect_system_proxy = false`（所有平台）。它不会
修改 shell 或操作系统环境变量，也不会写入第三方 `base_url`。其他扩展共享编辑器代理；
证书加载器未信任当前 CA 时保留编辑器设置并提示，不自动导入根证书或关闭 TLS 校验。
配置完成后完全退出并重新打开 VSCode。已有不同的显式 `http.proxy` 会保留并报告冲突。

`saiai desktop codex` 使用现有 ChatGPT OAuth `auth.json` 的副本启动隔离的 Desktop
`CODEX_HOME`，不会修改原始 Codex 目录。Linux 下还会在 SAIAI 管理目录创建独立
NSS 数据库并导入本地 CA，避免修改系统信任库；首次使用需要系统已有
`certutil`（`libnss3-tools`）。Desktop 的 OAuth/CA/代理环境由 launcher 注入，
不会写入系统环境变量。隔离的 Desktop 全局状态会预置“已完成首次项目引导”并确保
所有可用权限模式在 composer 中可见；后者只控制 selector 可见性，不会选择模式、
修改 approval/sandbox 或授予 Full Access。`init-codex` 也会对正常 `CODEX_HOME`
应用同一幂等修复，修改既有状态前先备份并保留其他字段。

在 Linux，`saiai init-codex` 还会把安装 CA 更新到当前用户的
`~/.pki/nssdb` 中唯一的 `saiai-local-proxy` 条目，帮助直接启动的官方 Desktop
建立 CA 信任。它不改系统信任库，也没有系统弹窗；但会影响该用户共享此 NSS
数据库的应用，命令会明确说明该操作。没有 `certutil` 时，CLI/VSCode 仍可使用，
Desktop 请使用 `saiai desktop codex`。`saiai doctor codex` 会报告该条目是否存在。
Desktop 的 Statsig `/v1/initialize` 和登录后 bootstrap 由本地 sidecar 以同一最小
payload 闭环，只启用 Codex 内置翻译消息所需的 i18n layer，以及默认开启的内置浏览器、
Chrome 扩展和 Computer Use 操控 gate（`config.json` 设 `"desktop_browser_use": false`
后重启代理和 Desktop 即全部关闭，见 `docs/CLIENT_DESIGN.md`“Desktop 浏览器与电脑操控”）；
它们不发送到 Gateway 或 Statsig，也不携带 SAIAI Key、合成账户、Cookie 或请求体。macOS 不会写入 Keychain：官方
App 从 Dock、Finder 或 `open -a` 直接启动时不能继承 launcher 的叶证书 SPKI pin，若要让它
信任 SAIAI 本地 CA，必须由当前用户通过 macOS 的授权交互把该 CA 设为登录 Keychain 的信任根。
这不是可由 `init-codex` 静默完成的操作。未完成该用户授权时，使用无 Keychain、无系统代理修改的
`saiai desktop codex`；它只对本次 Desktop 进程传入当前 SAIAI 叶证书的 SPKI pin，而不会放宽
其他证书校验。Windows 的 AppX broker 则不能继承该进程级 pin：`saiai desktop codex`
会在官方 App 存活期间暂时设置当前用户的 loopback 系统代理和 SAIAI 根证书；重复启动以
generation lease 交接，旧 watcher 不会清理新会话的 CA。退出后恢复启动前的代理并清理仅由
SAIAI 加入的根证书。`saiai doctor codex` 会明确报告 direct App 的前置条件。

官方应用的可执行文件和壳层仍显示为“ChatGPT”，但 SAIAI Desktop 当前只支持 Codex。
`saiai desktop chatgpt`、Claude 与 Gemini target 都会明确拒绝。不要把官方应用左栏的
普通 ChatGPT 会话、语言、设置或插件界面当作 SAIAI 已支持的功能：这些控制面没有
历史/偏好持久化合同，也不是 Codex Responses 验证的一部分。`saiai desktop codex`
通过 `codex://threads/new` 激活 Codex；如果用户在官方 UI 中手动切回 ChatGPT，结果
不受支持。

`init-codex` 不再提供 API-key 直连 Gateway 模式：输入的 Key 只保存在
`SAIAI_HOME/config.json`，由 loopback proxy 在 Gateway 边界使用。它会备份后清理
旧 `config.toml` provider/base URL 和 API-key-only `auth.json`，并创建本地 OAuth
占位（已有真实 ChatGPT OAuth 会保留）。根模型选择、推理强度、上下文预算和执行安全
设置不由 SAIAI 改写。

## 发布资产

固定的六个二进制资产名为：

- `saiai-linux-x86_64`
- `saiai-linux-aarch64`
- `saiai-macos-x86_64`
- `saiai-macos-aarch64`
- `saiai-windows-x86_64.exe`
- `saiai-windows-aarch64.exe`

Linux 资产使用静态 musl，避免旧发行版上的 GLIBC 版本错误。release 还包含
`manifest.json` 与三个 wrapper。详细行为见
[客户端设计](docs/CLIENT_DESIGN.md) 和 [Windows 指南](docs/WINDOWS.md)。

## 本地验证

```bash
git submodule update --init   # 内核 tools/saiai-cli/kernel 是 AITP 子模块
python3 scripts/saiai-cli/check-kernel-submodule.py
cargo fmt --manifest-path tools/saiai-cli/Cargo.toml --check
cargo test --locked --manifest-path tools/saiai-cli/Cargo.toml --workspace
bash scripts/saiai-cli/test-setup-wrappers.sh
python3 -m pip install --require-hashes -r scripts/saiai-cli/requirements-verify.txt  # 若无 PyYAML
python3 scripts/saiai-cli/verify-release.py
```
