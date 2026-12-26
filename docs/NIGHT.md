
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

## 07 · 满库跳过不扣预算，验证复用对象并标记容量不足
2.2 四个 2 MiB 新文件在满库时耗尽原预算，已存在的小文件随后也跳过。预算模拟复现，改为成功后扣减，已有对象逐字节比对，单项写入失败继续，空间不足写入可选字段并在回滚确认提示。保留 128 MiB 总量和 8 MiB 单轮，绝不淘汰可能仍被引用的对象。新增隔离临时目录稀疏占位测试，待 macOS 运行。满库时未命中的新内容仍无备份。

## 08 · 流式 Markdown 复用完整段落和已闭合代码块
2.3 原主时间线已使用 useCache:!isStreaming，未证实该入口污染块缓存，但 parseBlocks 每次全文切行。以视图私有状态保存稳定前缀，解析器仅在完整空行或带换行的闭合围栏后发布边界。非追加、CR 换行回退，结束释放。前缀字节比较和未闭合长块仍有线性成本，不宣称 O(1)。增加逐字符 Swift 全量等价回归，含表格、围栏内空行、替换、CRLF。Linux 只核对源码和差异，macOS 尚需运行并测帧耗时。

## 09 · SQLite 跨进程预占既有 DeepSeek 日保护线
2.7 假 fetch 并发两请求、保护线只余 1 Token 时原版都发送。现仅在用户开启保护线时以 BEGIN IMMEDIATE 原子检查用量和活跃预占，以请求 UTF-8 字节和输出预算保守估算，保留最后一次越线语义。实际计数先写，finally 释放，崩溃 PID 在下次检查清理。mock 并发、日累计校正、原额度套件通过。不是精确硬上限，估计可能短时偏高；零值与绕过保持原样。

## 10 · 保留计费回复并在用量面板提示统计写入失败
2.7 在隔离 HOME 把 SQLite 路径换成目录，旧实现吞错。写失败现返回 false 并尽力写入只含本地日期的单个旁路标记，监控缓存跟踪标记变化，面板展示当天可能低估。数据库恢复后提醒持续到日切。模拟失败、恢复、跨日及正常 mock 通过。整个父目录不可写时标记也可能失败，SwiftUI 待测。

## 11 · DeepSeek 收到 SSE 结束标记即释放响应流
额外缺陷。模拟服务发 [DONE] 后保持连接，旧版一直等 EOF，且会接收结束标记后的正文。改为跳出异步迭代，释放流；错误 HTTP 主动取消未读取响应体。真实 ReadableStream mock 断言立即取消、不拼尾随数据；原流式和工具循环套件通过。真实网络未调用。

## 12 · 拆出提交准备、后台队列和导出，缩小运行器职责
Coordinator+Runner 原 1681 行并置提交准备、进程调度、队列和导出。保留进程生命周期与事件处理，拆出 Submission、Queue、Export。仅将跨文件 handoff 与 startStep 从 private 调整为模块内部。逐行多重集校验方法体无损，验证 tests/serial.py 和 workspace-check.sh 的根目录通配构建路径、release 元数据。macOS 编译和队列回归仍需复测。

## 13 · 分离 Markdown 解析、SwiftUI 展示与命令执行
原 MarkdownView 超 1100 行，夹杂解析器、命令运行和 UI 生命周期。分别移入 MarkdownParser.swift、ShellSnippetRunner.swift，保留表格与代码展示组件在原文件。按完整源码区间重新拼接验证字节一致，不改访问级别或执行行为。release 和 shell 语法检查通过。自动审批拒绝额外安装 tree-sitter 和 tree-sitter-swift，已跳过，未新增依赖。Swift 编译需 macOS。

## 14 · 拒绝过期步骤检查点时保持任务排序不变
报告外缺陷。旧 writeSteps 在确认步骤匹配前更新 job.updated，迟到事件即使正文被拒仍将历史任务顶到列表首位。现仅在至少一个步骤命中后更新排序列，同一事务核对任务存在。Python sqlite3 直接读取 Swift SQL 对照模拟完成任务、运行任务，增加 Swift 列表顺序回归。未改 payload 时间字段与数据结构。

## 15 · 分离协调器的数据协议、路由选择与任务持久化
将 Coordinator 的宿主消息类型移入 HostProtocol，Usage 中路由和任务管理分别迁入 Selection 和 Jobs，费用、摘要与命名共用的私有累计逻辑仍在一起。验证移出区间无损重组、基线与修复版 SQLite 过期检查点模拟分别失败和通过、版本检查。无 schema 或访问级别变化，Swift 编译未执行。

## 16 · 拆分嵌入浏览器、发送状态和队列视图
将千行 WorkbenchPane 内 WebKit 容器及分隔控件移入 EmbeddedBrowserView，RelayComposer 中发送状态与队列、路由面板各自归组。完整字节重组检查通过，保留私有 QueueLiveRowMeta 和使用方同文件，构建入口继续自动枚举根目录 Swift。GUI 操作、签名和编译未验证。

## 17 · 连接正常关闭也检查仍存活的 CLI 子进程组
额外生命周期缺陷。模拟 ACP 主进程收到 EOF 正常退出，子进程忽略 TERM。原 shutdown 看到组长 exitCode 后跳过回收。仅对托管连接在 close 再检查进程组，组已空立即返回；不改变普通 shell 后台命令。新增连接 API 回归和已有六条取消回归均通过。真实 CLI 与 macOS 进程组行为待复测。另从 16 的 bundle 独立克隆，git fsck、完整 Node 语法和八组 mock、SQLite、版本检查均通过。

## 18 · 验证独立快聊进程争用保护线及强退后恢复
用两个独立 ask.mjs 进程、隔离 HOME 和预加载本地假 fetch 验证。第一进程预占后阻塞，第二进程在发送前被既有保护线挡回；强退第一进程后第三次请求成功，仅计费模拟返回的 3 Token。覆盖先前单进程 mock 缺少的 PID 回收与 CLI 参数传递。无真实模型请求。

## 19 · 断流异常仍入账已收到的 Token，保留步骤用量
模拟 SSE 含 usage 后抛 socket error。原实现跳过计数和 onUsage，现将计数放入 finally，并在异常时透传已获得的用量，完整和不完整工具流均不重发。agent-host 发出累计 usage，Swift 非终态按快照覆盖，终态仍沿用原汇总，避免重复累加。Node 流式异常、原工具循环、日计数与跨进程用例通过；Swift 消费端待实测。

## 20 · 让独立用量事件绕过仅处理文本的批处理分支
复核 19 发现单独 usage 事件被 isStreamOnly 判为可批处理，但 StreamBatch 不存该字段。改走完整事件分发，在 done 未附 usage 时保留已收到的统计。用伪造流运行 agent-host 的 run 入口核对 delta、usage 和失败顺序；增加 Swift mock-host 中途失败、内存和重载断言。Node 通过，Swift 测试待 macOS。

## 21 · 取消完成前写回最后一批已接收流式内容
停止时定时刷新已禁用，原退出分支先 completeStep 再提前返回，导致 120 ms 内尚未刷新的尾部丢失。将 batch.drain 提前到取消判定前，仍按 ticket 隔离，不将取消改为成功。模拟宿主在 SIGTERM 后发出尾片，Node 验证发送；Swift 断言停止后仍持久保存尾片，待 macOS 运行。

## 22 · 未闭合代码围栏只检查新增行和跨片段结束符
第 08 版对长代码块仍每轮拆分全部行。新增开放围栏状态，已完成行保留，只重查上一尾行和新增内容；闭合、替换或 CR 退回原解析器。仅在稳定边界后首行确定为围栏时启用。新增 500 行多片段 Swift 全量对照和分片结束测试。Linux 仅运行等价输入模型与源码检查，Swift 编译、字符串复制成本和实际性能待测，前缀比对仍为线性。
