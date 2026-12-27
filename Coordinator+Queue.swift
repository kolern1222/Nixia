import AppKit
import SwiftUI

// MARK: - 后台串行队列（与前台编辑器草稿完全隔离）
extension Coordinator {
    var waiting:[Job]{
        jobs.filter{$0.queuedAt != nil && $0.id != active?.id}
            .sorted{($0.queuedAt ?? .distantPast)<($1.queuedAt ?? .distantPast)}
    }
    var count:Int{waiting.count+(active==nil ? 0:1)}
    var canQueue:Bool {
        draft.mailID==nil && address==nil && nativeScope==nil && !job.isSideChat && attachedFiles.isEmpty && attachedImages.isEmpty && editable && draft.valid && !invalidSelection && fault.isEmpty && draft.runner != .agy && draft.runner != .brain && !parallelMode
    }
    var duplicateQueue:Bool {
        isDuplicate || jobs.contains{($0.queuedAt != nil || active?.id==$0.id) && $0.draft.clean==draft.clean && $0.draft.runner==draft.runner}
    }
    func enqueue(){
        guard canQueue else{return}
        var item=job
        item.record(draft)
        item.queuedMemory=memoryRef
        item.queuedContextIds=sendingContextIds.isEmpty ? nil : Array(sendingContextIds)
        item.queuedAt=Date()
        guard persist(item,changedSteps:(saved || item.steps.isEmpty) ? [] : nil) else{return}
        newDraft()
        banner=automatic ? "已排队，可继续新建任务。":"已加入队列，点上方队列开始执行。"
        advance()
    }
    func withdraw(_ id:UUID){
        guard var item=waiting.first(where:{$0.id==id}),let store else{return}
        item.queuedAt=nil
        item.queuedMemory=nil
        item.queuedContextIds=nil
        item.updated=Date()
        do{
            try checkpointQueue.sync{try store.write(item,changedSteps:[])}
            jobs.removeAll{$0.id==id}
            jobs.insert(item,at:0)
            if waiting.isEmpty && worker==nil {automatic=false;queueNote=""}
            else if automatic {advance()}
        }catch{pauseQueue("保存失败，任务仍在队列中。")}
    }
    func beginQueue(){
        guard !waiting.isEmpty || worker != nil else{return}
        automatic=true
        queueNote=""
        pet.requestQuota()
        advance()
    }
    func pauseQueue(_ message:String=""){
        automatic=false
        queueNote=message
    }
    func stopQueue(){
        pauseQueue("已停止，核对历史后再决定是否重发。")
        if let child=worker,child.preparingGit {
            child.preparingGit=false
            releaseUnstartedWorker(child,message:"已取消准备，任务保留在队列中。")
        }else{worker?.stop()}
    }
    private func releaseUnstartedWorker(_ child:Coordinator,message:String){
        guard worker === child,!child.busy,!child.preparingGit else{return}
        worker=nil;active=nil;activePhase="";activeOutput="";activeStages=[];activeQueueStarted=nil
        observingQueue=false
        queueRoot=nil;refreshBusyState()
        pauseQueue(message)
    }
    func advance(){
        guard automatic,!pet.exiting,!gitMutationBusy,worker==nil,!anyBusy,!pet.m.pending,!pet.m.relayBusy,let store else{return}
        guard let next=waiting.first else{pauseQueue("队列已完成");return}
        if !fault.isEmpty {pauseQueue("请先处理保存失败的任务。");return}
        let runner=next.draft.runner
        if let reason=pet.m.guardReason(runner) {
            let msg=reason+" · "+(resumeOnQuota ? "等待恢复":"已暂停")
            if !resumeOnQuota {pauseQueue(msg)}else{queueNote=msg}
            pet.requestQuota()
            return
        }
        let child=Coordinator(storage:store)
        child.spaces=spaces
        child.keepConversation=false
        child.job=next
        child.draft=next.draft
        child.catalogs=catalogs
        if let qIds=next.queuedContextIds,!qIds.isEmpty {
            child.selectedContextIds=Set(qIds)
            child.autoSelection=[]
        }
        child.refreshProjectRules()
        guard runner != .agy,child.available else{
            pauseQueue("请移出首项并检查模型或推理档位。")
            return
        }
        worker=child
        queueRoot=next.workspacePath.map{GitDiffHelper.findGitRoot($0) ?? $0}
        active=next
        refreshBusyState()
        activePhase="正在启动 \(runner.label)…"
        activeOutput=""
        activeStages=[]
        activeQueueStarted=Date()
        queueNote=""
        child.onProgress={ [weak self] phaseText,outputText,stagesList in
            guard let self else{return}
            self.activePhase=phaseText
            self.activeOutput=outputText
            self.activeStages=stagesList
        }
        child.unrecordableStart={ [weak self,weak child] message in
            guard let self,let child else{return}
            self.releaseUnstartedWorker(child,message:message)
        }
        child.returned={ [weak self] result,success in
            guard let self else{return}
            self.jobs.removeAll{$0.id==result.id}
            self.jobs.insert(result,at:0)
            let wasObserving=self.observingQueue
            self.active=nil
            self.worker=nil
            self.queueRoot=nil
            self.refreshBusyState()
            self.activePhase=""
            self.activeOutput=""
            self.activeStages=[]
            self.activeQueueStarted=nil
            self.observingQueue=false
            if wasObserving && !self.busy && !self.dirty && !self.hasPendingAttachments {
                self.select(result)
            }
            guard success else{
                if let step=result.steps.last {self.unsavedResults[result.id,default:[]].insert(step.id)}
                self.pauseQueue("结果写入失败，请重试保存，无需重发。")
                return
            }
            if result.steps.last?.verdict=="hold" {self.pauseQueue("审阅有异议，请查看历史。");return}
            guard result.steps.last?.status == .received else{
                self.pauseQueue("执行中断，已暂停。请在历史中核对。")
                return
            }
            if !result.isSideChat {self.triggerAutoTitleIfNeeded(for:result.id)}
            if self.waiting.isEmpty {self.pauseQueue("队列已完成")}
            else{DispatchQueue.main.asyncAfter(deadline:.now()+0.6){self.advance()}}
        }
        let checkStart={ [weak self,weak child] in
            guard let self,let child else{return}
            self.releaseUnstartedWorker(child,message:"任务准备或保存失败，本次未发送。")
        }
        child.submit(asyncGit:true,onPrepared:checkStart)
        if child.preparingGit {activePhase="正在准备队列任务的 Git 快照…"}
        checkStart()
    }
}
