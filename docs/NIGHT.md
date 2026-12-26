
## 01 · 跨平台清理强退后的进程组
基线 02aca9a3f010e045073a7a0d029cffa74f9c8907。用 git clone -b fixes <bundle> 恢复，baseline-0499 为原稿。全程 Linux Node 24.24.0，未验证 macOS SwiftUI、签名、真实 CLI 或付费服务。报告 2.6 在原版 tests/test-cancel.mjs 复现 SIGKILL 后两个睡眠进程仍在。移除 /bin/sh kill 在显式信号后多余的 --，保留轻量 EOF 监视和 TERM/KILL 间隔。扩测 agent-host ACP、Codex 和 bridge ACP 两种信号，六条路径通过。全部 mjs 语法与八组 mock 通过，见附件日志。macOS /bin/sh 仍需复测。

## 02 · AGY 重复回复用本轮提问消歧
2.4 原桥接在两个不同问题均回答“好的。”时抛出交接位置错误。Studio 传入原问题，重复时比对原文或 ACP 系统说明、上下文后的任务后缀。唯一回复沿用原逻辑，同问同答或无可靠匹配仍停止，避免漏导。node tests/test-bridge.mjs 覆盖前后锚点、带上下文及缺失问题，通过。Swift 入口待 macOS 复测。

## 03 · DSH 非零退出保留已收到的正文
2.5 假 CLI 写入 partial 后 exit 2，原版抛出无正文错误。现将非空输出连同明确中断标记返回，保留原截断提示，不回显 stderr。无正文、主动取消仍走错误路径。node tests/test-dsh.mjs 前红后绿。真实 DSH 待测，调用方按带标识的部分回复显示。

## 04 · 识别 DSH 非交互会话中明确的审批等待
2.5 模拟命令关闭 stdin 后向 stderr 分片打印 Approval required [y/N] 并等待。原版需外部取消。现仅在 ask 路径识别明确等待，终止该进程组并提示桌面处理，不代答，不改任何权限参数。node tests/test-dsh.mjs 通过，包含普通 stderr 不误杀。无法识别静默等待或其他文案时仍走原空闲超时。

## 05 · 贯通 Node 和 Swift 的最近 160 条工具轨迹
2.8 原宿主与 Swift 都在 160 条处拒绝新 ID。改为滚动淘汰最早插入项，同步释放索引，自动 ID 使用单调序号，合并 Brain 结果时也限长。界面在满窗时标注最近记录。201 次事件及末项更新原版失败、修后 Node 回归通过。Swift 增加对照用例，待 macOS 编译。窗口外旧事件再次更新会作为新项进入。

## 06 · 统一未跟踪文件捕获与恢复的根目录解析
2.1 核验发现 findGitRoot 已解析软链接，不能确认正常快照必然漏备。直接调用 capture 时别名父目录与真实路径不同，现统一在入口规范化一次，保留子目录软链接检查。Linux 用真实软链接核验路径差异，新增 Swift 直接捕获、快照入口和摘要验证用例，macOS /tmp、/var 实机未跑。
