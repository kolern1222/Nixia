import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension RelayView {
    // MARK: - 底部统一输入卡片（条件状态条 + 条件胶囊条 + 纸质输入框）
    private var selectedContextCount:Int {
        desk.sendingContextIds.count + ((desk.job.isSideChat && desk.includeSideExcerpt) ? 1 : 0)
    }

    private var contextPopoverContent:some View {
        let included=desk.sendingContextIds
        let candidates=desk.job.steps.enumerated().filter{$0.element.isContextCandidate}
        let budget=desk.contextBudgetInfo()
        let usage=desk.taskUsageSummary()
        let pct=Int(round(budget.ratio*100))
        let barColor:Color = budget.ratio >= budget.threshold ? rust : budget.ratio >= 0.6 ? oatColor(0xd99b52) : sage
        return VStack(alignment:.leading,spacing:10){
            VStack(alignment:.leading,spacing:6){
                HStack{
                    Text(budget.isNative ? "原生上下文 \(pct)%" : "上下文占用 \(pct)%")
                        .font(.system(size:11.5,weight:.semibold))
                        .foregroundStyle(budget.ratio >= budget.threshold ? rust : ink)
                    Spacer()
                    Text("\(Coordinator.formatTokenCount(budget.usedTokens)) / \(Coordinator.formatTokenCount(budget.effectiveLimit))")
                        .font(.system(size:10.5).monospacedDigit()).foregroundStyle(quiet)
                }
                GeometryReader{g in
                    ZStack(alignment:.leading){
                        Capsule().fill(oatColor(0xefe5d8)).frame(height:5)
                        Capsule().fill(barColor).frame(width:max(4,g.size.width*CGFloat(budget.ratio)),height:5)
                    }
                }.frame(height:5)
                if usage.totalTokens > 0 {
                    let fee=usage.deepseekCostCNY>0 ? " · 估算 "+Coordinator.formatCNY(usage.deepseekCostCNY) : ""
                    Text("本任务累计 \(Coordinator.formatTokenCount(usage.totalTokens)) Token"+fee)
                        .font(.system(size:10).monospacedDigit()).foregroundStyle(quiet)
                }
                HStack(spacing:6){
                    Toggle("自动压缩",isOn:$desk.autoCompactEnabled).toggleStyle(.checkbox).font(.system(size:11))
                    Picker("阈值",selection:$desk.compactThresholdRatio){
                        Text("60%").tag(0.60)
                        Text("70%").tag(0.70)
                        Text("75%").tag(0.75)
                        Text("85%").tag(0.85)
                    }.labelsHidden().pickerStyle(.segmented).controlSize(.mini).frame(width:142)
                    Spacer(minLength:2)
                    Button("立即压缩"){
                        showContextPopover=false
                        desk.compactConversation(manual:true)
                    }
                    .font(.system(size:10.5,weight:.semibold)).foregroundStyle(rust)
                    .disabled(!desk.editable || budget.uncompactedCount<2 || desk.compactingJobIds.contains(desk.job.id))
                }
                Toggle("首轮自动智能命名",isOn:$desk.autoRenameEnabled).toggleStyle(.checkbox).font(.system(size:10.5)).foregroundStyle(quiet)
            }
            .padding(9).background(paper,in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(line.opacity(0.65)))

            if desk.nativeScope == nil {
                Toggle(isOn:$desk.keepConversation){
                    VStack(alignment:.leading,spacing:2){
                        Text("连续对话").font(.system(size:12.5,weight:.semibold))
                        Text("自动保留并勾选近期步骤作为上下文").font(.system(size:10.5)).foregroundStyle(quiet)
                    }
                }.toggleStyle(.checkbox)
            }

            if desk.supportsNative {
                let active=desk.nativeScope != nil
                let prior=desk.nativePrevious
                if desk.nativeScope == nil {
                    Divider().overlay(line.opacity(0.6))
                }
                VStack(alignment:.leading,spacing:6){
                    HStack{
                        Label(desk.outgoing.runner.label+" · 原生接续",systemImage:"link")
                            .font(.system(size:12,weight:.semibold))
                            .foregroundStyle(desk.nativeBlocked ? rust:active ? sage:ink)
                        Spacer()
                        Text(!active ? "未开启" : desk.nativeBlocked ? "暂停" : prior == nil ? "新建":"接续")
                            .font(.system(size:10.5,weight:.medium)).foregroundStyle(desk.nativeBlocked ? rust:active ? sage:quiet)
                    }
                    if let previous=prior {
                        Text("上次记录 · 第 "+String(desk.stepIndex(previous.id))+" 步 · "+previous.status.label)
                            .font(.system(size:11)).foregroundStyle(rust)
                    }
                    Text("沿用原生历史，勾选步骤作为额外材料。目录、权限或记忆版本变化后新开线程。")
                        .font(.system(size:10.5)).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
                    if desk.outgoing.runner == .acp {
                        Text("Neon 与 Helium 共用此开关，重置会同时断开两者。")
                            .font(.system(size:10.5)).foregroundStyle(rust).fixedSize(horizontal:false,vertical:true)
                    }
                    HStack(spacing:8){
                        if active {
                            Button("关闭接续"){desk.changeNative(false);showContextPopover=false}
                                .font(.system(size:11.5)).disabled(!desk.editable)
                        }
                        Spacer()
                        Button(active ? "重置会话":"开启接续"){desk.changeNative(true);showContextPopover=false}
                            .buttonStyle(WarmAction()).disabled(!desk.editable)
                    }
                }
            }

            if let value=desk.space,!desk.job.isSideChat {
                let attached=desk.memoryRef != nil && desk.outgoing.runner != .agy
                let label=attached ? (desk.nativePrevious != nil ? "沿用 v":"已附带 v")+String(desk.projectMemory.revision) : desk.projectMemory.text.isEmpty ? "暂无记忆":"已关闭"
                Divider().overlay(line.opacity(0.6))
                HStack(spacing:6){
                    Label("工程记忆 · "+label,systemImage:attached ? "book.fill":"book.closed")
                        .font(.system(size:11.5,weight:.medium)).foregroundStyle(attached ? sage:quiet)
                    Spacer()
                    Button("编辑…"){
                        showContextPopover=false
                        DispatchQueue.main.async{editingMemory=value}
                    }.font(.system(size:11.5,weight:.medium)).foregroundStyle(rust).disabled(desk.busy)
                }
            }

            if !desk.detectedRuleFiles.isEmpty {
                Divider().overlay(line.opacity(0.6))
                VStack(alignment:.leading,spacing:4){
                    Toggle(isOn:$desk.includeProjectRules){
                        VStack(alignment:.leading,spacing:1){
                            Text("自动注入项目规范").font(.system(size:11.5,weight:.semibold))
                            Text(desk.detectedRuleFiles.map(\.name).joined(separator:"、"))
                                .font(.system(size:10)).foregroundStyle(sage).lineLimit(1)
                        }
                    }.toggleStyle(.checkbox)
                    HStack(spacing:6){
                        ForEach(desk.detectedRuleFiles){rf in
                            Button{
                                showContextPopover=false
                                workbench.openFile(URL(fileURLWithPath:rf.path))
                            }label:{
                                Text("预览 \(rf.name)").font(.system(size:10)).foregroundStyle(rust).underline()
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }

            if !candidates.isEmpty || desk.job.isSideChat {
                Divider().overlay(line.opacity(0.6))
                HStack(spacing:6){
                    Text("引用步骤").font(.system(size:11.5,weight:.semibold)).foregroundStyle(ink)
                    Spacer()
                    if !candidates.isEmpty {
                        Button("仅上步"){desk.selectLatestContext()}.font(.system(size:11)).foregroundStyle(rust)
                        if !included.isEmpty {
                            Button("清空"){desk.clearContext()}.font(.system(size:11)).foregroundStyle(quiet)
                        }
                    }
                }
                ScrollView{
                    VStack(alignment:.leading,spacing:5){
                        if desk.job.isSideChat {
                            Toggle(isOn:$desk.includeSideExcerpt){
                                Text("主线摘录").font(.system(size:11.5))
                            }.toggleStyle(.checkbox)
                        }
                        ForEach(candidates,id:\.element.id){index,s in
                            let on=included.contains(s.id)
                            Toggle(isOn:Binding(get:{on},set:{_ in desk.toggleContext(s.id)})){
                                Text("#\(index+1) \(s.isCompaction == true ? "上下文摘要" : s.status == .note ? "私聊结论":s.recipientLabel)")
                                    .font(.system(size:11.5)).lineLimit(1)
                            }.toggleStyle(.checkbox)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(maxHeight:150)
            }

            if !desk.job.isSideChat && desk.draft.valid && !desk.busy {
                Divider().overlay(line.opacity(0.6))
                Button{
                    showContextPopover=false
                    customSideSheet=true
                }label:{
                    Label("将当前草稿拉出私聊…",systemImage:"bubble.left.and.text.bubble.right")
                        .font(.system(size:11.5,weight:.medium)).foregroundStyle(rust)
                }
            }
        }.padding(14).frame(width:310)
        .background(cream).foregroundStyle(ink).environment(\.colorScheme,.light)
    }

    private var contextCapsuleButton:some View {
        let count=selectedContextCount
        let isNative=desk.nativeScope != nil
        let budget=desk.contextBudgetInfo()
        let over=budget.ratio >= budget.threshold && budget.uncompactedCount >= 3
        let tint:Color = over ? rust : isNative ? (desk.nativeBlocked ? rust:sage) : count>0 ? sage:quiet
        let bg:Color = over ? oatColor(0xfbe5d3) : isNative ? (desk.nativeBlocked ? oatColor(0xfbe5d3):sage.opacity(0.14)) : count>0 ? sage.opacity(0.12):Color.clear
        let title = over ? "上下文 · \(Int(round(budget.ratio*100)))%" : isNative ? (desk.nativeBlocked ? "原生 · 暂停":"原生") : count>0 ? "上下文 · \(count)" : "上下文"
        return Button{showContextPopover.toggle()}label:{
            HStack(spacing:4){
                Image(systemName:isNative ? "link":"slider.horizontal.3").font(.system(size:10))
                Text(title).lineLimit(1)
                Image(systemName:"chevron.down").font(.system(size:8.5,weight:.semibold))
            }.font(.system(size:11,weight:.medium)).foregroundStyle(tint)
            .padding(.horizontal,8).frame(height:24)
            .background(bg,in:Capsule())
            .overlay(Capsule().stroke((isNative || count>0) ? tint.opacity(0.4):line.opacity(0.9)))
        }.buttonStyle(.plain).fixedSize()
        .help("连续对话、原生接续、工程记忆、引用步骤与私聊草稿")
        .popover(isPresented:$showContextPopover){contextPopoverContent}
    }

    @ViewBuilder
    var contextPillsStrip:some View {
        let activeSideExcerpt=desk.job.isSideChat && desk.includeSideExcerpt
        let included=desk.sendingContextIds
        let selectedSteps=desk.job.steps.enumerated().filter{included.contains($0.element.id) && $0.element.isContextCandidate}
        if activeSideExcerpt || !selectedSteps.isEmpty {
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:5){
                    if activeSideExcerpt {
                        HStack(spacing:3){
                            Text("主线摘录")
                            Button{desk.includeSideExcerpt=false}label:{Image(systemName:"xmark.circle.fill").font(.system(size:9.5))}
                        }.font(.system(size:10.5,weight:.medium)).foregroundStyle(rust)
                        .padding(.horizontal,7).padding(.vertical,2.5)
                        .background(oatColor(0xfbe5d3),in:Capsule())
                    }
                    ForEach(selectedSteps,id:\.element.id){index,s in
                        HStack(spacing:3){
                            Text("#\(index+1) \(s.isCompaction == true ? "上下文摘要" : s.status == .note ? "私聊结论":s.recipientLabel)").lineLimit(1)
                            Button{desk.toggleContext(s.id)}label:{Image(systemName:"xmark.circle.fill").font(.system(size:9.5))}
                        }.font(.system(size:10.5,weight:.medium)).foregroundStyle(sage)
                        .padding(.horizontal,7).padding(.vertical,2.5)
                        .background(sage.opacity(0.13),in:Capsule())
                    }
                    if !selectedSteps.isEmpty {
                        Button("清空"){desk.clearContext()}
                            .font(.system(size:10.5)).foregroundStyle(quiet)
                            .padding(.horizontal,4)
                    }
                }
            }.frame(height:22)
        }
    }

    @ViewBuilder
    var attachedFilesBar:some View {
        if !desk.attachedFiles.isEmpty {
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:6){
                    Text("只读附件:").font(.system(size:10.5,weight:.medium)).foregroundStyle(sage)
                    ForEach(desk.attachedFiles){f in
                        HStack(spacing:4){
                            Button{workbench.openFile(URL(fileURLWithPath:f.fullPath))}label:{
                                HStack(spacing:4){
                                    Image(systemName:"doc.text").font(.system(size:10))
                                    Text("\(f.path) · \(f.sizeText)").lineLimit(1)
                                }
                            }.buttonStyle(.plain).help("点击预览 \(f.fullPath)")
                            Button{desk.removeAttachedFile(f.id)}label:{Image(systemName:"xmark.circle.fill").font(.system(size:10))}
                        }.font(.system(size:10.5)).foregroundStyle(sage)
                        .padding(.horizontal,8).padding(.vertical,2.5)
                        .background(sage.opacity(0.12),in:Capsule())
                        .overlay(Capsule().stroke(sage.opacity(0.35)))
                    }
                }
            }.frame(height:22)
        }
    }

    private var workflowMenu:some View {
        Menu {
            Button("DeepSeek API · Flash"){desk.switchWorkflow(.deepseek)}
            Button("AGY 桌面交接"){desk.switchWorkflow(.agy)}
            if desk.draft.runner == .brain && !desk.job.isSideChat {
                Divider()
                Button{desk.setStepGate(!desk.job.gateEnabled)}label:{
                    Label(desk.job.gateEnabled ? "关闭步间暂停":"开启步间暂停",systemImage:desk.job.gateEnabled ? "pause.circle.fill":"pause.circle")
                }
            }
            Divider()
            Button(desk.parallelMode ? "退出并行对比":"多模型并行对比 (2–4)"){
                if desk.parallelMode {desk.parallelMode=false}
                else {
                    if desk.draft.runner == .brain || desk.draft.runner == .agy {
                        guard desk.switchWorkflow(.deepseek) else{return}
                    }
                    desk.parallelMode=true
                }
            }
        } label:{
            Image(systemName:"ellipsis").frame(width:24,height:24).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("其他工作流、步间暂停与并行对比")
    }
    private var workflowLabel:String {
        let plan=desk.draft
        switch plan.runner {
        case .brain:return "协作链路"
        case .agy:return "桌面交接"
        case .deepseek:return "DS API"
        case .dsh:return "Flash"
        case .acp:return plan.model.lowercased().hasSuffix("-neon") ? "Neon":"Helium"
        case .codex:return desk.currentModel?.name ?? (plan.model.isEmpty ? "默认模型":plan.model)
        }
    }
    private var workflowOptions:some View {
        VStack(alignment:.leading,spacing:12){
            Text(desk.draft.runner.label).font(.headline)
            Text(desk.draft.runner.hint).font(.callout).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
            HStack{
                runnerInlinePicker(runner:.constant(desk.draft.runner),model:$desk.draft.model,effort:$desk.draft.effort,allowBrain:false,allowAgy:false,showRunner:false)
                if [.codex,.acp].contains(desk.draft.runner){
                    Button("刷新模型"){workflowSettings=false;desk.refresh()}
                }
                if desk.draft.runner == .dsh {Button("打开 DSH"){pet.launchDSH()}}
            }
        }.padding(15).frame(width:320,alignment:.leading).background(cream).foregroundStyle(ink).environment(\.colorScheme,.light)
    }
    var cardTopRow:some View {
        HStack(spacing:6){
            WorkflowStrip(active:desk.parallelMode ? nil:desk.draft.runner,allowBrain:!desk.job.isSideChat){desk.switchWorkflow($0)}
                .frame(maxWidth:236)
            Spacer(minLength:4)
            if desk.parallelMode {
                Button{desk.parallelMode=false}label:{
                    HStack(spacing:3){
                        Text("并行 · \(desk.parallelModelCount)模型")
                        Image(systemName:"xmark.circle.fill").font(.system(size:10))
                    }.font(.system(size:11,weight:.medium)).foregroundStyle(rust)
                    .padding(.horizontal,8).frame(height:24)
                    .background(oatColor(0xfbe5d3),in:Capsule())
                }.buttonStyle(.plain).fixedSize().help("退出多模型并行对比")
            } else if desk.draft.runner == .brain {
                let route=desk.draft.chain
                Button{choosingRoute=true}label:{
                    HStack(spacing:4){
                        if desk.job.gateEnabled {
                            Circle().fill(rust).frame(width:5.5,height:5.5)
                        }
                        Text("主控 \(route.lead) · 链路").lineLimit(1)
                        Image(systemName:"chevron.down").font(.system(size:8.5,weight:.semibold))
                    }.font(.system(size:11,weight:.medium)).foregroundStyle(sage)
                    .padding(.horizontal,8).frame(height:24)
                    .background(sage.opacity(0.1),in:Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).fixedSize()
                .help("调整主控、设计与审阅成员（当前：\(route.design) → \(route.review) → \(route.lead)）")
                .popover(isPresented:$choosingRoute){RoutePanel(desk:desk,initial:desk.draft.chain){choosingRoute=false}}
            } else {
                Button{workflowSettings=true}label:{
                    HStack(spacing:3){
                        Text(workflowLabel).lineLimit(1).truncationMode(.middle)
                        Image(systemName:"chevron.down").font(.system(size:8.5,weight:.semibold))
                    }.font(.system(size:11,weight:.medium))
                    .foregroundStyle(desk.invalidSelection ? Color.red:rust)
                    .padding(.horizontal,8).frame(height:24)
                    .background(oatColor(0xf7eee3),in:Capsule())
                }.buttonStyle(.plain).fixedSize()
                .help("选择模型与推理强度")
                .popover(isPresented:$workflowSettings){workflowOptions}
            }
            workflowMenu
        }.font(.system(size:11.5,weight:.medium)).disabled(!desk.editable)
    }

    @ViewBuilder
    var parallelCompareStrip:some View {
        if desk.parallelMode {
            let labels=["A","B","C","D","E","F"]
            VStack(alignment:.leading,spacing:5){
                HStack(spacing:6){
                    Text("模型 A").font(.system(size:11,weight:.semibold)).foregroundStyle(rust).frame(width:42,alignment:.leading)
                    ScrollView(.horizontal,showsIndicators:false){
                        runnerInlinePicker(runner:Binding(get:{desk.draft.runner},set:{desk.setRunner($0)}),model:$desk.draft.model,effort:$desk.draft.effort,allowBrain:false,allowAgy:false)
                    }.frame(height:24)
                    Spacer(minLength:4)
                    if desk.effectiveWorkspaceTurbo && desk.effectiveGitRoot != nil {
                        Button{
                            desk.parallelWorktreeIsolation.toggle()
                        }label:{
                            Label("Worktree 隔离",systemImage:desk.parallelWorktreeIsolation ? "checkmark.shield.fill":"shield")
                                .font(.system(size:10.5,weight:.medium))
                                .foregroundStyle(desk.parallelWorktreeIsolation ? sage:quiet)
                                .padding(.horizontal,7).padding(.vertical,2.5)
                                .background(desk.parallelWorktreeIsolation ? sage.opacity(0.13):oatColor(0xefe5d8),in:Capsule())
                        }.buttonStyle(.plain).fixedSize()
                        .help("为每个并行模型创建独立临时 git worktree，互不覆盖，完成后可对比并一键合入")
                    }
                    Text("\(desk.parallelModelCount)/\(Coordinator.maxParallelModels)")
                        .font(.system(size:10.5).monospacedDigit()).foregroundStyle(quiet)
                    if desk.parallelModelCount < Coordinator.maxParallelModels {
                        Button{desk.addParallelPeer()}label:{
                            Label("添加",systemImage:"plus.circle.fill")
                                .font(.system(size:11,weight:.medium)).foregroundStyle(sage)
                        }.buttonStyle(.plain).fixedSize().help("添加并行模型（最多 4 个）")
                    }
                }
                ForEach(Array(desk.parallelPeers.enumerated()),id:\.element.id){idx,peer in
                    let tag=idx+1<labels.count ? labels[idx+1] : "\(idx+2)"
                    HStack(spacing:6){
                        Text("模型 \(tag)").font(.system(size:11,weight:.medium)).foregroundStyle(quiet).frame(width:42,alignment:.leading)
                        ScrollView(.horizontal,showsIndicators:false){
                            runnerInlinePicker(
                                runner:Binding(get:{peer.runner},set:{desk.updateParallelPeer(peer.id,runner:$0)}),
                                model:Binding(get:{peer.model},set:{desk.updateParallelPeer(peer.id,model:$0)}),
                                effort:Binding(get:{peer.effort},set:{desk.updateParallelPeer(peer.id,effort:$0)}),
                                allowBrain:false,allowAgy:false
                            )
                        }.frame(height:24)
                        Spacer(minLength:4)
                        if desk.parallelPeers.count > 1 {
                            Button{desk.removeParallelPeer(peer.id)}label:{
                                Image(systemName:"minus.circle").font(.system(size:12)).foregroundStyle(quiet)
                            }.buttonStyle(.plain).help("移除模型 \(tag)")
                        }
                    }
                }
            }.padding(.horizontal,8).padding(.vertical,6)
            .background(oatColor(0xfbf3e9),in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(line.opacity(0.65)))
            .disabled(!desk.editable)
        }
    }

    func runnerInlinePicker(runner:Binding<Runner>,model:Binding<String>,effort:Binding<String>,allowBrain:Bool,allowAgy:Bool,showRunner:Bool=true)->some View {
        let runners:[Runner]=Runner.allCases.filter{ r in
            if r == .brain && !allowBrain {return false}
            if r == .agy && !allowAgy {return false}
            return true
        }
        let rows=desk.choices(for:runner.wrappedValue)
        let levels:[String] = {
            switch runner.wrappedValue {
            case .deepseek:return Choice.flash.levels
            case .dsh:return ["low","high"]
            case .codex,.acp:
                if model.wrappedValue.isEmpty {
                    return runner.wrappedValue == .acp
                        ? (rows.first(where:{$0.id.lowercased().hasSuffix("-helium")})?.levels ?? rows.first?.levels ?? [])
                        : (rows.first?.levels ?? [])
                }
                return rows.first{$0.id==model.wrappedValue}?.levels ?? []
            default:return []
            }
        }()
        return HStack(spacing:4){
            if showRunner {Picker("入口",selection:runner){
                ForEach(runners,id:\.self){r in Text(r.label).tag(r)}
            }.labelsHidden().pickerStyle(.menu).buttonStyle(.bordered).frame(width:84)}
            if runner.wrappedValue == .codex || runner.wrappedValue == .acp {
                Picker("模型",selection:Binding(get:{model.wrappedValue},set:{model.wrappedValue=$0;effort.wrappedValue=""})){
                    Text(runner.wrappedValue == .acp ? "默认·Helium":"默认模型").tag("")
                    if !model.wrappedValue.isEmpty && !rows.contains(where:{$0.id==model.wrappedValue}){
                        Text(model.wrappedValue).tag(model.wrappedValue)
                    }
                    ForEach(rows){row in Text(row.name).tag(row.id)}
                }.labelsHidden().pickerStyle(.menu).buttonStyle(.bordered).frame(width:120)
            }
            if !levels.isEmpty {
                Picker("推理",selection:effort){
                    Text("默认").tag("")
                    ForEach(levels,id:\.self){l in
                        Text(["low":"低","medium":"中","high":"高","xhigh":"很高","max":"最高","off":"关闭"][l] ?? l).tag(l)
                    }
                }.labelsHidden().pickerStyle(.menu).buttonStyle(.bordered).frame(width:72)
            }
        }
    }

    private var memberMenu:some View {
        Menu {
            ForEach(Member.allCases){member in
                if member == .lead || member == .team {Divider()}
                if member != .team || !desk.job.isSideChat {
                    Button("@"+member.rawValue+"   ·   "+member.description(desk.draft.chain)){
                        desk.addressTo(member)
                    }
                }
            }
            if desk.address != nil {
                Divider()
                Button("取消本轮点名"){desk.addressTo(nil)}
            }
        }label:{
            Image(systemName:"at").font(.system(size:14,weight:.semibold)).foregroundStyle(rust)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width:23)
        .disabled(!desk.editable).help("点名成员或按职责派发，仅影响这一轮")
    }
    private var recipientBar:some View {
        HStack(spacing:7){
            if let member=desk.address?.member {
                let target=member.resolve(desk.draft.chain)
                Text("@"+member.rawValue).fontWeight(.semibold).foregroundStyle(rust)
                Image(systemName:"arrow.right").foregroundStyle(quiet)
                Text(member.description(desk.draft.chain)).lineLimit(1)
                if target == .flash {Text("单独计费").foregroundStyle(rust)}
            } else {
                Text("从 @ 菜单选择成员").foregroundStyle(rust)
            }
            Spacer(minLength:4)
            Text("仅本轮").foregroundStyle(quiet)
            Button{desk.addressTo(nil)}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(quiet)}
                .disabled(!desk.editable).help("取消点名，保留正文")
        }.font(.system(size:12)).padding(.horizontal,10).frame(height:30)
        .background(oatColor(0xfbe5d3),in:RoundedRectangle(cornerRadius:9))
    }
    private var sendLabel:String {
        if desk.outgoing.runner == .brain {return desk.effectiveWorkspaceTurbo ? "协作并交付":"生成计划"}
        if let target=desk.address?.member?.resolve(desk.draft.chain) {return "发给 "+target.rawValue}
        return desk.outgoing.runner == .agy ? "打开 AGY":"发送"
    }

    private var composerHint:String {
        if desk.nativeScope != nil {
            if desk.nativeBlocked {return "上次接续未完成，请先核对记录，再重置或关闭接续。"}
            if let step=desk.nativePrevious {return "接着第 "+String(desk.stepIndex(step.id))+" 步的原生会话继续。只需补充新要求或勾选其他材料…"}
            return "即将新建原生会话。需要带入的旧步骤请手动勾选…"
        }
        return desk.job.isSideChat ? "针对这段局部摘录自由提问、追问或换模型探讨（也可点「+ 附文件」或直接拖入文件）…" : desk.outgoing.runner == .brain && !desk.sendingParallel ? "描述目标和验收要求，或用 @ 点名成员…":"输入任务，或用 @ 点名成员。可拖入文件…"
    }
    @ViewBuilder
    var attachedImagesStrip:some View {
        if !desk.attachedImages.isEmpty {
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:7){
                    ForEach(desk.attachedImages){img in
                        ZStack(alignment:.topTrailing){
                            Button{workbench.openFile(URL(fileURLWithPath:img.path))}label:{
                                if let thumb=img.thumbnail {
                                    Image(nsImage:thumb).resizable().scaledToFill()
                                        .frame(width:40,height:40)
                                        .clipShape(RoundedRectangle(cornerRadius:8))
                                        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(rust.opacity(0.35)))
                                } else {
                                    Image(systemName:"photo").frame(width:40,height:40)
                                        .background(oatColor(0xfbe5d3),in:RoundedRectangle(cornerRadius:8))
                                }
                            }.buttonStyle(.plain).help("\(img.name) · \(img.sizeText)（点击预览）")
                            Button{desk.removeAttachedImage(img.id)}label:{
                                Image(systemName:"xmark.circle.fill").font(.system(size:12))
                                    .foregroundStyle(rust).background(Color.white,in:Circle())
                            }.buttonStyle(.plain).offset(x:4,y:-4)
                        }.padding(.top,4).padding(.trailing,4)
                    }
                }
            }.frame(height:48)
        }
    }

    @ViewBuilder
    var autocompleteStrip:some View {
        let _ = desk.workspaceCacheVersion
        let slashes=activeSlashMatches
        if !slashes.isEmpty {
            slashStrip(slashes)
        } else if let q=activeHashQuery {
            let matches=desk.quickSearchFiles(q,limit:6)
            if !matches.isEmpty {
                fileMatchStrip(matches)
            }
        }
    }

    private func slashStrip(_ slashes:[(cmd:String,label:String,template:String)])->some View {
        ScrollView(.horizontal,showsIndicators:false){
            HStack(spacing:5){
                ForEach(slashes,id:\.cmd){item in
                    Button{
                        if item.cmd == "/compact" {
                            desk.draft.text=""
                            desk.compactConversation(manual:true)
                        } else {
                            desk.draft.text=item.template
                        }
                    }label:{
                        HStack(spacing:4){
                            Text(item.cmd).font(.system(size:11,weight:.semibold,design:.monospaced)).foregroundStyle(rust)
                            Text(item.label).font(.system(size:11)).foregroundStyle(quiet)
                        }.padding(.horizontal,8).padding(.vertical,3.5)
                        .background(paper,in:Capsule())
                        .overlay(Capsule().strokeBorder(line.opacity(0.85)))
                    }.buttonStyle(.plain)
                }
            }
        }.frame(height:26)
    }

    private func fileMatchStrip(_ matches:[WorkspaceFileEntry])->some View {
        ScrollView(.horizontal,showsIndicators:false){
            HStack(spacing:5){
                ForEach(matches){entry in
                    Button{insertQuickFile(entry)}label:{
                        HStack(spacing:3){
                            Image(systemName:"doc.text").font(.system(size:9.5)).foregroundStyle(sage)
                            Text(entry.relPath).font(.system(size:10.5,design:.monospaced)).foregroundStyle(ink).lineLimit(1)
                        }.padding(.horizontal,7).padding(.vertical,3)
                        .background(paper,in:Capsule())
                        .overlay(Capsule().strokeBorder(sage.opacity(0.4)))
                    }.buttonStyle(.plain)
                }
            }
        }.frame(height:25)
    }

    var composer:some View {
        let maxLen=desk.outgoing.runner == .brain && !desk.sendingParallel ? Plan.brainMaxLength : Plan.maxLength
        return VStack(spacing:6){
            HarnessStatusStrip(desk:desk,m:m,onAlert:{activeAlert=$0})
            if desk.draft.mailID != nil {
                HStack {
                    Label("收件箱 · @"+(desk.activeMail?.recipient ?? "待核对"),systemImage:"tray").foregroundStyle(rust)
                    Spacer()
                    Button("退回收件箱"){desk.cancelMailDraft()}.disabled(!desk.editable)
                }.font(.system(size:12)).padding(.horizontal,10).frame(height:28)
                .background(oatColor(0xfbe5d3),in:RoundedRectangle(cornerRadius:9))
            } else if desk.address != nil {
                recipientBar
            }
            attachedFilesBar
            attachedImagesStrip
            contextPillsStrip
            autocompleteStrip
            parallelCompareStrip

            VStack(spacing:6){
                if desk.draft.mailID == nil {
                    cardTopRow
                }
                ZStack(alignment:.topLeading){
                    if desk.draft.text.isEmpty {
                        Text(composerHint)
                            .foregroundStyle(quiet).padding(.leading,5).padding(.top,2).font(.system(size:12.5))
                    }
                    TextEditor(text:$desk.draft.text).scrollContentBackground(.hidden)
                        .font(.system(size:13)).disabled(!desk.editable)
                }.frame(height:adaptiveEditorHeight)

                HStack(spacing:6){
                    if desk.draft.mailID==nil {memberMenu}
                    Button{pickLocalFiles()}label:{
                        Image(systemName:"paperclip").font(.system(size:12.5,weight:.medium))
                            .foregroundStyle(sage)
                            .frame(width:26,height:24).contentShape(Rectangle())
                            .background(sage.opacity(0.11),in:Capsule())
                    }.disabled(!desk.editable).fixedSize().help("附文件或图片（也可直接 ⌘V 粘贴截图或拖入文件）")
                    contextCapsuleButton
                    HarnessQuotaAndSendRow(desk:desk,m:m,maxLen:maxLen,sendLabel:sendLabel,onAlert:{activeAlert=$0})
                }.font(.system(size:11.5)).foregroundStyle(quiet)
            }
            .padding(.horizontal,10).padding(.vertical,9)
            .background(paper,in:RoundedRectangle(cornerRadius:13))
            .overlay(RoundedRectangle(cornerRadius:13).strokeBorder(dropHover ? rust:line,lineWidth:dropHover ? 1.5:1))
            .onDrop(of:[.fileURL],isTargeted:$dropHover){providers in
                var accepted=false
                for provider in providers {
                    accepted=true
                    _ = provider.loadObject(ofClass:URL.self){url,_ in
                        guard let url else{return}
                        DispatchQueue.main.async{
                            var isDir:ObjCBool=false
                            if FileManager.default.fileExists(atPath:url.path,isDirectory:&isDir),isDir.boolValue {
                                desk.bindWorkspace(url)
                            } else if Coordinator.isImageFile(url) {
                                _ = desk.attachImage(from:url)
                            } else {
                                _ = desk.attachFile(url)
                            }
                        }
                    }
                }
                return accepted
            }
        }.padding(.horizontal,13).padding(.top,7).padding(.bottom,10)
        .background(oatColor(0xfaf2e8))
        .overlay(alignment:.top){Divider().overlay(line.opacity(0.65))}
        .onReceive(NotificationCenter.default.publisher(for:nixiaPasteImage)){_ in
            if desk.editable {_ = desk.pasteClipboardImage()}
        }
    }

}
