# 第 176 版后的定向修复

本分支从 5968a18 开始，保留 170 / 176 及 S2、S3。以下是作者修复记录，不代替独立复核或 macOS 准入。

1. **标题与运行日志**：复核到 Usage.swift 的标题回调引用了 Runner.swift 的私有方法。两处改用同一模块内的 HostErrorLog；沿用现有目录、格式、轮转阈值与尾部保留量。进程内共用一把锁覆盖检查、轮转与追加，标题与运行写入不会彼此穿插。未引入锁文件或跨进程保证。日志沿用尽力写入语义，文件系统拒写仍可能失败。

2. **工具时间轴**：将步骤卡片 ViewBuilder 中的循环和赋值移入独立的 ToolTimelineSummary 值计算。仍取最后一个 running，未知类别的时长也计入；未改变 160 条窗口展示或历史数据。已在 macOS workspace-check 的 Swift 源码中加入旧口径对照，包括 159/160/161 边界；本机无 swiftc，尚未执行此原生测试，未测渲染速度。

3. **扫描与步骤坏行**：每个 reader 在自己的读取线程只累加两种原因；对有效事件传递两个整数的值快照。终局照常实时处理：保留成败、暂停或取消与原正文，诊断追加到终态横幅／步骤 note。EOF、中断、停止也保留计数。读流返回时，完整计数最多追加一条诊断日志（含运行票据；步骤另含步骤 ID）；已终结票据的后续坏行仅进该次日志，不去改下一任务的 UI。正常无坏行不写额外日志。原有 oversized 行为只针对分块读取时未完成的尾记录；未设新上限，仍不能恢复损坏正文。

4. **启动登记**：七个 startStep 调用显式传入刚保存的任务 ID。仅当当前 ticket、runner 及该任务内 running 步骤都吻合才启动 host；单独缺 job 映射可据提交 ID 补全，错误映射拒绝启动并走原任务的失败、落盘和 returned 路径，旧票据不撤销新调用。若内存没有该步骤，先按精确 job ID 查库，只恢复同一条仍 running 的记录用于失败收尾，**不据此启动 host**；已有内存任务只有其余步骤 ID 顺序一致才回填缺行。若记录已删、已终结、冲突或无法安全读取，不编造历史、不覆盖其他任务：释放本次登记、写日志并通知 UI／队列停止。没有可写记录时不能声称成功落盘。普通启动、流式处理、额度和权限未变。异常是故障注入，不是正常入口已复现。

**日志轮转的目标平台测试**：macOS workspace-check 中新增本地临时日志夹具，先置 270,000 字节再并行追加 64 个唯一标记，断言轮转后每个标记各保留一次。生产与测试走同一个加锁写入方法，测试使用临时文件。此测试源码已加入，Linux 未运行。

**其余原生覆盖**：已有的延迟停止夹具在收到 SIGTERM 后插入坏行，原断言继续检查 stopped、尾片与用量，并检查 SQLite note 有 1 条解码失败。坏行成功、显式错误与 EOF 另通过 submit 到本地 mock 的流程断言，含重新读库。历史维护记录已区分旧行为、源码核对、真实 rg、规则转写与未跑的真实 SwiftUI。不得将 Linux portable 的 compiler simulated 结果表述为构建成功。

## 183 — 真实 Mac CI 发现的新增测试编译问题

冻结 182 的首次私有 GitHub Mac CI 已完成生产 `bash build.sh`，真实 SwiftUI 应用编译、临时 ad-hoc 签名及打包成功（1m56s）；但 Native workspace mock regressions 步骤未通过，编译器在新增时间轴测试的复杂 map / 联合 assert 推断表达式报 “the compiler is unable to type-check this expression in reasonable time”。没有证据表明生产代码因此需要改动。

183 只修改该新增测试：核对 JobModels.swift 中 ToolTrace 的 String ID/kind/title/status，String? detail/output，Int? exitCode/durationMs，成员顺序及 Equatable；改用明确类型、逐项构造和六条独立断言。以原多次 filter/last/compactMap/reduce 口径为独立预期，保留所有 0/1/6/159/160/161 条目边界和 nil、unknown、最后 running 等覆盖。其余测试、生产 Swift/Node 文件保持 182 字节不变。真实 Mac 测试需在下一轮 CI 重跑；Linux 的 portable 不能作为 native 编译通过的依据。
