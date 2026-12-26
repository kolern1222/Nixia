import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension RelayView {
    // MARK: - 底部统一输入卡片（条件状态条 + 条件胶囊条 + 纸质输入框）
    private var selectedContextCount:Int {
        desk.sendingContextIds.count + ((desk.job.isSideChat && desk.includeSideExcerpt) ? 1 : 0)
    }

    private var contextPopoverContent:some View {
        let candidates=desk.availableContextSteps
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
                        if !desk.sendingContextIds.isEmpty {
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
                        ForEach(candidates){s in
                            let on=desk.sendingContextIds.contains(s.id)
                            Toggle(isOn:Binding(get:{on},set:{_ in desk.toggleContext(s.id)})){
                                Text("#\(desk.stepIndex(s.id)) \(s.isCompaction == true ? "上下文摘要" : s.status == .note ? "私聊结论":s.recipientLabel)")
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
        let selectedSteps=desk.availableContextSteps.filter{desk.sendingContextIds.contains($0.id)}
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
                    ForEach(selectedSteps){s in
                        HStack(spacing:3){
                            Text("#\(desk.stepIndex(s.id)) \(s.isCompaction == true ? "上下文摘要" : s.status == .note ? "私聊结论":s.recipientLabel)").lineLimit(1)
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

struct HarnessQuotaAndSendRow:View {
    @ObservedObject var desk:Coordinator
    @ObservedObject var m:Model
    let maxLen:Int
    let sendLabel:String
    let onAlert:(HarnessAlert)->Void
    @State private var showTelemetry=false
    private var compactQuotaLabel:String {
        if desk.sendingParallel {
            return "\(desk.parallelModelCount) 并发"+(desk.parallelUsesWorktree ? " · WT":"")
        }
        let runner=desk.outgoing.runner
        if runner == .brain {
            return desk.effectiveWorkspaceTurbo ? "\(desk.outgoing.chain.lead) 执行" : "仅规划"
        }
        if runner == .deepseek {
            if !m.dsToday.isEmpty && m.dsToday["error"] == nil {
                return "今日 "+Coordinator.formatTokenCount(m.dsNumber("total"))
            }
        } else if runner == .codex || runner == .acp {
            let a=m.account(runner == .codex ? "codex":"gemini")
            if a.current && a.value("five")>=0 && a.value("week")>=0 {
                return "5h "+pct(a.value("five"))+" · 周 "+pct(a.value("week"))
            }
        }
        return runner.label
    }
    var body:some View {
        let tel=desk.latestTelemetry()
        let budget=desk.contextBudgetInfo()
        let ctxPct=Int(round(budget.ratio*100))
        let ctxColor=ctxPct>=75 ? NixiaTheme.danger : ctxPct>=60 ? NixiaTheme.warn : quiet
        Button{showTelemetry.toggle()}label:{
            HStack(spacing:6){
                if let tps=tel.tps {
                    Text(String(format:"%.0f t/s",tps)).monospacedDigit().foregroundStyle(ink.opacity(0.85))
                }
                if let cp=tel.cachePct {
                    Text("缓存 \(cp)%").monospacedDigit().foregroundStyle(cp>=50 ? NixiaTheme.ok:quiet)
                }
                if budget.usedTokens>0 {
                    Text("上下文 \(ctxPct)%").monospacedDigit().foregroundStyle(ctxColor)
                }
                Text(compactQuotaLabel).lineLimit(1).minimumScaleFactor(0.85).foregroundStyle(quiet)
            }
            .font(.system(size:10.5,weight:.medium))
            .padding(.horizontal,8).frame(height:22)
            .background(NixiaTheme.subtle,in:Capsule())
            .overlay(Capsule().strokeBorder(NixiaTheme.hairline,lineWidth:0.8))
        }
        .buttonStyle(.plain)
        .help("点击查看本轮速度、缓存命中、上下文占用与费用/额度详情")
        .popover(isPresented:$showTelemetry){
            let sum=desk.taskUsageSummary()
            VStack(alignment:.leading,spacing:10){
                Text("当前会话仪表盘").font(.system(size:12.5,weight:.semibold)).foregroundStyle(ink)
                if tel.inputTokens>0 || tel.outputTokens>0 {
                    HStack{
                        Text("最近一轮").foregroundStyle(quiet)
                        Spacer()
                        Text("↑\(Coordinator.formatTokenCount(tel.inputTokens))  ↓\(Coordinator.formatTokenCount(tel.outputTokens))").monospacedDigit()
                    }.font(.system(size:11.5))
                    HStack{
                        Text("缓存命中 / 速度").foregroundStyle(quiet)
                        Spacer()
                        let cText=tel.cachePct.map{"\($0)%"} ?? "—"
                        let tText=tel.tps.map{String(format:"%.1f t/s",$0)} ?? "—"
                        Text("\(cText) · \(tText)").monospacedDigit().foregroundStyle(NixiaTheme.ok)
                    }.font(.system(size:11.5))
                }
                VStack(alignment:.leading,spacing:4){
                    HStack{
                        Text("上下文占用（\(budget.isNative ? "原生":"跨模型")）").font(.system(size:11.5)).foregroundStyle(quiet)
                        Spacer()
                        Text("\(Coordinator.formatTokenCount(budget.usedTokens)) / \(Coordinator.formatTokenCount(budget.effectiveLimit)) (\(ctxPct)%)").font(.system(size:11).monospacedDigit()).foregroundStyle(ctxColor)
                    }
                    ProgressView(value:min(1.0,budget.ratio)).tint(ctxColor)
                    HStack{
                        Spacer()
                        Button("立即压缩上下文"){showTelemetry=false;desk.compactConversation(manual:true)}
                            .font(.system(size:10.5,weight:.medium)).foregroundStyle(NixiaTheme.active)
                            .buttonStyle(.plain).disabled(!desk.editable)
                    }
                }
                Divider()
                HStack{
                    Text("任务累计 / 估算 DS 费用").font(.system(size:11.5)).foregroundStyle(quiet)
                    Spacer()
                    Text("\(Coordinator.formatTokenCount(sum.totalTokens)) · \(Coordinator.formatCNY(sum.deepseekCostCNY))").font(.system(size:11.5).monospacedDigit())
                }
                Text(compactQuotaLabel).font(.system(size:10.5)).foregroundStyle(quiet)
            }.padding(14).frame(width:280).background(NixiaTheme.canvas).foregroundStyle(ink)
            .environment(\.colorScheme,.light)
        }
        Spacer(minLength:4)
        if desk.outgoing.length > 0 {
            Text("\(desk.outgoing.length) / \(maxLen)").monospacedDigit().foregroundStyle(desk.outgoing.length>maxLen ? rust:quiet)
        }
        if desk.busy {
            Button(desk.runningJobIds.values.filter{$0==desk.job.id}.count>1 ? "停止全部":"停止"){desk.stop()}.buttonStyle(.bordered).disabled(!desk.canStopCurrent)
        } else if !desk.job.finished {
            if desk.canQueue {
                Button("队列"){
                    if desk.vmRelaxedMode {desk.enqueue()} else {onAlert(.queue)}
                }.buttonStyle(.bordered).fixedSize().help("加入后台执行队列")
            }
            if desk.sendingParallel {
                let overrideParallel = !desk.canSubmitParallel && desk.canSubmitParallelIgnoringQuota
                Button(overrideParallel ? "越过保护并发" : "并发运行"){
                    if desk.canSubmitParallel {desk.submitParallel(asyncGit:true)}
                    else if desk.vmRelaxedMode {desk.submitParallel(bypassQuota:true,asyncGit:true)}
                    else {onAlert(.quotaParallel(desk.parallelQuotaOnlyReason ?? "额度保护中"))}
                }.buttonStyle(WarmAction()).fixedSize().disabled(!desk.canSubmitParallelIgnoringQuota)
                    .keyboardShortcut(.return,modifiers:.command)
            } else {
                let overrideSingle = !desk.available && desk.availableIgnoringQuota && desk.blockedByQuota
                Button(overrideSingle ? "越过保护发送" : sendLabel){
                    if overrideSingle {
                        if desk.vmRelaxedMode {desk.submit(bypassQuota:true,asyncGit:true)}
                        else {onAlert(.quotaSingle(desk.quotaReason ?? "额度保护中"))}
                    }
                    else if !desk.vmRelaxedMode && desk.outgoing.runner == .brain {onAlert(.brain)}
                    else if !desk.vmRelaxedMode && (desk.outgoing.runner == .dsh || (desk.outgoing.runner == .deepseek && !desk.outgoing.model.isEmpty && desk.outgoing.model != Choice.flash.id)) {onAlert(.charge)}
                    else if !desk.vmRelaxedMode && desk.isDuplicate{onAlert(.duplicate)}
                    else{desk.submit(asyncGit:true)}
                }.buttonStyle(WarmAction()).fixedSize().disabled(!desk.availableIgnoringQuota)
                .keyboardShortcut(.return,modifiers:.command)
            }
        }
    }
}

struct HarnessStatusStrip:View {
    @ObservedObject var desk:Coordinator
    @ObservedObject var m:Model
    let onAlert:(HarnessAlert)->Void
    private struct StripInfo {
        let text:String
        let urgent:Bool
        var dismissible=false
        var reopenable=false
        var refreshable=false
        var quotaAction:(label:String,alert:HarnessAlert)?=nil
    }
    private var status:StripInfo? {
        if !desk.fault.isEmpty{return StripInfo(text:desk.fault,urgent:true)}
        if desk.applyingWorktreeStepId != nil {return StripInfo(text:"正在合入隔离改动，请稍后运行。",urgent:false)}
        if desk.preparingGit {return StripInfo(text:"正在准备 Git 快照与隔离目录…",urgent:false)}
        if desk.unboundTurboConflict {return StripInfo(text:"已有整机 Turbo 任务运行中，请等待或绑定独立工程。",urgent:true)}
        if desk.queueConflict {return StripInfo(text:"后台队列正在使用同一工程，请等本轮完成或切换工程。",urgent:true)}
        if desk.compactingJobIds.contains(desk.job.id){return StripInfo(text:"正在压缩前序上下文…",urgent:false)}
        if desk.rollingBack{return StripInfo(text:"正在回滚工作区…",urgent:false)}
        if desk.busy{return StripInfo(text:desk.phase,urgent:false)}
        if !desk.validMail {return StripInfo(text:"收件人已更改，请退回交接草稿再重新点名。",urgent:true)}
        if let reason=desk.addressError{return StripInfo(text:reason,urgent:true)}
        if desk.nativeBlocked && desk.banner.isEmpty {return StripInfo(text:"上次接续未完成。请核对结果，在「上下文」里重置或关闭原生接续。",urgent:true)}
        if m.pending{return StripInfo(text:"快聊正在处理，请稍后再发。",urgent:true)}
        if desk.outgoing.length>Plan.maxLength{return StripInfo(text:"最多 \(Plan.maxLength) 字，请缩短草稿。",urgent:true)}
        if desk.outgoing.runner == .brain && !desk.sendingParallel && desk.outgoing.length>Plan.brainMaxLength{return StripInfo(text:"协作需求最多 \(Plan.brainMaxLength) 字",urgent:true)}
        if desk.invalidSelection{return StripInfo(text:"原模型或档位已不可用，请刷新或重新选择。",urgent:true)}
        if desk.sendingParallel,let pr=desk.parallelUnsupportedReason{return StripInfo(text:pr,urgent:true)}
        if desk.sendingParallel,let pr=desk.parallelQuotaOnlyReason{
            let refreshable=pr.contains("刷新")
            if desk.canSubmitParallelIgnoringQuota {
                return StripInfo(text:pr,urgent:true,refreshable:refreshable,quotaAction:("越过保护并发",.quotaParallel(pr)))
            }
            return StripInfo(text:pr+" · 输入后可确认越过",urgent:true,refreshable:refreshable)
        }
        if !desk.sendingParallel,let reason=desk.quotaReason{
            let refreshable=reason.contains("刷新")
            if desk.availableIgnoringQuota {
                return StripInfo(text:reason,urgent:true,refreshable:refreshable,quotaAction:("越过保护发送",.quotaSingle(reason)))
            }
            return StripInfo(text:reason+" · 输入后可确认越过",urgent:true,refreshable:refreshable)
        }
        if !desk.attachedImages.isEmpty && (desk.outgoing.runner == .deepseek || desk.outgoing.runner == .dsh) {
            return StripInfo(text:"当前模型仅支持纯文本，附带的图片将被忽略（建议切至 Codex 或 AGY）",urgent:true)
        }
        if !desk.banner.isEmpty{return StripInfo(text:desk.banner,urgent:false,dismissible:true)}
        if desk.job.finished{return StripInfo(text:"此任务已完成",urgent:false,reopenable:true)}
        return nil
    }
    var body:some View {
        if let info=status {
            HStack(spacing:6){
                if desk.busy {
                    ProgressView().controlSize(.mini).scaleEffect(0.65).frame(width:10,height:10)
                } else {
                    Circle().fill(info.urgent ? rust:sage).frame(width:6,height:6)
                }
                Text(info.text).font(.caption).foregroundStyle(info.urgent ? rust:quiet).lineLimit(1).help(info.text)
                Spacer(minLength:4)
                if !desk.unsavedResults.isEmpty {
                    Button("重试保存"){desk.retryResults()}
                        .font(.caption.weight(.semibold)).foregroundStyle(rust).fixedSize()
                        .help("只保存本地结果，不调用模型或启动队列")
                }
                if info.refreshable {
                    Button("刷新额度"){pet.requestQuota("refresh all")}
                        .font(.caption.weight(.medium)).foregroundStyle(sage).fixedSize()
                }
                if let qa=info.quotaAction {
                    Button(qa.label){
                        if desk.vmRelaxedMode {
                            if case .quotaParallel = qa.alert {desk.submitParallel(bypassQuota:true,asyncGit:true)}
                            else {desk.submit(bypassQuota:true,asyncGit:true)}
                        } else {
                            onAlert(qa.alert)
                        }
                    }
                        .font(.caption.weight(.semibold)).foregroundStyle(rust)
                        .padding(.horizontal,7).padding(.vertical,2)
                        .background(rust.opacity(0.12),in:Capsule()).fixedSize()
                }
                if info.reopenable {
                    Button("重新打开"){desk.finish()}.font(.caption.weight(.medium)).foregroundStyle(rust).disabled(desk.busy)
                }
                if info.dismissible {
                    Button{desk.banner=""}label:{Image(systemName:"xmark.circle.fill").font(.system(size:11)).foregroundStyle(quiet)}
                        .help("关闭提示")
                }
            }
            .padding(.horizontal,10).padding(.vertical,5)
            .background(info.urgent ? oatColor(0xfbe5d3):oatColor(0xf5eee4),in:RoundedRectangle(cornerRadius:8))
        }
    }
}

private struct QueueLiveRowMeta:View {
    @ObservedObject var live:QueueLiveBuffer
    let fallback:String
    var body:some View {
        if !live.phase.isEmpty {
            Text(live.phase).font(.caption).foregroundStyle(sage).lineLimit(1)
        } else {
            Text(fallback).font(.caption).foregroundStyle(quiet).lineLimit(1)
        }
    }
}

struct QueuePanel:View {
    @ObservedObject var desk:Coordinator
    @State private var stopping=false
    func row(_ job:Job,_ index:Int)->some View {
        HStack(spacing:10){
            Text(index==0 ? "▶":String(index)).font(.caption.bold()).foregroundStyle(index==0 ? sage:rust)
                .frame(width:24,height:24).background(oatColor(0xffecd9),in:Circle())
            VStack(alignment:.leading,spacing:4){
                Text(job.name).fontWeight(.medium).lineLimit(1)
                let plan=job.draft
                if index==0 {
                    QueueLiveRowMeta(live:desk.queueLive,fallback:[plan.runner.label,plan.model.isEmpty ? "默认模型":plan.model,plan.effort].filter{!$0.isEmpty}.joined(separator:" · "))
                } else {
                    Text([plan.runner.label,plan.model.isEmpty ? "默认模型":plan.model,plan.effort].filter{!$0.isEmpty}.joined(separator:" · "))
                        .font(.caption).foregroundStyle(quiet).lineLimit(1)
                }
            }
            Spacer()
            if index==0{
                Button("旁观"){desk.observingQueue=true}.foregroundStyle(sage)
                Button("停止"){stopping=true}.foregroundStyle(rust)
            }else{
                Button("移出"){desk.withdraw(job.id)}.help("移回历史，保留草稿")
            }
        }.padding(10).background(paper,in:RoundedRectangle(cornerRadius:11))
    }
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text("执行队列").font(.headline)
                Text("待执行 "+String(desk.waiting.count)).font(.caption).foregroundStyle(quiet)
                Spacer()
                if desk.automatic {
                    Button("暂停队列"){desk.pauseQueue()}.buttonStyle(.bordered)
                }else{
                    Button("开始执行"){desk.beginQueue()}.buttonStyle(.borderedProminent).tint(rust).disabled(desk.waiting.isEmpty)
                }
            }
            if let current=desk.active {row(current,0)}
            ScrollView{
                LazyVStack(spacing:6){
                    ForEach(Array(desk.waiting.enumerated()),id:\.element.id){i,job in row(job,i+1)}
                    if desk.count==0{Text("在编辑区点「排队」，可连续添加任务。").foregroundStyle(quiet).padding(.top,28)}
                }
            }
            Divider()
            Text(desk.queueNote.isEmpty ? (desk.automatic ? "按顺序发送，暂停不打断当前任务。":"移出后可在历史中修改。重启后需手动开始。"):desk.queueNote)
                .font(.caption).foregroundStyle(rust).fixedSize(horizontal:false,vertical:true)
            Toggle("额度恢复后自动继续",isOn:$desk.resumeOnQuota).font(.caption).toggleStyle(.checkbox)
            Text("按所选入口计费。收起窗口可继续，需保持妮夏运行。").font(.caption).foregroundStyle(quiet)
        }.frame(width:356,height:336).padding(16).background(cream).foregroundStyle(ink).environment(\.colorScheme,.light)
        .alert("停止当前任务并暂停队列？",isPresented:$stopping){
            Button("停止",role:.destructive){desk.stopQueue()}
            Button("取消",role:.cancel){}
        }message:{Text("已经发送的请求可能仍会计费。")}
    }
}

struct RestingPage:View {
    let planning:Bool
    let lead:String
    var isSideChat:Bool=false
    var workspaceName:String=""
    var body:some View{
        HStack(spacing:14){
            VStack(alignment:.leading,spacing:8){
                Text(isSideChat ? "局部私聊已就绪" : planning ? "透明多步规划已就绪":"新工程对话已就绪").font(.system(size:16,weight:.semibold)).foregroundStyle(ink)
                Text(isSideChat ? "只围绕上方摘录自由沟通，不污染主工程上下文；得出结论后点「带回主流程」。" : planning ? "标准 → 设计 → 审阅三阶段将实时流式展开，可开启「步间暂停」逐段把关，通过后交给 "+lead+"。" : "点顶栏选择工程目录与权限，或用「附文件」补充材料。连续对话会带上近期勾选的步骤。")
                    .font(.system(size:12.5)).foregroundStyle(quiet).lineSpacing(3.5)
                if !workspaceName.isEmpty {
                    Label("已绑定工程目录：\(workspaceName)",systemImage:"folder.fill")
                        .font(.system(size:11.5,weight:.medium)).foregroundStyle(sage)
                }
            }
            Spacer(minLength:0)
            ZStack(alignment:.bottom){
                Hills().frame(width:146,height:96).clipShape(RoundedRectangle(cornerRadius:32))
                if let image=pet.headerImage{Image(nsImage:image).resizable().scaledToFit().frame(width:62,height:62).offset(x:-14,y:-2)}
            }.accessibilityHidden(true)
        }.padding(18).frame(maxWidth:.infinity,minHeight:130)
        .background(paper,in:RoundedRectangle(cornerRadius:14))
        .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(line.opacity(0.65)))
    }
}

extension ProjectRoute {
    var confirmation:String {
        let channels=heliumReview ? "本步仅发送到 AGY。":"本步将发送到 AGY 和 DeepSeek。"
        let tail=verifyEnabled ? "（含第 5 步独立验收）":""
        return channels+review+" 先定标准，再审阅 "+design+" 的方案。"+cost+"。核对后手动交给 "+lead+"。"+tail
    }
}

struct RoutePanel:View {
    @ObservedObject var desk:Coordinator
    @State private var route:ProjectRoute
    let close:()->Void
    init(desk:Coordinator,initial:ProjectRoute,close:@escaping ()->Void){
        self.desk=desk
        _route=State(initialValue:initial)
        self.close=close
    }
    private func choice(_ title:String,_ first:String,_ second:String,_ value:Binding<Bool>)->some View{
        HStack{
            Text(title).fontWeight(.medium)
            Spacer()
            Picker(title,selection:value){
                Text(first).tag(false)
                Text(second).tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width:202)
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            HStack{
                Label(desk.space == nil ? "项目链路":"工作区成员",systemImage:"link").font(.headline)
                Spacer()
                Button("全用 AGY"){route=ProjectRoute(heliumReview:true,neonLead:true)}.foregroundStyle(rust)
            }
            Text(desk.space == nil ? "仅对本条任务及后续步骤生效。额度不足时不会换线。":"应用到工作区内所有任务的后续步骤。历史记录保留，额度不足时不会换线。").font(.caption).foregroundStyle(quiet)
            choice("主控交接","Astra","Neon",$route.neonLead)
                .onChange(of:route.neonLead){_,_ in route.leadEffort=nil}
            HStack{
                Text("主控档位").fontWeight(.medium)
                Spacer()
                let effortBinding=Binding<String>(
                    get:{route.leadEffort ?? ""},
                    set:{route.leadEffort = $0.isEmpty ? nil : $0}
                )
                Picker("主控档位",selection:effortBinding){
                    Text("默认").tag("")
                    if route.neonLead {
                        Text("low").tag("low")
                        Text("high").tag("high")
                    } else {
                        Text("low").tag("low")
                        Text("med").tag("medium")
                        Text("high").tag("high")
                        Text("xhigh").tag("xhigh")
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(width:228)
            }
            choice("方案设计","Neon · 深入","Helium · 快速",$route.light)
            choice("独立审阅","Flash","Helium",$route.heliumReview)
            Toggle("第 5 步独立验收（Turbo 落地后核查改动）",isOn:Binding(get:{route.verifyEnabled},set:{route.verifyDelivery = $0 ? true:nil}))
                .toggleStyle(.checkbox).font(.system(size:12))
            Divider()
            Text(route.cost).fontWeight(.medium).foregroundStyle(rust)
            Text(desk.effectiveWorkspaceTurbo ? "Turbo 下审阅通过后由 "+route.lead+"（\(route.effectiveLeadEffort)）执行，可开启步间暂停。" : "手动交接时打开 "+route.appName+"，在原工程选择 "+route.lead+" 后粘贴计划。").font(.caption).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
            if route.light && route.heliumReview{
                Text("设计和审阅同用 Helium，分别新建会话。").font(.caption).foregroundStyle(rust)
            }
            HStack{
                Button("取消",action:close)
                Spacer()
                Button("应用链路"){desk.assign(route);close()}.buttonStyle(WarmAction())
            }
        }.buttonStyle(.plain).frame(width:348).padding(18).background(cream).foregroundStyle(ink)
        .environment(\.colorScheme,.light)
    }
}
