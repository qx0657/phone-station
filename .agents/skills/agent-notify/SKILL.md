---
name: agent-notify
description: 安装、卸下或维护 Codex、Claude 和 Grok 的用户级手机会话提醒 hook。单次通知或振动见 README。
---

# 全局会话提醒

仅按用户要求改动相应的提醒配置。目标是各客户端按[事件约定](../../../docs/notify.md#全局-hook)各提醒一次，保留其他 hook 和用户配置。

- 在仓库根目录用 `./scripts/install-agent-notify.sh` 安装。命令或仓库绝对路径变化时重新安装。单改逻辑或文案时用模拟事件和隔离的发送端验证，无需重装或触发真实提醒。
- 卸下用 `./scripts/install-agent-notify.sh --remove`。检查目标条目已移除，其他 hook 保持原样。
- 只审阅配置时只读核对。用户明确要本次提醒才按 [README](../../../README.md) 用 `notify.sh` 或 `vibrate.sh`。结束、权限确认及中途询问由 hook 处理，不手动补发，不接入 Codex SessionEnd。

安装后核对实际配置文件、脚本路径、各客户端的 `--client`、有无重复条目及 Codex 信任数量。只报告相关结果。路径错误可自行修正后复核。若自动信任失败，说明需在 `/hooks` 核对并信任 `~/.codex/hooks.json` 中的 `agent-notify-hook.sh`。配置变动后已有会话需重开。区分配置就绪和手机实际收到提醒。
