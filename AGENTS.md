# AGENTS.md

本文件是 ChatGPT / Codex 在本仓库工作时的指引。标记区内的主体内容与 `CLAUDE.md` 互为镜像，修改任意一方都必须同步另一方。

<!-- agent-docs-sync:start -->

## 手机工位的交付标准

`phone-station` 通过本地 adb 或公网中继访问 Android 应用自己的 MCP。[用法](README.md) · [架构与能力](docs/architecture.md) · [排障](docs/troubleshooting.md)

以用户能完成的操作为目标。实现任务连续做到可用并验证，失败时查因、修正、复测。中断后按工作区、提交和原任务回执续做。只问问题或要求审阅时交付结论，不改文件。

| 交付物 | 验收依据 |
|---|---|
| 修复或功能 | 复现问题或覆盖目标行为，验证相关回归和失败路径。按[验证范围](docs/validation.md)选 `./scripts/check.sh --changed` 或 `--scope`，提交前及 CI 跑全量。非 Mac 用 `--core` 并注明未验 Swift 和音频驱动。新增 Swift 测试登记到 `lib/check.py` |
| 界面 | 先读[设计约束](DESIGN.md#开发约束)和[功能语义](docs/features.md)。保留选择和授权，区分开关偏好与真实状态，阻塞时给出处理入口。按[受影响场景](docs/validation.md#界面改动验收)核对实际显示、深链、返回和缺项跳转 |
| 构建产物 | 改 Android Java 或资源后跑 `lib/android/build.sh`。完整 [Mac](docs/mac-app.md) 包用 `scripts/build-mac-app.sh`，[中继](server/relay/README.md)包用 `scripts/build-relay.sh`。改 `PlayPcm.java` 或 `Torch.java` 跑各自目录的 `build.sh`，不手改 dex 或提交 R8 jar |
| 安装或部署 | 按[发布记录](docs/releases.md)分别核实目标版本、安装内容、后台服务与远程链路。只报告相关层次的实际证据和未验项，区分配置保存、连接和功能可用 |

## 权限与恢复

- 在 `main` 工作。提交、推送、另建分支或 worktree 各需明确要求。删除临时分支前确认已完整合入并推送 main。
- 公网停机或切流须有具体授权，事先明确版本、影响、验证及回滚条件。保留持久回执，禁止退回遗忘旧编号的内存版。真实主机和部署资料留在私密运维仓库。
- 仅按任务需要访问设备和 MCP。机型未知时用只读 `scripts/status.sh` 或远程返回 model 的状态工具核实，不强连 adb。仅荣耀 PGT-AN20 / Android 15 已验证，其他机型暂停依赖机型的操作，继续独立的本机工作。
- [手机操作](.agents/skills/phone-mcp/SKILL.md)默认只读。打开文件、截屏、投录屏、亮屏、开灯、响铃、剪贴板写入或交换、接收通知正文、安装和改设置须有对应要求。可验证刚改的对应投录屏、截屏、亮屏或灯光脚本。尊重 FLAG_SECURE，不改系统框架，不代授权限。应答丢失只查原编号和实际状态，不重放有副作用的操作。
- 普通文件走文件工具，修改已有文件要本次取得的 `targetVersion`。禁止绕过范围探索 Android/data、Android/obb 或应用私有目录。Shell 仅用已启动且获授权的 Shizuku 13+。安装保留数据，远程上传或提交后不回退 adb 重装。见[远程操作](docs/remote-ops.md)。
- [图库截图](.agents/skills/screenshot-cleanup/SKILL.md)先给候选，永久删除限用户点名范围。[全局提醒](.agents/skills/agent-notify/SKILL.md)由 hook 触发，只有明确要求本次提醒才运行 `notify.sh` 或 `vibrate.sh`。
- [MCP](docs/mcp.md) 状态用 `scripts/mcp.sh status --safe`，启动用 `scripts/mcp.sh >/dev/null`。普通 status 会刷新转发和令牌。密钥和令牌留在私密配置、钥匙串或 Keystore，经 stdin 或隐藏字段传入，不回填、不展示、不记日志。手机令牌仅从 DUMP 权限保护的诊断读取。

## 维护入口

- 原生 Mac 在 `app/mac/`，[Android](docs/android.md) 在 `lib/android/`，通用中继只在 `server/relay/`。内部实现在 `lib/`。新增用户入口沿用 `scripts/` 的 zsh 模板、严格模式、相对脚本目录加载 `../lib/common.sh` 及 `-h`。避免给 zsh 的 `path` 赋值。
- 本地 adb 操作用 `connect.sh` 和 `online_serial`，同机连接归并，多机按菜单栏选择，无选择时停下。发现用 `lib/adb_mdns.py`，避开 VPN 地址和 utun，不重复连接或为验证关闭无线调试。远程 shell 和安装不主动连 adb。完整 adb 与[灯光跟随声音](docs/torch.md)需本地连接。
- 使用方式变更同步 README。经验证的机制写入相关文档和索引，特定版本的实测放 `docs/history/`。项目技能只改 `.agents/skills/` 源文件，保留 Claude/Grok 软链接。外部 reverse-skill 保持独立，不运行其总控。
- 改镜像先检查差异，只编辑一侧，用 agent-docs-sync 的 `sync-agent-docs.sh --from agents` 或 `--from claude` 明确方向同步，再用 `--check` 核对。

<!-- agent-docs-sync:end -->
