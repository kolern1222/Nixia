# Sonnet 返工记录（第 170 版基础）

基于行中审计报告 `.sonnet-audit-input.md`（不入库）逐项核实后实施。原则：不新增功能/限额/截断，不改权限与协议门槛，不重写模块；每项独立验证、独立提交。

## v171 — F1：HostEventReader 丢弃可观测性（不截断正文）

- 文件：`HostProtocol.swift` 新增可选 `onDrop` 回调（默认 `nil`，旧调用形状不变）；解码失败报 `decode`，单行超限报 `oversized`（原有 terminate + 清空 pending 语义不变）。
- 文件：`Coordinator+Runner.swift` 两个调用点传入处理器：扫描路径在票据有效时设横幅；步骤路径写 `appendHostErrorLog` 并在步骤属于当前任务时设横幅。不修改正常事件路径、不截断 stage 输出、不改协议版本。
- 未采用审计原案第②项（Brain 终局 stage output 截断）：用户明确禁止截断正文；落盘步骤已由 checkpoint 保存，终局行超限时改为可观测（横幅+日志）而非丢正文。
- 验证：`bash tests/check-portable.sh`（临时 HOME、TZ=Asia/Shanghai、屏蔽 API 密钥）退出码 0。SwiftUI 部分 Linux 无法编译，未验证实机；改动为可选参数与闭包，调用点类型不变，属结构可查范围。
- 剩余风险：横幅可能被随后完成消息覆盖；统计计数未做（仅原因字符串）。

## v172 — F3：startStep 目标任务身份一致性

- 文件：`Coordinator+Runner.swift`。原 `runningJobIds[stepId] ?? job.id` 与 `jobs.first ?? job` 双重回退改为：优先登记值，缺失时按 step 归属在 `job+jobs` 中解析所属任务；仍解析不到则写 Host 日志并以失败终结该步，不再以当前选中任务的工作区/会话配置静默续跑。正常登记路径（全部 `startStep` 调用点均先经 `lockStep`）行为不变。
- `handoff()` 的同形回退未改：其唯一调用点紧跟 `lockStep` 且仅打开外部链接核对，不执行工作区代码，风险面不同，避免扩大改动。
- 验证：portable 退出码 0。SwiftUI Linux 未编译，guard/三元表达式为结构可查改动，实机未验证。

## v173 — F4：统计层静默点加日志（数值路径不变）

- `Coordinator+Usage.swift`：辅助标题回包逐行解码改为 do/catch 计数，丢弃行数 >0 时写 Host 日志；解码成功但非 done 的行与原来一样忽略，未改用量数值。
- `Quota.swift`：`Limits.read()` 在键存在但解码失败时记 `NSLog` 后仍回默认；`save()` 编码失败记 `NSLog`。二者成功路径与返回值完全不变。
- 验证：portable 退出码 0。Linux 未编译 Swift，实机未验证；改动仅为错误分支日志。

## v174 — F5：时间轴聚合改单遍（输出不变）

- `RelayTimeline.swift`：步骤卡片的失败/运行/读/改/命令计数与总时长由 5 次遍历（4×filter + last + compactMap）改为一次循环，`runningTrace` 仍取最后一个 running，计数口径逐项一致。未采纳"移入模型写路径"：那会改变数据模型、需在 Runner 增量维护，Linux 无法编译验证、回归面覆盖整个事件应用段，与最小修改冲突。
- 验证：portable 退出码 0；diff 仅该聚合块。实机性能未量化（无 Mac）。

## F6 — 已核实，未修改

- `MarkdownParser.Stream.blocks` 仅在空行/块结束处推进稳定边界，长单段无边界时尾部每 delta 全量 `parseBlocks` 属实。但审计建议的"换行即推进"会冻结段落续行，后续行若构成 Setext 标题下划线、列表续行或表格行将改变解析结果，属行为变化且 Linux 无法编译回归。列为未完成，建议待 Mac 实机 + 专用小测试后再议。

## F2 — 已核实，未修改

- `main.swift` ask 通道确为 `Int.max` 无界 drain 属实。但最终答案仍须整体进入内存展示，设上限即输出截断（用户明令禁止），落盘分流属新行为且 Swift 未验证。触发需本地 CLI 异常无限输出，概率待实机。列为未完成，不设新上限。

## v175 — S2：搜索 rg 纯函数共用

- `connections.mjs`：抽 `rgFilesArgs`/`rgSearchArgs`（参数数组逐项一致）与 `collectRgFilenameMatches`（`\0` 分割、40 条上限、空段断开语义不变；async 额外传入 abort 回调，sync 用默认假回调）。两条路径的 exec 选项、超时、错误分支均原样保留在调用点。
- 验证：`node tests/test-search.mjs` 通过（含 sync/async 各查询与 fallback 夹具）；portable 退出码 0。

## v176 — S3：agent-host 纯控制逻辑小拆（分支主体不动）

- `agent-host.mjs`：从 `run()` 头部抽出模块级纯函数 `gatedEmit(publish,signal)`（取消后仅放行 usage 结算事件）与 `effectiveQuotaTokens(input,bypassQuota)`（bypass 时两额度归零）。codex/ds/brain/acp/action 分支、startingEvents、codexIdleReset、定时器与 finally 清理均未动。
- 未采纳按 kind_path 整段搬迁：run() 各 kind 经共享 emit/signal/transport 闭包交织，整段移动在 Linux 下只能靠 test-host 间接覆盖，风险高于收益；本次只拆可独立验证的两块。
- 验证：`node --check` 0；`tests/test-host.mjs` 全套通过（含 v463 bypassQuota、取消不发失败事件、idle 策略）；portable 退出码 0。

## S1 / S4 — 评估后不改

- S1（Coordinator 拆 JobStore/UsageService）：纯 SwiftUI 巨型类拆分在 Linux 无法编译验证，接口面（mutateJob/persist/banner 等）横跨全部扩展，强拆违反"不可验证不强拆"。仅记录，留待 Mac 上带完整构建时分步进行。本轮对 Coordinator 的改动限于 F1/F3/F4 的局部等价逻辑。
- S4：未加任何协议版本字段或门槛。F1 的丢弃原因仅在 Swift 本地横幅/日志内，不上线缆格式。
