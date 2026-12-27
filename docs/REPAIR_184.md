# 184 定向修复：DeepSeek 明确中止的回复不得记作成功

基线提交 `71b200bf18e0ce69e8b59560af437483a2bd0f16`（183）。本版只改 `deepseek.mjs` 一处共用逐轮结果：已结算用量、已处理取消及底层错误之后、派发工具或返回成功之前，`finish_reason` 为 `insufficient_system_resource` 或 `content_filter` 时返回简短中文错误诊断（本轮未完成），不拼接残稿、不自动重试。已流式交付的片段与真实用量保留；缺省/未知结束理由不判失败；推荐入口既有非 stop 拒绝不变。

回归：`tests/test-aborted-finish.mjs`（由现有 portable 的 `tests/test-*.mjs` 门发现）以内建替身 fetch 经真实进程入口 `ask.mjs deepseek off chat` 与 `agent-host.mjs` 复现并验证：两种中止理由 × SSE/JSON、快速问答退出码 3、工作台无 `done:true`、中止工具批次零派发（仅一次 fetch、SQLite calls +1 / total +9、用量 7/2），以及正常 stop、纯正文 length 提示、正常 tool_calls 次轮等对照。修复前该测试在 183 上为红（问答退出 0 且残稿作答案）。

未验证：GUI 显示、真实服务、原生构建、线上费用均未测，仅本地模拟。
