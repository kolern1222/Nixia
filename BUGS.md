# 历史修复记录

以下是本地 4.9.9 开发期间记录的修复与验证用例。它们不代表公开版已覆盖所有环境。当前限制见 [已知问题](KNOWN_ISSUES.md)。

- [x] B01 Git 快照期间新草稿与附件可能丢失 · 验证 tests/persistence.swift 单发改草稿、并行追加附件
- [x] B02 Worktree 合入或清理后写库失败却显示成功 · 验证 tests/persistence.swift 注入清理后写库失败并重试，tests/relay.swift 合入及切换任务
- [x] B03 AGY 额度错误被记录为成功 · 验证 tests/test-host.mjs 模拟额度提示与 end_turn 同时到达
- [x] B04 单路停止覆盖其他分支的状态 · 验证 tests/persistence.swift 并行保留一路继续执行及状态检查
- [x] B05 切换模型后复用错误的窗口上限 · 验证 tests/persistence.swift 同一服务跨模型窗口隔离
- [x] B06 压缩期间重复发送，旧摘要失效 · 验证 tests/persistence.swift 压缩期间禁止执行，保留编辑
- [x] B07 搜索结果达到行数或文件数量上限却无截断标记 · 验证 tests/test-search.mjs 两种调用方式的内容、文件名与单文件截断
- [x] B08 变更面板重命名统计及按基准还原新增文件不正确 · 验证 tests/persistence.swift 含制表符和箭头的重命名统计，对比已提交新增文件还原后暂存区保持不变
- [x] B09 回滚不能恢复原有未跟踪文件的内容 · 验证 tests/persistence.swift 修改与删除后恢复未跟踪普通文件，容量与排除规则见 README
- [x] B10 Brain 多条上下文可能挤掉工程记忆 · 验证 tests/test-brain.mjs 九条以上材料仍向各阶段传递工程记忆
- [x] B11 Brain 修订会截掉长方案后半段 · 验证 tests/test-brain.mjs 16000 字前序方案末尾及修订要求
- [x] B12 压缩超时后用量统计可能丢失 · 验证 tests/test-deepseek.mjs 及 tests/persistence.swift 已返回用量在超时回退时保留，未返回用量时提示未知
- [x] B13 宿主被强制结束后可能留下子进程 · 验证 tests/test-cancel.mjs 强杀宿主后逐个检查模拟 CLI 与忽略 TERM 的后代均退出，重复 8 次
- [x] B14 写库失败期间强退可能丢失内存中的最后回复 · 验证 tests/persistence.swift 模拟写库失败后重新打开，保留同任务其他步骤并跳过损坏及过期记录。要求恢复文件所在目录仍可写
- [x] B15 部分执行入口同步创建 Git 快照可能阻塞界面 · 验证 tests/persistence.swift 重试进入后台准备，输入变化取消发送，复用 Brain 与分叉测试
- [x] B16 切换仓库后旧的还原确认可能作用到同名文件，待复现 · 验证 tests/persistence.swift 刷新到有同名文件的新仓库后，同步和异步还原都拒绝旧请求
- [x] B17 后台队列仍在主线程创建 Git 快照，异步准备时还需支持停止与重新开始 · 验证 tests/persistence.swift 准备期间停止，重启队列仅执行一轮
- [x] B18 DeepSeek 流式只返回部分正文后中断，可能被记录为完成 · 验证 tests/test-deepseek.mjs 断流保留已输出的片段并返回错误
- [x] B19 DeepSeek 明确中止终态（insufficient_system_resource / content_filter）可能被记作成功并继续派发工具 · 验证 tests/test-aborted-finish.mjs 问答与工作台进程入口两种理由×SSE/JSON、工具批次零派发与用量结算，见 docs/REPAIR_184.md
