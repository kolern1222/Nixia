import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension RelayView {
    // MARK: - 私聊摘录横幅
    @ViewBuilder
    var sideExcerptBanner:some View {
        if desk.job.isSideChat,let excerpt=desk.job.sourceExcerpt,!excerpt.isEmpty {
            VStack(alignment:.leading,spacing:6){
                HStack(spacing:8){
                    Label("私聊聚焦片段 · \(desk.job.sourceLabel ?? "主线摘录")",systemImage:"quote.opening")
                        .font(.system(size:11.5,weight:.semibold)).foregroundStyle(rust)
                    Spacer()
                    Toggle("发送时附带此摘录",isOn:$desk.includeSideExcerpt).toggleStyle(.checkbox).font(.system(size:11))
                    Button(showExcerptFull ? "收起":"展开"){showExcerptFull.toggle()}.font(.system(size:11)).foregroundStyle(rust)
                }
                Text(excerpt)
                    .font(.system(size:11.5)).foregroundStyle(ink.opacity(0.9)).textSelection(.enabled)
                    .lineLimit(showExcerptFull ? nil : 3)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }.padding(10).background(oatColor(0xfef3e6),in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(rust.opacity(0.28)))
        }
    }

    // MARK: - 单步卡片渲染
    private func toolIcon(_ kind:String)->String {
        switch kind {
        case "command":return "terminal"
        case "edit":return "pencil.line"
        case "write":return "doc.badge.plus"
        case "search":return "magnifyingglass"
        case "read":return "doc.text"
        default:return "wrench.and.screwdriver"
        }
    }

    @ViewBuilder private func stepInput(_ step:RelayStep)->some View {
        if let imgs=step.attachedImages,!imgs.isEmpty {
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:5){
                    ForEach(imgs,id:\.self){name in
                        HStack(spacing:3){
                            Image(systemName:"photo").font(.system(size:9.5))
                            Text(name).lineLimit(1)
                        }.font(.system(size:10.5)).foregroundStyle(rust)
                        .padding(.horizontal,7).padding(.vertical,2)
                        .background(oatColor(0xfbe5d3),in:Capsule())
                    }
                }
            }.frame(height:20)
        }
        // 可折叠工具调用与命令输出时间线（优先展示结构化 toolTraces；旧记录回退 filesRead）
        if let traces=step.toolTraces,!traces.isEmpty {
            let groupKey="tl-"+step.id.uuidString
            let isOpen=expandedTools.contains(groupKey)
            let failCount=traces.filter{$0.status=="failed"}.count
            let runningTrace=traces.last(where:{$0.status=="running"})
            VStack(alignment:.leading,spacing:4){
                Button{
                    if isOpen {expandedTools.remove(groupKey)}
                    else {expandedTools.insert(groupKey)}
                }label:{
                    HStack(spacing:6){
                        if runningTrace != nil {
                            ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width:10,height:10)
                        } else {
                            Image(systemName:failCount>0 ? "exclamationmark.triangle.fill":"terminal")
                                .font(.system(size:10)).foregroundStyle(failCount>0 ? rust:sage)
                        }
                        let readN=traces.filter{$0.kind=="read" || $0.kind=="search"}.count
                        let editN=traces.filter{$0.kind=="write" || $0.kind=="edit"}.count
                        let cmdN=traces.filter{$0.kind=="command"}.count
                        let totalMs=traces.compactMap(\.durationMs).reduce(0,+)
                        let parts=[readN>0 ? "读 \(readN)":nil,editN>0 ? "改 \(editN)":nil,cmdN>0 ? "命令 \(cmdN)":nil].compactMap{$0}
                        let durStr=totalMs>=1000 ? String(format:" · %.1fs",Double(totalMs)/1000) : ""
                        let summarySuffix=parts.isEmpty ? "" : (" · "+parts.joined(separator:" / "))
                        let windowLabel=traces.count>=160 ? "最近 ":""
                        Text("工作过程 · \(windowLabel)\(traces.count) 次\(summarySuffix)\(durStr)")
                            .font(.system(size:11,weight:.medium)).foregroundStyle(failCount>0 ? rust:sage)
                            .lineLimit(1)
                        if failCount>0 {
                            Text("\(failCount) 失败").font(.system(size:9.5,weight:.semibold)).foregroundStyle(rust)
                                .padding(.horizontal,5).padding(.vertical,1).background(oatColor(0xfbe5d3),in:Capsule())
                        }
                        if let rt=runningTrace {
                            Text(rt.detail ?? rt.title).font(.system(size:10.5,design:.monospaced)).foregroundStyle(quiet).lineLimit(1).truncationMode(.tail)
                        }
                        Spacer()
                        Image(systemName:isOpen ? "chevron.up":"chevron.down").font(.system(size:8.5)).foregroundStyle(quiet)
                    }
                    .padding(.horizontal,8).padding(.vertical,4.5)
                    .background(oatColor(0xf7f1e8),in:RoundedRectangle(cornerRadius:8))
                    .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(line.opacity(0.6)))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)

                if isOpen {
                    VStack(alignment:.leading,spacing:4){
                        ForEach(traces){tr in
                            let itemKey=step.id.uuidString+"-tr-"+tr.id
                            let itemOpen=expandedTools.contains(itemKey)
                            let hasOutput = !(tr.output?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ?? true)
                            let resolved = (tr.kind == "read" || tr.kind == "write" || tr.kind == "edit")
                                ? tr.detail.flatMap{FileLinkResolver.parseTarget($0,workspace:desk.effectiveWorkspacePath,vmRelaxed:desk.vmRelaxedMode)}
                                : nil
                            VStack(alignment:.leading,spacing:3){
                                HStack(spacing:5){
                                    Circle()
                                        .fill(tr.status=="failed" ? rust : tr.status=="running" ? oatColor(0xd99b52) : sage)
                                        .frame(width:5.5,height:5.5)
                                    Image(systemName:toolIcon(tr.kind)).font(.system(size:9.5)).foregroundStyle(quiet)
                                    if let r=resolved {
                                        Button{workbench.openFile(r.url,lineRange:r.lineRange)}label:{
                                            Text(tr.detail ?? tr.title).font(.system(size:10.5,design:.monospaced)).foregroundStyle(sage).underline().lineLimit(1).truncationMode(.middle)
                                        }.buttonStyle(.plain)
                                    } else {
                                        Text(tr.detail?.isEmpty == false ? tr.detail! : tr.title)
                                            .font(.system(size:10.5,design:.monospaced)).foregroundStyle(ink.opacity(0.9)).lineLimit(1).truncationMode(.tail)
                                    }
                                    Spacer(minLength:4)
                                    if let ec=tr.exitCode {
                                        Text("exit \(ec)")
                                            .font(.system(size:9,weight:.semibold,design:.monospaced))
                                            .foregroundStyle(ec == 0 ? sage:rust)
                                            .padding(.horizontal,4).padding(.vertical,0.5)
                                            .background((ec == 0 ? sage:rust).opacity(0.14),in:Capsule())
                                    }
                                    if let ms=tr.durationMs {
                                        Text(ms>=1000 ? String(format:"%.1fs",Double(ms)/1000) : "\(ms)ms")
                                            .font(.system(size:9.5).monospacedDigit()).foregroundStyle(quiet)
                                    }
                                    if hasOutput {
                                        Button{
                                            if itemOpen {expandedTools.remove(itemKey)}
                                            else {expandedTools.insert(itemKey)}
                                        }label:{
                                            Image(systemName:itemOpen ? "chevron.up":"chevron.down")
                                                .font(.system(size:8.5)).foregroundStyle(quiet)
                                                .frame(width:16,height:14).contentShape(Rectangle())
                                        }.buttonStyle(.plain)
                                    }
                                }
                                if itemOpen,let out=tr.output,!out.isEmpty {
                                    ScrollView(.horizontal,showsIndicators:false){
                                        Text(out)
                                            .font(.system(size:10,design:.monospaced))
                                            .foregroundStyle(ink.opacity(0.88))
                                            .textSelection(.enabled)
                                            .frame(maxWidth:.infinity,alignment:.leading)
                                    }
                                    .padding(6)
                                    .background(paper,in:RoundedRectangle(cornerRadius:6))
                                    .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(line.opacity(0.55)))
                                }
                            }
                            .padding(.horizontal,7).padding(.vertical,4)
                            .background(oatColor(0xfcf7f0),in:RoundedRectangle(cornerRadius:7))
                        }
                    }
                }
            }
        } else if let files=step.filesRead,!files.isEmpty {
            let hasOps=files.contains{$0.hasPrefix("写入: ") || $0.hasPrefix("编辑: ") || $0.hasPrefix("改动: ") || $0.hasPrefix("命令: ") || $0.hasPrefix("Turbo: ")}
            let visible=files.count>24 ? Array(files.prefix(24)) : files
            ScrollView(.horizontal,showsIndicators:false){
                LazyHStack(spacing:5){
                    Text(hasOps ? "本机操作:":"已读文件:").font(.system(size:10.5)).foregroundStyle(sage)
                    ForEach(visible,id:\.self){f in
                        if let resolved=FileLinkResolver.parseTarget(f,workspace:desk.effectiveWorkspacePath,vmRelaxed:desk.vmRelaxedMode) {
                            Button{workbench.openFile(resolved.url,lineRange:resolved.lineRange)}label:{
                                HStack(spacing:3){
                                    Image(systemName:"doc.text").font(.system(size:9.5))
                                    Text(f).lineLimit(1).underline()
                                }.font(.system(size:10.5)).foregroundStyle(sage)
                                .padding(.horizontal,7).padding(.vertical,2)
                                .background(sage.opacity(0.11),in:Capsule())
                            }.buttonStyle(.plain).help("点击预览 \(resolved.url.path)")
                        } else {
                            HStack(spacing:3){
                                Image(systemName:"doc.text").font(.system(size:9.5))
                                Text(f).lineLimit(1)
                            }.font(.system(size:10.5)).foregroundStyle(sage)
                            .padding(.horizontal,7).padding(.vertical,2)
                            .background(sage.opacity(0.11),in:Capsule())
                        }
                    }
                    if files.count>24 {
                        Text("+\(files.count-24) 项").font(.system(size:10.5,weight:.medium)).foregroundStyle(quiet)
                            .padding(.horizontal,7).padding(.vertical,2)
                            .background(oatColor(0xf7efe4),in:Capsule())
                    }
                }
            }.frame(height:22)
        }
        if let refs=step.contextRefs,!refs.isEmpty {
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:5){
                    Text("读取上下文:").font(.system(size:10.5)).foregroundStyle(quiet)
                    ForEach(refs){ref in
                        Text("\(ref.label) · \(ref.speaker)")
                            .font(.system(size:10.5)).foregroundStyle(rust)
                            .padding(.horizontal,7).padding(.vertical,2)
                            .background(oatColor(0xfaf0e4),in:Capsule())
                    }
                }
            }
        }

        if step.status != .note {
            DisclosureGroup("输入：\(step.plan.clean.prefix(54))\(step.plan.clean.count>54 ? "…":"")"){
                Text(step.plan.text).font(.system(size:12)).foregroundStyle(ink.opacity(0.9))
                    .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(.top,3)
            }.font(.system(size:11.5)).foregroundStyle(quiet)
        }

    }

    @ViewBuilder private func stepStages(_ step:RelayStep)->some View {
        // 多阶段协作进度与流式卡片（支持 3 步规划与第 4 步 Turbo 执行）
        if let stages=step.stages,!stages.isEmpty {
            VStack(alignment:.leading,spacing:6){
                ScrollView(.horizontal,showsIndicators:false){
                    HStack(spacing:6){
                        ForEach(stages){st in
                            let active=st.status=="running"
                            let done=st.status=="done"
                            HStack(spacing:4){
                                Image(systemName:done ? "checkmark.circle.fill" : active ? "rays" : st.status=="hold" ? "exclamationmark.triangle.fill" : st.status=="failed" ? "xmark.circle.fill" : "circle")
                                    .font(.system(size:10.5))
                                    .foregroundStyle(done ? sage : active || st.status=="hold" ? rust : st.status=="failed" ? .red : quiet)
                                Text("\(st.index). \(st.role)").font(.system(size:11,weight:active ? .semibold:.medium)).lineLimit(1)
                                if let ms=st.elapsedMs {
                                    Text(String(format:"%.1fs",Double(ms)/1000)).font(.system(size:10).monospacedDigit()).foregroundStyle(quiet)
                                }
                            }.fixedSize().padding(.horizontal,8).padding(.vertical,3.5)
                            .background(active ? oatColor(0xfbe5d3):oatColor(0xf7efe4),in:Capsule())
                        }
                    }
                }

                ForEach(stages){st in
                    let key=step.id.uuidString+"-"+st.id
                    let isOpen=st.status=="running" || st.status=="hold" || st.status=="failed" || expandedStages.contains(key) || (step.status == .paused && st.index == step.pausedAfterStage)
                    VStack(alignment:.leading,spacing:5){
                        Button{
                            if expandedStages.contains(key){expandedStages.remove(key)}
                            else{expandedStages.insert(key)}
                        }label:{
                            HStack(spacing:6){
                                Text("\(st.index) / \(max(3,st.total))  \(st.title)").font(.system(size:11.5,weight:.semibold)).foregroundStyle(ink)
                                Text("· \(st.role)").font(.system(size:11)).foregroundStyle(rust)
                                Spacer()
                                if let ms=st.elapsedMs {Text(String(format:"%.1fs",Double(ms)/1000)).font(.system(size:10.5).monospacedDigit()).foregroundStyle(quiet)}
                                Text(st.statusLabel).font(.system(size:10.5)).foregroundStyle(st.status=="done" ? sage : st.status=="running" ? rust : quiet)
                                Image(systemName:isOpen ? "chevron.up":"chevron.down").font(.system(size:9)).foregroundStyle(quiet)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)

                        if isOpen {
                            if let refs=st.refs,!refs.isEmpty {
                                Text("本阶段材料：" + refs.joined(separator:" + ") + (st.inputChars.map{" · \($0) 字"} ?? ""))
                                    .font(.system(size:10.5)).foregroundStyle(quiet)
                            }
                            if st.status == "running",let buf=desk.activeLiveBuffer(for:step.id) {
                                LiveStageOutputView(
                                    buffer:buf,
                                    stageId:st.id,
                                    fallbackText:st.output ?? "",
                                    workspacePath:desk.effectiveWorkspacePath,
                                    onPreviewHTML:{workbench.openHTMLSnippet($0,baseDir:desk.effectiveWorkspacePath)},
                                    onBringCommandOutput:{bringCommandOutputToDraft($0)}
                                )
                            } else if let out=st.output,!out.isEmpty {
                                MarkdownTextView(
                                    out,
                                    fontSize:12.5,
                                    lineSpacing:3.5,
                                    isStreaming:st.status=="running",
                                    workspacePath:desk.effectiveWorkspacePath,
                                    onPreviewHTML:{workbench.openHTMLSnippet($0,baseDir:desk.effectiveWorkspacePath)},
                                    onBringCommandOutput:{bringCommandOutputToDraft($0)}
                                )
                            } else if st.status=="running" {
                                HStack(spacing:6){
                                    ProgressView().controlSize(.mini)
                                    Text("等待该阶段返回流式内容…").font(.system(size:11.5)).foregroundStyle(quiet)
                                }
                            }
                            if let err=st.error,!err.isEmpty {
                                Text("错误：\(err)").font(.system(size:11.5)).foregroundStyle(.red)
                            }
                        }
                    }.padding(9).background(oatColor(0xfcf7f0),in:RoundedRectangle(cornerRadius:10))
                    .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(st.status=="running" ? rust.opacity(0.45):line.opacity(0.6)))
                }
            }
        }

    }

    @ViewBuilder private func stepGate(_ step:RelayStep)->some View {
        // 步间暂停内联审核与微调面板
        if step.status == .paused,let pausedStage=step.pausedAfterStage {
            let editKey="\(step.id.uuidString)-\(pausedStage)"
            VStack(alignment:.leading,spacing:7){
                Label(pausedStage==1 ? "第 1 步暂停：核对或微调验收标准后继续设计" : pausedStage==2 ? "第 2 步暂停：核对或微调设计方案后进入独立审阅" : "第 3 步审阅通过：确认或微调工程计划后放行主控落地执行",systemImage:"pause.circle.fill")
                    .font(.system(size:12,weight:.semibold)).foregroundStyle(rust)
                TextEditor(text:Binding(
                    get:{
                        if gateEditKey != editKey {
                            return pausedStage==1 ? (step.stageCriteria ?? "") : pausedStage==2 ? (step.stageProposal ?? "") : (step.packet ?? "")
                        }
                        return pausedStage==1 ? gateCriteria : pausedStage==2 ? gateProposal : gatePacket
                    },
                    set:{val in
                        gateEditKey=editKey
                        if pausedStage==1 {gateCriteria=val} else if pausedStage==2 {gateProposal=val} else {gatePacket=val}
                    }
                )).font(.system(size:12)).frame(height:pausedStage==1 ? 72:110).padding(6)
                .background(paper,in:RoundedRectangle(cornerRadius:8)).overlay(RoundedRectangle(cornerRadius:8).stroke(rust.opacity(0.4)))
                HStack{
                    Text("已跳过前面已完成步骤，不重复计费。").font(.caption).foregroundStyle(quiet)
                    Spacer()
                    Button(pausedStage==1 ? "放行第 2 步设计 →" : pausedStage==2 ? "放行第 3 步审阅 →" : "放行第 4 步落地执行 →"){
                        let c = (gateEditKey==editKey && pausedStage==1) ? gateCriteria : step.stageCriteria
                        let p = (gateEditKey==editKey && pausedStage==2) ? gateProposal : step.stageProposal
                        let k = (gateEditKey==editKey && pausedStage==3) ? gatePacket : step.packet
                        if let reason=desk.resumeQuotaReason(for:step),!desk.vmRelaxedMode {
                            activeAlert = .quotaResume(step.id,c,p,k,reason)
                        } else {
                            let bypass=desk.resumeQuotaReason(for:step) != nil
                            gateEditKey=""
                            desk.resumeBrainStep(step.id,editedCriteria:c,editedProposal:p,editedPacket:k,bypassQuota:bypass)
                        }
                    }.buttonStyle(WarmAction()).disabled(!desk.editable)
                }
            }.padding(10).background(oatColor(0xfff2e2),in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).stroke(rust.opacity(0.45)))
        }

    }

    @ViewBuilder private func stepHoldRevision(_ step:RelayStep)->some View {
        if step.plan.runner == .brain && step.status == .received && step.verdict == "hold" {
            let editKey=step.id.uuidString+"-hold"
            let reviewDefault=step.stages?.first(where:{$0.id=="review"})?.output ?? step.output
            VStack(alignment:.leading,spacing:7){
                Label("第 3 步审阅有异议（hold）：补充要求后可退回第 2 步定向修订",systemImage:"arrow.uturn.backward.circle.fill")
                    .font(.system(size:12,weight:.semibold)).foregroundStyle(rust)
                TextEditor(text:Binding(
                    get:{holdEditKey == editKey ? holdFeedback : reviewDefault},
                    set:{val in holdEditKey=editKey;holdFeedback=val}
                )).font(.system(size:12)).frame(height:92).padding(6)
                .background(paper,in:RoundedRectangle(cornerRadius:8)).overlay(RoundedRectangle(cornerRadius:8).stroke(rust.opacity(0.4)))
                HStack{
                    Text("复用第 1 步验收标准，不重复计费第 1 步。").font(.caption).foregroundStyle(quiet)
                    Spacer()
                    Button("带质询退回第 2 步修订 →"){
                        let fb = (holdEditKey == editKey) ? holdFeedback : reviewDefault
                        if let reason=desk.reviseQuotaReason(for:step),!desk.vmRelaxedMode {
                            activeAlert = .quotaRevise(step.id,fb,reason)
                        } else {
                            let bypass=desk.reviseQuotaReason(for:step) != nil
                            holdEditKey=""
                            desk.reviseHeldBrainStep(step.id,feedback:fb,bypassQuota:bypass)
                        }
                    }.buttonStyle(WarmAction()).disabled(!desk.editable)
                }
            }.padding(10).background(oatColor(0xfff2e2),in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).stroke(rust.opacity(0.45)))
        }
    }

    @ViewBuilder private func stepDelivery(_ step:RelayStep)->some View {
        if let vv=step.verifyVerdict {
            let vStage=step.stages?.first(where:{$0.id=="verify"})
            let leadRunner:Runner = step.plan.chain.neonLead ? .acp : .codex
            let leadName = step.plan.chain.lead
            let vIssues=step.verifyIssues ?? []
            let badgeColor:Color = vv == "pass" ? sage : vv == "fail" ? rust : quiet
            let badgeIcon = vv == "pass" ? "checkmark.seal.fill" : vv == "fail" ? "exclamationmark.octagon.fill" : "questionmark.circle.fill"
            let badgeTitle = vv == "pass" ? "第 5 步独立验收通过" : vv == "fail" ? "第 5 步独立验收未通过" : "第 5 步独立验收待人工确认"
            VStack(alignment:.leading,spacing:6){
                HStack(spacing:6){
                    Label(badgeTitle,systemImage:badgeIcon).font(.system(size:12,weight:.semibold)).foregroundStyle(badgeColor)
                    Spacer()
                    if let ms=vStage?.elapsedMs {
                        Text(String(format:"%.1fs",Double(ms)/1000)).font(.caption.monospacedDigit()).foregroundStyle(quiet)
                    }
                    if vv == "fail" {
                        Button{
                            let g=m.guardReason(leadRunner)
                            if let reason=g,!desk.vmRelaxedMode {activeAlert = .quotaVerifyFix(step,leadRunner,reason)}
                            else {desk.fixVerificationIssues(from:step,via:leadRunner,bypassQuota:g != nil)}
                        }label:{
                            Label("用 \(leadName) 定向修复",systemImage:"wrench.and.screwdriver.fill")
                                .font(.system(size:11,weight:.semibold)).foregroundStyle(.white)
                                .padding(.horizontal,9).padding(.vertical,3.5).background(rust,in:Capsule())
                        }.disabled(!desk.editable).help("按未通过问题清单定向修复")
                    }
                }
                if !vIssues.isEmpty {
                    VStack(alignment:.leading,spacing:2){
                        ForEach(Array(vIssues.enumerated()),id:\.offset){idx,issue in
                            Text("\(idx+1). \(issue)").font(.system(size:12)).foregroundStyle(ink).textSelection(.enabled)
                        }
                    }
                } else if let vOut=vStage?.output,!vOut.isEmpty {
                    Text(vOut).font(.system(size:12)).foregroundStyle(ink.opacity(0.9)).textSelection(.enabled)
                } else if let vErr=vStage?.error,!vErr.isEmpty {
                    Text(vErr).font(.system(size:11.5)).foregroundStyle(quiet)
                }
            }.padding(10)
            .background((vv == "pass" ? sage : vv == "fail" ? oatColor(0xfbe5d3) : oatColor(0xf5eee4)).opacity(vv == "pass" ? 0.1 : 1.0),in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(badgeColor.opacity(0.4)))
        }
        if let execStage=step.stages?.first(where:{$0.id=="execute" && $0.status=="done"}),let delivered=execStage.output,!delivered.isEmpty {
            VStack(alignment:.leading,spacing:6){
                HStack{
                    Label("已落地交付 · \(execStage.role)",systemImage:"checkmark.seal.fill").font(.system(size:12,weight:.semibold)).foregroundStyle(sage)
                    Spacer()
                    if let ms=execStage.elapsedMs {Text(String(format:"%.1fs",Double(ms)/1000)).font(.caption.monospacedDigit()).foregroundStyle(quiet)}
                }
                MarkdownTextView(
                    delivered,
                    fontSize:13,
                    lineSpacing:4,
                    workspacePath:desk.effectiveWorkspacePath,
                    onPreviewHTML:{workbench.openHTMLSnippet($0,baseDir:desk.effectiveWorkspacePath)},
                    onBringCommandOutput:{bringCommandOutputToDraft($0)}
                )
            }.padding(10).background(sage.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(sage.opacity(0.35)))
        }

        if let plan=step.packet,step.verdict=="ready" {
            let alreadyDone=step.stages?.contains(where:{$0.id=="execute" && $0.status=="done"}) == true
            VStack(alignment:.leading,spacing:6){
                HStack(spacing:6){
                    Label(alreadyDone ? "审阅通过的工程计划":"已通过审阅 · 工程计划",systemImage:"doc.badge.gearshape").font(.system(size:12,weight:.semibold)).foregroundStyle(sage).lineLimit(1).fixedSize()
                    Spacer(minLength:4)
                    ScrollView(.horizontal,showsIndicators:false){
                        HStack(spacing:6){
                            HarnessPlanExecControls(desk:desk,m:m,step:step,alreadyDone:alreadyDone,plan:plan,onAlert:{activeAlert=$0})
                        }
                    }
                }
                MarkdownTextView(
                    plan,
                    fontSize:12.5,
                    lineSpacing:3.5,
                    workspacePath:desk.effectiveWorkspacePath,
                    onPreviewHTML:{workbench.openHTMLSnippet($0,baseDir:desk.effectiveWorkspacePath)},
                    onBringCommandOutput:{bringCommandOutputToDraft($0)}
                )
            }.padding(10).background(sage.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(sage.opacity(0.25)))
        } else if step.stages == nil || step.stages?.isEmpty == true {
            if step.isCompaction == true,!step.output.isEmpty {
                DisclosureGroup("查看压缩摘要正文（完整历史已保留）"){
                    MarkdownTextView(
                        step.output,
                        fontSize:12,
                        lineSpacing:3.5,
                        workspacePath:desk.effectiveWorkspacePath,
                        onPreviewHTML:{workbench.openHTMLSnippet($0,baseDir:desk.effectiveWorkspacePath)}
                    ).padding(.top,4)
                }
                .font(.system(size:11.5,weight:.medium)).foregroundStyle(sage)
                .padding(9).background(sage.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(sage.opacity(0.28)))
            } else if step.status == .running,let buf=desk.activeLiveBuffer(for:step.id) {
                LiveStepOutputView(
                    buffer:buf,
                    runnerLabel:step.plan.runner.label,
                    workspacePath:desk.effectiveWorkspacePath,
                    onPreviewHTML:{workbench.openHTMLSnippet($0,baseDir:desk.effectiveWorkspacePath)},
                    onBringCommandOutput:{bringCommandOutputToDraft($0)}
                )
            } else if !step.output.isEmpty {
                MarkdownTextView(
                    step.output,
                    fontSize:13,
                    lineSpacing:4,
                    isStreaming:step.status == .running,
                    workspacePath:desk.effectiveWorkspacePath,
                    onPreviewHTML:{workbench.openHTMLSnippet($0,baseDir:desk.effectiveWorkspacePath)},
                    onBringCommandOutput:{bringCommandOutputToDraft($0)}
                )
            } else if step.status == .running {
                HStack(spacing:6){
                    ProgressView().controlSize(.mini)
                    Text("正在等待 \(step.plan.runner.label) 流式返回…").font(.system(size:12)).foregroundStyle(quiet)
                }
            }
        }

        if let traces=step.toolTraces,!traces.isEmpty,let attached=step.attachedFilePaths,!attached.isEmpty {
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:5){
                    Text("附件:").font(.system(size:10.5)).foregroundStyle(quiet)
                    ForEach(attached,id:\.self){raw in
                        let name=URL(fileURLWithPath:raw).lastPathComponent
                        if let r=FileLinkResolver.parseTarget(raw,workspace:desk.effectiveWorkspacePath,vmRelaxed:desk.vmRelaxedMode) {
                            Button{workbench.openFile(r.url,lineRange:r.lineRange)}label:{
                                HStack(spacing:3){
                                    Image(systemName:"paperclip").font(.system(size:9.5))
                                    Text(name).lineLimit(1).underline()
                                }.font(.system(size:10.5)).foregroundStyle(sage)
                                .padding(.horizontal,7).padding(.vertical,2)
                                .background(sage.opacity(0.11),in:Capsule())
                            }.buttonStyle(.plain)
                        } else {
                            HStack(spacing:3){
                                Image(systemName:"paperclip").font(.system(size:9.5))
                                Text(name).lineLimit(1)
                            }.font(.system(size:10.5)).foregroundStyle(quiet)
                            .padding(.horizontal,7).padding(.vertical,2)
                            .background(oatColor(0xf3e9dc),in:Capsule())
                        }
                    }
                }
            }.frame(height:20)
        }
        if !step.note.isEmpty && step.status != .received && step.status != .paused && step.status != .note {
            Text(step.note).font(.caption).foregroundStyle(step.status == .failed ? .red : quiet)
        }

    }

    func stepCard(_ step:RelayStep,slotIndex:Int,variants:[RelayStep],branchGroupId:UUID?,compact:Bool,parallelLabel:String?=nil)->some View {
        let isSelected=desk.shown == step.id
        let isInContext=desk.sendingContextIds.contains(step.id)
        return VStack(alignment:.leading,spacing:8){
            HStack(spacing:6){
                Text(parallelLabel.map{"#\($0)"} ?? "#\(desk.stepIndex(step.id))").font(.system(size:10.5,weight:.bold).monospacedDigit())
                    .padding(.horizontal,6).padding(.vertical,2)
                    .background(step.status == .note ? sage.opacity(0.16):oatColor(0xfbe5d3),in:Capsule())
                    .foregroundStyle(step.status == .note ? sage:rust)
                Text((step.addressedTo.map{"@"+$0+" · "} ?? "")+step.speakerTitle).font(.system(size:12.5,weight:.semibold)).lineLimit(1)
                if !step.plan.effort.isEmpty {
                    Text(["low":"低","medium":"中","high":"高","xhigh":"很高","max":"最高","off":"关闭"][step.plan.effort] ?? step.plan.effort)
                        .font(.system(size:10)).foregroundStyle(quiet)
                        .padding(.horizontal,5).padding(.vertical,1).background(oatColor(0xf3e9dc),in:Capsule())
                }
                if let bg=branchGroupId,variants.count>1 {
                    HStack(spacing:3){
                        ForEach(variants){v in
                            let on=v.id==step.id
                            Button("v\(v.branchIndex ?? 1)"){desk.selectBranch(bg,v.id)}
                                .font(.system(size:10,weight:on ? .semibold:.regular))
                                .padding(.horizontal,6).padding(.vertical,1.5)
                                .background(on ? rust:oatColor(0xf2e6d8),in:Capsule())
                                .foregroundStyle(on ? .white:ink)
                        }
                    }
                }
                Spacer()
                if step.parallelGroupId != nil && step.status == .running {
                    Button(desk.stoppingSteps.contains(step.id) ? "正在停止":"停止此路"){
                        desk.stopStep(step.id)
                    }.buttonStyle(.borderless).font(.caption).foregroundStyle(rust)
                     .disabled(!desk.canStopStep(step.id))
                }
                if step.status == .running,let start=desk.stepStartedAt[step.id] ?? desk.activeStartedAt {
                    TimelineView(.periodic(from:start,by:1)){ctx in
                        HStack(spacing:4){
                            ProgressView().controlSize(.mini)
                            Text("\(max(0,Int(ctx.date.timeIntervalSince(start))))s").font(.caption.monospacedDigit()).foregroundStyle(rust)
                        }
                    }
                } else if let ms=step.elapsedMs {
                    Text(String(format:"%.1fs",Double(ms)/1000)).font(.caption.monospacedDigit()).foregroundStyle(quiet)
                }
                Text(step.isCompaction == true ? "压缩" : step.verdict=="hold" ? "待裁决" : step.verdict=="ready" ? "通过 · ready" : step.status.label)
                    .font(.system(size:10.5,weight:.medium))
                    .foregroundStyle(step.verdict=="ready" || step.status == .received || step.status == .note ? sage : step.status == .failed ? .red : rust)
            }

            stepInput(step)
            stepStages(step)
            stepGate(step)
            stepHoldRevision(step)
            stepDelivery(step)
            if let wt=step.worktreePath,step.worktreeCleaned != true,FileManager.default.fileExists(atPath:wt) {
                HStack(spacing:6){
                    if step.status == .running {
                        Image(systemName:"square.split.2x2").font(.system(size:10)).foregroundStyle(sage)
                        Text("Worktree 隔离目录执行中").font(.system(size:10.5,weight:.medium)).foregroundStyle(sage)
                        Spacer()
                    } else {
                        Label(step.worktreeApplied == true ? "已合入":"隔离目录",systemImage:step.worktreeApplied == true ? "checkmark.seal.fill":"square.split.2x2")
                            .font(.system(size:10.5,weight:.semibold)).foregroundStyle(step.worktreeApplied == true ? sage:rust)
                        Spacer(minLength:4)
                        Button("查看变更"){
                            let labelPrefix=parallelLabel.map{"模型 \($0) · "} ?? ""
                            workbench.openChangesForDirectory(wt,label:labelPrefix+step.speakerTitle,baseRef:step.worktreeBaseRef)
                        }.font(.system(size:10.5,weight:.medium)).foregroundStyle(ink)
                        .padding(.horizontal,7).padding(.vertical,2.5).background(oatColor(0xf4eae0),in:Capsule()).buttonStyle(.plain)
                        Button{
                            desk.applyWorktree(step.id,async:true)
                        }label:{
                            HStack(spacing:3){
                                if desk.applyingWorktreeStepId == step.id {
                                    ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width:10,height:10)
                                }
                                Text(step.worktreeApplied == true ? "已合入":"采纳合入")
                            }.font(.system(size:10.5,weight:.semibold))
                            .foregroundStyle(step.worktreeApplied == true ? sage:.white)
                            .padding(.horizontal,8).padding(.vertical,2.5)
                            .background(step.worktreeApplied == true ? sage.opacity(0.14):sage,in:Capsule())
                        }.buttonStyle(.plain)
                        .disabled(!desk.canMutateGit || step.worktreeApplied == true)
                        Button("清理"){desk.cleanupWorktree(step.id,async:true)}
                            .font(.system(size:10.5)).foregroundStyle(quiet).buttonStyle(.plain)
                            .disabled(!desk.canMutateGit)
                    }
                }
                .padding(.horizontal,8).padding(.vertical,5)
                .background((step.worktreeApplied == true ? sage:rust).opacity(0.06),in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder((step.worktreeApplied == true ? sage:rust).opacity(0.22)))
            }
            // 卡片底部精简操作条
            HStack(spacing:8){
                if !step.output.isEmpty && (step.status == .received || step.status == .manual || step.status == .note || step.status == .paused) {
                    Button{desk.toggleContext(step.id)}label:{
                        Label(isInContext ? "已纳入下文":"纳入下文",systemImage:isInContext ? "checkmark.circle.fill":"plus.circle")
                            .font(.system(size:11,weight:.medium))
                            .foregroundStyle(isInContext ? sage:quiet)
                    }.help("勾选后，下一位模型将直接读取本卡片内容")
                    Button{sideTarget=step}label:{
                        Label("拉出私聊",systemImage:"bubble.left.and.text.bubble.right")
                            .font(.system(size:11,weight:.medium)).foregroundStyle(rust)
                    }.disabled(desk.busy).help("拉出此步或其中局部片段开启独立私聊分支")
                }
                if desk.job.isSideChat && !step.output.isEmpty && step.status != .running {
                    Button{bringBackTarget=step}label:{
                        Label("带回主流程",systemImage:"arrow.uturn.left.circle")
                            .font(.system(size:11,weight:.semibold)).foregroundStyle(sage)
                    }.disabled(desk.busy)
                }
                if step.status == .opened {
                    Button("补录 AGY 回复"){desk.shown=step.id;capture="";showCapture=true}
                        .font(.system(size:11,weight:.medium)).foregroundStyle(rust).disabled(!desk.editable)
                }
                if step.status == .failed || step.status == .stopped || step.status == .interrupted {
                    Button{
                        let reason=desk.forkQuotaReason(step,runner:step.plan.runner)
                        if let reason,!desk.vmRelaxedMode {
                            activeAlert = .quotaRetry(step.id,reason)
                        } else {
                            desk.retryStep(step.id,bypassQuota:reason != nil)
                        }
                    }label:{
                        Label("重试",systemImage:"arrow.clockwise")
                            .font(.system(size:11,weight:.semibold)).foregroundStyle(rust)
                    }.disabled(!desk.editable).help("按原模型、档位与提示词重试本步")
                }
                Spacer()
                let canFork = step.status != .note && step.plan.runner != .agy && step.status != .running
                let canTransfer = !compact && !step.output.isEmpty
                let canRollback = desk.canMutateGit && step.preSnapshotIdentity != nil && step.preSnapshotRef != nil && (step.worktreePath == nil || step.worktreeApplied == true) && desk.effectiveWorkspacePath != nil && !desk.busy
                if !step.output.isEmpty {
                    Button{
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(step.output,forType:.string)
                        desk.banner="已复制回复"
                    }label:{Image(systemName:"doc.on.doc").font(.system(size:11)).foregroundStyle(quiet)}.help("复制回复")
                }
                Button{detailStepId = detailStepId == step.id ? nil : step.id}label:{
                    Image(systemName:"info.circle").font(.system(size:11.5)).foregroundStyle(detailStepId == step.id ? rust:quiet)
                }.help("查看发送载荷、Token 与操作明细")
                .popover(isPresented:Binding(get:{detailStepId == step.id},set:{if !$0 && detailStepId == step.id {detailStepId=nil}})){
                    StepMetaPopover(desk:desk,step:step){resolved in
                        detailStepId=nil
                        workbench.openFile(resolved.url,lineRange:resolved.lineRange)
                    }
                }
                if canFork || canTransfer || canRollback {
                    Menu {
                        if canFork {
                            Button{forkTarget=step}label:{
                                Label("分叉重跑…",systemImage:"arrow.triangle.branch")
                            }.disabled(!desk.editable)
                        }
                        if canTransfer {
                            Button{desk.transfer(step)}label:{
                                Label("带入编辑框",systemImage:"square.and.pencil")
                            }.disabled(!desk.editable)
                        }
                        if canRollback {
                            Divider()
                            Button(role:.destructive){rollbackTarget=step}label:{
                                Label("回滚到此步之前…",systemImage:"arrow.uturn.backward")
                            }
                        }
                    }label:{
                        Image(systemName:"ellipsis").font(.system(size:11.5,weight:.semibold)).foregroundStyle(quiet)
                            .frame(width:18,height:18).contentShape(Rectangle())
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("更多卡片操作")
                }
            }.padding(.top,2)
        }.modifier(Paper())
        .overlay(RoundedRectangle(cornerRadius:13).strokeBorder(isSelected ? rust.opacity(0.65):Color.clear,lineWidth:1.5))
        .contentShape(Rectangle())
        .onTapGesture{desk.shown=step.id}
    }

    // MARK: - 中栏对话时间轴
    var timeline:some View {
        ScrollViewReader { proxy in
            VStack(alignment:.leading,spacing:8){
                sideExcerptBanner
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:11){
                        if desk.timelineSlots.isEmpty {
                            RestingPage(planning:desk.outgoing.runner == .brain,lead:desk.draft.chain.lead,isSideChat:desk.job.isSideChat,workspaceName:desk.effectiveWorkspaceName)
                        } else {
                            ForEach(Array(desk.timelineSlots.enumerated()),id:\.element.id){idx,slot in
                                if slot.steps.count > 1 {
                                    ParallelGroupSection(desk:desk,steps:slot.steps){s,label in
                                        stepCard(s,slotIndex:idx,variants:desk.branchVariants(for:s),branchGroupId:s.branchGroupId,compact:true,parallelLabel:label)
                                    }.id(slot.id)
                                } else if let s=slot.steps.first {
                                    stepCard(s,slotIndex:idx,variants:slot.variants,branchGroupId:slot.branchGroupId,compact:false)
                                        .id(slot.id)
                                }
                            }
                        }
                    }.padding(.vertical,2)
                }
            }.onChange(of:desk.job.steps.count){_,_ in
                if let last=desk.timelineSlots.last {
                    withAnimation(.easeOut(duration:0.2)){proxy.scrollTo(last.id,anchor:.bottom)}
                }
            }
        }
    }

}

struct HarnessPlanExecControls:View {
    @ObservedObject var desk:Coordinator
    @ObservedObject var m:Model
    let step:RelayStep
    let alreadyDone:Bool
    let plan:String
    let onAlert:(HarnessAlert)->Void
    var body:some View {
        let neonGuard=m.guardReason(.acp)
        let codexGuard=m.guardReason(.codex)
        Button{
            if let r=neonGuard,!desk.vmRelaxedMode {onAlert(.quotaExec(step,.acp,r))}
            else {desk.executePlan(from:step,via:.acp,bypassQuota:neonGuard != nil)}
        }label:{
            Label(alreadyDone ? "Neon 重做":"用 Neon 执行",systemImage:"play.fill")
                .font(.system(size:11,weight:.semibold)).foregroundStyle(.white)
                .padding(.horizontal,9).padding(.vertical,4).background(rust,in:Capsule())
        }.disabled(!desk.editable).help(neonGuard.map{"\($0)（当前触发额度保护，点击可确认越过）"} ?? "直接使用 AGY Neon (Turbo) 按此计划落地实现")
        Button{
            if let r=codexGuard,!desk.vmRelaxedMode {onAlert(.quotaExec(step,.codex,r))}
            else {desk.executePlan(from:step,via:.codex,bypassQuota:codexGuard != nil)}
        }label:{
            Label("用 Codex 执行",systemImage:"terminal")
                .font(.system(size:11,weight:.semibold)).foregroundStyle(ink)
                .padding(.horizontal,9).padding(.vertical,4).background(oatColor(0xf4eae0),in:Capsule())
        }.disabled(!desk.editable).help(codexGuard.map{"\($0)（当前触发额度保护，点击可确认越过）"} ?? "直接使用 Codex (Turbo) 按此计划落地实现")
        Button("复制计划"){pet.copyForCodex(plan,neon:step.plan.chain.neonLead)}
            .font(.system(size:11,weight:.medium)).foregroundStyle(sage)
            .padding(.horizontal,8).padding(.vertical,4).background(sage.opacity(0.12),in:Capsule())
            .help("复制计划并打开 \(step.plan.chain.appName)")
    }
}

struct LiveStepOutputView:View {
    @ObservedObject var buffer:LiveStepBuffer
    let runnerLabel:String
    let workspacePath:String?
    let onPreviewHTML:(String)->Void
    let onBringCommandOutput:(String)->Void
    var body:some View {
        if !buffer.text.isEmpty {
            MarkdownTextView(
                buffer.text,
                fontSize:13,
                lineSpacing:4,
                isStreaming:true,
                workspacePath:workspacePath,
                onPreviewHTML:onPreviewHTML,
                onBringCommandOutput:onBringCommandOutput
            )
        } else {
            HStack(spacing:6){
                ProgressView().controlSize(.mini)
                Text("正在等待 \(runnerLabel) 流式返回…").font(.system(size:12)).foregroundStyle(quiet)
            }
        }
    }
}

struct LiveStageOutputView:View {
    @ObservedObject var buffer:LiveStepBuffer
    let stageId:String
    let fallbackText:String
    let workspacePath:String?
    let onPreviewHTML:(String)->Void
    let onBringCommandOutput:(String)->Void
    var body:some View {
        let text=buffer.stageOutputs[stageId] ?? fallbackText
        if !text.isEmpty {
            MarkdownTextView(
                text,
                fontSize:12.5,
                lineSpacing:3.5,
                isStreaming:true,
                workspacePath:workspacePath,
                onPreviewHTML:onPreviewHTML,
                onBringCommandOutput:onBringCommandOutput
            )
        } else {
            HStack(spacing:6){
                ProgressView().controlSize(.mini)
                Text("等待该阶段返回流式内容…").font(.system(size:11.5)).foregroundStyle(quiet)
            }
        }
    }
}

struct ParallelGroupSection<Card:View>:View {
    @ObservedObject var desk:Coordinator
    let steps:[RelayStep]
    @ViewBuilder let cardBuilder:(RelayStep,String)->Card
    @State private var useHorizontal=false

    private let tags=["A","B","C","D","E","F"]

    var body:some View {
        let selectable=steps.filter{s in
            (s.status == .received || s.status == .manual || s.status == .note || s.status == .paused) &&
            !s.output.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }
        let selectableIds=selectable.map(\.id)
        let allSelected = !selectableIds.isEmpty && selectableIds.allSatisfy{desk.sendingContextIds.contains($0)}
        let groupId=steps.first?.parallelGroupId
        let hasActiveWorktree=steps.contains{s in
            guard let wt=s.worktreePath,s.worktreeCleaned != true else{return false}
            return FileManager.default.fileExists(atPath:wt)
        }
        VStack(alignment:.leading,spacing:6){
            HStack(spacing:7){
                Label("并行对比 · \(steps.count) 模型并发输出",systemImage:steps.count>=3 ? "square.grid.2x2":"rectangle.split.2x1")
                    .font(.system(size:11,weight:.semibold)).foregroundStyle(rust)
                Spacer(minLength:4)
                if hasActiveWorktree,let pg=groupId {
                    Button{
                        desk.cleanupParallelWorktrees(pg,async:true)
                    }label:{
                        Label("清理隔离",systemImage:"trash")
                            .font(.system(size:10.5,weight:.medium)).foregroundStyle(quiet)
                            .padding(.horizontal,7).padding(.vertical,2.5)
                            .background(oatColor(0xefe5d8),in:Capsule())
                    }.buttonStyle(.plain).disabled(!desk.canMutateGit)
                    .help("删除本组所有模型的临时 git worktree 目录")
                }
                if steps.count >= 3 {
                    HStack(spacing:2){
                        Button{useHorizontal=false}label:{
                            Text("网格").font(.system(size:10.5,weight:!useHorizontal ? .semibold:.regular))
                                .foregroundStyle(!useHorizontal ? rust:quiet)
                                .padding(.horizontal,7).padding(.vertical,2)
                                .background(!useHorizontal ? oatColor(0xfbe5d3):Color.clear,in:Capsule())
                        }.buttonStyle(.plain)
                        Button{useHorizontal=true}label:{
                            Text("横排").font(.system(size:10.5,weight:useHorizontal ? .semibold:.regular))
                                .foregroundStyle(useHorizontal ? rust:quiet)
                                .padding(.horizontal,7).padding(.vertical,2)
                                .background(useHorizontal ? oatColor(0xfbe5d3):Color.clear,in:Capsule())
                        }.buttonStyle(.plain)
                    }.padding(2).background(oatColor(0xf5eee4),in:Capsule())
                }
                if selectableIds.count >= 2 {
                    Button{
                        desk.prepareParallelSynthesis(selectableIds)
                    }label:{
                        Label("汇总对比",systemImage:"sparkles")
                            .font(.system(size:10.5,weight:.medium)).foregroundStyle(rust)
                            .padding(.horizontal,7).padding(.vertical,2.5)
                            .background(oatColor(0xfbe5d3),in:Capsule())
                    }.buttonStyle(.plain).disabled(!desk.editable).help("选中全部已完成并行回复并填入汇总模板")
                    Button{
                        desk.selectContextSteps(selectableIds,include:!allSelected)
                    }label:{
                        Label(allSelected ? "取消全选":"全部纳入下文",systemImage:allSelected ? "checkmark.circle.fill":"plus.circle")
                            .font(.system(size:10.5,weight:.medium)).foregroundStyle(allSelected ? sage:rust)
                            .padding(.horizontal,7).padding(.vertical,2.5)
                            .background((allSelected ? sage:rust).opacity(0.11),in:Capsule())
                    }.buttonStyle(.plain)
                }
            }
            if steps.count == 2 {
                HStack(alignment:.top,spacing:10){
                    ForEach(Array(steps.enumerated()),id:\.element.id){i,s in
                        let tag=i<tags.count ? tags[i] : "\(i+1)"
                        cardBuilder(s,tag).frame(maxWidth:.infinity)
                    }
                }
            } else if useHorizontal {
                ScrollView(.horizontal,showsIndicators:true){
                    HStack(alignment:.top,spacing:10){
                        ForEach(Array(steps.enumerated()),id:\.element.id){i,s in
                            let tag=i<tags.count ? tags[i] : "\(i+1)"
                            cardBuilder(s,tag).frame(width:340,alignment:.top)
                        }
                    }.padding(.bottom,2)
                }
            } else {
                LazyVGrid(columns:[GridItem(.flexible(),spacing:10,alignment:.top),GridItem(.flexible(),spacing:10,alignment:.top)],spacing:10){
                    ForEach(Array(steps.enumerated()),id:\.element.id){i,s in
                        let tag=i<tags.count ? tags[i] : "\(i+1)"
                        cardBuilder(s,tag)
                    }
                }
            }
        }
    }
}

