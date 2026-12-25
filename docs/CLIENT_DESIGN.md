# SAIAI managed local-proxy client design

## 目标

`saiai` 为 Claude Code、VSCode 和新的 `saiai codex` 启动路径提供用户级托管本地
代理，同时保留旧的 Codex CLI 直接配置。WebUI 的一行命令完成安装、配置并启动代理；用户也可以用
`saiai start/stop/status/logs/restart` 管理服务，或直接运行 `saiai` 使用前台模式。

稳定边界：

- 代理只监听 loopback。首次初始化会分配一个可用的随机 loopback 端口并持久化到
  所选环境的 `config.json`；默认环境保留 `SAIAI_HOME/config.json`。重复初始化
  在端口仍由所选 SAIAI 实例管理时复用它，被其它进程占用
  时重新分配。
- 不创建隔离 home 或 generation，也不调用 Gateway bootstrap。
- 初始化、doctor 和 release 验证不发送模型请求。
- 同一命令可重复执行；新 Base URL/Key 覆盖旧值。
- 无关用户配置和机器身份值必须保留。
- 默认环境保留用户级 CA；自定义环境独立生成 CA，release 中不得包含 CA 私钥。

## 环境隔离

`SAIAI_HOME` 是配置根目录，默认 `~/.saiai`。没有产品目录覆盖时继续读取原有
`config.json`；自定义 `CLAUDE_CONFIG_DIR` / `CODEX_HOME` 分别映射为
`environments/claude-<目录标识>/config.json` 和
`environments/codex-<目录标识>/config.json`。标识为规范化绝对路径的 SHA-256
前 24 位十六进制；类型前缀保证两个产品即使指向同一路径也不共享代理凭据。
规范化解析已有符号链接及相对路径，显式指向默认目录时归并默认环境。
空白、无效目录和不可解析路径拒绝执行，不回退写默认配置。

命令在产生副作用之前一次性解析环境。产品命令只看对应产品变量。当前 shell 的
`CLAUDE_CONFIG_DIR` 与 `CODEX_HOME` 同时选中两个非默认目录、且没有前置选择器时
（磁盘上存在两个环境本身不触发），`doctor`（不带目标）、`status`、`start`、`stop`、`restart` 依次在
Claude、Codex 环境各运行一次（子进程带 `--environment`，doctor 只查对应产品），
两段都会执行，任一失败则整体非零；前台运行、`logs`、`update`、`upstream-proxy`
仍拒绝猜测，报错给出变量原值和可直接复制的 `--environment claude|codex|default`
命令（代理 URL 显示为 `<proxy-url>`，需自行替换）。start/stop/restart/status/logs
提示在裸命令可能选到别的环境时带上唯一指向当前环境的选择器（隐式选择也写明产品；
legacy 共享路由回退写 `default`；服务管理器和后台进程用带引号的 `--instance-dir`），
复制后不会作用到两个环境；没有覆盖变量、也未显式指定选择器的默认环境仍提示裸命令。内部服务和 launcher 的 start 子命令
固定使用已解析的配置目录，不因继承另一个产品变量而重新选错实例。

每个自定义环境独立拥有凭据、CA、loopback 端口、进程、日志、PID/锁文件，以及
systemd unit / launchd label。默认服务名称保留。Windows 进程状态记录配置目录、PID
和创建时间，停止时持有精确进程句柄验证身份，禁止按可执行文件路径批量杀进程；
日志跟随进程也按环境注册和清理。默认旧版 PID 仅在核实旧 worker 命令和路径后兼容。初始化通过根目录文件锁串行化，
分配端口时排除其他环境（包括已停止环境）的已保存端口；端口被外部程序占用时
不接管它。隔离环境的启动器还通过所选环境 CA 验证监听者的 TLS 身份，支持前台与
后台代理，该握手不发送 Gateway 或模型请求。用户手动前台运行（非 `--instance-dir`、
非后台进程）且监听预检返回地址已占用（`AddrInUse`）时，同样对确切地址做该握手
（限时 5 秒）：该地址已有使用本环境 CA 的代理即以 0 退出；只有 Linux 上受管进程
确实占用该地址时才称为服务并提示 `stop`，否则只提示 `status`。服务管理器和后台
进程遇到占用仍失败退出，非 loopback 等其他错误在探测前失败。

初始化只更新所选产品配置目录；隔离 CA 留在相应 SAIAI 环境目录，不使用共享
Claude CA，也不默认导入用户 NSS。显式编辑器设置仍是用户级选项，不因项目
初始化自动开启。私钥及含 Key 的配置保持用户私有权限。

升级不自动修改已有客户端配置。已有项目通过明确匹配的共享 proxy/CA 配置
继续使用旧 launcher 路径，直到用户再次初始化项目；此时备份客户端配置并切换
到新独立实例，不改默认代理。新项目或无法验证旧连接的项目不回退到默认 Key。
start/stop/restart 等管理命令始终只操作所选环境，不使用这种兼容回退。

Linux 集成测试使用临时 HOME、合成凭据和本地 Gateway，覆盖默认环境与多个项目
并行运行、实际 TLS 转发、凭据更新、启动器、旧配置过渡、停止/重启、端口冲突和
systemd 命令隔离。跨平台初始化用例验证默认配置和编辑器/信任范围保持不变；
原生 Windows 多实例测试覆盖 stale PID、其他环境状态文件和日志跟随进程隔离；
Windows/macOS 生命周期结果以对应 CI 为准。共享二进制更新不授权终止其他环境，
若 Windows 因其他进程占用而拒绝替换，应保留运行环境并报告失败。

## 本地 HTTP 上传边界

代理缓冲的单个请求体最多 256 MiB，与 Gateway 默认 ingress 上限对齐；固定长度
和 chunked 上传都在读取前检查声明长度/累计长度，只为实际收到的字节增长缓冲。
超限返回 413 并关闭连接，不转发部分请求。请求行沿用 15 秒超时，后续请求头有
独立的 15 秒总期限，请求体（包括 chunk framing/trailers）有 600 秒总期限；
后两项超时返回 408 并关闭连接。这不是上游响应流的 idle timeout。
此上限按请求计算，不代表整个进程的并发内存预算；超过 256 MiB 的上传尚不支持。
合法请求的正文内容和原有转发协议保持不变，不截断、不改写 JSON。

## 客户端校验（client proof v1，待发布）

线协议见 [CLIENT_PROOF.md](CLIENT_PROOF.md)。本地代理在 SAIAI 配置目录保存一个
ECDSA P-256 设备密钥（`client-device-key`，PKCS#8 PEM，unix 0600）和按 Gateway
base URL 及注册所用 API Key 的 SHA-256 记录的设备状态（`client-device.json`，同一 Gateway 的不同用户 Key 各自注册），两者都原子写入；密钥损坏时生成
新密钥（即新设备）并记录一次日志。密钥创建/损坏恢复及每次设备文件读-合并-写都持有 `client-device.lock` 的跨进程排他文件锁（锁失败则本进程停用签名），权限过宽时收紧为 0600、失败则停用签名。密钥加载与生成都在监听启动后于后台进行；代理启动后在后台向每个实际使用的 Gateway 注册
一次（网络错误/404/5xx 按 1m、5m、30m 退避；429 本进程不再重试；403
`client_device_revoked` 持久记录为已吊销并停止签名）。拿到 device_id 前及吊销后
请求照常无签名转发；注册失败从不影响转发。转发时遇到尚无记录的 Bearer 会在后台按需注册（每进程最多 16 个未配置的 Bearer，超出者在重启前保持无签名）。吊销后的恢复方式：停止代理并删除这两个文件。

发往 Gateway 的每次 HTTP 转发和 WebSocket 握手都按最终上游 URL 的 path+query
重新签名（新的 ts/nonce），绑定实际发送的 Bearer 值；客户端自带的
`X-Saiai-Client-Proof` 在所有出站路径上都会被丢弃。明文 HTTP 代理路径不发往
Gateway，因此不签名。日志只包含 Gateway、device_id 和状态，不输出私钥或完整头。

## Desktop 浏览器与电脑操控（待发布）

官方 Desktop 有三种由模型操控的本机能力：内置浏览器（右侧浏览器面板）、通过 ChatGPT
浏览器扩展（Chrome Web Store id `hehggadaopoacecdllhhajmbjkdcmajg`）操控用户的
Chrome/Edge，以及 Computer Use（操控 Windows/macOS 上的其他应用）。三者都由 Desktop
主进程给会话挂上本机 `node_repl`/`cua_repl` MCP 工具来执行，走本机 native messaging
host `com.openai.codexextension` 或命名管道，模型请求仍由已代理的 app-server 发出；
扩展连接本机通道时不检查 chatgpt.com 登录。扩展自身的侧边对话和云端 browser-use
tunnel 使用浏览器里真实的 ChatGPT 登录，SAIAI 不代管、不伪造这部分登录，也不把池中
账号的 Cookie 交给用户浏览器。

Desktop 26.1023/26.1027 按 Statsig gate 判断每项能力是否可用（另需配置要求未禁止
`allowBrowserAndComputerUse`、对应实验功能未被关闭）：

| gate | 能力 |
| --- | --- |
| `410262010` | 内置浏览器操控（`browser_use`） |
| `410065390` | 通过扩展操控 Chrome/Edge（`browser_use_external`） |
| `1506311413` | Computer Use（`computer_use`） |
| `1892382740` | Computer Use 与浏览器共用的 `cua_repl` 运行时（tinysky） |
| `1146407612` | 内置浏览器中的 MCP App 页面（`mcpapps` 后端） |

旧版本地 Statsig bootstrap 没有任何 gate：三项能力都不可用，Desktop 不给会话挂上
`node_repl`，模型的工具列表里没有任何浏览器或电脑操控工具；设置页把 Chrome 显示为
“已被你的组织停用，或在你所在地区不可用”。2026-10-31 MiniPi（Win11，Desktop
26.1023.6621.0）用户报告“内置浏览器和 Computer Use 都用不了”即此原因。同一台机器
10-13 用真实 ChatGPT（Plus）登录时，Desktop 26.1013 写入的配置为
`BROWSER_USE_AVAILABLE_BACKENDS="chrome,iab,mcpapps"`、`BROWSER_USE_TINYSKY_ENABLED="1"`，
即消费者账号启用了上表对应的后端与运行时（这证明的是配置结果，不是逐个读到的 gate 值）；其余 gate（如 `dot` 后端、语音、云端同步、Deep Research 等）未见于消费者
账号或依赖 SAIAI 不提供的云端接口，不开启。连接浏览器前，Desktop 主进程还会读取
`/wham/work/settings`（Work browser access），读取失败即拒绝连接。

本地代理默认：

- 在本地 Statsig bootstrap（`/v1/initialize`、`/wham/statsig/bootstrap` 及静态兜底）
  中加入上表五个 gate；
- 对 GET `/wham/work/settings`（含 `/backend-api` 前缀）返回 `{"settings":null}`，
  表示 SAIAI 本地身份没有托管 Work 策略，`localBrowserUse` 采用官方默认值；它不是对
  真实组织策略的查询结论。写入和未知子路径仍返回 501，不伪造保存成功。

这是 SAIAI 本地身份对官方内置能力的开启，不代表 OpenAI 将任何账号纳入灰度或授予
权益。Computer Use 的设计用途是让模型读取屏幕并操作本机应用；授权与确认行为由
Desktop 决定，本次未验证逐应用确认机制，也只验证了只读的窗口枚举。在已验证的 Win11 /
Desktop 26.1023 上，内置浏览器和 Computer Use 升级并重启 Desktop 后即可使用（仍受
Desktop 自身的设置、策略、运行时和系统权限约束）；macOS 与 Linux Desktop 会收到同样的
gate，但未验证；
Chrome 操控须在 Desktop 设置中安装扩展并在浏览器确认扩展权限后才生效，此前已装好
扩展、已授权站点的用户升级后可能直接恢复浏览器操控，不会再次确认。发布说明须写明
默认开启和关闭方式。官方的逐站确认与允许/阻止列表由 Desktop 执行，SAIAI 未单独
验证其每项行为。开启后模型可读取并操作该浏览器 profile 中的页面，包括其他网站的
已登录会话；建议使用独立 profile。

关闭方式：在 SAIAI 配置目录的 `config.json` 中设置 `"desktop_browser_use": false`
（重新初始化、包括 CA 损坏后的重建都会保留该值），然后重启后台代理和 Desktop。
环境变量 `SAIAI_DESKTOP_BROWSER_USE=0`（`1` 强制开启，其他值忽略）只在代理进程实际
继承时生效：Windows 后台进程和无 systemd 的 Linux 后台进程会继承启动环境，systemd
和 macOS launchd 服务不会，服务模式请改用 `config.json`。关闭后
gate 恢复为空、Work settings 恢复 501，Desktop 重新显示浏览器与 Computer Use 不可用；已建立的
扩展连接和运行中的任务以 Desktop 重启为准，不承诺即时撤销。开关只撤回 gate，不删除
`config.toml` 里已写入的 MCP 配置，也不拦截工具调用，不能当作强制撤权边界。同一开关
同时控制浏览器操控和 Computer Use，名称沿用 `desktop_browser_use`。

当前请求不携带可靠的 Desktop 版本（版本只出现在 `/models` 的 User-Agent），共享
代理也无法把启动器解析的包版本绑定到具体请求，因此不做按版本开启。将来 Desktop
若改变 gate 编号，功能会退回不可用；若改变 gate 含义或 Work settings 结构，可能
读取失败，也可能仍接受 `null` 但采用不同默认值，须随 Desktop 版本监控复核。本改动
不修改模型转发路径，但不保证未来客户端的任务流程不受影响。

gate 全关时 Desktop 不改写 `~/.codex/config.toml` 中的 `[mcp_servers.node_repl]`；
若该段是早期真实登录时写入的，其中 `cua_node\<hash>` 路径会随 Desktop 升级失效，
新会话日志出现 `MCP client for node_repl failed to start ... os error 3`。开启 gate 后
MiniPi 上 Desktop 26.1023 启动时按当前运行时重写了该段；其他版本或其他旧配置是否
同样自动修复未验证。

内置浏览器与 Computer Use 验证（2026-10-31，MiniPi Win11，Desktop 26.1023.6621.0，
release 交叉编译替换已安装的 1.1.55）：Desktop 日志 `browser_use_availability_resolved
available=true`；新会话中模型通过 `mcp__cua_repl.js` 在内置浏览器打开
`https://example.com` 并读到标题 “Example Domain”，通过 `mcp__node_repl__js` 调用
`sky.list_windows()` 正确列出本机 7 个窗口（只读，未点击或输入）。

Chrome 扩展验证范围（Windows Desktop 26.1027.3384.0，debug 交叉编译替换已安装客户端，测后
还原）：

- 原型（与最终实现语义相同、无关闭开关）：扩展 1.26.1020.11845 装在独立 Chrome
  profile 且未登录 ChatGPT，Desktop 在 Chrome 新标签打开 `https://example.com` 并读回
  标题；三轮任务共 15 次模型调用经生产 Gateway。
- 最终实现：默认状态设置页显示扩展已安装且可开关；`SAIAI_DESKTOP_BROWSER_USE=0`
  重启后恢复“已被你的组织停用”。最终实现未再发模型请求。

未覆盖：macOS、Edge 等其他浏览器、正式发布包、Work 设置页/云编排偏好在
`settings:null` 下的完整 UI 验收。轻量模型可能跳过 `chrome:control-chrome` 技能而
误用接口，这属于模型行为，不是本地代理故障。

## 当前 Desktop 和编辑器边界（1.1.49）

启动入口仍是 `saiai desktop codex`；入口名称不等于内部只有一种协议。
当前配置默认启用已定义的原生 Chat 路由，官方壳内 Chat 与 Work/Responses 必须
分别验证。普通 Chat 的可用性还依赖兼容 Gateway、管理员启用和正向价格配置。
Chat 的原生目录、准备、生成、上传、结果和真实设备 proof 按精确路由转发；
本地身份控制面使用明确的版本化响应，不读取共享 OAuth 账号的私有资料或设置。
未知控制接口和不支持的写操作拒绝，不能通过通用 `200 {}` 假装成功。
这不构成整个官方侧栏、账号权益、插件或所有历史功能的支持承诺。

OAuth 表示账号认证，不免除官方原生 Chat 的设备完整性/浏览器验证。
`devicecheck` 和 `ios/attestation_challenge` 不等于 OAuth device-code 登录；
真实 proof 和 challenge 必须保留其归属。不能伪造 Cookie、挑战或把上游 403
转换为成功。菜单可用、`account/read` 通过或图片占位出现，均不能证明生成完成、
图片资产已下载或费用已结算。这些面需要独立证据。

普通 Claude/Codex 初始化仍只配置 provider 的代理和 CA 文件；不默认导入操作系统
信任根，也不默认改 VSCode 整体代理。编辑器宿主配置是显式可选功能，见下文。
1.1.42/1.1.43 的默认编辑器信任流程为历史行为，已由 1.1.44 替代。

下文保留按版本的实验记录；与本节冲突的“未发布研究”“Codex only”表述不代表
当前路由默认值。1.1.49 二进制的启动 banner 仍保留旧的 `Codex only` 范围提示；
这是已识别的文案欠账，不是判断实际 Chat 路由或全部官方功能支持的证据。
精确生产启用状态和发布坐标由私有 Ops 当前账本决定，不从这份公共设计文档推断。

## 1.1.49 发布候选边界

官方 Desktop 的相对 GET `/settings/user` 会由原生 fetch 拼接成
`/backend-api/settings/user`。两个精确路径返回同一份本地身份的可选空设置；
不读取共享 OAuth 账号的私有设置、不声明或代写其 Lockdown 状态、不新增 Cookie。
1.1.48 的未知控制接口 501 边界漏掉了这个已支持读取的前缀路径，导致客户端设置
查询失败并显示“无法检查锁定模式”。本次修复路径匹配，写操作与未知子路径继续
返回 501，不能恢复宽泛的空成功兜底。

本地身份读取统一在匹配已知路径前处理一次 `/backend-api` 前缀，避免每个读取接口
分别维护两份路径与方法守卫。13 项已定义读取的路径、query、响应与写入拒绝保持
一致；未来版本、重复前缀、未知子路径及其他账户设置不会因此得到成功响应。
该规范化只用于本地身份读取，不改转发请求的目标或正文。

本地 TLS 回归覆盖设置读取的两种路径、query、写操作、未知路径与零 Gateway 请求。
修复不改变原生 Chat 初始化、设备 proof、模型请求或计费；上游初始化收到的浏览器
验证 403 仍须分别验收，不能由空设置响应或菜单正常推断 Chat 已通过。

## 1.1.48 发布候选边界

Desktop 26.1007 在 Chat / Work 首页挂载订阅状态计时器；即使没有启用试用展示，
计时器仍会访问完整账户记录的 `entitlement.expires_at`。本地身份的版本化账户目录
统一生成完整记录，明确没有托管订阅、续费、试用或购买权益；不读取或暴露池中账号
的个人资料和订阅信息。该记录仍是本地身份协议，不应称为 OpenAI 响应透传。

控制接口仅保留已定义的本地身份读取、可选空目录和遥测确认。未知账户、Wham、
设置、自动任务和插件接口统一返回明确的 501 `desktop_control_unsupported`，
不再返回 `200 {}`，不为未知插件路径生成目录。已知身份读取的写操作也返回 501；
版本化完整账户目录只识别已经验证的 v4 路径。旧的模拟 DeviceCheck Cookie 不再生成。
账户设置读取只匹配当前本地账户的精确路径。MCP 的未知方法返回标准 JSON-RPC
错误，不返回空 `result` 假装工具已执行；已知协议端点也拒绝不支持的 HTTP 方法。
现有原生 Chat 设备注册、challenge、目录、生成、上传和结果交付的精确路由继续
透传，位于本地控制处理之前；未知控制接口不会自动转发给共享账号。

启动成功不能证明页面跳转通过。此候选须在安装的官方界面中验收侧栏、Chat / Work
切换和重开，再记录精确 bundle 与平台结果；本地回归与消费代码验证不能代替完整
界面验收，也不表示此前上游 403 已解决。

## 1.1.47 发布候选边界

Desktop 26.1007 在侧栏加载时读取 GET `/backend-api/profiles/me`（同名无前缀
路径也使用相同本地响应），并直接访问 `profile_details.profile_picture_url`。
本地身份响应包含 `profile_details` 对象，显示名、用户名和头像均为 `null`，
供官方客户端使用现有身份回退；不读取池中 OAuth 账号的个人资料。
该接口与旧 `/wham/profiles/me` 的用量响应分别处理。资料写入仍不可用，明确返回
501，不能返回伪成功。该启动兼容修复不改变原生 Chat 生成、设备校验或计费路径，
也不表示此前的上游浏览器验证 403 已解决。

## 1.1.46 发布候选边界

POST `/backend-api/f/conversation/prepare` 与现有注册、challenge 和生成路径一样，
只转交客户端已有的 `_devicecheck`，由 Gateway 验证原 OAuth 账号归属；不补造缺失
Cookie，不转交登录/session Cookie。该准备请求的 trace 仅记录无 query 的方法、
路径、字节数和摘要，不记录准备请求原文或设备凭据。
该准备接口修复不包含在 1.1.45 的已发布 bundle 中。1.1.46 的本地回归通过不代表
上游浏览器验证已解决；仍须使用完整候选 bundle 验证安装并完成原生 Chat 验收。

## 1.1.45 发布候选边界

普通 Chat 实验模式下，Mac 的 POST `/backend-api/devicecheck` 进入同名 Gateway
控制路由，注册 JSON、Apple token、query、完整性头和返回字节保持原样。它不再走
旧 Codex 身份 sidecar；`/settings/user` 不再写入本地 `_devicecheck` 占位 Cookie。
客户端只在明确的 Chat 注册、challenge、目录、准备与生成路径转交 `_devicecheck`，
其他登录/session Cookie 和 Responses/附件/WebSocket 路径仍被隔离。历史占位值不作为
真实 proof 转交。Gateway 必须验证 proof 在当前用户、Key、分组、设备和原 OAuth 账号
中的归属；不得提前激活到没有该能力的 Gateway。真实 token 不被替换、生成或绕过。
诊断 trace 对这些校验路径仅记录无 query 的方法、路径、字节数及摘要。
本地 TLS/HTTP mocks 不能证明真实 Apple/OpenAI 设备校验已经通过。

## 1.1.44 发布候选边界

普通 `init` / `init-codex` 仅配置 provider 的代理与 CA 文件，不读取或写入 VSCode
编辑器设置、不触发 Windows 根证书导入或授权提示。Claude Code 及其扩展继续使用
Claude 配置中的 `NODE_EXTRA_CA_CERTS`，Codex app-server 保留 `.env` 中的
`SSL_CERT_FILE`。这些配置不证明编辑器宿主自身的控制面请求已建立信任。

编辑器整体代理是独立可选功能：初始化显式传入 `--configure-vscode-editor` 或执行
`saiai vscode` 才检查并配置编辑器；Windows 的 `--trust-vscode-ca` 仍明确授权
CurrentUser Root 导入并启用编辑器配置。单独选择编辑器配置不会询问或添加根证书。
已有受管编辑器配置、已有授权的证书信任和用户自定义代理均保留，不自动撤销。
`doctor claude` 只检查 Claude 进程配置；普通 `doctor` / `doctor codex` 仅检查
已有 SAIAI ownership marker 的编辑器配置，未启用该可选功能不产生缺失信任警告。
TLS 校验、Desktop 的稳定叶证书指纹和 Mac 原生 challenge 转发保持有效。

## 1.1.43 发布候选边界（历史行为，初始化默认值见 1.1.44）

Windows 当前用户根证书导入遵守系统自己的安全确认。明确同意后，初始化提示 Windows
安全警告和当前 CA 的 SHA-256，并最多等待 90 秒；原来的 15 秒期限不足以完成确认。
不自动点击或绕过 Windows 确认，不改 protected-root 策略或证书存储提供者。
SSH 等 session zero 无法显示确认窗口：需要新增信任时立即提示在 Windows 终端重试，
保留 VSCode 设置；已有信任时仍可复用。该变更仅调整初始化的信任建立流程，不改变
代理请求内容、已有 CA 或 manifest/configuration schema。

## 1.1.42 发布候选边界（历史行为，初始化默认值见 1.1.44）

Claude 与 Codex 初始化共用已有 VSCode 编辑器配置流程：仅处理发现的用户设置目录，
先检查显式配置冲突，再用编辑器实际证书加载器检查当前 CA，最后备份并写入受管
代理设置。`doctor claude` 也检查这项配置。Windows 首次发现 CA 未受信任时，交互式
初始化明确说明其他当前用户应用也会信任它，输入 `YES` 才导入固定的
`CurrentUser\\Root`。已知情同意的自动化可在 `init` / `init-codex` 使用
`--trust-vscode-ca`；无交互或未同意时保留编辑器设置并提示。重复初始化复用现有
信任，不重复导入。该流程不导入 LocalMachine、系统信任库或 macOS Keychain，
不关闭 TLS 校验，不改系统代理；现有显式代理冲突在证书导入前拒绝。

代理为每个托管域名使用安装专属 CA 私钥经 HKDF-SHA256 派生的独立 ECDSA P-256
叶证书密钥，使 Desktop 启动时取得的四个叶证书 SPKI 在代理刷新后保持稳定。
派生密钥仅驻留内存；不新增私钥文件，不改变 CA、系统代理或信任库。更换 CA 私钥
会更换指纹。首次从旧候选升级仍需完整退出并重新启动 Desktop，之后同一安装的代理
重启不再使既有 Desktop 指纹过期。真实证书拒绝和部分上传失败继续记录。

在显式普通 Chat 测试开关下，允许 macOS Desktop 26.930 使用的精确 GET
`/backend-api/ios/attestation_challenge`。它需要兼容 Gateway 的同名控制路由；请求的
查询、客户端完整性头和上游响应字节保持不变，不返回模拟挑战值。Gateway 将挑战
摘要与同一用户、Key、分组、OAuth 账号关联，后续 `app_attest_challenge` 必须匹配。
控制请求不算模型轮次。这项候选修复不等于原生 Chat/DeviceCheck 已完成真实验收。

## 1.1.41 发布候选边界

`saiai doctor codex` 离线检查实际调用的官方 CLI 路径与版本，并提示 PATH 中的
多份安装。SAIAI 版本、官方 CLI 版本、Desktop app-server 版本彼此独立。
配置模型只与同一 CLI 版本、获取时间在一小时内且不超过五分钟未来偏差的本地
`models_cache.json` 对比；过期、损坏、空目录或版本不匹配不能证明模型不支持。
使用中的 profile 模型优先于根配置。目录中有模型也不能保证上游账号允许调用。
检查只运行 `codex --version` 和读取配置/缓存，不刷新目录、不发送模型请求，不修改
模型、思考强度、profile 或认证。显式命令行模型覆盖不在此配置诊断范围内。

桌面端启动或重启时，Chromium 可取消 TLS 预连接或关闭复用连接。代理以类型化
I/O 错误识别请求开始前的 ConnectionReset/ConnectionAborted（Windows
10054/10053）和握手前的 EOF，默认不将这些断连显示为请求错误。TLS 握手断连
仍可在 verbose 模式诊断。此行为不重试或改变网络请求；证书拒绝、部分请求行、
请求头、上传 body 和上游响应失败继续显示，不能用普通断连规则屏蔽。

26.1002 原生 Chat 的 `GET /backend-api/system_hints` 由本地可选目录返回
`{"system_hints":[]}`，不再返回会使官方 renderer 展开失败的空对象。
这仅表示本地身份没有可选 system hint；不改写生成请求中的任何指令或工具。

原生 Chat 图片粘贴支持 `/backend-api/files` 创建、Estuary 的
`/backend-api/estuary/upload_content_bytes` 与 `/api/estuary/upload_content_bytes`
两种地址，以及 `/backend-api/files/process_upload_stream` 的 NDJSON 就绪事件。
请求 JSON、multipart 文件字节、query 和应用头原样送达对应 Gateway 路由。
直接 Azure/AWS 签名上传仍走普通 CONNECT 隧道，不向 blob 发送 Gateway Key。
Gateway 以用户/Key/分组隔离的摘要绑定文件和 OAuth 账号；后续对话必须使用文件
所属账号，文件上传不计为模型轮次或生成图片。未知、过期或跨账号的附件不能转发。
此候选要求 Gateway 实现精确上传路由，不能提前激活到不支持它们的旧版本。
上传保留上游错误，处理流及时转发；签名 capability 不进入诊断日志。
项目资料、Library 与 upload reservation 功能不在本次图片粘贴验收范围。


Windows `saiai logs` 明确按 UTF-8 读取受管服务的 UTF-8 日志，同时将 PowerShell
输出设置为 UTF-8。不能依赖中文 Windows 的默认 GBK 编码；实际 CLI 的离线回归
覆盖中文错误文本。此修复不屏蔽证书拒绝、上传中断或模型流失败。

Desktop 原生 Chat 的模型与思考强度由官方客户端保存在原 profile 中，启动器不
清除或代写这些偏好。26.1002 的普通新 Chat 初始化请求发送
`requested_default_model: null`；选定上游账号返回的默认模型会覆盖本机已经恢复的
选择。SAIAI 本地身份与所选 OAuth 账号分别拥有偏好，不能将账号默认值当作本机选择。

本地代理只在原生 Chat 开关已启用、普通新 Chat 没有指定模型/会话/自定义 GPT，
且原 profile 保存了具体 Chat 模型时，在成功 JSON 初始化响应中省略
`default_model_slug` 和 `intended_default_model_slug` 两个账号默认提示，交由官方
客户端继续使用本机已保存的模型和强度。这是明确的本地控制面响应例外：
发给 Gateway/OpenAI 的初始化请求和所有生成请求仍保持原始 body、query 和应用头。
代理不写偏好文件或上游账号设置，并以 `x-saiai-chat-preference-restored: 1`
标记实际处理过的本机响应。

现有会话、Work、自定义 GPT、显式模型、Auto、缺失/损坏的偏好、非成功响应、
模型限额替换、压缩或超过 64 KiB 的控制响应保持原响应。其它限制、文件和图片额度
信息继续保留。此项须用精确候选包单独验证实际模型和强度，目录/初始化 403 不能
被隐藏或据此宣称已经通过。

本候选包含可选 Claude 环境恢复启动器、Windows Desktop 安全实例检查修复，以及
默认 VSCode Codex 控制面配置，
保持 `local-proxy`、manifest schema 1 和 configuration schema 1，不改变正常 Claude
启动方式。合并主线、生成候选包和正式站激活是三个独立步骤；
本文不表示下载站已切换版本。完整包必须来自同一源码的
成功 Actions run，包含六个平台二进制、三种 wrapper 和 manifest；不混入手工开发资产。

Desktop 的本地 Statsig 启动响应必须与当前认证身份一致：`userID`、
`custom.auth_method`、`customIDs.account_id/workspace_id` 和请求中的 `stable_id`
保持对齐。重新初始化只投影这些身份字段，不回显私有属性；本地配置仍仅启用
i18n，不启用 hosted experiments，也不绕过真实工作区策略。身份不一致会让
官方 Work 首页持续等待策略就绪，即使本地配置与 sandbox 均已就绪。

本候选补齐 Desktop 26.930 版本化账户响应的成员角色和隐私标记，
通过官方解析器的离线验证。此项修复还需独立原生 UI 验收，不能据此宣称普通 Chat
或 imagegen 已通过。

Codex 0.160.0 的独立内置 `image_gen` 使用
`/backend-api/codex/images/generations` 和 `/backend-api/codex/images/edits`。
代理将其分别路由到 Gateway 的 `/v1/codex/images/*`，保持 JSON、编码、query 和应用头；
Gateway 必须实现这两个原生端点并透传到选定 OAuth 账号。此路径不经过公开 Images API
到 Responses 的适配器，也不等同于普通 Chat 的文件下载流程。必须按兼容的完整
Server/Client 组合验收后激活，不能仅凭 schema 相同把本客户端提前部署到旧 Gateway。

本次候选保留已验证的 Codex HTTP/WS 重复应用头与原始 query/body 透传修复，
补上隔离实验开关下普通 Chat 的原生模型目录路径。Gateway 必须同时支持该精确
目录路由；这项实验能力不改变正常 Codex 入口或普通 Chat 的验收范围。

Desktop 的历史保全、MCP 就绪和交互窗口验收必须单独记录，app-server 自动测试不等于
完整原生界面验收。普通 Chat、ChatGPT 侧栏和设置不在支持范围内，不作为已实现能力。
打正式标签前须通过精确源码的完整 CI；测试站和生产激活前须分别记录精确
manifest/文件哈希、验收结果及完整旧包回滚路径，并获得相应授权。

## Claude 配置

Claude 路径解析遵守 `CLAUDE_CONFIG_DIR`。未设置时使用：

- `~/.claude/settings.json`
- `~/.claude.json`
- `~/.claude/.credentials.json`
- `~/.claude/saiai-ca.crt`
- `~/.claude/saiai-ca.key`

代理配置和 Key 使用独立的 `SAIAI_HOME`，默认写入
`~/.saiai/config.json`。自定义 `CLAUDE_CONFIG_DIR` 选择 `SAIAI_HOME/environments`
下对应的独立实例，其 CA 也保存在该实例目录。改变 `SAIAI_HOME` 不会移动 Claude
配置、状态或 credentials。

初始化会先解析并备份已有配置，然后：

1. 保留无关的 settings/state 字段。
2. 移除认证、云 provider、模型、旧 proxy 和 CA 冲突环境变量。
3. 写入 `CLAUDE_CODE_OAUTH_TOKEN`、loopback proxy（使用小写的
   `http_proxy` / `https_proxy` / `all_proxy` / `no_proxy`）、
   `NODE_EXTRA_CA_CERTS` 和 `CLAUDE_STREAM_IDLE_TIMEOUT_MS=600000`。
4. 移除 settings/state 中的 `oauthAccount`，备份后删除
   `.credentials.json`。
5. 复用有效的用户 CA；CA 缺失或损坏时备份旧文件并生成新 CA 对，私钥权限为
   `0600`。
6. 原子写入代理配置，Base URL 和 Key 在重复初始化时直接替换。

`saiai doctor` 同时检查当前 shell、shell 启动文件、Linux `systemd --user`
环境以及 `settings.json` 中的代理变量。代理配置以小写键为 canonical；发现
大写或其他值（包括 `HTTP_PROXY` / `HTTPS_PROXY` / `ALL_PROXY` 和对应小写键）
可能覆盖本地代理时会明确提示用户清理后再启动 Claude Code。

这些 Claude 冲突检查（当前 shell、启动文件、`systemd --user` 环境和
`settings.json` 中的旧模型/超时等覆盖项）只在 Claude 入口运行：`saiai init`、
`saiai claude`（每次启动都检查 settings，无论本地代理是否已在运行）、`saiai doctor`
/ `doctor claude` 与 `status`。`start`/`restart`、前台与后台代理进程、`init-codex`、
`saiai codex` 和 `saiai desktop codex` 共用同一个代理，不输出 Claude 专属警告，
`doctor codex` 也不包含这些检查（待发布）。原因：这些路径同时服务 Codex 用户；
Windows PowerShell 5.1 包装脚本用 `2>&1` 捕获输出时，任何一行 stderr 都会变成
终止性的 NativeCommandError。`saiai claude` 拉起代理时传给 `saiai start` 的子进程
环境本身含 `ANTHROPIC_BASE_URL` 与 `CLAUDE_CODE_OAUTH_TOKEN`，因此不能在共享的
启动路径上按当前环境报警。

本地代理终止 `api.anthropic.com` 和 Codex 使用的 `api.openai.com` 本机 TLS，
分别把允许的请求转发到配置的 Gateway；其他 `CONNECT` 请求作为任意目标和任意
TCP 端口的直接隧道处理，让系统 TUN、Fake-IP 和用户自己的出站规则接管实际流量。
它不提供 UDP 转发；对普通目标的明文 HTTP absolute-form 请求按直接代理处理，
不得误送入 OpenAI/Anthropic 的 TLS MITM 路由。由于该接口不认证且
可访问任意目标，代理核心必须强制只监听 loopback，不能仅依赖初始化器生成的默认
地址。Gateway Key 由代理从私有配置读取，程序不会把 Key 打印到输出或请求日志。

唯一的例外是第三方遥测/错误上报接收端：`CONNECT` 和明文 HTTP absolute-form
请求在建立任何上游连接之前先按规范化主机名（小写、去掉末尾点）检查一张拒绝表，
命中则返回 `403 Forbidden`、`Content-Length: 0`、`Connection: close`（检查在通用读取器
读完请求之后；超限或等待 `100 Continue` 的请求仍按原有读取错误路径结束，同样不连上游），详细日志
记一行 `telemetry host refused kind=… host=… reason=…`。表里只放只用于事件/日志/崩溃接收的主机：
精确主机必须实测，Sentry 后缀由实测与静态提取的组织接收域归纳。精确匹配
`http-intake.logs.us5.datadoghq.com`（Claude Code 2.1.306 未设遥测环境变量时
实测）；按标签边界后缀匹配 `.ingest.sentry.io` 与 `.ingest.us.sentry.io`（Sentry
按组织分配的接收子域：Codex Desktop 26.1027 的 `o33249` 实测，Claude Code 的
`o1158394` 与 Desktop 包内 `o33249.ingest.sentry.io` 为静态证据）。只有静态证据的
`browser-intake-us5-datadoghq.com` 暂不拒绝。后缀以 `.` 开头且要求前面至少一个标签，
`ingest.sentry.io.evil.com`、`notsentry.io`、裸 `ingest.sentry.io` 都不受影响；
明文 HTTP 以 URL 主机判断（与 Host 头无关），任何端口都拒绝。功能开关（Statsig、
GrowthBook、`ab.chatgpt.com`）、登录、更新、GitHub、共享 CDN 以及 `sentry.io`、
`api.datadoghq.com`、`mcp.sentry.dev` 等用户可能主动使用的服务不得加入。
由于代理环境变量会被子进程继承，经代理工具运行的用户程序向使用上述接收域后缀的
任意 Sentry 组织上报也会被拒绝，这是接受的取舍；这也不是网络层封锁，不走代理的程序或直连
IP 不受约束。403 的实测行为（只针对所测版本）：Claude Code 2.1.306 交互会话的 Datadog 批次在
拒绝与放行时都是 145 s 内 3 次，`claude -p` 退出耗时 2.4 s 对 2.5 s，没有重试风暴。
Codex Desktop 26.1027（未登录、隔离 profile）在 150–180 s 空闲观察和中途强杀一个
renderer 后的 90 s 内都没有发 Sentry；只在强杀整个进程树时出现（放行 2 次、拒绝时
同一秒 4 次，随后进程已退出），因此存活进程收到 403 后的持续行为尚未直接观察到。

明文 HTTP absolute-form 请求仍按“每个客户端连接处理一个请求”的模型经共享 reqwest
客户端转发（上游连接可能被连接池复用；不跟随重定向；沿用现有超时与 body 上限，
这对大体积明文上传是有意的限制）。对非托管主机，代理只去掉 hop-by-hop 头、
`Connection` 点名的头、所有 `Proxy-*`、`Host`/`Content-Length`/`Transfer-Encoding`
与内部 `x-saiai-client-proof`，其余端到端头（包括调用方自己的 `Authorization` 和
`Cookie`）原样转发——与我们无关的请求不得被改写（reqwest 在缺少 `Accept` 时会补
默认 `Accept: */*`；除此之外只有 `Host` 与消息定界头由 reqwest 重建）。对托管主机
（`api.anthropic.com`、`api.openai.com`、ChatGPT 各域名）的明文请求仍剥离
`Authorization` 与 `Cookie`，OAuth 凭据不走明文。托管判定只按 URL 域名，直接以 IP
访问托管服务不算托管主机（Claude Code/Codex 不会这样发凭据）。`x-saiai-client-proof`
只由代理自己在发往 Gateway 时附加；明文 HTTP 与 MITM 路径都不转发调用方带来的同名
头，但透明 CONNECT 隧道内的字节代理看不到，也不过滤。

`api.anthropic.com` 上两个非模型路径由本机直接应答，不发往 Gateway 或 Anthropic：
`GET /api/web/domain_info` 返回 `200 {"can_fetch":true}`（不回显被查询的域名），
这是本地策略——禁用 Claude Code WebFetch 的远端域名预检，否则其他未知路径的 204
会让 WebFetch 一律报 “unable to verify domain”；`GET/HEAD /api/hello`（连通性检查，
只看状态码）返回 200，HEAD 不带 body。详细日志对这些本机应答只记录路径，不记录
查询串。其他未知 Anthropic 路径仍返回 204。

Desktop 的精确后台统计 POST `/ces/statsc/flush` 和 `/otlp/v1/metrics` 在本机确认，
不发往 Gateway 或模型；OTLP 按 JSON/protobuf 返回空成功响应。这不扩展普通 Chat
模型路径的 allowlist。TLS 预连接在收到首个 HTTP 字节前空闲超时或关闭时静默结束，
已开始上传的请求行、请求头或 body 失败仍报错。Windows 普通直连隧道的连接中止
按 I/O 错误类型识别，避免依赖系统语言；该处理不隐藏模型流或上传失败。

普通 Chat 的 `/backend-api/celsius/ws/user`（以及未加前缀的同一路径）用于获取
会话更新订阅地址，属于结果交付协议。它不能作为遥测接口返回 `200 {}`：官方
Desktop 会读取 `websocket_url` 并创建 WebSocket，缺少该字段会导致连接失败。
测试候选在显式普通 Chat 开关下把这两个精确路径交给 Gateway，并允许
`/backend-api/saiai/chat-updates` 的 WebSocket 升级及单个会话读取路径。
Gateway 必须同时启用按用户、Key、分组和原 OAuth 账号隔离的更新交付；旧 Gateway
不支持这些路由，必须与兼容 Server 组合激活。订阅 URL 只指向经本地代理认证的
Gateway 通道，不携带上游订阅凭据。未开启普通 Chat 时保留明确的 501 响应。
会话列表和任意后台路径仍不转发。同步成功记录、路由测试和本地模拟不能代替
官方 Desktop 的后台画图验收；本候选尚未激活。

### 可选的 Claude 环境恢复启动器

`saiai claude [-- <claude arguments>]` 用于用户 shell 或系统继承环境存在旧
Base URL、认证或 proxy/CA 配置时启动官方 Claude Code。它不是新的默认入口：正常
`claude`、初始化、一键 wrapper、用户服务与 VSCode 流程保留原样。

启动器先解析官方 Claude 可执行文件、读取已有 SAIAI Claude 路由并校验本地 CA，
确保 loopback 代理运行；然后只在 Claude 子进程中替换环境：

- Base URL 固定为官方 `https://api.anthropic.com`，流量经现有本地代理转到
  SAIAI Gateway，不直接把 Gateway URL 写入 Claude。
- `CLAUDE_CODE_OAUTH_TOKEN` 使用已配置的 Claude 路由 Key；移除继承的
  `ANTHROPIC_AUTH_TOKEN`、API-key/descriptor、云 provider 等冲突来源。
- 设置大小写 HTTP/HTTPS/ALL proxy 和本地 NO_PROXY、`NODE_EXTRA_CA_CERTS`、
  `CLAUDE_STREAM_IDLE_TIMEOUT_MS=600000`，移除继承的旧 CA、mTLS 与跳过证书校验值。
- 保留原 `HOME`、`CLAUDE_CONFIG_DIR`、工作目录、模型选择及其他无关环境。

不调用初始化，不改写 settings、state 或 credentials，不创建隔离目录，不修改
父进程/系统环境，也不设置 `CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST=1`、注入
`--settings` 或禁用 `apiKeyHelper`。用户/项目/managed settings 仍按官方规则生效；
若它们显式指定另一条路由或认证来源，本入口不会强制接管。
已有代理会复用；未运行时可以按现有服务逻辑启动，但不能用模型请求做预检。

Unix 使用进程替换以保留交互、退出码和信号行为；Windows 等待官方子进程并返回
其退出码。启动提示写入 stderr，避免污染 `-p --output-format json` 的 stdout。
Windows npm 安装通过 Node 直接运行已安装的官方 `cli.js`，不拼接用户参数到 shell。

发布校验按实际入口与行为区分此可选启动器和已撤回的 V2：仍禁止 V2 runtime、
bootstrap、旧 setup/revoke 等路径，同时要求现有 local-proxy/OAuth、子进程环境
隔离、原 profile/模型保留、参数透传及无凭据诊断输出。负向测试、子进程回归与
原初始化/服务测试共同约束该入口，不用放宽 manifest 或配置 schema 来绕过检查。
这些是开发候选的校验规则，不表示新增入口已发布或 Desktop 原生验收已完成。

## 用户服务

- Linux 优先使用 `systemd --user`。如果当前用户的 systemd user bus 不可用
  （常见于 root、容器和无登录会话），`start` 自动改用脱离终端的托管后台进程；
  `stop/status/logs/restart/doctor` 识别同一状态。状态文件记录 PID 与
  `/proc` 启动时间并复核隐藏 worker 参数，避免 PID 复用或 `exec` 后误杀其他
  进程。状态和日志权限为 `0600`。该 fallback 不提供跨宿主重启或崩溃自动拉起。
- macOS 使用用户 LaunchAgent；服务管理直接调用系统自带的 `/bin/launchctl`，
  日志跟随使用 `/usr/bin/tail`，不以不兼容的 GNU `--version` 参数探测命令。
  root（root shell 或 sudo）没有 GUI 登录域，`launchctl bootstrap gui/0` 会失败，
  且会把配置写进 `/var/root`；因此 macOS 上 euid 为 0 时只允许
  help/version/status/stop/logs/doctor/update/uninstall 与无参数 `upstream-proxy`，
  其余命令（init、start、启动器、前台代理等）在写入任何文件前拒绝并提示改用桌面
  登录用户；一键 `setup.sh` 在下载前同样拒绝，`uninstall` 仍可用于清理 root 残留。
- Windows 使用用户进程与 PID/日志状态文件，不要求管理员权限。

`init` 与 `init-codex` 都会在成功写入配置后启动或刷新同一个受管本地代理；因此
无论初始化前服务是否存活，都不会留下已停止的旧代理。自动化测试或明确需要只配置
不启动时可设置 `SAIAI_SKIP_START=1`。一键 wrapper 只调用原生命令，避免额外的第二次
服务重启。

`init`/`init-codex --brief`（内核 AITP 0.1.7 起）只省略本次初始化及其触发的代理启动
中的信息性输出（"configured …"、更新文件清单、"started or refreshed"、
Status/Logs 提示等）；警告、错误、Codex daemon 升级提示与 Linux NSS 信任成功提示
照常输出（帮助文本"只打印警告和错误"是简写），退出码不变。只有 `init`/`init-codex`
把 `--brief` 解释为简略输出（`start --brief` 等服务命令拒绝该参数）。SAIAI 的一键
wrapper（`setup.sh`/`setup.ps1`/`setup.cmd`）默认给 `init`/`init-codex` 加 `--brief`：
`setup.sh`/`setup.ps1` 以及 `setup.cmd` 的 Claude 路径放在子命令之后、用户参数之前；
`setup.cmd` 的 Codex 路径只能整体转发 `%*`，`--brief` 在末尾，因此拒绝以
`--api-key`/`--base-url` 结尾的命令（返回 2），否则缺值的选项会把 `--brief` 当成值。
wrapper 隐藏自身的步骤行（检查 manifest、下载、备份、替换前停止旧代理的输出——停止
失败时才显示），只在下载时打印 `Installing SAIAI <版本> ...`，初始化成功后按产品与
`SAIAI_SKIP_START` 打印 `Done:`/`Next:`/`Check:` 摘要；摘要只在 PATH 上的 `saiai`
就是本次安装的文件时写裸命令，否则写完整路径（`setup.cmd` 总是完整路径）。失败时
保留原生错误、退出码不变，并提示如何查看每一步。wrapper 从不解析 `saiai init` 的
输出，成功与否只看退出码。

完整输出：`setup.sh`/`setup.ps1` 接受 `--verbose`（PowerShell 也接受公共参数
`-Verbose`，可放在任意位置；紧跟 `--api-key`/`--base-url` 的值永远原样转发，即使它是
`--verbose`），三个 wrapper 都接受环境变量 `SAIAI_SETUP_VERBOSE=1`。`setup.cmd` 永远用
`%*` 原样转发参数（重组参数会让 cmd 把未加引号的 `=` `,` `;` 当分隔符），所以不接受
`--verbose` 参数，遇到时报用法错误并提示设置环境变量。完整输出与此前一致、不打印
摘要，wrapper 也不加 `--brief`；用户自己传的 `--brief` 原样转发。`uninstall` 不接受
verbose 选项（它一直是完整输出）。`start`/`restart` 等命令的输出（含测试脚本解析的
"SAIAI LaunchAgent started." 等）不受影响。wrapper 与 `saiai` 二进制在同一 release 中
发布；把新 wrapper 用 `SAIAI_DOWNLOAD_BASE` 指向不支持 `--brief` 的旧 manifest 时，
`saiai init` 会报未知参数 `--brief`。

重复运行且本次未替换 CLI 二进制时，初始化会比较最终代理运行时配置（Gateway、Key、
监听地址、CA 和 provider 路由）。若配置未变化、受管服务仍存活且当前 loopback
监听可连接，则保留原进程，不中断已建立的代理连接；只继续更新 Claude/Codex 的用户
配置。配置变化、wrapper 替换二进制、服务缺失或监听不可达时才刷新服务。该判断在
Linux、macOS 与 Windows 共用；各平台只在真正需要刷新时调用其 systemd/LaunchAgent/
后台进程实现。
发布前在 Intel 和 Apple Silicon macOS runner 上分别验证
`start/status/logs/restart/stop` 的真实 LaunchAgent 生命周期；两个 Linux 静态
资产也必须在强制 `systemctl --user` 失败的环境中完成同一套 fallback 生命周期。

## Codex 启动与配置

`init-codex <base_url> <api_key> [--websockets]` 是 Codex 的标准 OAuth/local-proxy
初始化入口；`--websockets` 仅为旧 WebUI 命令形状保留，代理本身默认支持 HTTP 与
WebSocket。`saiai codex [-- <codex arguments>]` 遵守生效的 `CODEX_HOME`
（默认 `~/.codex`），不写入第三方 `base_url`，而是在启动的 Codex 子进程中设置
本地 HTTP 代理和 `CODEX_CA_CERTIFICATE`。launcher 通过子进程命令行把
`features.respect_system_proxy` 设为 `false`（Linux 无平台解析，开启时也回退到同一组代理变量，但
Codex 0.167 起开启的实验特性会出现在 `x-codex-beta-features`；1.1.58 及更早在 Linux
持久化的 `true` 由本地代理启动时迁移）。Windows/macOS 尤其必须为 `false`：Codex 的
平台 resolver 优先采用 WinHTTP/IE 或 SystemConfiguration 结果，当系统返回 `DIRECT`
时不会再读取子进程 `HTTP_PROXY`/`HTTPS_PROXY`；transport-default 的
reqwest/Tungstenite 才会读取这些
变量。该开关不写入 CLI 的 `config.toml`，用户显式传入同名覆盖时保持用户参数。
同理，合成 SAIAI 身份不能认证官方 hosted Apps MCP，launcher 默认对子进程设置
`features.apps=false`，避免非模型控制面产生 `codex_apps` 451；显式用户覆盖仍优先。
Codex 0.146.0、0.153.4 和 0.154.0 默认使用 `ab.chatgpt.com` 作为 Statsig OTEL
metrics exporter。SAIAI 网络下该非模型端点可能不可达，因此 launcher 默认对子进程
设置 `otel.metrics_exporter="none"`；不改写持久配置，显式用户覆盖仍优先。

`init-codex` 在独立的 `SAIAI_HOME` 中创建或更新本地代理配置和安装 CA，并同步
`CODEX_HOME/.env` 的 loopback port、`SSL_CERT_FILE` 和 `NO_PROXY`，使同一次 WebUI
初始化后可直接启动 CLI 与 VSCode app-server。仅默认环境的 Linux 初始化会将安装 CA 刷新到当前用户
`~/.pki/nssdb` 的唯一 `saiai-local-proxy` 条目，以让直接启动的 Electron Desktop
信任 loopback MITM；这不写系统信任库，也不触发系统弹窗。该用户级信任会影响同一
用户使用该 NSS 数据库的应用，因此命令输出会明确披露它；缺少 `certutil`
（`libnss3-tools`）时，CLI/VSCode 初始化照常完成，但直接 Desktop 必须改用
`saiai desktop codex`。它不修改 Claude 配置，并会启动或刷新受管本地代理。输入
URL 可以带或不带末尾 `/v1`；本地代理配置只记录 Gateway root，避免转发时形成
`/v1/v1/*`。
初始化会备份后清理旧的 `config.toml` `base_url`、自定义 provider 与 API-key-only
auth；根 provider 固定为内置 `openai`，不保留 `model_providers.OpenAI` 历史线程
兼容别名。SAIAI 不管理根 `model`、`review_model`、`model_reasoning_effort` 或模型
上下文预算。有效的用户 CA、监听地址和既有兼容字段会复用，只替换 Gateway 与 Key；
已有真实 ChatGPT OAuth 原样保留，API-key-only auth 会迁移为本地代理 OAuth 占位。

### 待发布：关闭 Codex 时区与日期上报

官方 Codex 默认把本机时区和当前日期写入模型可见的 `<environment_context>`；
0.163.0 起才支持用顶层配置 `include_environment_context_time = false` 省略（旧版本
不支持通过该键关闭）。Gateway 可按分组开关拒绝携带中国地区时区的请求，并提示重新运行 SAIAI
初始化。客户端因此把该键作为受管键：

- `init-codex`、`saiai codex`、`saiai vscode` 和隔离 Desktop profile（Linux、macOS、
  Windows 普通可执行文件的 `saiai desktop codex`）都经过同一个配置准备流程，会在
  生效 `CODEX_HOME` 的 `config.toml` 与 `*.config.toml` 中设置顶层
  `include_environment_context_time = false`。toml_edit 只改这一键，保留其余内容和
  注释；用户显式写成 `true`（或非布尔值）时会被覆盖并输出 `NOTE`。`profiles.*` 下的
  同名键不受管理。
- `saiai codex` 另外对子进程传入 `-c include_environment_context_time=false`；用户显式
  传入同名 `-c`/`--config` 覆盖时以用户参数为准。
- Windows 商店版 Desktop 由 AppX broker 激活，读取标准 profile，launcher 不改写它；
  若标准 `config.toml` 未设置该键为 `false`，启动时输出 `WARN`，提示运行
  `saiai init-codex` 后完全退出并重开 Desktop。
- `saiai doctor` 报告每个受管 Codex 配置（标准 profile 及已存在的隔离 Desktop
  profile）是否包含该键为 `false`：缺失或为 `true` 时 WARN“该配置未关闭时间上报，
  请重新运行 `saiai init-codex`”，非布尔值时 WARN 类型无效；目录或文件读取失败时
  WARN“检查不完整”，已存在的隔离 Desktop profile 缺少 `config.toml` 时也会 WARN。
  同时比较 PATH 中 `codex --version` 与 0.163.0，低于该版本时 WARN“该版本不支持通过
  `include_environment_context_time` 关闭时间上报，请升级到 0.163+”。Desktop 和 VS Code 内嵌的 Codex 后端版本不在此检查范围内。

旧于 0.163.0 的 Codex 不识别这个顶层键，无法通过它关闭时间上报；若用户对旧版本启用了
严格配置校验（strict config），未知键可能导致配置加载失败，此时应先升级 Codex。

Desktop 子进程不再默认设置 `TZ=America/Los_Angeles`。Codex 通过 iana-time-zone 读取
时区，该库在 Linux 和 Windows 上忽略 `TZ`，因此该覆盖不能可靠隐藏时区。
`SAIAI_CHATGPT_TIMEZONE` 仍作为显式 opt-in 保留：设为 IANA 时区时只对 Desktop 子进程
导出 `TZ`，设为空或 `system` 时不覆盖；它与上述 Gateway 时区校验无关。

### 待发布：已运行的 Codex daemon

Codex 0.162.1 的普通 CLI 会复用共享 app-server daemon。若它在 SAIAI 初始化前
启动，磁盘上的 `auth.json` / `.env` 已更新也不能证明后台认证缓存和代理环境已
刷新；`codex login status` 可以显示已登录，而普通 `codex` 仍进入登录菜单。
`saiai codex` 的启动覆盖会选择进程内 app-server，可能掩盖该差异。

候选实现中，`init-codex` 在写入并校验配置、成功启动或刷新 SAIAI 代理后，检查
当前 `CODEX_HOME/app-server-control/app-server-control.sock`。没有 socket 时跳过，
不会为初始化启动一个新的 Codex daemon。已有 socket 时，用官方
`codex app-server daemon version` 确认运行状态和受管归属，再通过本地 WebSocket
控制接口核对 `CODEX_HOME`、`account/read`（`refreshToken=false`）和
`thread/loaded/list`。只有受管 daemon 且没有任何已加载会话时才调用官方
`codex app-server daemon restart`；新进程继承当前 SAIAI 代理、CA 和 `NO_PROXY`，
移除冲突的受管 API-key/base-url 环境值，随后复查后台账户。

任何已加载会话（包括空闲会话）、未知响应、超时、不支持命令或非受管 app-server
都会保留进程并提示用户完成任务后手动重启；初始化配置仍保留。没有按进程名
`pkill` / `taskkill` 的回退，不删除用户历史或真实 OAuth。控制查询和子命令均有
时间、响应大小限制，原始账户响应和子命令输出不打印。官方没有原子的“仅空闲时
重启”接口，初始化期间应避免同时启动新任务；会话查询放在重启前的最后一次控制
查询以缩短竞争窗口。`SAIAI_SKIP_START=1` 同时跳过代理启动和 daemon 重启。

`doctor` / `doctor codex` 只查询现有 daemon，不启动、重启或刷新 token。
Unix 上 `daemon version` 失败且控制 socket 的符号链接目标已消失时：记录的 PID
仍存在则警告 daemon 可能仍在运行但不可达（直接运行 `codex` 可能报
`app server did not become ready`）；PID 已退出按未运行处理；PID 无法确认时给出
条件性警告。`init-codex` 的 daemon 刷新复用这一判断。
文件认证有效但后台 `account/read` 没有 ChatGPT 账户时，明确提示该状态可能导致
登录菜单，并给出 `codex app-server daemon restart` 与临时 `saiai codex` 指引。
这些检查不发送模型请求，也不能证明模型权限、生成或计费已通过。

回归入口为 `scripts/saiai-cli/test-codex-daemon.py`：使用精确的官方 Codex 0.162.1
独立 Linux 二进制、临时 home 和 loopback Gateway mock，先启动无认证 daemon，
再验证只读诊断、初始化刷新、普通 CLI 主界面和已加载会话保护。Linux CI 固定
官方资产 SHA-256；Windows/macOS CI 的 Rust 测试验证本机控制 socket 协议和
重启决策，不等于这两个平台已通过完整官方 daemon 生命周期/UI 验收。

### 现有 CLI、IDE 与 Desktop 启动边界

在已安装 Codex、但尚未生成 OAuth `auth.json` 的环境中，`saiai codex` 会在目标
`CODEX_HOME` 中创建一个仅供本地代理使用的 ChatGPT OAuth 形状占位文件，然后完成
正常配置迁移。占位 token 不代表 provider 凭证，只有本地代理正在运行且由 Gateway
替换认证时才有意义；绕过本地代理会失败。该行为让首次启动不要求用户额外执行
官方登录流程。
占位状态使用 Codex 原生的 `auth_mode = "chatgptAuthTokens"`：它表示 token 由外部
宿主提供，不允许 Codex 将合成 refresh token 发往 OpenAI。占位状态包含一个无签名、
固定 SAIAI 虚拟声明的 ID token，使 VSCode app-server 的
`account/read` 能返回本地登录态；它不能通过 OpenAI 签名校验，也不能在绕过本地代理
时作为 provider 凭证。占位 refresh token 为空，`last_refresh` 仅用于保持 Codex
token 数据结构完整；禁止刷新由 auth mode 本身保证。Desktop 显示的账户邮箱是
 `saiai-local-proxy@example.invalid`，仅表示本地代理身份，不是用户的真实邮箱。

启动前会先完成只读预检，然后备份并清理主 `config.toml` 及 profile 配置中的
第三方 `base_url`、provider 覆盖，将根 provider 设置为内置 `openai`。不再保留
旧直连 provider 或其历史线程兼容别名。用户已有的真实
`auth_mode = "chatgpt"` OAuth `tokens` 原样保留；
SAIAI 创建或升级的占位状态使用 `auth_mode = "chatgptAuthTokens"`。第一阶段把
`OPENAI_API_KEY` 置为空值，API-key-only 登录会被拒绝。所有备份都写在原目录下，
命名为 `.bak-<timestamp>`。

启动器优先解析 PATH 中的原生 Codex。Linux 额外识别官方安装器默认的
`~/.local/bin/codex`，即使当前 shell 尚未重新加载 profile；Windows 同时识别原生
`codex.exe` 和 npm 的 `codex.cmd` 布局，npm 情况直接以 `node.exe` 运行官方
JavaScript launcher，避免 Rust `Command` 无法直接执行 `.cmd`。

本地代理对 `api.openai.com:443` 终止 TLS 后，将 `/v1/responses` 和 `/v1/models`
的 HTTP 与 WebSocket 请求转发到 Gateway。Codex 原始方法、路径、query、JSON body、
WebSocket 帧、User-Agent、`originator`、session/thread/request id 等头保持不变；
WS 应用头的同名多值按原顺序保留，不用后一个值覆盖前一个值。WS 与 HTTP
采用相同的 Gateway 鉴权边界，移除入站 Cookie 并替换 Authorization；连接与
长度等逐跳字段由各段传输处理。WS 上游未启用压缩 codec，因此不透传
`Sec-WebSocket-Extensions`。101 返回中的安全应用头和同名多值也原样保留，
握手 accept/framing 由本地连接重建，Cookie/鉴权等敏感返回头不回传。
请求中的 `Connection` 指定的逐跳头在本地代理这一跳移除，避免丢弃
`Connection` 后把对应的头误当作应用头继续发送。HTTP/WS 均覆盖此边界。
这些规则用合成凭据、本地 WS 握手及 Server 的可选官方二进制逐跳测试验证。
代理发往 Gateway 时的 `Authorization` 使用 SAIAI Key。代理仍只监听 loopback，
用户 shell 和系统环境不变。

Desktop 可能使用 `chatgpt.com`、`chat.openai.com` 或 `ab.chatgpt.com` 的
`/backend-api/codex/*`，而不是 `api.openai.com/v1/*`。代理将这些 managed host 的 Responses/models
路径映射到 Gateway 的 `/v1/*` ingress；业务 body 和客户端身份 header 仍保持。
Desktop/app-server 的 CA 信任必须独立验证，不能仅凭 CLI 的
`CODEX_CA_CERTIFICATE` child 环境变量推断。Linux ChatGPT Desktop 26.901.51231 /
Codex app-server 0.153.4 已实测：用户 NSS 导入后账户控制面从 CA 错误恢复。Desktop
还会向 `ab.chatgpt.com/v1/initialize` 发送 Statsig beta-eligibility 请求；它不是
Gateway 的 OpenAI `/v1/initialize`（包括 SDK 的 `se=1` 编码请求） 契约，也不是模型流量。本地代理只对精确的
`POST /v1/initialize` 返回版本化的本地 Statsig bootstrap，并在
`/backend-api/wham/statsig/bootstrap` 返回同一 payload。该 payload 启用 Codex
已内置消息包所需的 `72216192.enable_i18n`，以及默认开启、可关闭的浏览器与电脑操控
gate（见“Desktop 浏览器与电脑操控”），不启用其他 hosted experiment，不携带
SAIAI Key，也不把合成账户、Cookie 或请求体发往 Statsig/Gateway；非 POST 和超过
1 MiB 的请求会被拒绝。账户 sidecar 同时覆盖带 `/backend-api` 前缀和新版 Electron
直接请求的 `/accounts/optimized/check`、`/wham/accounts/check` 与
`/wham/statsig/bootstrap`；账户条目返回
`workspace_backend_origin=NO_CONSTRAINT` 和
`account_routing_override=NO_CONSTRAINT`，满足 Codex app-server 0.155+ 的工作区路由
发现合同，同时保留当前有效 ChatGPT origin，不施加区域路由。新版 Desktop 的
`/backend-api/accounts/check/v4-2023-04-27` 必须返回版本化账户集合，不能用
HTTP 200 加空对象代替：Renderer 会读取 `account_ordering.map`，形状错误时仍会
出现 “ChatGPT hit a snag”。Desktop 26.930 的完整成员信息解析还要求
`account_id`、`account_user_id`、`account_user_role`、`structure`、`plan_type`
和布尔型 `is_zdr`；本地响应须与已有 wham 的个人账户角色和隐私标记一致。
不得把
成功的账户查询或目录加载宣称为完整 Desktop 模型支持；未做模型请求的验证前，
`saiai desktop codex` 仍是受支持的隔离回退路径。

Client 候选包发布前可运行
`scripts/saiai-cli/probe-installed-codex-desktop.py`。它在 Windows/macOS 测试机上
复制已安装官方 Desktop 随附的 app-server 到临时目录，以隔离的
`HOME`/`CODEX_HOME`/`SAIAI_HOME`、临时 CA、合成登录和 loopback Gateway 验证
`initialize`、`getAuthStatus` 与 `account/read`。探针不启动 turn，不发送模型请求，也不改写用户现有
Codex/SAIAI 配置；结果只保留版本、二进制哈希和脱敏控制面状态。它不运行
Electron Renderer，不能证明主窗口正常。候选包还须在目标 Windows 用户的交互式
会话中启动已安装的官方 Desktop，确认主窗口加载、无 Renderer 异常；同时记录实际
AppX 包版本、候选二进制哈希和脱敏结果。不要用 SSH Session 0 截图、成功的
`/v1/models` 或 `account/read` 代替这一步。系统升级可能直接删除旧 AppX 包，
先确认可恢复路径，不要假设本机仍能回退旧版。

当前 launcher 只覆盖由它直接启动的 Codex CLI 子进程。Codex Desktop 和 VSCode
扩展不是该子进程，不能因为共享 `CODEX_HOME` 就推断它们已继承代理/CA 环境。
Linux、macOS 和 Windows Desktop 现在有独立的 `saiai desktop codex` 启动路径。
Linux、macOS 和显式 `SAIAI_DESKTOP_BIN` 的普通可执行文件使用隔离的
`CODEX_HOME`/user-data 和进程级代理/CA。对于官方 macOS `com.openai.codex` bundle，
launcher 先以隔离 home、loopback 代理和当前 SAIAI 叶证书的 SPKI pin 启动 bundle
executable，再用 `codex://threads/new` 激活窗口；pin 仅适用于该子进程，不会修改
Keychain、系统代理或系统环境。Windows `OpenAI.Codex_*!App` 必须通过 AppX broker
激活，直接运行 WindowsApps 中的主程序会失去包身份。Windows launcher 将当前
workspace 的 `codex://threads/new` URL、loopback proxy 以及 SPKI pin 作为激活参数
传入。Windows 商店版使用包默认 Electron user-data；通知回复等系统再次激活不会携带
SAIAI 的启动参数，必须复用同一数据目录和已有的代理进程，否则会另起未代理的窗口并
把本地占位令牌送到 ChatGPT，得到 401。broker 不继承 launcher 的子进程环境，因此 Windows
商店版使用当前用户的标准 Codex profile；启动前要求该 profile 的受管 `.env` 与当前
代理和 CA 一致，不能保证自定义 `CODEX_HOME` 或子进程时区覆盖。Linux、macOS 与
普通可执行文件仍使用隔离 Codex profile：从普通 profile 复制真实 OAuth 前检查
可解析 JWT 的 `exp`；已过期的 access token 不复制，也不触发 refresh，而在隔离
profile 中使用外部 `chatgptAuthTokens` 占位状态。普通 profile 的原始凭据文件保持不变。
Windows 正常启动不修改 HKCU 系统代理、Windows 系统环境或
`CurrentUser\Root`；若检测到旧版本遗留的 proxy lease，只按 marker 所有权恢复旧值、
删除该 lease 安装的证书并移除 marker。
Linux 隔离启动器改写子进程 `HOME` 以避免复用正常 Codex state。若当前 X11 会话未
导出 `XAUTHORITY`，它仅把调用用户现有且可读的 `~/.Xauthority` 路径传给该子进程；
不会复制、修改或写入该文件。这样 Electron 仍可连接已有 X server，而隔离 home、
Codex state 和 user-data 保持独立。

Desktop 启动入口只接受 `saiai desktop codex`。官方应用的壳层显示“ChatGPT”；
已定义原生 Chat 路由与本地身份控制面见“当前 Desktop 和编辑器边界”。完整侧栏、
账号权益、偏好和插件功能不能从启动入口名称或普通 Chat 生成通过推断。Desktop 26.924 的通知页会对 `/notifications/settings` 的返回值直接调用
`settings.map()`；通用 `200 {}` 会使 Renderer 显示“ChatGPT hit a snag”，HTTP 501
则令页面持续加载重试。本地代理对该精确路径（含 `/backend-api` 前缀）的 GET 返回
`{"settings":[]}`，表示本地身份没有托管 ChatGPT 通知类别；修改请求仍返回 501，
不会伪造或接受通知偏好。`saiai desktop chatgpt`、Claude 和 Gemini target 都会明确拒绝。Codex
启动器一律用 `codex://threads/new` 激活，并把模型目录、Responses HTTP/WS 与登录
控制面作为独立验证面。后续产品接入必须实现独立 adapter，描述可执行文件发现、认证/
配置目录、profile/onboarding、TLS/代理继承、模型目录和 UI readiness；这些差异不应
继续堆进一个 OpenAI 专用 launcher 分支。代理进程、CA、profile 生命周期、日志和
doctor 检查属于共享 Desktop runtime。

普通 Chat 转发配置的历史隔离实验开关为 `SAIAI_CHATGPT_CHAT_PASSTHROUGH=1`；
当前配置默认启用已定义路由。其 allowlist 包括
`/backend-api/models`，映射到 Gateway 的 `/chatgpt/backend-api/models`，保留原始
query 并透传原生目录内容。它与 Codex `/backend-api/codex/models` 是不同协议，
不得互换或从 Codex 目录合成普通 Chat 选项。该实验路径需要可调度的 OpenAI OAuth
账号；只有 API-key 账号时应明确失败且不占用其并发槽。这个精确目录修复不表示
普通 Chat 的全部界面、账号能力与图片工具已经完成验收。

macOS 会校验 bundle identifier、OpenAI Team ID `2DC432GLL2` 和 codesign，并在
激活前先请求应用正常退出，必要时才终止该 bundle 内的旧进程；进程退出后等待
LaunchServices 稳定，并用 `open -n -a` 有界重试，避免紧接退出发生 `-600`。
Windows 通过稳定的 StartApps AppID、AppX InstallLocation、Store 发布者及实际
签名识别包。开发中的 packaged 启动路径不再强制停止现有 Desktop：先检查同一
用户/交互会话的真实窗口、PID/启动时间、签名包版本、标准 `.codex`、本地代理、
CA 摘要和进程启动 SPKI 参数，再与受管启动记录及运行代理的公开 SPKI 绑定核对。
匹配则复用；未知、隐藏、旧版本、证书变化或记录不完整的实例要求用户正常
`File > Quit` 后重试，不静默重启、收养或改写其配置。正在运行但代理不可用时
也不会自动重启代理来重新绑定该窗口。
锁和不含 Key/OAuth 凭据的 schema-1 实例记录位于 Windows Known Folder 的
`LocalAppData/SAIAI/desktop-runtime`，对当前用户限制 ACL，所有 `SAIAI_HOME`
共用此锁。缺失的 runtime 目录在创建时显式指定当前用户 SID 和不继承的私有 ACL，
避免管理员令牌的默认组所有者导致冷启动误拒绝；既有外来所有者和 reparse point
仍拒绝，不能把管理员组成员资格当成实例所有权。ACL 写入使用 .NET 的
`Directory.SetAccessControl`，只更新受管所有者和访问规则，不使用会要求
`SeSecurityPrivilege` 的 PowerShell `Set-Acl`；普通权限终端不需要提权。
目录权限初始化失败独立报告，不再误报为运行中 Desktop 的实例复用拒绝。
其 Windows PowerShell 子进程独立初始化 `PSModulePath`，不继承调用方 PowerShell 7
的模块搜索路径；这不修改父进程或 Windows 系统环境。
只在确认冷启动窗口后写入记录；
复用不重写记录或用户历史。冷启动仍通过 `codex://threads/new` 打开当前 workspace；
已验证的实例复用只发送相同的 proxy/SPKI 激活参数，不再次发送新建对话链接，以保留
当前页面并避免重复排队的文件夹信任弹窗。不自动信任文件夹，用户仍自行取消或确认。
Windows
激活返回的临时 broker PID 不作为成功依据，成功要求真实签名窗口及其启动身份
保持一致。该改动尚未发布，替代激活实验通过不等于新客户端已完成原生验收；
仍需新候选的冷启动/复用/未知实例无副作用、实际通知/协议路由与原历史回归。
macOS 经 LaunchServices、Windows 冷启动经包 AppID 激活打开当前 workspace，并确认主程序
实际出现，不能把内部 launcher stub 的零退出码当作 UI 启动成功。它们不修改系统代理、
Keychain、Windows 用户根证书或系统环境。

`saiai desktop` 的 Linux/macOS/普通可执行文件会把现有 OAuth `auth.json` 复制到 SAIAI
管理的隔离 `CODEX_HOME`，为 Electron/NSS 创建独立 CA 数据库（Linux），并在隔离的
`.codex-global-state.json` 中标记首次项目引导已完成。macOS 不会从 Linux NSS 推导
Keychain 行为，也不会静默安装用户信任根：2026-09-15 在 macOS 15.3.1 / ChatGPT Desktop
26.908.70816 的现场验证中，非交互 `security add-trusted-cert` 被 macOS 以“需要用户交互”
拒绝；没有该信任根的 direct `open -a ChatGPT` 在 15 秒启动观测中未到达 Codex 模型目录。相同环境的
`saiai desktop codex` 以进程级 SPKI pin 启动后到达了模型目录（未发送模型请求）。因此 direct
官方 App 仅在用户已明确授权登录 Keychain 信任 SAIAI CA 时才可能成立，且仍需按版本现场验证；
否则支持的无弹窗路径是 `saiai desktop codex`。没有可用 OAuth/占位 `auth.json` 时 launcher
会明确报错。

`init-codex` 和 `saiai desktop codex` 都会幂等设置 Desktop 私有状态
`composer-permission-mode-visibility=true`，避免旧 Windows profile 隐藏可用权限模式；
该状态只控制 selector 可见性，不选择模式、不修改 approval/sandbox，也不授予 Full
Access。修改既有 Desktop state 前会备份，其他 atom 和用户状态保持不变。

普通 Chat 已定义的转发路径与 Gateway 合同独立演进；历史“仅未发布研究”分类
已不适用于这些路径。入口仍拒绝 `saiai desktop chatgpt`。账户、历史、偏好、模型、
上传、资产、计费和多账户亲和性仍是独立验收面，不能与 Codex Desktop 共用
“已支持”结论；真实上游拒绝不能由 UI 或本地协议 mock 成功覆盖。

Claude `init` 默认写入 Claude 配置的代理和 `NODE_EXTRA_CA_CERTS`；`init-codex`
默认配置 Codex 扩展的 app-server 环境。编辑器整体代理需要显式选择
`--configure-vscode-editor`，或执行独立的 `saiai vscode`。这些入口不新增隔离
用户目录。`saiai vscode` 可在无需再次传入 Gateway/Key 时刷新 Codex 与编辑器配置，
不是普通 Claude 初始化的必选步骤。`init-codex` 与 `saiai vscode` 复用 OAuth
占位、第三方 provider/base URL 清理和备份逻辑，在 `CODEX_HOME/.env` 中写入当前
loopback HTTP(S) proxy、`NO_PROXY` 和
`SSL_CERT_FILE`，并按同一平台规则在 Codex 配置中写入
`features.respect_system_proxy = false`（所有平台）；它不
修改 shell 或系统环境变量，也不写第三方 `base_url`。官方扩展的 Codex app-server
会读取 `.env` 中的标准代理和 `SSL_CERT_FILE`，但扩展宿主自己的 Node HTTP 请求
不会因此继承该文件。实测 Codex 0.153.4 从 `.env` 读取
代理和 `SSL_CERT_FILE` 后，HTTP 与 WebSocket 均到达隔离本地代理；仅把
`CODEX_CA_CERTIFICATE` 写入 `.env` 则不足以建立信任，因此 IDE 路径固定使用标准
TLS 变量，CLI 子进程路径继续使用 `CODEX_CA_CERTIFICATE`。

显式选择编辑器整体配置后，检查已有标准 VSCode、portable 与 VSCode Server 用户设置目录。
Windows 运行时定位兼容传统安装目录及官方 `bin/code.cmd` 指向的版本化资源目录；
读取的是当前 launcher 的版本，不猜测残留版本或执行该批处理文件。
没有发现目录时不创建一个新的编辑器 profile，也不影响 Codex CLI 初始化。在写入
编辑器配置前，用已安装编辑器的 Node runtime 和 `@vscode/proxy-agent` 检查当前
SAIAI CA 是否被其证书加载器识别；该检查不启动 GUI、不改信任库、不读取 OAuth，
也不发送网络或模型请求。检查失败时不改 VSCode 设置，并明确报告编辑器配置未完成；
CLI 已完成的初始化保持可用。Linux NSS 的 Desktop 信任不能证明 Node 证书加载器
已信任 CA，不能绕过这项检查。自定义安装路径、未知证书加载器和新版变化应失败关闭，
不能通过 `http.proxyStrictSSL=false` 或 `NODE_TLS_REJECT_UNAUTHORIZED=0` 解决。

检查通过后，在原有 `settings.json` 中设置 `http.proxy`、`http.proxySupport=override`、
`http.fetchAdditionalSupport=true`、`http.systemCertificates=true`、
`http.systemCertificatesNode=false` 和 `http.proxyStrictSSL=true`。
缺失或空的 `http.noProxy` 会补为 localhost、本机 loopback 和 `.local`，避免扩展宿主
继承全局 `NO_PROXY=*` 而绕过已配置的代理；已有非空且不排除 Codex 的列表保持不变。
这使用编辑器原生机制覆盖扩展宿主控制面请求，不改官方扩展代码、shell 环境或系统代理。
原有 JSONC 注释、尾逗号、其他设置和历史目录保持不变；变更先备份，重复初始化无变更
时不重新写入。代理端口变化仅更新 SAIAI 注释标记仍与当前值一致的受管配置；已有不同的
显式代理、用户改过的受管代理、禁用 TLS 校验、排除 ChatGPT 的 `http.noProxy`、重复键、
无效 JSONC 和 symlink 设置均不被强行覆盖。多个配置文件在写入前统一预检。

这是 **VSCode 整体**的代理设置，不是仅限 Codex 的扩展设置；其他扩展会共享该路由。
SAIAI 现有非托管 HTTPS CONNECT 行为仍是直连隧道，不能据此宣称保留了用户原有上游
代理或所有扩展的网络语义。初始化输出必须披露影响范围；不能静默替换另一个显式代理。
初始化后要求完整退出并重新打开编辑器，窗口 reload 不能代替启动期环境与证书缓存刷新。
`doctor codex` 只读检查编辑器配置和同一证书加载器，不把这些检查当作真实 UI、MCP、
历史或模型请求的验收。

VSCode 1.140.0 / Codex 扩展 26.5930.51102 / app-server 0.160.0 的 macOS 原生
Node runtime 已验证本地控制面读取：加载器的传统模式识别安装 CA，经过本地代理的
账户检查和任务列表返回 200。该环境的 Node system-certificates 模式没有识别同一 CA，
因此固定使用已验证的传统加载器；不意味着更改系统信任，也不意味着所有版本完全兼容。
这仍是网络机制验证，不是完整 VSCode Webview 对照；默认流程候选在原生界面、历史、
MCP、其他扩展和 Linux/Windows 证书信任闭环完成前不得宣称全部验收或发布。

当前验证覆盖 Linux 官方扩展/app-server 的进程、OAuth 文件、HTTP(S) proxy、CA
信任和 WebSocket 握手路径。macOS runner 覆盖 LaunchAgent、Info.plist executable
解析和普通 Desktop 子进程合同；真实签名 `Codex.app` 的协议激活、TLS、登录控制面
和模型请求仍必须在隔离测试 Gateway 上实测。Windows runner 验证原生编译、普通
Desktop 子进程合同和 updater；真实 `OpenAI.Codex_*!App` 的协议激活、`.env`
加载、TLS、登录控制面和模型流量同样需要现场闭环。

Windows wrapper 替换已安装客户端时，先让客户端用 `/T /F` 停止其 PID 文件指向的
后台进程树，并等待该 PID 消失，再在安装目录内用原子 `File.Replace` 替换可执行
文件。目标存在时不使用 `Move-Item -Force`；替换失败时保留旧文件，并仅在更新前
确实运行过后台代理时尝试恢复它。

## 更新短路径

三个 wrapper 以 `manifest.json` 为版本权威：

```text
installed hash == manifest hash
  -> 不下载二进制 -> 重新初始化 -> 刷新代理服务

installed hash != manifest hash
  -> 下载并校验 -> 原子替换二进制 -> 初始化并启动服务
```

`SAIAI_INSTALL_DIR` 按 `saiai uninstall` 的规则读取（内核 `env_dir_override` 与
`explicit_install_dir_ok`）：空值或只含空白等于未设置；其余值必须是绝对路径且没有 `..`
段（Windows 上按 Rust 的路径规则：`C:\x`、`\\server\share\x`、`\\?\...` 是绝对路径，
`C:x`、`\x`、`.\x`、`..\x` 不是）。三个 wrapper 在安装和 `uninstall` 时都先拒绝不符合的值
（退出码 2，下载、建目录、运行客户端之前），不会装到以后卸载不了的位置，也不会把这样的值交给
旧客户端去卸载。`setup.cmd` 调用 PowerShell 直接读取该环境变量来判断，cmd 不把它拼进
校验命令。`setup.sh` 在 C locale 下按字节判断，只有 ASCII 空白算空白：只含非 ASCII 空白
（NBSP、U+0085、U+2007、U+202F、U+3000 等）的值，内核当作未设置，`setup.sh` 当作相对路径
拒绝（更严，不会装到别处）；不随用户 locale 变化（如 EUC-JP 下的全角空格字节）。

Windows 上正在运行的 `saiai.exe` 不能覆盖自身。`saiai update` 因此启动独立
helper，在原进程退出后自动替换、保留带时间戳的备份并按需刷新服务；用户不应运行
`.saiai-update-*.exe` 临时文件。命令只报告 `staged`，下一次 `saiai --version` 才是
替换完成的确认。

manifest contract 为：

```json
{
  "manifest_schema": 1,
  "client_mode": "local-proxy",
  "configuration_schema_version": 1
}
```

wrapper、manifest 和六个平台二进制构成不可变 release bundle。Linux 二进制使用
静态 musl，避免旧发行版和树莓派上的 GLIBC 版本依赖。Gateway 只从当前激活目录
提供这一完整 bundle，默认下载源由可信公开 origin 动态渲染。

### 更新来源（内核 `UpdateSource`）

内核的品牌字段 `update.source` 决定 `<binary> update` 从哪里取更新：

- `GatewayChannel { channel_path }`（SAIAI，`saiai-cli`）：
  `<配置的 base_url>/<channel_path>/manifest.json` 和 `/<资产名>`。
  - 需要已初始化的配置。
  - 不跟随重定向。
  - manifest 返回 404 时，退回不校验 hash 的二进制下载。这是既有行为，保持不变。
- `Fixed { manifest_url, asset_url_template, hosts, distribution, signing_keys }`（第二发行版 AITP 计划使用）：
  - **URL 规则**：
    - 每次请求和每一跳重定向都必须是 HTTPS、默认端口，主机与 `hosts` 精确匹配，且不含 userinfo 和 fragment；
    - 只跟随 301/302/303/307/308，最多 5 跳，相对 Location 按当前 URL 解析；
    - 每一跳按目标 URL 重新选择上游路由，代理不可用时不直连；
    - 整条链设总超时。
  - **TLS 信任**：与访问网关相同，即系统证书库、企业 CA、`SSL_CERT_FILE/DIR`，并排除本安装的 CA。
  - **manifest 必须存在**：大小上限 1 MiB；版本必须是严格的 `X.Y.Z`；资产必须带 sha256（64 位小写十六进制）和 size（1–64 MiB）。
  - **manifest 必须签名**（`kernel/src/update_signature.rs`，格式与维护者操作见下文"AITP 更新签名"）：
    - 签名文件是 `<manifest_url>.minisig`（品牌校验要求 `manifest_url` 不带 query），与 manifest 同样的主机白名单、重定向和 HTTPS 规则，大小上限 4 KiB，独立 30 s；
    - 下载 manifest 后先取签名、对 manifest 的**精确字节**验签，验签通过之前不解析 manifest 的任何字段，更不请求资产、不写候选、不执行候选；
    - 缺签名（404）、签名文件格式不对、未知 key id、该 key id 对应的公钥验不过、trusted comment 的签名验不过，一律报错停止，不回退到无签名更新；
    - 信任的公钥来自品牌 `signing_keys`（至少一把；key id 和公钥都不得重复；品牌安装时校验），任一把签的都接受（主钥或恢复钥），只用签名里 key id 指向的那把验证；
    - 验签后 manifest 必须恰好有 `manifest_schema`（整数 1）、`distribution`（等于品牌的 `distribution`，防止把别的发行版签过的 manifest 拿来重放）、`version`、`assets` 四个字段，重复字段、重复资产名、未知字段都拒绝。
  - **一个版本只有一种内容**：远端版本与本程序相同但 sha256 不同时报错，不安装（之前是"刷新"）；远端版本更低时提示已是最新、不安装；相同版本相同 hash 时不下载。不防"冻结"：攻击者能重放旧的已签 manifest，让客户端停在当前版本，但不能让它装旧版本。
  - **资产 URL**：用 manifest 中的版本填入模板，避免 latest 在两次请求之间切换。按 size 流式读取，长度和 sha256 必须一致。
  - **时间预算**：代理发现（如 macOS `scutil --proxy`）30 s，manifest 链 30 s，资产链 300 s，各自独立计时；超时后遗留的阻塞任务不会拖住命令退出。
  - **候选二进制**：
    - 以新文件方式写入，写入失败即删除；
    - `--version` 探测在候选成功启动后限时 15 s（这是探测期限，不是整个更新的硬性总时限），输出上限 4 KiB；超时、输出超限，或打印后仍不退出时失败，同时删除候选；
    - 候选及其后代在独立的进程组（Unix，`process_group(0)`）或 Job Object（Windows，`KILL_ON_JOB_CLOSE`，候选以挂起方式启动、放入 Job 后才恢复）中运行。无论成功失败，探测结束时都终止整个进程组/Job，再回收候选（最多 2 s 确认；Windows 还要等到 Job 内没有进程）。Unix 在终止进程组之前不回收候选（`waitid` + `WNOWAIT`），保证进程组号不会被复用；
    - 候选退出后输出仍被占用（后代占着 stdout）时，1 s 后即失败，不再等到截止时间；
    - 有意脱离进程组的后代（`setsid`/`setpgid`）在 Unix 上不受控，属已知边界；
    - 输出必须恰好是 `<binary> X.Y.Z`；
    - 不替换时删除候选（Windows 上对短暂占用重试最多 5 s）；删除失败会写进错误信息（"已是最新"时打印 WARN），不再静默忽略。
  - **并发**（安装目录锁，仅 `Fixed` 来源的品牌；SAIAI 的 `GatewayChannel` 更新和卸载保持原样、不加锁）：同一安装目录上，更新、`uninstall` 和 Windows 替换助手互斥，拿不到锁立即失败，不等待。
    - Unix 锁安装目录本身（flock，只对本地文件系统可靠，NFS 等网络文件系统不保证），不产生文件。
    - Windows 有两个锁文件，都以不共享方式打开：`<candidate_prefix>lock`（主锁）和 `<candidate_prefix>helper-lock`（助手锁）。更新和卸载都要同时拿到两把锁；助手锁被占时提示"上一次更新仍在安装"。
    - Windows 交接：更新命令启动替换助手前放开助手锁；助手脚本第一步拿助手锁（最多重试 60 s），一直持有到脚本退出。更新命令在看到助手已持有助手锁之后才退出并释放主锁，因此更新命令退出与助手开始工作之间没有空档。60 s 内没等到时，更新命令结束助手（此时助手还在等更新命令退出，尚未改动任何东西），把状态写为失败、删除候选，报错退出。
    - 候选写入失败时的删除错误同样会报告。
    - 已知、未处理：`uninstall` 内部的 PowerShell 调用超时只结束直接子进程（既有行为，与 SAIAI 共用，另行处理）。
    - `uninstall` 在确认之后、执行任何修改之前锁住计划中要删除程序文件的每个安装目录（与计划中列出的锁文件一致）；拿不到锁时报错，配置、服务和程序文件都未改动。此时可能已经生成两类文件：安装目录里的锁文件（下次卸载会识别并删除）；Windows 卸载用的临时副本（在系统临时目录，靠本次退出时安排的延迟清理删除，下次卸载不会处理它）。
    - 互斥范围：程序文件（含主程序）的删除/替换与更新互斥。Windows 上每个目录的锁文件排在该目录程序文件之后删除，删除前只释放该目录的锁；此后的锁文件删除、空目录删除和 PATH 清理不在锁内。这部分与另一次更新或卸载并发时是安全的：锁文件被对方占用时保留并提示稍后重跑（不算失败、不阻止后续步骤）；空目录删除时目录已被删除记为已不存在，变为非空记为保留（检查与删除之间的变化也按此处理）。PATH 清理沿用原有的“值已变化则不改”检查，两个卸载同时改 PATH 时后者可能报告 PATH 已变化，这是既有行为。锁文件本身要被删除，所以无法把锁持有到最后；放到卸载不删的位置又会留下残留。
  - **不依赖 init**：没有配置时走默认 system 路由，信任系统证书库，此时没有安装 CA 需要排除；配置存在但读不出来时报错，不静默回退。仍受环境选择器约束：同时继承非默认的 `CLAUDE_CONFIG_DIR` 和 `CODEX_HOME` 时，须显式选择环境。
  - **manifest 404**：明确报错"manifest 不可用，可能尚未发布"，不做无校验下载。
  - `latest` 在 manifest 与签名两次请求之间切换到新版本时，签名对不上，本次更新报错，重跑即可（不会退回无签名）。

### 第二发行版 AITP（计划）

AITP 是公开内核（`tools/saiai-cli/kernel/`）自带的通用发行版：
`kernel/src/bin/aitp/`（`main.rs` 入口，`brand.rs` 品牌取值并逐字冻结），
`NoGatewayExtension`，用户用 `aitp init --base-url … --api-key …` 自行配置任意
中转网关，从 GitHub Releases（`2742zdz/AITP`）通过 `Fixed` 来源更新。版本号即
`kernel/Cargo.toml` 的包版本。没有托管的安装脚本，`windows_setup_command` 为空，
提示中改用 `release_page`。SAIAI 发布构建（`-p saiai --bin saiai`）不包含 AITP
数据，`verify-release.py --artifact` 对构建产物逐个检查。

**内核 0.2 的可选功能与 SAIAI**（自 0.2.1 起；历史演进见下文"内核 0.3 与 SAIAI"与"内核 0.4 与 SAIAI"，当前子模块钉在 `67bf50753c3b546f3a2b1195934d410fc4bde55b`）：

- 多服务商与本机密钥（provider profiles）只在入口用 `run_with(…, Features::provider_profiles())`
  打开时生效，且内核拒绝给带 Gateway 扩展的发行版打开。AITP 打开：Claude 服务商存在
  `providers.json`，`init` 往 Claude 设置的 `CLAUDE_CODE_OAUTH_TOKEN` 写随机本机密钥
  （`aitp-local-…`），代理通常只接受这个密钥（另有旧版迁移授权和 `rotate-secret` 后 30 秒
  宽限）并换成所选服务商的 Key；另有 `provider`/`profile`/
  `rotate-secret` 命令和模型映射。SAIAI 用 `proxy_cli::run`（不开），这些命令不存在
  （`Unknown command`），`init` 仍把 SAIAI Key 写进 Claude 设置（与 0.1.x 相同）。
- 本地管理页（`aitp ui`）是内核的 Cargo feature `ui`，默认开启。SAIAI 以
  `default-features = false` 依赖内核，程序里没有 `ui` 命令，也不含页面字节。Cargo 会在同一次
  构建中合并各包的 feature：带上内核包（`--workspace`）构建时 `ui` 会被重新打开，因此
  workspace 的 `default-members` 只有 SAIAI 程序，所有发布产物和交给验证脚本的 `saiai`
  都单独用 `-p saiai` 构建。注意 `--workspace` 测试里的 SAIAI 集成测试
  （`saiai_brand_contract.rs` 经 `CARGO_BIN_EXE_saiai`）运行的是带 `ui` 的 debug `saiai`；
  不带 `ui` 的程序由 `-p saiai` 测试覆盖：日常 CI 的 Linux（`client-linux`）、Windows、macOS
  任务各跑一次 `cargo test -p saiai`。
  `check-no-management-page.py` 检查六个发布目标的 `cargo tree -p saiai` 中 `proxy-cli` 不带
  `ui`/`default`（以单独的 `-p proxy-cli` 带 `ui` 作对照），检查构建出的程序不含页面标记
  （以 workspace 测试构建出的 `aitp` 含标记作对照）、`saiai ui` 返回 `Unknown command`
  （交叉构建的 Windows ARM64 只查字节）；
  `verify-release.py --artifact` 对六个产物同样检查页面标记，并检查两个 Windows 产物的 PE
  机器类型（x86_64 为 `0x8664`，aarch64 为 `0xAA64`）。内核的测试仍用 `--workspace`
  运行（含 `ui` 的测试）。
- 0.1.7 → 0.2.1 中 SAIAI（profiles 关、无 `ui`）可见的变化：`uninstall` 拒绝相对或含 `..`
  的 `SAIAI_INSTALL_DIR`（什么都不删）；HOME/USERPROFILE 被改到别处时，只删落在该 HOME
  内的隐式安装目录和运行中程序的目录；替换凭证的路径（Codex Replace/WebSocket、Desktop
  占位、受管主机明文请求）还会去掉客户端带的 `x-api-key`；OpenAI trace 按值脱敏，短值
  请求和超过 8 MiB 的正文只记长度与 SHA-256；Linux 自更新后服务改用替换后的安装路径
  启动（之前可能是 `(deleted)` 路径），程序文件不存在时给出新的错误提示。

**内核 0.3 与 SAIAI**（历史阶段曾钉在 AITP `a124bab` = v0.3.0 + #61；当前已升级至 `67bf50753c3b546f3a2b1195934d410fc4bde55b`，见下文"内核 0.4 与 SAIAI"）：

- 产品策略：内核 0.3 把散落的 provider profiles 判断收成一个产品策略（`product_policy.rs`）。
  SAIAI（profiles 关）是 `ClaudeRouting::Preserve`、`Cli::Single`、`PrivateFiles::Compatible`、
  `ServiceTopology::PerEnvironment`：仍是每个环境一个后台服务（systemd 单元 / LaunchAgent /
  Windows 后台进程），服务名、启动与停止方式与 1.1.62 相同。
- AITP 0.3 的"单一服务"（一个 supervisor 管所有环境、服务注册表、`aitp migrate`、
  `__check-replaced`、`__service-refresh`、`__migrate-probe`、单一服务的卸载计划与
  `[env=<id>]` 日志前缀）只在 `ServiceTopology::Single`（AITP）下可达；SAIAI 中这些命令
  是 `Unknown command`（`__migrate-probe` 自 #61 起）；已有日志行的格式和前缀不变（不出现
  `[env=<id>]`；#44 另加了新的拒绝诊断，见下），Windows 自更新替换助手脚本逐字节等于
  0.2.1（#61）。`saiai_source_contract` 钉住了这些分支的入口条件
  （`update_service_state` 在非单一服务时返回 `None`、`finalize_update_in` 的助手 home 为
  `app_config_dir()`、`State::new` 不带受管集合）。
- 0.2.1 → 0.3.0 中 SAIAI 可见的变化（2026-12-15 决定接受，不回退）：
  - 凭证（AITP #44）：Claude Code 入口收到重复或混合的 `Authorization`/`x-api-key`、
    非 Bearer 的 `Authorization`，或另一程序的本机密钥时，本地直接回 401，不转发。形如
    本机密钥的值（`aitp-local-…`、`saiai-local-…`）永不作为 Key 转发：`init`/`init-codex`
    拒绝写入；旧版本已保存的这种 Key 只让对应路由的请求被拒绝（提示修复方法），其他路由
    照常，`doctor` 报告。
  - 目录权限（AITP #45）：经 `create_state_dir` 新建的目录（程序根目录、`environments/`、
    各环境目录、Claude 配置目录及其缺失的上级，`init` 等写状态时创建）只允许当前用户访问：
    Unix 0700；Windows 1709 及以后尽力而为，先用仅所有者、受保护且可继承的 DACL 创建并回读
    确认，做不到（无文件权限的盘、`CreateDirectoryW` 拒绝的路径等）时其余部分按原来的
    `create_dir_all` 创建；更早的 Windows 与之前相同。已有目录一律不收紧。服务锁目录
    （Linux `acquire_linux_service_lock_at`、Windows `lock_windows_service_at`）、后台服务
    启动时的 home（`start_linux_background_proxy`/`start_windows_background_proxy`）和
    Windows 日志跟随目录（`register_windows_log_follower`）仍用普通 `create_dir_all`（既有行为）。
  - `config.json` 属于另一个账户（AITP #45）：SAIAI 是 `PrivateFiles::Compatible`，能打开的
    外账户 `config.json` 照常读取，不会因此被拒绝；只有打开时被拒（PermissionDenied）且能确认
    是另一个所有者时，在错误里加一行说明所有者、可能原因和修复方法（`app_config.rs`
    `read_config_text`；`init` 备份 `config.json` 被拒时同样处理）。
  - Windows 后台启动（AITP #60）：尽力而为——分离启动后台服务/worker 之前，清除本进程三个
    标准句柄的继承标志（`windows_background.rs` `keep_std_handles_from_children`）；worker
    的标准输入/输出/错误显式为 null 或服务日志。调用方传入的其他可继承句柄无法排除。

**内核 0.4 与 SAIAI（Antigravity Gateway 模式）**（子模块钉在 AITP `06febcbcd0e5804d967645d673810556f275e305` = v0.5.0 + #70/#71/#72/#73）：

- 产品策略不变：SAIAI 保持 `Cli::Single`、`ServiceTopology::PerEnvironment`、
  `PrivateFiles::Compatible`、`ClaudeRouting::Preserve` 与 `SaiaiGateway`（不启用 AITP `ui`、
  `provider_profiles`、`ServiceTopology::Single` 或 Antigravity Broker 模式）。
- 存储与运行布局：
  - 独立 Antigravity 模式下，默认环境 `~/.saiai/config.json` 仍保持 `version: 2`，
    `base_url` 与 `api_key` 为空；Antigravity Gateway 配置存储在 `~/.saiai/agy-gateway.json`，
    模式与世代标记在 `~/.saiai/agy-listener.json`，独立 loopback 监听地址在
    `~/.saiai/agy-endpoint.json`，shim 位于 `~/.saiai/shims/agy`（Windows 为 `agy.exe` +
    `agy-shim.json`）。
  - 外部 Antigravity 凭据文件 `~/.gemini/antigravity-cli/antigravity-oauth-token-unified`
    （及同目录 `-session` 标记）由官方 `agy`、AITP 与 SAIAI **全局共享**：不同的
    `SAIAI_HOME`/`AITP_HOME` 不能同时维护两套独立的外部登录；`--replace` 会显式覆盖已有的
    原生 Google 登录或其他安装的占位符。
  - 专用 Antigravity 监听器拦截 `daily-cloudcode-pa.googleapis.com:443`，仅将白名单内的
    `/v1internal:*` RPC（`streamGenerateContent?alt=sse`、`loadCodeAssist`、
    `fetchAvailableModels`、`fetchAdminControls`、`listExperiments`、
    `retrieveUserQuotaSummary`）重写并转发至 `/antigravity/v1internal:*`（其余路径按本地处理
    或拒绝），替换出站 `Authorization` 为 Antigravity Gateway Key；`SaiaiGateway` 在完成设备
    注册后按重写后的目标路径与 Key 签发 `x-saiai-client-proof`（同时剥离客户端伪造的同名请求
    头），首次注册完成前或签名不可用时仍允许无签名转发。
  - `GET /oauth2/v3/tokeninfo` 与 `GET /v1internal/buildWithGooglePlugins` 在 `EntryPoint::Agy` 下由本地代理直接处理：`tokeninfo` 以恒定时间校验占位 `access_token`（不记录 token）并返回授权的 6 个消费端 scope，`buildWithGooglePlugins` 校验 Bearer 后返回 `200 {}`；其余未知 Cloud Code RPC 仍返回 `501`，遥测主机仍返回 `403`。
- VS Code 扩展与 Desktop App 集成：
  - 支持官方 VS Code Antigravity 扩展（`Google.google-antigravity`）：在 `~/.gemini/bin/agy(.exe)` 安装受管 shim（保留/领养并在登出或卸载时恢复原有官方二进制），同步写入 `~/.gemini/jetski-standalone-oauth-token-unified` 及必须为空的 `-session` 文件，并在 VS Code `settings.json` 中写入受管的 `antigravity.releaseBaseUrl` 更新保护（不改动 VS Code `http.proxy`）。
  - 支持 Antigravity Desktop App：提供 `saiai desktop antigravity`（别名 `saiai desktop agy`）与 `saiai doctor --desktop antigravity`，使用隔离目录 `<SAIAI_HOME>/desktop/antigravity/{home,user-data}`，注入确定性叶证书 SPKI pin、`AGY_CA_CERT` / `NODE_EXTRA_CA_CERTS` / `SSL_CERT_FILE`，并在 Unix 上设置 `SHELL=/bin/sh` 防止 Electron `loginShellEnv` 覆盖。
  - 官方 `agy` CLI 不存在时，仍允许仅面向 Desktop 的 `init-antigravity` 与 `doctor antigravity`。
- CLI 与包装脚本边界：
  - 支持 `init-antigravity`、`agy`、`agy status`、`agy logout`（仅停用 Antigravity Gateway
    模式；按独立/混合模式停止或重载服务）、`doctor antigravity`、`uninstall`（移除全部
    SAIAI 环境及 SAIAI 自有的 Antigravity 占位符与 shim，保留原生 Google 登录），以及
    `setup.sh`、`setup.ps1`、`setup.cmd` 对严格小写 `init-antigravity` 的包装支持（混写大小写
    在下载、停止服务或调用原生二进制之前直接拒绝且不回显参数）。
  - `Cli::Single` 不启用 Broker 模式，`agy login` 被直接拒绝；`init-antigravity`、`agy`、
    `doctor antigravity` 拒绝所有 `--environment` 选择器（含 `--environment default`）。
  - 独立 Antigravity 模式下 `saiai update` 从活动的 `agy-gateway.json` 解析
    `UpdateSource::GatewayChannel` 源站；若配置缺失或无效则明确报错退出，绝不拼接相对路径
    `/saiai-cli/manifest.json`。
  - Windows 在 `PrivateFiles::Compatible` 下执行 Antigravity 初始化与登出仍需 Windows 10
    1709+（build 16299+）。

实施顺序：

| 阶段 | 内容 |
|---|---|
| D1 | 更新来源抽象与 `Fixed` 实现 |
| D3 | `aitp` 二进制、品牌和黑盒测试（含 macOS launchd 实机加载） |
| D2 | 同机共存安全（保守方案） |
| D4 | AITP 仓库的发布工作流 |

硬性前置：

- **任何对外发布**（D4，以及向 `2742zdz/AITP` 的任何推送）须同时满足：
  - D2 已完成；
  - 用户明确批准；
  - 首次公开发布前完成 manifest 签名评估。（已完成并实现，见"AITP 更新签名"；维护者的真实主钥与恢复钥已填入品牌。）
- **D4 前必须完成的跟进**（独立复核登记）：
  - ~~候选探测只回收直接子进程~~：已完成，进程组/Job Object，删除错误会报告；Windows 原生测试覆盖后代占住 stdout 时按时结束、候选可删除（见上文"候选二进制"）。
  - ~~受控 HTTPS 的 Fixed 下载测试~~：已完成（`kernel/src/update_fixed_https_tests.rs`）。本地 TLS 服务用测试 CA 签发，只有测试自己的客户端信任它（`Egress::test_ca_pem`，仅测试构建存在），系统和进程的信任不变；覆盖跨主机重定向、主机白名单（含已签证书但不在白名单的主机、白名单内但证书不含的主机）、降级 HTTP、换端口、userinfo、重定向 5 跳上限、大小上限（声明长度/流式）和总时限，并验证系统根和另一张 CA 都握手失败、请求到不了 HTTP 层。
  - ~~真实 `aitp update` 的完整黑盒（不访问 GitHub）~~：已完成（`kernel/tests/aitp_cli.rs`）。真实 `aitp` 经 `AITP_UPSTREAM_PROXY` 连到本地代理，代理接下 CONNECT 后自己扮演 github.com / release-assets 主机。测试 CA 通过程序既有的生产入口 `SSL_CERT_FILE`（在系统根之外追加信任）注入，只设在这个子进程的环境里；这不是测试专属能力，单元测试用的 `Egress::test_ca_pem` 才是仅测试构建存在的字段。覆盖 manifest → 重定向资产 → sha256/size → 候选探测 → 替换（Windows 经替换助手，等到状态文件 `updated:`），旧程序留作备份、不留候选；manifest 版本与候选 `--version` 不一致时拒绝替换、原程序不变、候选删除。Linux 的候选是测试里手写的最小静态 ELF（debug 版程序超过 64 MiB 上限）；macOS/Windows 用程序副本加尾部填充。
  - ~~独立内核 CI 中"二进制不含其他发行版名字"的测试不得跳过~~（已完成）：`the_program_carries_no_other_distribution_name` 不再跳过，在任何构建目录下都检查。它只把本次构建可能嵌入的、含该名字的绝对路径（包目录、程序所在 target 目录、`CARGO_HOME`/`RUSTUP_HOME`/`HOME`/`USERPROFILE` 的各级祖先及其规范化形式）精确地排除，比较时不分大小写、`/` 与 `\` 等同、去掉 `\\?\` 前缀；其余任何出现都判失败，并要求程序含 `AITP local installation CA`。工作区 CI 的三个平台（路径含该名字）和独立内核 CI 都实际检查。已知边界：与某个构建路径逐字相同（或以它开头）的字面量会被当作构建路径放过。
  - ~~uninstall 与更新的互斥~~：已完成，含 Windows 替换助手（见上文"并发"）。
  - ~~AITP 发布构建对路径前缀做 remap，并核对产物不含构建目录名~~（已完成）：`kernel/scripts/build-release.sh` 用 `CARGO_ENCODED_RUSTFLAGS` 的 `--remap-path-prefix` 把 `HOME`、`RUSTUP_HOME`、`CARGO_HOME`、工作区和 target 目录映射到 `/aitp/{home,rustup,cargo,src,target}`，并向 `CFLAGS`/`CXXFLAGS`（及已设置的按目标区分的 C 标志变量）加 `-ffile-prefix-map`，构建 `--release --bin aitp`；目标（`--target`、`CARGO_BUILD_TARGET` 或宿主，只能一个）不是 Linux GNU 时拒绝，且总是显式传 `--target`（配置文件的 `build.target` 改不了它），产物在 `<target 目录>/<三元组>/release/aitp`，脚本把该路径输出到 stdout；因为 `CARGO_ENCODED_RUSTFLAGS` 会顶替配置文件里的 rustflags（如 Windows MSVC 的 `/Brepro`）。实测：Linux 发布构建原本只嵌入 `CARGO_HOME` 下的依赖源码路径（panic 位置）；AWS-LC 自己已映射其 C 源码路径，ring 不嵌入路径，C 标志是兜底。`verify-release.py --aitp-artifact PATH --build-dir DIR`（均可重复）要求 AITP 产物含全部 AITP 品牌标记、不含 SAIAI 名字（不分大小写），且不含构建目录及 `HOME`/`CARGO_HOME`/`RUSTUP_HOME` 的绝对路径（子串匹配，不分大小写、两种分隔符；只豁免完全落在中性前缀内的字节（中性前缀后须紧跟 `/`、NUL 或数据结尾，否则按普通路径处理，宁可误报），与 `/aitp/...` 重叠或是其开头部分的构建路径直接拒绝）。子模块化之前，CI 在独立内核步骤和单独的 `AITP release paths` 任务（工作区检出路径含 SAIAI 名字）中用该脚本构建并检查，后者还以普通发布构建为对照；内核改为 AITP 子模块后，这些检查由 AITP 自己的 CI（`scripts/check_release.py`）负责，本仓库 CI 不再构建 AITP 发布产物。SAIAI 发布构建不变，`--artifact` 语义当时不变（内核 0.2 起另查管理页标记，见上文）。目前只覆盖 Linux（gnu），脚本对其他目标拒绝；macOS、Windows 和 musl 的 AITP 发布构建在建发布工作流时再实测并放开。
- **D2 中改变 SAIAI 现有行为的修复**须满足：
  - 每个 PR 单列"SAIAI 用户可见的行为变化"，并说明只会少删或多拒绝；
  - 可能让现有 SAIAI 用户原地升级后功能失效的改动，先停下确认。

### AITP 更新签名（维护者手册）

**格式：minisign（0.10 及以上）的 legacy Ed25519 签名**，即 `minisign -S -l`：对 manifest 的精确字节做纯 Ed25519 签名。客户端用已编译进内核的 `ring` 验证，不新增依赖（Cargo.lock 只多了内核对 `ring` 的直接依赖一行，没有新包）。

选它而不选"OpenSSL 裸 Ed25519"的理由：

- 三个平台都有现成安装包（macOS `brew install minisign`；Windows `scoop install minisign` 或 `winget install jedisct1.minisign`；Linux 发行版包 `minisign`），一个小程序完成生成、签名和自检（`minisign -V`）；
- 私钥文件默认用口令加密（scrypt），key id 写在公钥和签名里，不需要我们自定义封装格式；
- macOS 自带的 `openssl` 是 LibreSSL，不支持 `pkeyutl -rawin` 的 Ed25519，维护者还得另装 OpenSSL 3，key id 和签名文件格式也得我们自己定义。

只接受 legacy（算法 `Ed`）：minisign 默认的预哈希格式（`ED`，先做 BLAKE2b-512）需要 `ring` 没有的 BLAKE2b；忘了加 `-l` 时，客户端和上传前检查都会明确提示"用 `minisign -S -l` 重签"。签名文件里的 trusted comment 也会验签（与 `minisign -V` 一致），但内容不参与判断；版本和发行版只看 manifest 本身。

**信任根**：品牌 `update.source = Fixed { distribution, signing_keys, … }`。AITP 是 `distribution: "aitp"`，`signing_keys` 是维护者的两把 minisign 公钥（`.pub` 文件第二行，56 个字符），主钥在前，私钥由维护者离线保管：

| 用途 | 文件 | key id | 公钥（minisign 公钥文本，即指纹） |
|---|---|---|---|
| 主钥 | `aitp-release.pub` | `F7823EF82178E6E0` | `RWTg5ngh+D6C99dBN+56y4B/nIF4hSSNbCG86wuZr4Knpg+Lc4KxnAgr` |
| 恢复钥 | `aitp-recovery.pub` | `30D8EBD4CDEAE8F0` | `RWTw6OrN1OvYMNRnHzX9mhZugihDvcDXMqqpCGfKAIOxZwUnQU1sba/L` |

**核对方式**：以上面完整的 56 字符公钥文本为准（key id 只有 64 位，只用来快速对照，不能代替完整公钥）。维护者核对自己的 `.pub`：第一行是 `untrusted comment: minisign public key <key id>`，第二行逐字等于表中公钥；`python3 tools/saiai-cli/kernel/scripts/release_manifest.py keys` 打印当前品牌源码声明的 key id 和公钥（它读源码，不证明某个已下载或旧构建的程序用的是这些钥；程序是否内含它们由 `verify-release.py --aitp-artifact` 检查）；对已下载的 manifest 可用 `minisign -V -P <表中公钥> -m aitp-manifest.json` 独立验证。用户首次安装时，应通过与下载渠道独立控制的渠道核对这两段公钥文本：同一 GitHub 仓库的 README、Release 说明与下载地址属于同一控制渠道，不算独立来源；需要维护者另行在独立控制的地方（例如其他账号/站点）公布。

**占位公钥与发布门禁**：`kernel/scripts/release_manifest.py` 的 `PLACEHOLDER_KEYS` 列出首发前用过的两把占位公钥（文本含 `PLACEHOLDER`，字节不是曲线上的点）。`kernel/scripts/build-release.sh` 在品牌含占位或不可用公钥时拒绝构建；`verify-release.py --aitp-artifact` 要求品牌公钥都是真实可用的、每个程序内含品牌全部公钥且不含占位公钥。真实公钥填入后已不再有放行开关；AITP 的 CI（子模块化之前为本仓库 CI）用一份把公钥换回占位的内核副本确认 `build-release.sh` 拒绝，用一个追加了占位公钥的程序副本确认发布检查拒绝，`verify-release.py` 还核对 CI 和 SAIAI 发布工作流里没有任何放行（AITP 自己的发布工作流在 D4 建立时再加同样的检查）。注意：普通的 `cargo build --release` 产出的 `aitp` 带的是当前源码里的公钥，程序本身不做发布检查；唯一的门禁是 `build-release.sh` + `verify-release.py`（含 `--aitp-manifest`），D4 发布工作流必须强制走这两步，不得用其他方式构建或上传发布产物。SAIAI 走 `GatewayChannel`，没有这些字段，更新来源与签名机制不变。

**一次性准备（维护者自己的电脑，离线）**：

1. 安装 minisign（见上）。在不联网的电脑或断网状态下生成两把钥，口令不同、都足够长：
   ```sh
   minisign -G -p aitp-release.pub  -s aitp-release.key
   minisign -G -p aitp-recovery.pub -s aitp-recovery.key
   ```
2. 备份：两把私钥（`.key`）各自至少两份离线介质（例如两个加密 U 盘，分开存放）；恢复钥平时不和主钥放在一起；口令另行记录（纸质、分开保管）。私钥永远不放到开发机、CI、网盘或聊天里。
3. 把两个 `.pub` 文件（只有公钥）交给开发者，填入 `kernel/src/bin/aitp/brand.rs` 的 `signing_keys`（主钥在前）。同时在 README / 发布说明里公布两把公钥的**完整文本**，供用户首次安装时通过独立渠道核对（key id 只有 64 位，不能代替完整公钥）。
4. 恢复演练（首次发布前做一次，以后每年一次）：用恢复钥对一个测试 manifest 签名，按下面的"上传前检查"验证能通过，确认口令和备份介质都可用。

**每次发布**：

1. 开发侧在发布构建的产物目录 `dist/` 里放齐六个 `aitp-<平台>` 程序和 `setup.sh`、`setup.ps1` 两个安装脚本（签名、strip 等改动二进制的步骤都要在此之前完成），然后生成未签名的 manifest：
   ```sh
   python3 tools/saiai-cli/kernel/scripts/release_manifest.py generate --dist dist
   ```
   它写出 `dist/aitp-manifest.json`（规范 JSON：键排序、紧凑、末尾换行；版本默认取 `kernel/Cargo.toml`），并打印 manifest 的 sha256 和确切的签名命令。manifest 文件名只允许字母、数字、`.`、`_`、`-`，且必须以字母或数字开头，其他名字直接拒绝；打印的签名命令只有 trusted comment 用单引号括起，POSIX shell（macOS/Linux 终端、Git Bash、WSL）和 Windows PowerShell 都可原样粘贴（cmd.exe 不行）；打印的上传前检查命令按 POSIX shell 规则引用路径。
2. 维护者把 `aitp-manifest.json` 拷到签名电脑，先核对打印的 sha256（`shasum -a 256 aitp-manifest.json`，Windows `certutil -hashfile aitp-manifest.json SHA256`）以及这次要发布的源码提交，再执行打印的命令，例如：
   ```sh
   minisign -S -l -s aitp-release.key -p aitp-release.pub -m aitp-manifest.json -x aitp-manifest.json.minisig -t "aitp-manifest 0.2.0 sha256:<manifest sha256>"
   minisign -V -p aitp-release.pub -m aitp-manifest.json   # 自检，应显示 Signature and comment signature verified
   ```
   只把 `aitp-manifest.json.minisig` 交回；manifest 不要在签名电脑上改动（改一个字节签名就作废）。
3. 上传前检查（开发侧）：
   ```sh
   # POSIX shell，在仓库根目录；<构建目录> 换成实际构建所在的绝对路径
   python3 scripts/saiai-cli/verify-release.py \
     --aitp-artifact dist/aitp-linux-x86_64 --aitp-artifact dist/aitp-linux-aarch64 \
     --aitp-artifact dist/aitp-macos-x86_64 --aitp-artifact dist/aitp-macos-aarch64 \
     --aitp-artifact dist/aitp-windows-x86_64.exe --aitp-artifact dist/aitp-windows-aarch64.exe \
     --build-dir <构建目录> \
     --aitp-manifest dist/aitp-manifest.json --aitp-dist dist
   ```
   或只用公开内核里的工具（不做构建路径检查）：`python3 tools/saiai-cli/kernel/scripts/release_manifest.py verify --manifest dist/aitp-manifest.json --dist dist`（Windows 上把 `python3` 换成 `py -3`）。检查：签名用的是品牌信任的钥（非占位）、只接受 legacy 格式、trusted comment 签名正确；manifest 的 schema、发行版、版本（等于 `kernel/Cargo.toml` 的包版本）、资产集合（恰好八个：六个程序加两个安装脚本）与 `dist/` 中每个文件（不能是符号链接）的 size/sha256 一致；`dist/` 里六个程序本身（以及额外给出的程序）都内含品牌的全部公钥、不含占位公钥。这里的 Ed25519 验证是 RFC 8032 的独立 Python 实现（拒绝非规范编码、S ≥ L、小阶公钥和 R），与客户端用同一组真实 minisign 输出做测试；manifest 规则至少与客户端一样严（客户端只查本平台资产，这里查全部）。客户端在品牌安装时也拒绝小阶公钥（libsodium 的列表）。
4. 草稿 release 里上传全部资产、`aitp-manifest.json` 和 `aitp-manifest.json.minisig` 后再发布（D4 工作流届时细化）。

**轮换、丢失与泄露**（客户端接受 `signing_keys` 里任一把签的 manifest；一个已安装的版本只认它自己内置的那组公钥）：

- **原则**：`latest` 必须始终由所有仍需自动更新的已安装版本都信任的钥签名。换掉一把钥之后，只信任旧钥组的老版本无法再验证新签名，只能手动重装。
- **计划内轮换**（不建议无故轮换）：发布版本 N，把新公钥加入 `signing_keys`（同时保留旧主钥和恢复钥），N 及以后继续用旧主钥签；等确认需要支持的用户都已升到 N 以上，再改用新钥签名、在后续版本移除旧钥。跳过 N 的老版本此后无法自动更新，须在发布说明中提示手动安装。
- **主钥丢失**（未泄露）：改用恢复钥签名——所有版本都信任它，自动更新不中断。下一个版本加入一把新的恢复钥；之后恢复钥成为事实上的主钥，按"计划内轮换"逐步更替。
- **主钥泄露**：立即用恢复钥签发新版本，从 `signing_keys` 中删去泄露的钥并加入新钥；在 README / 发布说明公告泄露的 key id 和新公钥。**局限**：已安装的旧版本在升级前仍信任泄露的钥，攻击者若同时能改 GitHub release（或在用户信任的 CA 下做中间人），可以抢先推送恶意版本；客户端没有吊销列表。
- **两把都丢失或都泄露**：客户端无法再被安全地自动更新。只能发布新公钥的新版本，公告用户手动重新安装并通过独立渠道核对公钥全文。
- **重放与冻结**：攻击者可以一直提供某个旧的已签 manifest，让客户端停留在当前版本（低版本不会安装，同版本不同内容会报错）；签名不防冻结。

### 同机共存（D2，缩小范围）

两个基于本内核的发行版可能装在同一台机器上，并共用默认的 Claude、Codex 和 VS Code 配置。内核据此做以下处理（`kernel/src/coexistence.rs`）。

**残留证据**：只认"另一个发行版留下、结构上能识别的残留"，不写 owner 记录。

- **安装 CA 约定**：CN 为 `<前缀>` 或 `<前缀> <8 位小写十六进制>`，前缀以 ` local installation CA` 结尾（品牌校验强制此约定）；证书须为自颁发的 CA，且带 O。按单张证书判断：
  - O 等于本品牌 → 自己的；
  - 符合约定且 O 是别的值 → 外来；
  - 其余（不符合约定、没有 O 等）→ 未知，不算证据。
  - PEM bundle：任一证书是自己的就算自己的。
- **E1 Claude**：`settings.json` 的代理变量指向本机回环地址，且 `NODE_EXTRA_CA_CERTS` 指向外来 CA。
- **E2 Codex `.env`**：存在另一品牌的托管块，且块内有一个代理赋值指向回环地址。该键在整个文件中的所有赋值必须一致；嵌套、交叉或未闭合的块，以及空的残留块，都不算。
- **E3 Codex `.env`**：`SSL_CERT_FILE` 指向外来 CA，且有一个代理赋值指向回环地址。
- **E4 Codex `auth.json`**：以 `access_token` 为准，必须是内核形状的外来占位 JWT。单独的 `id_token` 不算。
- **E5 VS Code**：注释中有另一品牌的 managed 标记，且标记里的地址正是当前的 `http.proxy`。

**所有品牌都生效**：

- 启动时的迁移写入：Claude 设置满足 E1、Codex 配置满足 E2/E3/E4 时跳过。
- `uninstall`：Claude 设置满足 E1 时整个文件不编辑，并提示用户自行核对其中是否还有本品牌的值。
- Windows 卸载与 Desktop 启动时的旧 lease 恢复：
  - 代理是否恢复，沿用原有的归属判断，与证书无关；
  - 证书逐张判断：只有确认是另一程序安装 CA 的才保留；本品牌的、未知的、身份读不出或解析不了的，都与之前一样按指纹删除。
  - 失败语义与之前相同：删除命令出错即停止，未处理的证书连同该证书留作重试，此时卸载 gate 阻止后续的数据和程序清理，Desktop 启动报错；lease 改写为"代理已处理 + 待重试证书"（`proxy_handled`），重跑时只重试证书。删除命令成功但证书仍在列表中时只给出警告（之前不复查），删除后的复查无法执行也不算失败。
  - 卸载计划阶段：CA 文件读不出、证书块损坏或未闭合、检查脚本输出异常时只给出 WARN，该文件不提供删除候选，也不阻止卸载；无法识别的证书按指纹删除（与之前一致）。
  - lease 待重试只覆盖证书；若在恢复代理后、写回 lease 前崩溃，下一次可能再看一次代理，不保证只执行一次。
- `doctor`：上游代理是本机回环地址时给出提示，不改退出码。
- `init`（Claude）遇到 E1：最后一次运行的安装为准，照常备份后改写，并在标准输出
  说明接管自哪个程序、备份位置和切回方式（重新运行那个程序的安装）。后台服务的
  迁移写入和 `uninstall` 仍不改另一程序的设置。
- 与 AITP 0.2 共存：AITP 的 Claude 设置里是它的本机密钥（不是 Key）。AITP `init` 接管
  SAIAI 的设置、SAIAI `init` 接管 AITP 的设置，都按上一条处理；AITP 代理启动时把 Key
  换成本机密钥的迁移写入在 E1 下拒绝，不改 SAIAI 的设置。AITP 的 `providers.json` 只在
  AITP 自己的目录里，SAIAI 不读不写。
- 与 AITP 0.3 共存：AITP 0.3 用一个后台服务（supervisor）服务它的所有环境，SAIAI 仍是每个
  环境一个后台服务，两者的服务名、注册表和目录互不相同。两个程序的数据根目录必须分开
  （`AITP_HOME` 与 `SAIAI_HOME` 指向同一目录不受支持；这一限制早已存在，不是 0.3 新增）。
  `aitp migrate` 与 `aitp uninstall` 只识别 AITP 自己的服务名和文件，不会停止、迁移或删除
  SAIAI 的服务。

**仅当品牌开启 `refuse_foreign_profiles` 时生效**（AITP 开，SAIAI 关）：

- 命中即拒绝，按入口：`init-codex` 在写入前检查 E2–E4，请求编辑器配置或信任时加查 E5；`vscode` 检查 E2–E5；准备 Codex profile 的启动器在改写目标 profile 前检查 E2–E4（此前可能已确保代理运行、创建目录）；`init` 只在请求编辑器级设置时检查 E5，Claude 设置（E1）改为接管（见上）；
- 读取或复用运行时 CA 的入口拒绝外来 CA。

**已知边界**：

- 对方 CA 已删除、只配置了 Claude 时会漏判；
- 企业 CA 恰好按约定命名时会误判为另一个发行版；
- 混合 PEM 中只要有一张自己的证书就判为自己的，会掩盖外来证据；
- 不加跨发行版锁，AITP 的"检查后写入"存在并发竞态；
- 旧版本程序不认识 `proxy_handled`：若系统代理后来又被设回 lease 记录的地址，旧版本仍可能再恢复一次；
- Linux NSS 昵称下已有的外来证书等既有缺口不在本期处理；
- update 与 uninstall、与 Windows 替换助手之间的互斥已加上（仅 `Fixed` 来源的品牌，见"并发"）。

### Linux 随机数兼容性

Linux musl 资产通过 `scripts/saiai-cli/build-linux.sh` 构建。构建机需安装
`musl-tools` 和 `linux-libc-dev`；脚本只向 musl 暴露 Linux UAPI 头文件，
不混入宿主 glibc 头文件。AWS-LC 必须选中支持 `getrandom` 返回 `ENOSYS`
时回退到 `/dev/urandom` 的 Linux 实现。缺少 `linux/random.h` 会使其选择
无此回退的 `getentropy` 实现，可能导致 TLS 握手期间进程直接终止。

日常 CI 对 x86_64、preview 与 release 对两种 Linux 架构运行 `test-linux-entropy.py`：仅在测试进程
及其子进程中用 seccomp 将 `getrandom` 返回值设为 `ENOSYS`，验证初始化、
后台代理、doctor 的本地 TLS 握手及服务生命周期。该测试不改变宿主策略，
不发送模型请求，也不代表已验证旧内核的所有系统调用兼容性。系统随机数源
必须正常可用；不得通过固定随机数、忽略失败或禁用 TLS 校验来规避错误。

Windows MSVC 的两种 release 目标使用 `/Brepro`，避免链接时间戳和调试标识
导致相同源码的 preview/tag 构建产生不同字节。正式 Release 的完整 manifest
必须与实机验证过的 preview 一致；哈希不同的构建不能复用验证凭据。

### CI 分工与发布闸门

- 内核 `tools/saiai-cli/kernel` 是公开仓库 AITP 的 git 子模块。内核的单独构建、
  Linux/macOS/Windows 原生测试和 AITP 发布构建（路径 remap、占位公钥与普通构建对照）
  都在 AITP 自己的 CI 中运行，本仓库不再重复。所有 `actions/checkout` 都带
  `submodules: true`（公开仓库，不需要密钥）。
- 日常 `Client CI`（每个 PR 与 main 推送）：Linux 上运行子模块检查
  （`check-kernel-submodule.py`：`.gitmodules` 只有这一个子模块且 URL 固定、检出的就是
  钉住的提交且无本地改动、该提交在 AITP main 上（每次重新取 AITP main 的提交历史）、
  AITP 的 `.github/workflows/ci.yml` 对该提交有 main 上的 push 运行且成功（Actions API，
  CI 中带 `GITHUB_TOKEN`；`--offline` 跳过这两项并明确打印）、
  AITP 的 Cargo.lock 中每个第三方包与本仓库 lock 相同）、壳的格式、lint、整个 workspace
  的测试（`AITP_TEST_FOREIGN_NAMES=saiai`，内核测试也拒绝 SAIAI 名字）、契约与金标准、
  内核名字扫描（扫子模块内容，只跳过其 `.git`）、静态 x86_64 构建及其 Linux 验证；
  macOS（Intel、Apple Silicon）与 Windows 上运行壳的原生检查：`-p saiai` 测试与平台
  金标准、LaunchAgent、环境隔离、Windows 证书清单/安装器/PS 5.1/自更新、官方 Codex 抓包。
- `SAIAI CLI Release` 的每次 preview 与 release 构建六个目标，并在对应的原生 runner
  上运行 macOS/Windows/aarch64 Linux 检查（整个 workspace 的测试与平台金标准、
  AITP 品牌服务、LaunchAgent、环境隔离、Windows 安装器/PS 5.1/自更新、官方 Codex
  抓包、Linux 启动等；Windows ARM64 为交叉构建，不做原生运行检查），verify 阶段同样
  运行子模块检查。
- 发版记录的 `source_commit` 是本仓库的提交，子模块指针包含在其中，已唯一确定内核
  版本；因此 AITP main 不得强推、被引用的提交不得删除，否则旧版本无法重建。每次移动
  gitlink 时，维护者保留该 SHA 的 git bundle 备份（防 AITP 被删除或转私有）。
- 子模块化本身不改变 SAIAI 产物：子模块内原有文件的 blob 与目录时代逐一相同，
  构建始终在仓库根目录以 `--manifest-path` 进行（内核是 workspace 成员，用工作区的
  `Cargo.lock`；cargo 和 rustup 按当前目录读取 `.cargo/config.toml` 与
  `rust-toolchain.toml`，不读子模块里的同名文件，两者内容也与根目录相同）。工作流
  不允许切换目录。
- `verify-release.py` 解析两个工作流的结构来核对这一分工：命令须是会因失败而让
  步骤失败的顶层命令，步骤条件按平台求值，注释、heredoc、`|| true`、`set +e`、
  `set -n`、`if: false`、`continue-on-error` 和环境变量覆盖都不算数。
- 发布分三种运行：在分支上手动运行（`publish_confirmation` 留空）= preview；
  推送 `saiai-v*` tag = 构建并上传**草稿**、记录各资产摘要（工作流产物，保留 90 天），
  不公开；在该 tag 上手动运行并填写 `publish <tag>` = 按该 tag 运行记录的摘要复核
  草稿，发布前再读一次同一 release 核对资产名/大小/摘要，然后发布（immutable）。
  公开下载镜像由运维脚本在本机同步，不在 CI 中。tag 必须指向 main 上的提交。
- 确认短语是防**可信维护者误操作**的闸门（私有仓库在 GitHub Free 上不执行
  `release` 环境审批），不是对抗有写权限者的安全边界：能改工作流的人可以推一个
  带修改后工作流的 tag 绕过它，原先的环境审批同样挡不住这一点。
- 剩余窗口：发布前复核与发布请求之间仍有几秒，期间若草稿资产被替换，发布后的
  核对会失败并报错，但 release 已不可修改，只能出新版本。摘要产物过期（90 天）后，
  未发布的草稿需删除并重跑整个 tag 运行。
