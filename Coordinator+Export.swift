import AppKit
import SwiftUI

extension Coordinator {
    // MARK: - Markdown 复盘导出
    func exportMarkdown()->String {
        var lines:[String]=[
            "# \(job.name)",
            "",
            "- 更新时间：\(job.updated.formatted(date:.abbreviated,time:.shortened))",
            "- 类型：\(job.isSideChat ? "局部私聊分支（\(job.sourceLabel ?? "主线")）" : "主工程任务")",
            "- 状态：\(job.label)"
        ]
        if let ws=effectiveWorkspacePath {lines.append("- 绑定工程目录：`\(ws)`")}
        lines.append("")
        if let excerpt=job.sourceExcerpt,!excerpt.isEmpty {
            lines.append("## 拉出私聊的原文摘录")
            lines.append("")
            lines.append("```")
            lines.append(excerpt)
            lines.append("```")
            lines.append("")
        }
        for (i,s) in job.steps.enumerated() {
            let branchTag=s.branchIndex.map{" · v\($0)"} ?? ""
            let timing=s.elapsedMs.map{String(format:" · %.1fs",Double($0)/1000)} ?? ""
            lines.append("## 第 \(i+1) 步 · \(s.speakerTitle)\(branchTag)（\(s.status.label)\(timing)）")
            lines.append("")
            if let target=s.addressedTo {lines.append("- 本轮派发给 @"+target)}
            if let refs=s.contextRefs,!refs.isEmpty {
                lines.append("- 读取上下文：" + refs.map{"\($0.label) (\($0.speaker))"}.joined(separator:"、"))
            }
            if let files=s.filesRead,!files.isEmpty {
                lines.append("- 本机文件与操作：" + files.joined(separator:"、"))
            }
            if let usage=s.usage {
                lines.append("- Token 用量：输入 \(usage.input) · 缓存读取 \(usage.cached)")
            }
            if !s.plan.effort.isEmpty {lines.append("- 推理档位：\(s.plan.effort)")}
            if let v=s.verdict {lines.append("- 审阅裁决：\(v)")}
            lines.append("")
            lines.append("### 输入")
            lines.append(s.plan.text)
            lines.append("")
            if let stages=s.stages,!stages.isEmpty {
                lines.append("### 分阶段过程")
                for st in stages {
                    let stTime=st.elapsedMs.map{String(format:" (%.1fs)",Double($0)/1000)} ?? ""
                    lines.append("#### \(st.index). \(st.title) — \(st.role) [\(st.model)] · \(st.statusLabel)\(stTime)")
                    if let out=st.output,!out.isEmpty {lines.append(out)}
                    if let err=st.error,!err.isEmpty {lines.append("> 错误：\(err)")}
                    lines.append("")
                }
            }
            if let pkt=s.packet,s.verdict=="ready" {
                lines.append("### 工程计划")
                lines.append(pkt)
                lines.append("")
            } else if !s.output.isEmpty {
                lines.append("### 输出")
                lines.append(s.output)
                lines.append("")
            }
        }
        return lines.joined(separator:"\n")
    }
}
