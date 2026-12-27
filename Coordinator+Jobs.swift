import AppKit
import SwiftUI

extension Coordinator {
    struct TimelineCache {
        let tick:UInt64
        let branches:[UUID:UUID]
        let slots:[TimelineSlot]
        let positions:[UUID:Int]
        let variants:[UUID:[RelayStep]]
    }

    func stepIndex(_ id:UUID)->Int {
        if let cached=cachedTimelineSlots,cached.tick==jobMutationTick {return cached.positions[id] ?? 0}
        return (job.steps.firstIndex{$0.id==id} ?? -1) + 1
    }

    struct TimelineSlot:Identifiable {
        let id:UUID
        let steps:[RelayStep]
        let branchGroupId:UUID?
        let variants:[RelayStep]
    }

    func branchVariants(for step:RelayStep)->[RelayStep] {
        guard let bg=step.branchGroupId else{return []}
        if let cached=cachedTimelineSlots,cached.tick==jobMutationTick {return cached.variants[bg] ?? []}
        return job.steps.filter{$0.branchGroupId == bg}
    }

    var timelineSlots:[TimelineSlot] {
        if let cached=cachedTimelineSlots,cached.tick==jobMutationTick,cached.branches==activeBranch {
            return cached.slots
        }
        var parallelBuckets:[UUID:[RelayStep]]=[:]
        var branchBuckets:[UUID:[RelayStep]]=[:]
        var positions:[UUID:Int]=[:]
        positions.reserveCapacity(job.steps.count)
        for (offset,s) in job.steps.enumerated() {
            if positions[s.id]==nil {positions[s.id]=offset+1}
            if let pg=s.parallelGroupId {parallelBuckets[pg,default:[]].append(s)}
            if let bg=s.branchGroupId {branchBuckets[bg,default:[]].append(s)}
        }
        var result:[TimelineSlot]=[]
        result.reserveCapacity(job.steps.count)
        var seenBranches=Set<UUID>()
        var seenParallel=Set<UUID>()
        for s in job.steps {
            if let pg=s.parallelGroupId {
                if !seenParallel.insert(pg).inserted {continue}
                var slotSteps:[RelayStep]=[]
                var seenSlotBranches=Set<UUID>()
                for item in (parallelBuckets[pg] ?? [s]) {
                    if let bg=item.branchGroupId {
                        if !seenSlotBranches.insert(bg).inserted {continue}
                        seenBranches.insert(bg)
                        let versions=branchBuckets[bg] ?? [item]
                        let picked=versions.first{$0.id==activeBranch[bg]} ?? versions.last ?? item
                        slotSteps.append(picked)
                    } else {
                        slotSteps.append(item)
                    }
                }
                result.append(TimelineSlot(id:pg,steps:slotSteps,branchGroupId:nil,variants:[]))
                continue
            }
            if let bg=s.branchGroupId {
                if !seenBranches.insert(bg).inserted {continue}
                let versions=branchBuckets[bg] ?? [s]
                let picked=versions.first{$0.id==activeBranch[bg]} ?? versions.last ?? s
                result.append(TimelineSlot(id:bg,steps:[picked],branchGroupId:bg,variants:versions))
                continue
            }
            result.append(TimelineSlot(id:s.id,steps:[s],branchGroupId:nil,variants:[]))
        }
        cachedTimelineSlots=TimelineCache(tick:jobMutationTick,branches:activeBranch,slots:result,
                                          positions:positions,variants:branchBuckets)
        return result
    }

    func selectBranch(_ groupId:UUID,_ stepId:UUID){
        activeBranch[groupId]=stepId
        shown=stepId
    }

    // 切换任务或新建工程前自动保留当前未发送的草稿
    func autoSaveDraftIfNeeded(){
        guard !busy,!job.finished else{return}
        if saved {
            if dirty {
                var copy=job
                copy.draft=draft
                copy.updated=Date()
                _ = persist(copy,changedSteps:[])
            }
        } else if !draft.clean.isEmpty || hasPendingAttachments {
            var copy=job
            copy.record(draft)
            _ = persist(copy,changedSteps:copy.steps.isEmpty ? [] : nil)
        }
    }

    func switchTo(_ item:Job){
        guard !scanning,item.queuedAt==nil,item.id != active?.id else{return}
        if item.id == job.id {observingQueue=false;return}
        autoSaveDraftIfNeeded()
        guard fault.isEmpty else{return}
        select(item)
    }

    func startNewProject(via:Runner?=nil){
        guard !scanning else{return}
        if !saved && job.steps.isEmpty && draft.clean.isEmpty && !hasPendingAttachments && job.workspacePath == nil {
            observingQueue=false
            banner="已在独立任务草稿中，输入需求并发送即可开始新对话。"
            return
        }
        autoSaveDraftIfNeeded()
        guard fault.isEmpty else{return}
        let keepRunner=via ?? (draft.runner == .brain ? .brain : draft.runner == .agy ? .deepseek : draft.runner)
        newDraft(text:"",via:keepRunner)
        banner="已新建独立任务，历史对话均已保留在左侧。"
    }

    func select(_ item:Job){
        guard !scanning,item.queuedAt==nil,item.id != active?.id else{return}
        observingQueue=false
        contextClearedManually=false
        let fresh=jobs.first(where:{$0.id==item.id}) ?? item
        swapAttachments(to:fresh.id)
        if job.id != fresh.id {parallelMode=false;parallelPeers=[ParallelPeer(runner:.acp)]}
        selectedContextIds=[];autoSelection=[]
        job=fresh;draft=fresh.draft;if draft.runner == .brain {parallelMode=false}
        shown=fresh.steps.last(where:{$0.status == .running})?.id ?? fresh.steps.last?.id
        banner=""
        includeSideExcerpt=fresh.isSideChat
        if draft.mailID != nil {clearContext()} else if keepConversation {syncAutoContext()} else {selectedContextIds=[]}
        refreshProjectRules()
        refreshEffectiveGitRoot()
        refreshBusyState()
    }
    func newDraft(text:String="",via:Runner = .deepseek){
        guard !scanning else{return}
        observingQueue=false
        contextClearedManually=false
        let fresh=Job()
        swapAttachments(to:fresh.id)
        parallelMode=false;parallelPeers=[ParallelPeer(runner:.acp)]
        job=fresh
        if defaultFullNative {job.fullNative=true}
        draft=Plan(runner:via,text:text)
        shown=nil;banner=""
        selectedContextIds=[]
        autoSelection=[]
        includeSideExcerpt=false
        refreshProjectRules()
        refreshEffectiveGitRoot()
        refreshBusyState()
    }
    @discardableResult func switchWorkflow(_ target:Runner,carrying text:String="")->Bool {
        guard editable,job.queuedAt==nil,!observingQueue else{
            banner="当前任务暂不可切换，请先结束运行或重开任务。";return false
        }
        if job.isSideChat && target == .brain {banner="请返回主工程开启 Brain 协作。";return false}
        guard draft.mailID==nil,address==nil else{
            banner="请先处理当前点名或收件箱草稿。";return false
        }
        var next=draft
        var copy=job
        let from=draft.runner
        if from != target {
            var preferences=copy.workflowPreferences ?? [:]
            preferences[from.rawValue]=WorkflowPreference(model:draft.model,effort:draft.effort)
            copy.workflowPreferences=preferences
            if from == .brain {next.route=draft.chain}
            next.runner=target
            next.model=preferences[target.rawValue]?.model ?? ""
            next.effort=preferences[target.rawValue]?.effort ?? ""
        }
        let carry = !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        let conflict = carry && (Address(text) != nil || (!next.text.isEmpty && next.text != text))
        if carry && !conflict {next.text=text}
        let manual=selectedContextIds.subtracting(autoSelection)
        let nativeBefore=nativeScope != nil
        if saved && (next != job.draft || copy.workflowPreferences != job.workflowPreferences) {
            copy.draft=next
            guard persist(copy,changedSteps:[]) else{return false}
        } else if !saved {job=copy}
        parallelMode=false
        draft=next
        if nativeScope != nil {
            selectedContextIds=manual
            autoSelection=[]
        } else if nativeBefore && keepConversation && !contextClearedManually && manual.isEmpty {
            syncAutoContext()
        }
        banner=conflict ? "已保留工程草稿，快聊原文仍在快聊中。":""
        return true
    }

    func setRunner(_ target:Runner){
        guard editable else{return}
        if draft.runner == .brain && draft.route==nil{draft.route=draft.chain}
        let wasNative=nativeScope != nil
        draft.runner=target;draft.model="";draft.effort=""
        if target == .brain || target == .agy {parallelMode=false}
        if wasNative || nativeScope != nil {selectedContextIds=[];autoSelection=[]}
        contextClearedManually=false
        banner=""
    }
    func transfer(_ item:RelayStep){
        guard editable,!item.output.isEmpty else{return}
        guard draft.clean.isEmpty,draft.mailID==nil else{banner="请先处理当前草稿，已有内容未覆盖。";return}
        let prefix="请根据下面的材料继续处理。\n\n"
        let limit=Plan.maxLength-prefix.unicodeScalars.count
        let part=String(item.output.unicodeScalars.prefix(limit))
        draft.text=prefix+part
        banner=item.output==part ? "已带入选中步骤的回复。补充要求，选好下一位后再发送。":"长回复仅带入前段，请编辑后再发送。"
    }
    func delete(){
        delete(jobId:job.id)
    }
    func delete(jobId targetId:UUID){
        guard !gitMutationBusy,jobs.contains(where:{$0.id==targetId}),
              let target=(job.id == targetId ? job : jobs.first(where:{$0.id==targetId})) else{return}
        let parentId=target.parentJobId
        let children=jobs.filter{$0.parentJobId==targetId}
        guard unsavedResults[targetId]==nil, !children.contains(where:{unsavedResults[$0.id] != nil}) else{
            banner="请先保存任务结果再删除。"
            return
        }
        if target.queuedAt != nil || targetId == active?.id || children.contains(where:{$0.queuedAt != nil || $0.id == active?.id}) {
            banner="当前任务或其私聊正在后台队列中，请先停止或移出队列后再删除。"
            return
        }
        if isJobBusy(targetId) || children.contains(where:{isJobBusy($0.id)}) {
            banner="当前任务或其私聊正在运行中，请先停止后再删除。"
            return
        }
        let pendingWTs:[(repo:String?,path:String)]=(target.steps+children.flatMap(\.steps)).compactMap{s in
            guard s.worktreeCleaned != true,let wt=s.worktreePath,!wt.isEmpty else{return nil}
            return (s.worktreeBaseRepo,wt)
        }
        do{
            guard let store else{return}
            try checkpointQueue.sync{try store.removeFamily(children.map{$0.id}+[targetId])}
            parkedAttachments[targetId]=nil
            for child in children {parkedAttachments[child.id]=nil}
            if !pendingWTs.isEmpty {
                DispatchQueue.global(qos:.utility).async{
                    for item in pendingWTs {Self.removeIsolatedWorktree(repoRoot:item.repo,worktreePath:item.path)}
                }
            }
            let removedIds=Set([targetId]+children.map{$0.id})
            jobs.removeAll{removedIds.contains($0.id)}
            if removedIds.contains(job.id) {
                if let pid=parentId,let p=jobs.first(where:{$0.id==pid}){select(p)}
                else{newDraft()}
            }
        }catch{banner="未能删除，请稍后再试。"}
    }
    func retryResults(){
        guard let store else{return}
        for (id,ids) in unsavedResults {
            guard let latest=jobs.first(where:{$0.id==id}) else{continue}
            do{
                try checkpointQueue.sync{try store.write(latest,changedSteps:ids)}
                unsavedResults.removeValue(forKey:id)
                checkpointTickets[id]=nil
            }catch{continue}
        }
        if unsavedResults.isEmpty {banner="结果已保存，未重新发送任务。"}
        else {banner="仍有 \(unsavedResults.count) 个任务未保存，请检查磁盘后重试。"}
    }
    @discardableResult func persist(_ value:Job,changedSteps:Set<UUID>?=nil,finishing:Bool=false)->Bool {
        guard let store else{return false}
        do{
            try checkpointQueue.sync{try store.write(value,changedSteps:changedSteps,protectResult:finishing)}
            if let changedSteps {
                if let pending=unsavedResults[value.id] {
                    let rest=pending.subtracting(changedSteps)
                    unsavedResults[value.id]=rest.isEmpty ? nil:rest
                }
            }else{unsavedResults.removeValue(forKey:value.id)}
            jobs.removeAll{$0.id==value.id}
            jobs.insert(value,at:0)
            if job.id==value.id {job=value}
            if !fault.isEmpty {fault=""}
            checkpointTickets[value.id]=nil
            if job.id==value.id && banner==Self.checkpointWarning {banner=""}
            return true
        }catch{
            if finishing,let changedSteps {unsavedResults[value.id,default:[]].formUnion(changedSteps)}
            else {fault="写入失败。请保留窗口并重试保存。"}
            return false
        }
    }
    private static var checkpointWarning:String {"最近一次自动保存失败，请保留窗口并检查磁盘。"}
    private func enqueueCheckpoint(_ id:UUID,write:@escaping () throws -> Void){
        let ticket=UUID()
        checkpointTickets[id]=ticket
        checkpointQueue.async{ [weak self] in
            let succeeded:Bool
            do{try write();succeeded=true}catch{succeeded=false}
            DispatchQueue.main.async{ [weak self] in
                guard let self,self.checkpointTickets[id]==ticket else{return}
                self.checkpointTickets[id]=nil
                guard self.job.id==id,self.fault.isEmpty else{return}
                if !succeeded {self.banner=Self.checkpointWarning}
                else if self.banner==Self.checkpointWarning {self.banner=""}
            }
        }
    }
    func scheduleMetaCheckpoint(_ snapshot:Job){
        guard let store,!failure else{return}
        enqueueCheckpoint(snapshot.id){try store.writeJobMeta(snapshot)}
    }
    func scheduleStepCheckpoint(_ items:[(ord:Int,step:RelayStep)],jobId:UUID,updated:Date){
        guard let store,!failure,!items.isEmpty else{return}
        enqueueCheckpoint(jobId){try store.writeSteps(items,jobId:jobId,updated:updated)}
    }
    func save(){
        guard !busy,draft.valid,!job.finished else{return}
        var updated=job
        updated.record(draft)
        if persist(updated,changedSteps:(saved || updated.steps.isEmpty) ? [] : nil){banner="已保存到本机"}
    }
    func finish(){
        finish(jobId:job.id)
    }
    func finish(jobId targetId:UUID){
        guard jobs.contains(where:{$0.id==targetId}),!isJobBusy(targetId),
              var updated=(job.id == targetId ? job : jobs.first(where:{$0.id==targetId})),
              updated.queuedAt == nil,targetId != active?.id else{return}
        if job.id == targetId {updated.draft=draft}
        updated.finished.toggle();updated.updated=Date()
        if persist(updated,changedSteps:[]),job.id == targetId {banner=updated.finished ? "任务已完成":"已重新打开"}
    }
    func addResult(_ result:String){
        guard editable,let i=job.steps.firstIndex(where:{$0.id==shown}),
              job.steps[i].status == .opened,!result.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
        var copy=job
        copy.steps[i].status = .manual
        copy.steps[i].output=result
        copy.updated=Date()
        if persist(copy,changedSteps:[copy.steps[i].id]){
            if keepConversation {syncAutoContext()}
            banner="已将 AGY 回复加入任务。"
        }
    }
}
