# 184 后成批稳定性修复（仅本轮 A–E）

基线 184: ffdd070f4ff9ca237915d772ff90aa3e46a03b00；183 已经独立 ARM64 macOS 15.8.3/Xcode 16.4 CI 验收。本轮 184 原生产补丁保留，不调用实际模型服务或改公开库。不启动下一批。

- 184 测试补缺：SSE/普通 JSON × 两个 abort finish_reason 均真正带 list_dir 工具，验证原因诊断、无工具执行及第二次请求、一次结算，保留正常 stop/tool_calls、length 和缺 reason。独立进程 + 本地 fetch fixture + SQLite。
- A1 精确编辑在编辑专用读取时验证 UTF-8，拒绝会损伤非 UTF-8 字节的隐式重编码，正常容错读预览不变。真实 BOM、U+FFFD、CRLF、多处匹配及 $& 语义保留。
- A2 普通单链接、同用户且可读写、父目录可写文件采用同目录暂存，OS cp 复制旧元数据（Mac -p，GNU --preserve=all），核验 uid/gid/mode；完整写入及成功关闭后 rename，新文件直接在 wx fd 写完再关闭，包括 umask 0222 建立 0444 文件。真实 RLIMIT_FSIZE 重现并对照，注入写/最终close/rename。**延期边界**：硬链接、非普通文件、不可用于 metadata-copy/rename 的既有路径保留原地写入语义，仍存在短写风险；保留 inode/权限行为比本轮冒险改写优先。旧文件副本可能消耗额外空间/时间；Mac 的 ACL/xattr 用例需实际 CI。未承诺断电/COW、并发外部编辑与所有特殊文件无损。
- B1 将独立围栏与外部裸对象统一计数，避免首围栏提前裁决及外围 prose 不平衡括号吞后续围栏；有效 JSON 内部的反引号不重复计数。显式首 hold 兼容；歧义 ready 阶段不 execute，歧义 pass 阶段 uncertain。B2 现有 issues 必须为非空文本项组成的数组或 []，格式异常 uncertain，通过带问题仍降 fail；不抹掉已有交付。
- E1 Git 状态、文件名、stat、Diff 片段与未跟踪预览实际省略时在开头说明，原预算、取消、过滤及命令错误路径保持；E2 list_dir 在实际可见条目超过120时附总数和截断标志。真实临时仓、目录和 DS/Brain 本地工具二次请求验证。
- D 手动执行/定向修复保持原任务标头与短材料文本，长材料按原 scalar / context UTF-16 预算完整迁移至有序分段（尽量保留关键计划、问题于正文）；留空白与字形，超既有能力明确拒发。完整迁出 payload 存向后兼容可选 handoffContext，失败重试、模型分叉复用原始完整片段，无法重建或目标 Brain/AGY 不能承载则拒绝并引导原入口。原始历史不变。原截断强静态复算两例；本地真实 composeWithContext 对合成信封通过，不是真实 Swift 运行。
- C 只转发已报告用量；每个调用最新累计快照单独保存，进度+终帧不重复相加；失败、取消、成功、uncertain 保留已知用量。Swift 以冻结 preResumeUsage 为 base 合并当前累计快照，最终替换不叠进度。独立 host 替身加 SQLite 对照 140 与195 DS tokens；已有 Codex 启动未确认 active turn 时取消的窄未知归属边界仍延期，不捏造远端未报告费用。

复核：环境曾中断、临时副本消失；基于原始184和逐组已执行的源码/测试记录重建，重新执行各组红绿并将新检查点完整 Git 历史保存。重建的 commit hash 并非失联旧对象。Rerun Linux portable 只检查 Swift 入口构建输入（compiler simulated），不宣称 Mac 编译、原生 ledger/取消/重试或 xattr/ACL 实际运行已通过。须经独立审查与真实 Mac CI 后交付。

## 首次真实 Mac CI 的便携夹具修复

Mac run 52087730715 / job 161059005168，Node 22.24.0 的便携 test-host v481 在大型文件匹配断言处失败，原生构建尚未开始。对照 183 与冻结 eae036c，完整搜索实现逐字节一致（SHA-256 6d220c4435913bf2f44cd872e5f6e25e02a372d256818a4669504faae4073b1e）；Linux 真实 rg 和仅在测试模块强制 rgBin 不可用分别运行原 77,018 字节夹具：两版真实 rg 均命中 large.swift 第11001行；两版无 rg fallback 均不命中，原断言均失败。CI旧日志无 rg 可执行路径记录，故并未证明 Mac 未安装 rg。

该测试把可选 rg 的 512 KiB 内容搜索能力强加给只扫描 <=64 KiB 的既有 JS fallback。保持生产逻辑与预算逐字节不变，仅增强测试：原大型文件保留且增加小文件；已配置可执行 rg 时要求两个精确匹配，缺失时要求小文件精确命中和实际 fallback；另强制无 rg 测 65,536/65,537 字节临界和大文件名可检索，实有 rg 则两个临界都必须匹配。实际 Mac 待重新跑全门禁。

## 第二次 Mac CI 的 telemetry 入口修复

Mac run 52088699876 / job 161062077160：大型文件搜索及文件完整性测试已过，portable 在 tests/telemetry-windows.mjs:50 的 Unicode/# 复制 CLI 返回空 stdout、JSON.parse 失败，真实 native 尚未运行。182后本批没有改 telemetry.mjs。独立 Linux POSIX 目录符号链接和文件别名实际复现：Node ESM import.meta.url 是正则真实路径，argv[1] 保留调用的符号链接别名；旧入口比较失败而退出0、stderr/ stdout均为空，完全符合实际错误形态。Mac /var→/private/var 是高度吻合的路径机制，但没有此次 Mac 实际路径对比日志，不宣称独立确认 runner 使用了该别名。

修生产 CLI 入口最小路径比较：词法路径相同仍快路径；不同则比较双方 realpath、失败（如 argv 未给定/不存在）返回 false。原 Unicode/# 文件、实际目录/文件符号链接、普通 import 以及不存在/缺省 argv 的回归在 Linux 全通过；CLI 统计与缓存实现未改。下一次真实 Mac 独立门禁须运行便携、构建、原生测试。
