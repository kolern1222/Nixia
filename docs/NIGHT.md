
## 01 · 跨平台清理强退后的进程组
基线 02aca9a3f010e045073a7a0d029cffa74f9c8907。用 git clone -b fixes <bundle> 恢复，baseline-0499 为原稿。全程 Linux Node 24.24.0，未验证 macOS SwiftUI、签名、真实 CLI 或付费服务。报告 2.6 在原版 tests/test-cancel.mjs 复现 SIGKILL 后两个睡眠进程仍在。移除 /bin/sh kill 在显式信号后多余的 --，保留轻量 EOF 监视和 TERM/KILL 间隔。扩测 agent-host ACP、Codex 和 bridge ACP 两种信号，六条路径通过。全部 mjs 语法与八组 mock 通过，见附件日志。macOS /bin/sh 仍需复测。

## 02 · AGY 重复回复用本轮提问消歧
2.4 原桥接在两个不同问题均回答“好的。”时抛出交接位置错误。Studio 传入原问题，重复时比对原文或 ACP 系统说明、上下文后的任务后缀。唯一回复沿用原逻辑，同问同答或无可靠匹配仍停止，避免漏导。node tests/test-bridge.mjs 覆盖前后锚点、带上下文及缺失问题，通过。Swift 入口待 macOS 复测。
