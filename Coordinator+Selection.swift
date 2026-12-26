import AppKit
import SwiftUI

extension Coordinator {
    func assign(_ chain:ProjectRoute){
        guard editable else{return}
        if var value=space {
            value.route=chain
            if commitSpace(value){banner="工作区成员已更新。历史步骤与暂停中的交接保持原链路。"}
            return
        }
        guard draft.runner == .brain else{return}
        if saved{
            var copy=job
            copy.draft.route=chain
            if copy.draft.runner == .brain {copy.draft.model=""}
            guard persist(copy,changedSteps:[]) else{return}
        }
        draft.route=chain
        draft.model=""
        banner=saved ? "本任务链路已更新，原步骤保留历史记录。":"保存或提交后，链路将随任务保留。"
    }

    func invalidModel(_ runner:Runner,_ model:String,_ effort:String)->Bool {
        if runner == .brain {return !["","helium","neon"].contains(model)}
        if runner == .acp && !model.isEmpty && !["gemini-4-neon","gemini-helium"].contains(model) && !isElementSlug(model){return true}
        if runner == .dsh {
            if !model.isEmpty && model != Choice.flash.id {return true}
            if !effort.isEmpty && !["low","high"].contains(effort) {return true}
            return false
        }
        if runner == .deepseek {
            if !model.isEmpty && model != Choice.flash.id {return true}
            if !effort.isEmpty && !Choice.flash.levels.contains(effort) {return true}
            return false
        }
        let rows=choices(for:runner)
        guard runner == .codex || runner == .acp,!rows.isEmpty else{return false}
        let current=rows.first{$0.id==model}
        if !model.isEmpty && current==nil{return true}
        if let row=current,!effort.isEmpty && !row.levels.contains(effort){return true}
        return false
    }

    var invalidSelection:Bool{
        let plan=outgoing
        if plan.runner == .brain && plan.length>Plan.brainMaxLength {return true}
        return invalidModel(plan.runner,plan.model,plan.effort)
    }
    var availableIgnoringQuota:Bool{validMail && addressError==nil && !nativeBlocked && executionAllowed && editable && outgoing.valid && !invalidSelection && !pet.m.pending && fault.isEmpty}
    var available:Bool{availableIgnoringQuota && !blockedByQuota}
    var isDuplicate:Bool {
        let destination=outgoing
        return job.steps.contains { entry in
            guard entry.plan.runner == destination.runner,entry.plan.clean == destination.clean,entry.status != .note else{return false}
            if destination.runner == .acp && !entry.plan.model.isEmpty {
                let family=destination.model.lowercased().hasSuffix("-neon") ? "-neon":"-helium"
                return entry.plan.model.lowercased().hasSuffix(family)
            }
            return true
        }
    }
    var canImport:Bool{!busy && !dirty && !hasPendingAttachments}

    var availableContextSteps:[RelayStep] {
        job.steps.filter { s in
            (s.status == .received || s.status == .manual || s.status == .note || s.status == .paused) &&
            !s.output.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }
    }
    var supportsNative:Bool {
        !sendingParallel && (address==nil || address?.member != nil) && !job.isSideChat && job.queuedAt==nil && effectiveWorkspaceRead &&
            (outgoing.runner == .codex || outgoing.runner == .acp)
    }
    private func canonicalNativeModel(_ runner:Runner,_ raw:String)->String {
        guard runner == .acp else{return raw}
        let lower=raw.lowercased()
        if lower.isEmpty || lower.hasSuffix("-helium") {return "gemini-helium"}
        if lower.hasSuffix("-neon") {return "gemini-neon"}
        return raw
    }
    var nativeScope:NativeScope? {
        guard supportsNative,let epoch=job.nativeEpochs?[outgoing.runner.rawValue] else{return nil}
        let revision=includesMemory && !projectMemory.text.isEmpty ? projectMemory.revision:nil
        return NativeScope(epoch:epoch,workspace:job.workspaceID,path:effectiveWorkspacePath,
                          mode:effectiveWorkspaceMode,model:canonicalNativeModel(outgoing.runner,outgoing.model),memoryRevision:revision,fullNative:effectiveFullNative ? true:nil)
    }
    var nativePrevious:RelayStep? {
        guard let scope=nativeScope else{return nil}
        let runner=outgoing.runner
        // Neon 与 Helium 共用 ACP 通道但维护各自独立的历史；并行对比与分叉副本不打断主线原生接续。
        let last=job.steps.last { step in
            guard step.plan.runner==runner,step.status != .note,
                  step.parallelGroupId==nil,(step.branchGroupId==nil || step.nativeScope != nil) else{return false}
            if runner == .acp {
                return canonicalNativeModel(.acp,step.nativeScope?.model ?? step.plan.model)==scope.model
            }
            return true
        }
        guard last?.nativeScope==scope else{return nil}
        return last
    }
    var nativeBlocked:Bool {
        guard let last=nativePrevious else{return false}
        return last.status != .received || last.nativeSession == nil
    }
    func changeNative(_ enabled:Bool) {
        guard editable,supportsNative else{return}
        var copy=job
        var epochs=copy.nativeEpochs ?? [:]
        epochs[outgoing.runner.rawValue]=enabled ? UUID():nil
        copy.nativeEpochs=epochs
        copy.draft=draft
        if copy.title.isEmpty && draft.valid {copy.record(draft)}
        guard persist(copy,changedSteps:(saved || copy.steps.isEmpty) ? [] : nil) else{return}
        selectedContextIds=[]
        autoSelection=[]
        contextClearedManually=true
        banner=enabled ? "下轮将新建原生会话。只额外发送勾选的材料。":"已断开原生接续，旧线程仍保留在原客户端。"
    }
    var sendingContextIds:Set<UUID> {
        nativeScope == nil ? selectedContextIds:selectedContextIds.subtracting(autoSelection)
    }
    func toggleContext(_ id:UUID){
        let included=sendingContextIds.contains(id)
        autoSelection.remove(id)
        if included{
            selectedContextIds.remove(id)
            if sendingContextIds.isEmpty {contextClearedManually=true}
        } else {
            selectedContextIds.insert(id)
            contextClearedManually=false
        }
    }
    func prepareParallelSynthesis(_ stepIds:[UUID]){
        guard editable,!stepIds.isEmpty else{return}
        guard draft.mailID==nil,draft.clean.isEmpty else{banner="请先处理已有草稿，再汇总并行回复。";return}
        parallelMode=false
        selectedContextIds=Set(stepIds)
        autoSelection=[]
        contextClearedManually=false
        draft.text="请综合以上并行模型的回复：1）提炼核心共识；2）对比关键分歧与各自盲区；3）给出最终推荐方案与可执行步骤。"
        banner="已勾选 \(stepIds.count) 位并行模型回复并填入汇总模板，选好主笔模型后按 ⌘↵ 发送。"
    }
    func selectContextSteps(_ ids:[UUID],include:Bool){
        autoSelection.subtract(ids)
        if include {
            for id in ids {selectedContextIds.insert(id)}
            if !ids.isEmpty {contextClearedManually=false}
        } else {
            for id in ids {selectedContextIds.remove(id)}
            if sendingContextIds.isEmpty {contextClearedManually=true}
        }
    }
    func clearContext(){selectedContextIds.removeAll();autoSelection=[];contextClearedManually=true}
    func selectLatestContext(){
        if let last=availableContextSteps.last {autoSelection=[];selectedContextIds=[last.id];contextClearedManually=false}
    }
    func syncAutoContext(){
        if nativeScope != nil {
            // 原生会话刚经压缩轮换且尚未续发首轮时保留最新压缩摘要及其后保留的最后一步；续发后恢复清空避免重复注入。
            if nativePrevious == nil,let compIdx=job.steps.lastIndex(where:{$0.isCompaction == true}) {
                var ids:Set<UUID>=[job.steps[compIdx].id]
                for s in job.steps[(compIdx+1)...] {
                    if (s.status == .received || s.status == .manual || s.status == .note || s.status == .paused) &&
                       !s.output.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        ids.insert(s.id)
                    }
                }
                selectedContextIds=ids
                autoSelection=[]
            } else {
                selectedContextIds=[]
                autoSelection=[]
            }
            return
        }
        guard keepConversation else{return}
        let lastCompactIdx=job.steps.lastIndex(where:{$0.isCompaction == true})
        let allowedIds:Set<UUID>?=lastCompactIdx.map{idx in Set(job.steps[idx...].map(\.id))}
        var chosen:[UUID]=[]
        for slot in timelineSlots {
            for s in slot.steps {
                if let allowed=allowedIds,!allowed.contains(s.id) {continue}
                if (s.status == .received || s.status == .manual || s.status == .note || s.status == .paused) &&
                   !s.output.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    chosen.append(s.id)
                }
            }
        }
        selectedContextIds=Set(chosen.suffix(8))
        autoSelection=selectedContextIds
    }
}
