import SwiftUI
import AppKit
import UniformTypeIdentifiers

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
