# Contributing

感谢参与 SAIAI Client。当前稳定合约是 `local-proxy` schema 1：Claude 使用用户级
托管代理，Codex 使用直接配置。请保持二者的配置边界独立。

## 开始之前

1. 先搜索现有 Issue，确认问题尚未被讨论。
2. 安全漏洞请按 [SECURITY.md](SECURITY.md) 私密报告。
3. 对用户可见行为、状态格式或 Gateway 响应的修改，应先说明 contract 影响。
4. 不要提交真实凭据、证书私钥、日志、抓包、机器路径或内部网络信息。

## 本地开发

CLI 使用仓库固定的 Rust 1.97.0：

```bash
M=tools/saiai-cli/Cargo.toml
cargo fmt --manifest-path $M --all -- --check
cargo clippy --manifest-path $M --workspace --all-targets -- -D warnings
cargo clippy --manifest-path $M --workspace --all-targets --features contract -- -D warnings
# 两组测试缺一不可：
# 1. 默认：内核 proxy-cli（用内核自带的测试品牌 KTEST 和测试 Gateway 扩展）
#    与 SAIAI 薄壳的黑盒、源码合约测试。
cargo test --manifest-path $M --workspace
# 2. SAIAI 合约入口：需要安装 SAIAI 品牌的薄壳 lib 测试与合约目标，只在
#    contract feature 下编译。
cargo test --manifest-path $M -p saiai --features contract --lib \
  --test contract_entry --test saiai_render_contract --test kernel_consumer
```

SAIAI 程序不带内核的本地管理页（内核 feature `ui`，默认开启）。Cargo 会在同一次构建中
合并各包的 feature，带上内核包（`--workspace`）构建出的 `saiai` 会带上它：要运行或发布的
程序一律单独构建：`cargo build --manifest-path $M -p saiai --bin saiai`（在
`tools/saiai-cli/` 下不带包参数的 `cargo build` 也只构建 SAIAI 程序）。`--workspace` 测试
构建出的 debug `saiai` 带 `ui`，不要拿来运行验证或分发。

`tools/saiai-cli/kernel/` 是与发行版无关的内核，即公开仓库
[AITP](https://github.com/2742zdz/AITP) 的 git 子模块。克隆或新建 worktree 后先取内核：

```bash
git submodule update --init
python3 scripts/saiai-cli/check-kernel-submodule.py   # 钉住的提交已检出、在 AITP main 上、两份 lock 一致
```

内核改动（含内核依赖升级）先在 AITP 提 PR、合进 AITP 的 main 并通过其 CI，
再在本仓库把子模块移到 main 上的新提交（`git -C tools/saiai-cli/kernel fetch origin main`、
`git -C tools/saiai-cli/kernel checkout <提交>`、`git add tools/saiai-cli/kernel`），
需要时同步 `tools/saiai-cli/Cargo.lock`。不能钉到不在 AITP main 上的提交
（CI、发版和 pre-push 都会拒绝），AITP main 也不得强推。内核的单独构建、各平台
测试和 AITP 发布构建由 AITP 自己的 CI 负责。

内核目录中不得出现 SAIAI 名字（`scan-kernel-names.py` 与 `saiai_source_contract`
检查子模块内容，跳过其 git 元数据；后者还跳过本地构建目录 `kernel/target`），也不得
引用内核目录以外的文件；SAIAI 的取值只放在 `tools/saiai-cli/src/brand_saiai.rs`，
由薄壳测试冻结。合约钉住的是内核的接口和行为，不是文件布局：要求的字面量、`BRAND.env`
字段的读取点等只要求出现在内核某个生产源文件（或指定函数）里，AITP 在内核内部挪动
代码不会让 SAIAI 变红。

内核文件引用扫描是保守的（按 token 检查，宁可误拒）：

- `include_str!` / `include_bytes!` 只接受普通字符串字面量写的相对路径：用 `/` 分隔，
  可以有子目录和 `..`，每段只含 ASCII 字母、数字、`_`、`-`、`.`（不能是空段，除 `..` 外
  不能只由点组成，最后一段是文件名）。路径从所在源文件的目录逐段解析，任何一步都不能离开 `kernel/`、不能进入
  顶层的 `target`/`.git`（不分大小写）、不能经过符号链接，终点必须是内核树中的普通文件。绝对路径、
  反斜杠（因而也没有转义）、raw string（`r"..."`）、`concat!`/`env!` 等计算路径都会被拒。
- `#[path = ...]`（含 `cfg_attr` 内）按同样的规则解析，且必须指向 `.rs` 文件；不能
  挂在内联 `mod x { }` 上，也不能写在内联模块内部；不允许 `include!`。
- `include`、`include_str`、`include_bytes` 这三个名字只能以直接调用的形式出现：
  作为参数传给其他宏、`use ... as` 别名等写法会被拒，即使与内置宏同名的标识符
  并非用于读取文件。
- 内核中新增或修改 `macro_rules!` 需要在 `tests/saiai_source_contract.rs` 的
  `KERNEL_MACROS` 中登记名字和完整规则，并经过评审。
- 宏拼装的属性（`#[$attr]`、不跟方括号的 `#`）和含 `$` 的方括号也会被拒；
  `kernel/` 中不得有符号链接。

Desktop 需要 Node.js 20.19+、pnpm 10、仓库固定的 Rust 工具链和对应平台的 Tauri 2 系统依赖：

```bash
cd tools/saiai-desktop
pnpm install --frozen-lockfile
pnpm typecheck
pnpm test:run
pnpm tauri:dev
```

避免使用真实 Gateway 和真实 API Key 做测试。Gateway 交互应使用本地 mock；测试凭据必须清楚标记为虚构值。

## Pull Request 要求

- 改动保持聚焦，并说明用户可见结果。
- 新行为包含相称的单元或集成测试。
- 本地代理、CA、manifest 或 wrapper 变化同步更新客户端设计与 release 测试。
- Desktop IPC 保持为少量、用途明确的命令，不增加通用 shell、文件系统或 HTTP 权限。
- 不回显 API Key，不把凭据放入 URL、进程参数或诊断输出。
- 不提交或分发共享 CA 私钥；测试使用运行时生成的临时 CA。
- 提交前检查格式、测试以及新增依赖的许可证和安全公告。

提交贡献即表示你同意按本仓库的 MIT License 授权该贡献。
