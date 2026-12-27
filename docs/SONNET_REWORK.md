# Sonnet 返工记录（第 170 版基础）

基于行中审计报告 `.sonnet-audit-input.md`（不入库）逐项核实后实施。原则：不新增功能/限额/截断，不改权限与协议门槛，不重写模块；每项独立验证、独立提交。

## v171 — F1：HostEventReader 丢弃可观测性（不截断正文）

- 文件：`HostProtocol.swift` 新增可选 `onDrop` 回调（默认 `nil`，旧调用形状不变）；解码失败报 `decode`，单行超限报 `oversized`（原有 terminate + 清空 pending 语义不变）。
- 文件：`Coordinator+Runner.swift` 两个调用点传入处理器：扫描路径在票据有效时设横幅；步骤路径写 `appendHostErrorLog` 并在步骤属于当前任务时设横幅。不修改正常事件路径、不截断 stage 输出、不改协议版本。
- 未采用审计原案第②项（Brain 终局 stage output 截断）：用户明确禁止截断正文；落盘步骤已由 checkpoint 保存，终局行超限时改为可观测（横幅+日志）而非丢正文。
- 验证：`bash tests/check-portable.sh`（临时 HOME、TZ=Asia/Shanghai、屏蔽 API 密钥）退出码 0。SwiftUI 部分 Linux 无法编译，未验证实机；改动为可选参数与闭包，调用点类型不变，属结构可查范围。
- 剩余风险：横幅可能被随后完成消息覆盖；统计计数未做（仅原因字符串）。
