import AppKit
import SwiftUI

extension Coordinator {
    // MARK: - 工程局部拉出私聊
    @discardableResult
    func openSideChat(from sourceStep:RelayStep?,excerpt:String,titleHint:String?=nil,runner:Runner = .deepseek,sourceLabelOverride:String?=nil)->Job? {
        guard !scanning && (!isJobBusy(job.id) || saved) else{return nil}
        let cleanExcerpt=excerpt.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !cleanExcerpt.isEmpty else{return nil}
        autoSaveDraftIfNeeded()
        guard fault.isEmpty else{return nil}
        var root=job
        if root.isSideChat,let pid=root.parentJobId,let found=jobs.first(where:{$0.id==pid}){
            root=found
        } else if !saved {
            if draft.valid {root.record(draft)}
            else if root.title.isEmpty {root.title=root.workspaceName.isEmpty ? "主工程":root.workspaceName}
            guard persist(root) else{return nil}
        }
        var side=Job()
        side.workspaceID=root.workspaceID
        side.parentJobId=root.id
        side.sourceStepId=sourceStep?.id
        side.workspacePath=root.workspacePath
        side.allowWorkspaceRead=root.allowWorkspaceRead
        side.workspaceMode=root.workspaceMode
        side.fullNative=root.fullNative
        if let custom=sourceLabelOverride,!custom.isEmpty {
            side.sourceLabel=custom
        } else if let s=sourceStep {
            let n=(root.steps.firstIndex{$0.id==s.id}.map{$0+1}) ?? 0
            side.sourceLabel=n>0 ? "主线第 \(n) 步 · \(s.speakerTitle)":s.speakerTitle
        } else {
            side.sourceLabel="工程局部摘录"
        }
        side.sourceExcerpt=String(cleanExcerpt.prefix(12000))
        let firstLine=String(cleanExcerpt.prefix(while:{!$0.isNewline}).prefix(26))
        side.title=(titleHint?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty == false) ? titleHint! : "私聊 · \(firstLine)"
        side.draft=Plan(runner:runner == .brain || runner == .agy ? .deepseek:runner,text:"")
        side.draft.route=space?.route
        guard persist(side) else{return nil}
        select(side)
        includeSideExcerpt=true
        banner="已拉出私聊分支，本对话默认只读取该段摘录，不污染主线。"
        return side
    }

    @discardableResult
    func bringBackToMain(step source:RelayStep,customSummary:String?=nil)->Bool {
        guard !busy,let pid=job.parentJobId,var parent=jobs.first(where:{$0.id==pid}) else{return false}
        if parent.queuedAt != nil || active?.id==pid || isJobBusy(pid) {
            banner="主线已排队或正在运行，请等完成后再带回。"
            return false
        }
        let text=(customSummary?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty == false) ? customSummary!.trimmingCharacters(in:.whitespacesAndNewlines) : source.output.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else{return false}
        autoSaveDraftIfNeeded()
        guard fault.isEmpty else{return false}
        var noteStep=RelayStep(plan:Plan(runner:source.plan.runner,model:source.plan.model,effort:source.plan.effort,text:"来自私聊「\(job.name)」"))
        noteStep.status = .note
        noteStep.output=text
        noteStep.note="从私聊带回主线（可勾选为后续模型上下文）"
        noteStep.sourceSideJobId=job.id
        parent.steps.append(noteStep)
        parent.updated=Date()
        guard persist(parent) else{return false}
        select(parent)
        shown=noteStep.id
        selectedContextIds.insert(noteStep.id)
        banner="已将私聊结论带回主线，并自动勾选为下一步上下文。"
        return true
    }

    // MARK: - 上下文拼装
    private func buildContext(for ids:Set<UUID>,includeExcerpt:Bool,memory:ContextRef?)->([ContextItemPayload],[ContextRef]) {
        var payloads:[ContextItemPayload]=[]
        var refs:[ContextRef]=[]
        if let memory {
            payloads.append(ContextItemPayload(speaker:memory.speaker,label:memory.label,text:memory.preview,isMemory:true))
            refs.append(memory)
        }
        if includeExcerpt,job.isSideChat,let excerpt=job.sourceExcerpt,!excerpt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            let label=job.sourceLabel ?? "主线摘录"
            payloads.append(ContextItemPayload(speaker:"主工程局部摘录",label:label,text:excerpt))
            refs.append(ContextRef(id:job.sourceStepId ?? job.id,stepNumber:0,speaker:"主线摘录",label:label,preview:String(excerpt.prefix(120))))
        }
        var seenParallelPrompts:[UUID:String]=[:]
        for (idx,s) in job.steps.enumerated() where ids.contains(s.id) {
            let body=(s.packet?.isEmpty == false && s.verdict=="ready") ? s.packet! : s.output
            let clean=body.trimmingCharacters(in:.whitespacesAndNewlines)
            if clean.isEmpty {continue}
            let num=idx+1
            let userPrompt=s.plan.clean
            let turnText:String
            if s.status == .note || userPrompt.isEmpty {
                turnText=clean
            } else if let pg=s.parallelGroupId,seenParallelPrompts[pg]==userPrompt {
                turnText="（同上并行提问）\n模型回复：\(clean)"
            } else {
                if let pg=s.parallelGroupId {seenParallelPrompts[pg]=userPrompt}
                turnText="用户提问：\(userPrompt)\n模型回复：\(clean)"
            }
            var speakerName=s.speakerTitle
            if let pg=s.parallelGroupId {
                let peers=job.steps.filter{$0.parallelGroupId==pg}
                if let pos=peers.firstIndex(where:{$0.id==s.id}),peers.count>1 {
                    let labels=["A","B","C","D","E","F"]
                    let tag=pos<labels.count ? labels[pos] : "\(pos+1)"
                    speakerName="模型 \(tag) · "+speakerName
                }
            }
            payloads.append(ContextItemPayload(speaker:speakerName,label:"第 \(num) 步",text:turnText))
            refs.append(ContextRef(id:s.id,stepNumber:num,speaker:speakerName,label:"第 \(num) 步",preview:String(clean.prefix(120))))
        }
        return (payloads,refs)
    }

    // MARK: - 执行与流式调度引擎（按对话 jobId 隔离，支持多对话并发）
    private func lockScan()->UUID{
        let id=UUID()
        scanning=true;scanTicket=id;scanStartedAt=Date();failure=false
        banner="";phase="正在读取模型与推理档位…"
        refreshBusyState()
        return id
    }
    private func lockStep(_ stepId:UUID,jobId:UUID,_ runner:Runner)->UUID {
        let id=UUID()
        scanning=false;failure=false
        runningTickets[stepId]=id
        runningRunners[stepId]=runner
        runningJobIds[stepId]=jobId
        let existingStep=(job.id == jobId ? job : jobs.first(where:{$0.id==jobId}))?.steps.first(where:{$0.id==stepId})
        var stageMap:[String:String]=[:]
        for st in (existingStep?.stages ?? []) {
            if let out=st.output,!out.isEmpty {stageMap[st.id]=out}
        }
        liveBuffers[stepId]=LiveStepBuffer(text:existingStep?.output ?? "",stageOutputs:stageMap)
        stepStartedAt[stepId]=Date()
        if jobStartedAt[jobId] == nil {jobStartedAt[jobId]=Date()}
        jobPhases[jobId]="正在连接 "+runner.label
        if job.id == jobId {banner=""}
        refreshBusyState()
        return id
    }
    private func unlockIfIdle(){
        if scanTicket == nil {scanning=false;scanStartedAt=nil}
        refreshBusyState()
    }

    func refresh(){
        guard editable,executionAllowed,!pet.m.pending,[Runner.codex,.acp,.deepseek].contains(draft.runner) else{return}
        let id=lockScan()
        startCatalog(id)
    }

    private func projectRulePayloads(refs:inout [ContextRef],include:Bool=true)->[FileItemPayload] {
        refs.removeAll{$0.stepNumber == -2}
        guard include,includeProjectRules,!detectedRuleFiles.isEmpty else{return []}
        let payloads=detectedRuleFiles.map{FileItemPayload(path:$0.name,content:$0.content)}
        let names=detectedRuleFiles.map(\.name).joined(separator:"、")
        refs.append(ContextRef(id:job.id,stepNumber:-2,speaker:"项目规范",label:names,preview:String(detectedRuleFiles[0].content.prefix(120))))
        return payloads
    }

    private func reloadAttachedFilePayloads(from paths:[String]?)->[FileItemPayload] {
        guard let paths,!paths.isEmpty else{return []}
        let wsReal=effectiveWorkspacePath.map{URL(fileURLWithPath:$0).standardizedFileURL.resolvingSymlinksInPath().path}
        var out:[FileItemPayload]=[]
        var totalBytes=0
        for raw in paths.prefix(8) {
            let resolved=URL(fileURLWithPath:raw).standardizedFileURL.resolvingSymlinksInPath()
            let full=resolved.path
            var rel=resolved.lastPathComponent
            if let wsReal,full.hasPrefix(wsReal+"/") {rel=String(full.dropFirst(wsReal.count+1))}
            let isBlocked:Bool = vmRelaxedMode
                ? FileLinkResolver.isCoreProtected(full)
                : (isSensitivePath(full) || isSensitivePath(rel) || isSensitivePath(resolved.lastPathComponent))
            if isBlocked {continue}
            guard let info=try? resolved.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
                  info.isRegularFile==true,let bytes=info.fileSize,bytes>0,bytes<=131072,totalBytes+bytes<=262144,
                  let data=try? Data(contentsOf:resolved),!data.contains(0),
                  let content=String(data:data,encoding:.utf8) else{continue}
            totalBytes+=bytes
            out.append(FileItemPayload(path:rel,content:content))
        }
        return out
    }

    // Revalidate the exact inputs after asynchronous Git preparation. A later
    // draft must never be cleared by the callback of an earlier submission.
    private func submissionGuard() -> () -> Bool {
        let original=job.id, plan=draft, request=outgoing, files=attachedFiles, images=attachedImages
        let contexts=selectedContextIds, excerpt=includeSideExcerpt, peers=parallelPeers
        let parallel=parallelMode, isolation=parallelWorktreeIsolation
        let path=effectiveWorkspacePath, mode=effectiveWorkspaceMode, native=nativeScope
        return { [weak self] in
            guard let self,self.job.id==original else{return false}
            guard self.draft==plan,self.outgoing==request,self.attachedFiles==files,self.attachedImages==images,
                  self.selectedContextIds==contexts,self.includeSideExcerpt==excerpt,self.parallelPeers==peers,
                  self.parallelMode==parallel,self.parallelWorktreeIsolation==isolation,
                  self.effectiveWorkspacePath==path,self.effectiveWorkspaceMode==mode,self.nativeScope==native,
                  self.editable,self.executionAllowed,!pet.m.pending,self.fault.isEmpty else{
                self.banner="准备期间输入或任务状态已变化，未发送，请核对后再试。"
                return false
            }
            return true
        }
    }
    func submit(bypassQuota:Bool=false,asyncGit:Bool=false,onPrepared:(()->Void)?=nil){
        guard bypassQuota ? availableIgnoringQuota : available else{return}
        guard !preparingGit else{return}
        var copy=job
        var sentPlan=outgoing
        if sentPlan.runner == .brain {sentPlan.route=sentPlan.chain;sentPlan.model=""}
        copy.record(sentPlan)
        copy.queuedAt=nil
        copy.queuedMemory=nil
        copy.queuedContextIds=nil
        // 清空本轮输入框文字，同时保留入口、模型、档位与链路设置
        var nextDraft=address==nil ? sentPlan:draft
        nextDraft.mailID=nil
        nextDraft.text=""
        copy.draft=nextDraft
        let previous=nativePrevious
        var (ctxPayloads,ctxRefs)=buildContext(for:sendingContextIds,includeExcerpt:includeSideExcerpt,memory:sentPlan.runner == .agy || previous != nil ? nil:memoryRef)
        var filesToSend=attachedFiles.map{FileItemPayload(path:$0.path,content:$0.content)}
        let ruleFiles=projectRulePayloads(refs:&ctxRefs,include:previous == nil && sentPlan.runner != .agy)
        filesToSend=ruleFiles+filesToSend
        let imagesToSend=attachedImages.map{ImageItemPayload(path:$0.path,mimeType:$0.mimeType,name:$0.name)}
        var turn=RelayStep(plan:sentPlan)
        turn.addressedTo=address?.member?.rawValue
        turn.nativeScope=nativeScope
        turn.continuedFrom=previous?.id
        if !ctxRefs.isEmpty {turn.contextRefs=ctxRefs}
        if !attachedFiles.isEmpty {
            turn.filesRead=attachedFiles.map{$0.path}
            turn.attachedFilePaths=attachedFiles.map(\.fullPath)
        }
        if !attachedImages.isEmpty {turn.attachedImages=attachedImages.map{$0.name}}
        let commit:(RelayStep,Job)->Void={ [weak self] committedTurn,baseCopy in
            guard let self else{return}
            var targetCopy=baseCopy
            targetCopy.steps.append(committedTurn)
            guard self.persist(targetCopy,changedSteps:[committedTurn.id]) else{return}
            self.contextClearedManually=false
            self.draft=nextDraft
            self.attachedFiles=[]
            self.attachedImages=[]
            self.shown=committedTurn.id
            let ticket=self.lockStep(committedTurn.id,jobId:targetCopy.id,sentPlan.runner)
            if sentPlan.runner == .agy {self.handoff(committedTurn.id,ticket);return}
            let stopStage=(sentPlan.runner == .brain && targetCopy.gateEnabled) ? 1 : nil
            self.startStep(committedTurn.id,ticket:ticket,plan:sentPlan,context:ctxPayloads.isEmpty ? nil:ctxPayloads,files:filesToSend.isEmpty ? nil:filesToSend,images:imagesToSend.isEmpty ? nil:imagesToSend,stopAfterStage:stopStage,resume:nil,bypassQuota:bypassQuota)
        }
        if asyncGit && effectiveWorkspaceTurbo,let ws=effectiveWorkspacePath,sentPlan.runner != .agy {
            let stillValid=submissionGuard()
            let pendingTurn=turn
            preparingGit=true;refreshBusyState()
            banner="正在准备 Git 快照…"
            DispatchQueue.global(qos:.userInitiated).async{ [weak self] in
                let snap=Self.captureGitSnapshot(workspace:ws)
                DispatchQueue.main.async{
                    guard let self,self.preparingGit else{return}
                    defer {onPrepared?()}
                    self.preparingGit=false;self.refreshBusyState()
                    guard stillValid() else{
                        return
                    }
                    if self.banner=="正在准备 Git 快照…" {self.banner=""}
                    var readyTurn=pendingTurn
                    if let snap {self.applySnapshot(snap,to:&readyTurn)}
                    var freshCopy=self.job
                    freshCopy.record(sentPlan)
                    freshCopy.queuedAt=nil
                    freshCopy.queuedMemory=nil
                    freshCopy.queuedContextIds=nil
                    freshCopy.draft=nextDraft
                    commit(readyTurn,freshCopy)
                }
            }
            return
        }
        if effectiveWorkspaceTurbo,let ws=effectiveWorkspacePath,sentPlan.runner != .agy,
           let snap=Self.captureGitSnapshot(workspace:ws) {
            applySnapshot(snap,to:&turn)
        }
        commit(turn,copy)
    }

    func submitParallel(bypassQuota:Bool=false,asyncGit:Bool=false){
        guard bypassQuota ? canSubmitParallelIgnoringQuota : canSubmitParallel else{return}
        guard !preparingGit else{return}
        var copy=job
        let planA=outgoing
        let peerPlans=parallelPeers.map{Plan(runner:$0.runner,model:$0.model,effort:$0.effort,text:planA.text)}
        let allPlans=[planA]+peerPlans
        copy.record(planA)
        copy.queuedAt=nil
        copy.queuedMemory=nil
        copy.queuedContextIds=nil
        var nextDraft=planA
        nextDraft.mailID=nil
        nextDraft.text=""
        copy.draft=nextDraft
        var (ctxPayloads,ctxRefs)=buildContext(for:selectedContextIds,includeExcerpt:includeSideExcerpt,memory:memoryRef)
        var filesToSend=attachedFiles.map{FileItemPayload(path:$0.path,content:$0.content)}
        let ruleFiles=projectRulePayloads(refs:&ctxRefs)
        filesToSend=ruleFiles+filesToSend
        let imagesToSend=attachedImages.map{ImageItemPayload(path:$0.path,mimeType:$0.mimeType,name:$0.name)}
        let groupId=UUID()
        let fileNames=attachedFiles.isEmpty ? nil : attachedFiles.map{$0.path}
        let filePaths=attachedFiles.isEmpty ? nil : attachedFiles.map(\.fullPath)
        let imageNames=attachedImages.isEmpty ? nil : attachedImages.map{$0.name}
        let labels=["A","B","C","D","E","F"]

        let commitParallel:(Job,GitSnapshot?,[String],String?)->Void={ [weak self] baseCopy,snap,isolatedPaths,isolatedRepo in
            guard let self else{return}
            var targetCopy=baseCopy
            var createdSteps:[RelayStep]=[]
            for (idx,p) in allPlans.enumerated() {
                var st=RelayStep(plan:p)
                st.parallelGroupId=groupId
                if !ctxRefs.isEmpty {st.contextRefs=ctxRefs}
                if let fileNames {st.filesRead=fileNames}
                if let filePaths {st.attachedFilePaths=filePaths}
                if let imageNames {st.attachedImages=imageNames}
                if let repo=isolatedRepo,idx<isolatedPaths.count {
                    st.worktreePath=isolatedPaths[idx]
                    st.worktreeBaseRepo=repo
                    st.worktreeBaseRef=snap?.ref
                } else if let snap {
                    self.applySnapshot(snap,to:&st)
                }
                createdSteps.append(st)
                targetCopy.steps.append(st)
            }
            guard self.persist(targetCopy,changedSteps:Set(createdSteps.map(\.id))),let firstStep=createdSteps.first else{
                if let repo=isolatedRepo {
                    DispatchQueue.global(qos:.utility).async{
                        for wt in isolatedPaths {Self.removeIsolatedWorktree(repoRoot:repo,worktreePath:wt)}
                    }
                }
                return
            }
            self.draft=nextDraft
            self.attachedFiles=[]
            self.attachedImages=[]
            self.shown=firstStep.id
            var tickets:[UUID]=[]
            for st in createdSteps {
                tickets.append(self.lockStep(st.id,jobId:targetCopy.id,st.plan.runner))
            }
            let labelList=allPlans.map(\.runner.label).joined(separator:" / ")
            let wtBadge=isolatedRepo != nil ? "（Worktree 隔离）":""
            self.jobPhases[targetCopy.id]="\(createdSteps.count) 模型并行处理中\(wtBadge) · \(labelList)"
            self.refreshBusyState()
            for (st,t) in zip(createdSteps,tickets) {
                self.startStep(st.id,ticket:t,plan:st.plan,context:ctxPayloads.isEmpty ? nil:ctxPayloads,files:filesToSend.isEmpty ? nil:filesToSend,images:imagesToSend.isEmpty ? nil:imagesToSend,stopAfterStage:nil,resume:nil,bypassQuota:bypassQuota)
            }
        }

        let prepareGit:(String,Bool,String?)->(snap:GitSnapshot?,paths:[String],repo:String?,err:String?)={ ws,useWT,cachedRoot in
            let snap=Self.captureGitSnapshot(workspace:ws)
            if useWT,let repoRoot=cachedRoot ?? GitDiffHelper.findGitRoot(ws) {
                guard let snap else {
                    return (nil,[],nil,"当前 Git 仓库暂无有效快照（例如尚未首次提交或索引被占用），已取消本次并发写入以防互相覆盖；可先提交一次或关闭「Worktree 隔离」。")
                }
                var paths:[String]=[]
                var ok=true
                for idx in allPlans.indices {
                    let tag=idx<labels.count ? labels[idx] : "\(idx+1)"
                    if let wt=Self.createIsolatedWorktree(repoRoot:repoRoot,baseRef:snap.ref,groupId:groupId,tag:tag) {
                        paths.append(wt)
                    } else {
                        ok=false;break
                    }
                }
                if ok && paths.count==allPlans.count {
                    return (snap,paths,repoRoot,nil)
                }
                for wt in paths {Self.removeIsolatedWorktree(repoRoot:repoRoot,worktreePath:wt)}
                return (snap,[],nil,"未能创建临时 Worktree 隔离目录，已取消本次并行写入以防互相覆盖（可关闭「Worktree 隔离」后重试）。")
            }
            return (snap,[],nil,nil)
        }

        if asyncGit && effectiveWorkspaceTurbo,let ws=effectiveWorkspacePath {
            let stillValid=submissionGuard()
            let useWT=parallelWorktreeIsolation
            let cachedRoot=effectiveGitRoot
            preparingGit=true;refreshBusyState()
            let waitMsg=useWT ? "正在准备 Git 快照与隔离目录…" : "正在准备 Git 快照…"
            banner=waitMsg
            DispatchQueue.global(qos:.userInitiated).async{ [weak self] in
                let prepared=prepareGit(ws,useWT,cachedRoot)
                DispatchQueue.main.async{
                    guard let self else{
                        if let repo=prepared.repo,!prepared.paths.isEmpty {
                            for wt in prepared.paths {Self.removeIsolatedWorktree(repoRoot:repo,worktreePath:wt)}
                        }
                        return
                    }
                    self.preparingGit=false;self.refreshBusyState()
                    guard stillValid() else{
                        if let repo=prepared.repo,!prepared.paths.isEmpty {
                            DispatchQueue.global(qos:.utility).async{
                                for wt in prepared.paths {Self.removeIsolatedWorktree(repoRoot:repo,worktreePath:wt)}
                            }
                        }
                        return
                    }
                    if self.banner==waitMsg {self.banner=""}
                    if let err=prepared.err {self.banner=err;return}
                    var freshCopy=self.job
                    freshCopy.record(planA)
                    freshCopy.queuedAt=nil
                    freshCopy.queuedMemory=nil
                    freshCopy.queuedContextIds=nil
                    freshCopy.draft=nextDraft
                    commitParallel(freshCopy,prepared.snap,prepared.paths,prepared.repo)
                }
            }
            return
        }

        if effectiveWorkspaceTurbo,let ws=effectiveWorkspacePath {
            let prepared=prepareGit(ws,parallelWorktreeIsolation,effectiveGitRoot)
            if let err=prepared.err {banner=err;return}
            commitParallel(copy,prepared.snap,prepared.paths,prepared.repo)
        } else {
            commitParallel(copy,nil,[],nil)
        }
    }

    enum SnapshotPreparation {
        case pending
        case ready(GitSnapshot?)
    }

    // Feed completion back through the same guards, including quota checks.
    private func prepareFollowup(_ workspace:String,then:@escaping (Coordinator,GitSnapshot?)->Void){
        let valid=submissionGuard()
        let tick=jobMutationTick
        preparingGit=true
        refreshBusyState()
        DispatchQueue.global(qos:.userInitiated).async{ [weak self] in
            let snap=Self.captureGitSnapshot(workspace:workspace)
            DispatchQueue.main.async{
                guard let self else{return}
                self.preparingGit=false
                self.refreshBusyState()
                guard valid() else{return}
                guard self.jobMutationTick==tick else{
                    self.banner="快照准备期间任务已更新，请核对后重试。"
                    return
                }
                then(self,snap)
            }
        }
    }

    func executePlan(from source:RelayStep,via runner:Runner,bypassQuota:Bool=false,preparation:SnapshotPreparation = .pending){
        guard editable,executionAllowed,!pet.m.pending,let pkt=source.packet,!pkt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
        guard runner == .acp || runner == .codex else{return}
        if !bypassQuota,let reason=pet.m.guardReason(runner){banner=reason;return}
        if case .pending=preparation,effectiveWorkspaceTurbo,let ws=effectiveWorkspacePath {
            prepareFollowup(ws){desk,snapshot in
                desk.executePlan(from:source,via:runner,bypassQuota:bypassQuota,preparation:.ready(snapshot))
            }
            return
        }
        let maxExecLen=Plan.maxLength-200
        let tailSections=[
            source.stageCriteria.map{"\n=== 验收标准 ===\n"+$0} ?? "",
            "",
            "=== 工程计划 ===",
            pkt
        ].joined(separator:"\n")
        let header="请严格按照以下原始需求、验收标准与工程计划，直接在本机动手落地实现（创建或修改真实文件并完成自检），不要只回复纸面计划。\n\n=== 原始需求 ===\n"
        let briefBudget=max(200,maxExecLen-header.count-tailSections.count-16)
        let rawBrief=source.plan.clean
        let fittedBrief=rawBrief.count<=briefBudget ? rawBrief : (String(rawBrief.prefix(briefBudget))+"\n…（需求前序已截断）")
        let clipped=String((header+fittedBrief+"\n"+tailSections).prefix(maxExecLen))
        let matchesChainLead = runner == (source.plan.chain.neonLead ? .acp : .codex)
        let execEffort = matchesChainLead ? source.plan.chain.effectiveLeadEffort : (runner == .acp ? "high":"medium")
        let execPlan=Plan(runner:runner,model:runner == .acp ? "gemini-4-neon":"",effort:execEffort,text:clipped)
        var copy=job
        var turn=RelayStep(plan:execPlan)
        let n=stepIndex(source.id)
        let (payload,baseRefs)=buildContext(for:[],includeExcerpt:false,memory:memoryRef)
        var turnRefs=baseRefs+[ContextRef(id:source.id,stepNumber:n,speaker:source.speakerTitle,label:"第 \(n) 步计划",preview:String(pkt.prefix(120)))]
        let carriedFiles=projectRulePayloads(refs:&turnRefs)+reloadAttachedFilePayloads(from:source.attachedFilePaths)
        turn.contextRefs=turnRefs
        turn.attachedFilePaths=source.attachedFilePaths
        if case let .ready(snap?)=preparation {
            applySnapshot(snap,to:&turn)
        }
        copy.steps.append(turn)
        copy.updated=Date()
        guard persist(copy,changedSteps:[turn.id]) else{return}
        shown=turn.id
        let ticket=lockStep(turn.id,jobId:copy.id,runner)
        startStep(turn.id,ticket:ticket,plan:execPlan,context:payload.isEmpty ? nil:payload,files:carriedFiles.isEmpty ? nil:carriedFiles,stopAfterStage:nil,resume:nil,bypassQuota:bypassQuota)
    }

    // Check only providers reached before the next requested pause.
    func brainGuard(_ chain:ProjectRoute,startingAt first:Int)->String? {
        let last=effectiveWorkspaceTurbo ? (chain.verifyEnabled ? 5:4):3
        let review:Runner=chain.heliumReview ? .acp:.deepseek
        let stages:[Runner]=[review,.acp,review,chain.neonLead ? .acp:.codex,review]
        guard (1...last).contains(first) else{return nil}
        for stage in first...last {
            if let reason=pet.m.guardReason(stages[stage-1]) {return reason}
            if job.gateEnabled && stage<=3 {break}
        }
        return nil
    }
    func resumeQuotaReason(for step:RelayStep)->String? {
        guard step.plan.runner == .brain,step.status == .paused,let stage=step.pausedAfterStage,(1...3).contains(stage) else{return nil}
        return brainGuard(step.plan.chain,startingAt:stage+1)
    }

    func resumeBrainStep(_ stepId:UUID,editedCriteria:String?=nil,editedProposal:String?=nil,editedPacket:String?=nil,bypassQuota:Bool=false,preparation:SnapshotPreparation = .pending){
        guard editable,executionAllowed,!pet.m.pending,let i=job.steps.firstIndex(where:{$0.id==stepId}),
              job.steps[i].plan.runner == .brain,job.steps[i].status == .paused,
              let pausedStage=job.steps[i].pausedAfterStage else{return}
        if !bypassQuota,let reason=resumeQuotaReason(for:job.steps[i]) {
            banner=reason
            return
        }
        if case .pending=preparation,effectiveWorkspaceTurbo,let ws=effectiveWorkspacePath {
            prepareFollowup(ws){desk,snapshot in
                desk.resumeBrainStep(stepId,editedCriteria:editedCriteria,editedProposal:editedProposal,editedPacket:editedPacket,bypassQuota:bypassQuota,preparation:.ready(snapshot))
            }
            return
        }
        var copy=job
        let original=copy.steps[i]
        let criteria=(editedCriteria?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty == false) ? editedCriteria!.trimmingCharacters(in:.whitespacesAndNewlines) : original.stageCriteria
        let proposal=(editedProposal?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty == false) ? editedProposal!.trimmingCharacters(in:.whitespacesAndNewlines) : original.stageProposal
        let pkt=(editedPacket?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty == false) ? editedPacket!.trimmingCharacters(in:.whitespacesAndNewlines) : original.packet
        copy.steps[i].status = .running
        copy.steps[i].note=""
        copy.steps[i].stageCriteria=criteria
        copy.steps[i].stageProposal=proposal
        copy.steps[i].packet=pkt
        if var list=copy.steps[i].stages {
            if pausedStage >= 1,let c=criteria,let idx=list.firstIndex(where:{$0.id=="criteria"}){list[idx].output=c}
            if pausedStage >= 2,let p=proposal,let idx=list.firstIndex(where:{$0.id=="design"}){list[idx].output=p}
            copy.steps[i].stages=list
        }
        if case let .ready(snap?)=preparation {
            applySnapshot(snap,to:&copy.steps[i])
        }
        if let prevUsage=copy.steps[i].usage {
            preResumeUsage[stepId]=prevUsage
        } else {
            preResumeUsage.removeValue(forKey:stepId)
        }
        guard persist(copy,changedSteps:[stepId]) else{preResumeUsage.removeValue(forKey:stepId);return}
        shown=stepId
        let ticket=lockStep(stepId,jobId:copy.id,.brain)
        let refIds=Set((original.contextRefs ?? []).map{$0.id})
        let frozen=original.contextRefs?.first(where:{$0.isMemory})
        let (ctxPayloads,_)=buildContext(for:refIds,includeExcerpt:original.contextRefs?.contains(where:{$0.stepNumber==0}) == true,memory:frozen)
        var dummyRefs:[ContextRef]=[]
        let carriedFiles=projectRulePayloads(refs:&dummyRefs)+reloadAttachedFilePayloads(from:original.attachedFilePaths)
        let nextStop:Int? = copy.gateEnabled ? (pausedStage == 1 ? 2 : (pausedStage == 2 && effectiveWorkspaceTurbo ? 3 : nil)) : nil
        let resume=ResumePayload(afterStage:pausedStage,criteria:criteria,proposal:proposal,packet:pkt,stages:copy.steps[i].stages)
        startStep(stepId,ticket:ticket,plan:original.plan,context:ctxPayloads.isEmpty ? nil:ctxPayloads,files:carriedFiles.isEmpty ? nil:carriedFiles,stopAfterStage:nextStop,resume:resume,bypassQuota:bypassQuota)
    }

    func reviseQuotaReason(for step:RelayStep)->String? {
        guard step.plan.runner == .brain,step.status == .received,step.verdict == "hold" else{return nil}
        return brainGuard(step.plan.chain,startingAt:2)
    }

    func reviseHeldBrainStep(_ stepId:UUID,feedback:String?=nil,bypassQuota:Bool=false,preparation:SnapshotPreparation = .pending){
        guard editable,executionAllowed,!pet.m.pending,let i=job.steps.firstIndex(where:{$0.id==stepId}),
              job.steps[i].plan.runner == .brain,job.steps[i].status == .received,
              job.steps[i].verdict == "hold" else{return}
        if !bypassQuota,let reason=reviseQuotaReason(for:job.steps[i]) {
            banner=reason
            return
        }
        if case .pending=preparation,effectiveWorkspaceTurbo,let ws=effectiveWorkspacePath {
            prepareFollowup(ws){desk,snapshot in
                desk.reviseHeldBrainStep(stepId,feedback:feedback,bypassQuota:bypassQuota,preparation:.ready(snapshot))
            }
            return
        }
        var copy=job
        let original=copy.steps[i]
        let reviewFallback=original.stages?.first(where:{$0.id=="review"})?.output ?? original.output
        let trimmed=feedback?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let fb=trimmed.isEmpty ? reviewFallback.trimmingCharacters(in:.whitespacesAndNewlines) : trimmed
        guard !fb.isEmpty else{banner="请补充审阅质询或修订要求。";return}
        copy.steps[i].status = .running
        copy.steps[i].note=""
        copy.steps[i].verdict=nil
        copy.steps[i].packet=nil
        copy.steps[i].verifyVerdict=nil
        copy.steps[i].verifyIssues=nil
        let keptStages=original.stages?.filter{$0.id=="criteria"}
        copy.steps[i].stages=keptStages
        if case let .ready(snap?)=preparation {
            applySnapshot(snap,to:&copy.steps[i])
        }
        if let prevUsage=copy.steps[i].usage {
            preResumeUsage[stepId]=prevUsage
        } else {
            preResumeUsage.removeValue(forKey:stepId)
        }
        guard persist(copy,changedSteps:[stepId]) else{preResumeUsage.removeValue(forKey:stepId);return}
        shown=stepId
        let ticket=lockStep(stepId,jobId:copy.id,.brain)
        let refIds=Set((original.contextRefs ?? []).map{$0.id})
        let frozen=original.contextRefs?.first(where:{$0.isMemory})
        let (ctxPayloads,_)=buildContext(for:refIds,includeExcerpt:original.contextRefs?.contains(where:{$0.stepNumber==0}) == true,memory:frozen)
        var dummyRefs:[ContextRef]=[]
        let carriedFiles=projectRulePayloads(refs:&dummyRefs)+reloadAttachedFilePayloads(from:original.attachedFilePaths)
        let nextStop:Int? = copy.gateEnabled ? 2 : nil
        let resume=ResumePayload(afterStage:1,criteria:original.stageCriteria,proposal:original.stageProposal,packet:nil,stages:keptStages,reviseFeedback:fb)
        startStep(stepId,ticket:ticket,plan:original.plan,context:ctxPayloads.isEmpty ? nil:ctxPayloads,files:carriedFiles.isEmpty ? nil:carriedFiles,stopAfterStage:nextStop,resume:resume,bypassQuota:bypassQuota)
    }

    func fixVerificationIssues(from source:RelayStep,via runner:Runner,bypassQuota:Bool=false,preparation:SnapshotPreparation = .pending){
        guard editable,executionAllowed,!pet.m.pending,runner == .acp || runner == .codex else{return}
        let issues=source.verifyIssues ?? []
        let verifyOutput=source.stages?.first(where:{$0.id=="verify"})?.output ?? ""
        guard !issues.isEmpty || !verifyOutput.isEmpty else{return}
        if !bypassQuota,let reason=pet.m.guardReason(runner){banner=reason;return}
        if case .pending=preparation,effectiveWorkspaceTurbo,let ws=effectiveWorkspacePath {
            prepareFollowup(ws){desk,snapshot in
                desk.fixVerificationIssues(from:source,via:runner,bypassQuota:bypassQuota,preparation:.ready(snapshot))
            }
            return
        }
        let numbered=issues.isEmpty ? "" : "\n=== 未通过问题清单 ===\n"+issues.enumerated().map{"\($0.offset+1). \($0.element)"}.joined(separator:"\n")
        let maxFixLen=Plan.maxLength-200
        let fixHeader="第 5 步独立验收发现了以下未通过项。请仅针对这些问题在当前工作区完成定向修复并自行验证，不要引入无关改动。\n\n=== 原始需求 ===\n"
        let fixTail=[
            source.stageCriteria.map{"\n=== 验收标准 ===\n"+$0} ?? "",
            numbered,
            verifyOutput.isEmpty ? "" : "\n=== 独立验收汇报 ===\n"+verifyOutput
        ].joined(separator:"\n")
        let fixBriefBudget=max(200,maxFixLen-fixHeader.count-fixTail.count-16)
        let fixRawBrief=source.plan.clean
        let fixFittedBrief=fixRawBrief.count<=fixBriefBudget ? fixRawBrief : (String(fixRawBrief.prefix(fixBriefBudget))+"\n…（需求前序已截断）")
        let clipped=String((fixHeader+fixFittedBrief+"\n"+fixTail).prefix(maxFixLen))
        let matchesChainLead = runner == (source.plan.chain.neonLead ? .acp : .codex)
        let fixEffort = matchesChainLead ? source.plan.chain.effectiveLeadEffort : (runner == .acp ? "high":"medium")
        let fixPlan=Plan(runner:runner,model:runner == .acp ? "gemini-4-neon":"",effort:fixEffort,text:clipped)
        var copy=job
        var turn=RelayStep(plan:fixPlan)
        let n=stepIndex(source.id)
        let (payload,baseRefs)=buildContext(for:[],includeExcerpt:false,memory:memoryRef)
        var turnRefs=baseRefs+[ContextRef(id:source.id,stepNumber:n,speaker:source.speakerTitle,label:"第 \(n) 步验收问题",preview:String((issues.first ?? verifyOutput).prefix(120)))]
        let carriedFiles=projectRulePayloads(refs:&turnRefs)+reloadAttachedFilePayloads(from:source.attachedFilePaths)
        turn.contextRefs=turnRefs
        turn.attachedFilePaths=source.attachedFilePaths
        if case let .ready(snap?)=preparation {
            applySnapshot(snap,to:&turn)
        }
        copy.steps.append(turn)
        copy.updated=Date()
        guard persist(copy,changedSteps:[turn.id]) else{return}
        shown=turn.id
        let ticket=lockStep(turn.id,jobId:copy.id,runner)
        startStep(turn.id,ticket:ticket,plan:fixPlan,context:payload.isEmpty ? nil:payload,files:carriedFiles.isEmpty ? nil:carriedFiles,stopAfterStage:nil,resume:nil,bypassQuota:bypassQuota)
    }

    func forkQuotaReason(_ step:RelayStep,runner:Runner)->String? {
        runner == .brain ? brainGuard(step.plan.chain,startingAt:1):pet.m.guardReason(runner)
    }

    func forkStep(_ stepId:UUID,runner:Runner,model:String="",effort:String="",editedText:String?=nil,bypassQuota:Bool=false,preparation:SnapshotPreparation = .pending){
        guard editable,executionAllowed,!pet.m.pending,let i=job.steps.firstIndex(where:{$0.id==stepId}) else{return}
        guard !invalidModel(runner,model,effort) else{banner="目标模型或推理档位不可用。";return}
        if !bypassQuota,let reason=forkQuotaReason(job.steps[i],runner:runner){
            banner=reason;return
        }
        if runner != .agy, case .pending=preparation,effectiveWorkspaceTurbo,let ws=effectiveWorkspacePath {
            prepareFollowup(ws){desk,snapshot in
                desk.forkStep(stepId,runner:runner,model:model,effort:effort,editedText:editedText,bypassQuota:bypassQuota,preparation:.ready(snapshot))
            }
            return
        }
        var copy=job
        let original=copy.steps[i]
        let groupId=original.branchGroupId ?? UUID()
        if copy.steps[i].branchGroupId == nil {
            copy.steps[i].branchGroupId=groupId
            copy.steps[i].branchIndex=1
        }
        let maxIdx=copy.steps.filter{$0.branchGroupId==groupId}.compactMap{$0.branchIndex}.max() ?? 1
        var newPlan=original.plan
        newPlan.mailID=nil
        newPlan.runner=runner
        newPlan.model=model
        newPlan.effort=effort
        if let t=editedText {newPlan.text=t}
        guard newPlan.valid,runner != .brain || newPlan.length<=Plan.brainMaxLength else{
            banner="请检查分叉提示词，内容为空或超出长度限制。";return
        }
        var fork=RelayStep(plan:newPlan)
        fork.parallelGroupId=original.parallelGroupId
        fork.branchGroupId=groupId
        fork.branchIndex=maxIdx+1
        let forkMemory=runner == .agy ? nil:memoryRef
        var refs=(original.contextRefs ?? []).filter{!$0.isMemory && $0.stepNumber != -2}
        if let forkMemory {refs.insert(forkMemory,at:0)}
        let carriedFiles:[FileItemPayload] = runner == .agy ? [] : (projectRulePayloads(refs:&refs)+reloadAttachedFilePayloads(from:original.attachedFilePaths))
        fork.contextRefs=refs.isEmpty ? nil:refs
        if runner != .agy {fork.attachedFilePaths=original.attachedFilePaths}
        if case let .ready(snap?)=preparation {
            applySnapshot(snap,to:&fork)
        }
        copy.steps.append(fork)
        guard persist(copy,changedSteps:[stepId,fork.id]) else{return}
        activeBranch[groupId]=fork.id
        shown=fork.id
        let ticket=lockStep(fork.id,jobId:copy.id,runner)
        if runner == .agy {handoff(fork.id,ticket);return}
        let refIds=Set((original.contextRefs ?? []).map{$0.id})
        let (ctxPayloads,_)=buildContext(for:refIds,includeExcerpt:original.contextRefs?.contains(where:{$0.stepNumber==0}) == true,memory:forkMemory)
        let stopStage=(runner == .brain && copy.gateEnabled) ? 1 : nil
        startStep(fork.id,ticket:ticket,plan:newPlan,context:ctxPayloads.isEmpty ? nil:ctxPayloads,files:carriedFiles.isEmpty ? nil:carriedFiles,stopAfterStage:stopStage,resume:nil,bypassQuota:bypassQuota)
    }

    func retryStep(_ stepId:UUID,bypassQuota:Bool=false){
        guard editable,let s=job.steps.first(where:{$0.id==stepId}) else{return}
        forkStep(stepId,runner:s.plan.runner,model:s.plan.model,effort:s.plan.effort,editedText:s.plan.text,bypassQuota:bypassQuota)
    }

    private func handoff(_ stepId:UUID,_ id:UUID){
        let appURL=Handoff.application
        let targetJobId=runningJobIds[stepId] ?? job.id
        let targetJob=(job.id == targetJobId) ? job : (jobs.first(where:{$0.id==targetJobId}) ?? job)
        let text=targetJob.steps.first{$0.id==stepId}?.plan.clean ?? draft.clean
        guard Bundle(url:appURL)?.bundleIdentifier=="com.google.antigravity",let link=Handoff.link(text) else{
            completeStep(stepId,status:.failed,message:"未找到本机 AGY，或无法生成链接。");return
        }
        NSWorkspace.shared.open([link],withApplicationAt:appURL,configuration:NSWorkspace.OpenConfiguration()){running,error in
            DispatchQueue.main.async{
                guard self.runningTickets[stepId]==id else{return}
                if running != nil && error == nil {
                    self.completeStep(stepId,status:.opened,message:"请在 AGY 核对是否带入问题。完成后可手动补录回复。")
                }else{self.completeStep(stepId,status:.failed,message:"无法打开 AGY。")}
            }
        }
    }

    private func startCatalog(_ id:UUID){
        let p=pet.process("agent-host"),out=Pipe(),input=Pipe()
        let request=HostRequest(
            dsTokens:String(pet.m.limits.dsTokens),
            codexFloor:String(pet.m.limits.codex),
            action:"catalog",
            kind:draft.runner.rawValue,
            model:"",
            reviewer:draft.chain.review.lowercased(),
            lead:nil,
            autoExecute:false,
            effort:"",
            text:"",
            context:nil,
            files:nil,
            workspacePath:nil,
            allowWorkspaceRead:false,
            workspaceMode:"off",
            stopAfterStage:nil,
            resume:nil
        )
        p.standardInput=input;p.standardOutput=out
        scanProcess=p
        do{try p.run()}catch{completeScan(.failed,"无法启动本机连接程序。");return}
        DispatchQueue.global(qos:.userInitiated).async{
            do{let payload=try JSONEncoder().encode(request);try input.fileHandleForWriting.write(contentsOf:payload)}catch{}
            try? input.fileHandleForWriting.close()
            var buffer=Data()
            let file=out.fileHandleForReading
            while true {
                let chunk=file.availableData
                if chunk.isEmpty {break}
                buffer.append(chunk)
                while let index=buffer.firstIndex(of:10){
                    let json=buffer.prefix(upTo:index)
                    if let event=try? JSONDecoder().decode(HostEvent.self,from:json){
                        DispatchQueue.main.async{if self.scanTicket==id && !self.stoppingScan {self.receiveScan(event)}}
                    }
                    buffer.removeSubrange(...index)
                }
                if buffer.count>1500000{p.terminate();break}
            }
            p.waitUntilExit()
            DispatchQueue.main.async{
                guard self.scanTicket==id else{return}
                if self.stoppingScan {self.stoppingScan=false;self.completeScan(.stopped,"已停止读取")}
                else {self.completeScan(.interrupted,"连接意外结束，请核对是否执行。")}
            }
        }
    }

    private final class StreamBatch {
        private let lock=NSLock()
        private var phase:String?
        private var textDelta=""
        private var stageDeltas:[(String,String)]=[]
        private var fileReads:[String]=[]
        private var toolEvents:[ToolTrace]=[]
        private var flushScheduled=false

        func append(phase p:String?,textDelta td:String?,stageId:String?,stageDelta:String?,fileRead:String?,toolEvent:ToolTrace?)->Bool {
            lock.lock()
            defer{lock.unlock()}
            if let p {phase=p}
            if let td,!td.isEmpty {textDelta+=td}
            if let sid=stageId,let sd=stageDelta,!sd.isEmpty {
                if let last=stageDeltas.last,last.0==sid {
                    stageDeltas[stageDeltas.count-1].1+=sd
                } else {
                    stageDeltas.append((sid,sd))
                }
            }
            if let fr=fileRead,!fr.isEmpty {fileReads.append(fr)}
            if let te=toolEvent {toolEvents.append(te)}
            if !flushScheduled {
                flushScheduled=true
                return true
            }
            return false
        }

        func drain()->(phase:String?,textDelta:String,stageDeltas:[(String,String)],fileReads:[String],toolEvents:[ToolTrace])? {
            lock.lock()
            defer{lock.unlock()}
            flushScheduled=false
            if phase==nil && textDelta.isEmpty && stageDeltas.isEmpty && fileReads.isEmpty && toolEvents.isEmpty {return nil}
            let snap=(phase,textDelta,stageDeltas,fileReads,toolEvents)
            phase=nil;textDelta="";stageDeltas=[];fileReads=[];toolEvents=[]
            return snap
        }
    }

    @discardableResult
    static func upsertToolTrace(_ incoming:ToolTrace,into list:inout [ToolTrace])->Bool {
        if let idx=list.firstIndex(where:{$0.id==incoming.id}) {
            if list[idx] == incoming {return false}
            list[idx]=incoming
            return true
        }
        if list.count>=160 {list.removeFirst(list.count-159)}
        list.append(incoming)
        return true
    }

    private static func canonicalFileReadKey(_ raw:String)->(isConcreteRead:Bool,key:String) {
        let prefixes=["读取: ","写入: ","编辑: ","改动: ","命令: ","只读命令: ","搜索: ","目录: ","Turbo: ","只读: ","工具: "]
        for prefix in prefixes where raw.hasPrefix(prefix) {
            let rest=String(raw.dropFirst(prefix.count)).trimmingCharacters(in:.whitespaces)
            if prefix=="写入: " || prefix=="编辑: " || prefix=="改动: " {return (false,"write:"+rest)}
            if prefix=="命令: " || prefix=="只读命令: " {return (false,"cmd:"+rest)}
            let verbs=["Read ","View ","Open ","List ","Search ","Reading ","Viewing "]
            var cleaned=rest
            for v in verbs where cleaned.lowercased().hasPrefix(v.lowercased()) {
                cleaned=String(cleaned.dropFirst(v.count)).trimmingCharacters(in:.whitespaces)
                break
            }
            return (prefix=="读取: ","read:"+cleaned)
        }
        return (false,"other:"+raw)
    }

    @discardableResult
    private static func appendFileRead(_ path:String,into list:inout [String])->Bool {
        guard !path.isEmpty else{return false}
        if list.contains(path) {return false}
        let incoming=canonicalFileReadKey(path)
        for idx in list.indices {
            let existing=canonicalFileReadKey(list[idx])
            if existing.key==incoming.key {
                if incoming.isConcreteRead && !existing.isConcreteRead {
                    list[idx]=path
                    return true
                }
                return false
            }
        }
        if list.count>=80 {return false}
        list.append(path)
        return true
    }

    private static func formatLiveFilePhase(_ path:String)->String {
        let tagged=["读取: ","写入: ","编辑: ","改动: ","命令: ","只读命令: ","搜索: ","目录: ","Turbo: ","只读: ","工具: "]
        if tagged.contains(where:{path.hasPrefix($0)}) {return "本机操作：\(path)"}
        return "已查看：\(path)"
    }

    private static func appendHostErrorLog(_ hint:String){
        let fm=FileManager.default
        guard let logsRoot=fm.urls(for:.libraryDirectory,in:.userDomainMask).first?.appendingPathComponent("Logs/NixiaPublic",isDirectory:true) else{return}
        try? fm.createDirectory(at:logsRoot,withIntermediateDirectories:true)
        let fileURL=logsRoot.appendingPathComponent("agent-host.log")
        let line="[\(ISO8601DateFormatter().string(from:Date()))] \(hint)\n"
        guard let data=line.data(using:.utf8) else{return}
        if let attrs=try? fm.attributesOfItem(atPath:fileURL.path),
           let size=(attrs[.size] as? NSNumber)?.intValue,size>262_144,
           let existing=try? Data(contentsOf:fileURL) {
            let trimmed=existing.suffix(131_072)+data
            try? trimmed.write(to:fileURL,options:.atomic)
            return
        }
        if fm.fileExists(atPath:fileURL.path),let fh=try? FileHandle(forWritingTo:fileURL) {
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf:data)
            try? fh.close()
        } else {
            try? data.write(to:fileURL,options:.atomic)
        }
    }

    private func startStep(_ stepId:UUID,ticket id:UUID,plan:Plan,context:[ContextItemPayload]?,files:[FileItemPayload]?,images:[ImageItemPayload]?=nil,stopAfterStage:Int?,resume:ResumePayload?,bypassQuota:Bool=false){
        let p=pet.process("agent-host"),out=Pipe(),errPipe=Pipe(),input=Pipe()
        let targetJobId=runningJobIds[stepId] ?? job.id
        let targetJob=(job.id == targetJobId) ? job : (jobs.first(where:{$0.id==targetJobId}) ?? job)
        let targetParent=targetJob.parentJobId.flatMap{pid in jobs.first{$0.id==pid}}
        let targetWorkspacePath:String? = {
            if let p=targetJob.workspacePath,!p.isEmpty {return p}
            if targetJob.independentDirectory != true,let p=targetParent?.workspacePath,!p.isEmpty {return p}
            return nil
        }()
        let targetWorkspaceMode:String = {
            if targetJob.workspacePath != nil || targetJob.workspaceMode != nil {return targetJob.resolvedWorkspaceMode}
            if let p=targetParent {return p.resolvedWorkspaceMode}
            return targetJob.resolvedWorkspaceMode
        }()
        let targetWorkspaceRead = targetWorkspaceMode != "off"
        let targetWorkspaceTurbo = targetWorkspaceMode == "turbo"
        let targetFullNative:Bool = {
            if let f=targetJob.fullNative {return f}
            if let p=targetParent {return p.fullNativeEnabled}
            return false
        }()
        let turn=targetJob.steps.first{$0.id==stepId}
        let prior=turn?.continuedFrom.flatMap{ref in targetJob.steps.first{$0.id==ref}?.nativeSession}
        let request=HostRequest(
            dsTokens:bypassQuota ? "0":String(pet.m.limits.dsTokens),
            codexFloor:bypassQuota ? "0":String(pet.m.limits.codex),
            action:"run",
            kind:plan.runner.rawValue,
            model:plan.runner == .brain ? plan.chain.design.lowercased():plan.model,
            reviewer:plan.chain.review.lowercased(),
            lead:plan.chain.lead.lowercased(),
            leadEffort:plan.runner == .brain ? plan.chain.effectiveLeadEffort:nil,
            autoExecute:targetWorkspaceTurbo,
            verifyDelivery:(plan.runner == .brain && plan.chain.verifyEnabled) ? true:nil,
            preSnapshotRef:turn?.preSnapshotRef,
            effort:plan.effort,
            text:plan.clean,
            context:context,
            files:files,
            images:images,
            workspacePath:turn?.worktreePath ?? targetWorkspacePath,
            allowWorkspaceRead:targetWorkspaceRead,
            workspaceMode:targetWorkspaceMode,
            fullNative:targetFullNative ? true:nil,
            vmRelaxed:vmRelaxedMode ? true:nil,
            stopAfterStage:stopAfterStage,
            resume:resume,
            native:turn?.nativeScope != nil,
            priorSession:prior,
            bypassQuota:bypassQuota ? true:nil
        )
        p.standardInput=input;p.standardOutput=out;p.standardError=errPipe
        runningProcs[stepId]=p
        do{try p.run()}catch{completeStep(stepId,status:.failed,message:"无法启动本机连接程序。");return}
        let errLock=NSLock()
        var errTail=Data()
        let errGroup=DispatchGroup()
        errGroup.enter()
        DispatchQueue.global(qos:.utility).async{
            let fh=errPipe.fileHandleForReading
            while true {
                let chunk=fh.availableData
                if chunk.isEmpty {break}
                errLock.lock()
                errTail.append(chunk)
                if errTail.count>4096 {errTail=Data(errTail.suffix(4096))}
                errLock.unlock()
            }
            errGroup.leave()
        }
        let batch=StreamBatch()
        DispatchQueue.global(qos:.userInitiated).async{
            do{let payload=try JSONEncoder().encode(request);try input.fileHandleForWriting.write(contentsOf:payload)}catch{}
            try? input.fileHandleForWriting.close()
            var buffer=Data()
            let file=out.fileHandleForReading
            let scheduleFlush={
                DispatchQueue.main.asyncAfter(deadline:.now()+0.12){
                    guard self.runningTickets[stepId]==id && !self.stoppingSteps.contains(stepId) else{return}
                    if let snap=batch.drain() {self.receiveStepBatch(stepId,snap)}
                }
            }
            while true {
                let chunk=file.availableData
                if chunk.isEmpty {break}
                buffer.append(chunk)
                while let index=buffer.firstIndex(of:10){
                    let json=buffer.prefix(upTo:index)
                    if let event=try? JSONDecoder().decode(HostEvent.self,from:json){
                        let isStreamOnly = event.error==nil && event.done != true && event.stage==nil && event.payloadPreview==nil && event.inputChars==nil && event.model==nil
                        if isStreamOnly {
                            let needTimer=batch.append(
                                phase:event.phase,
                                textDelta:event.stageId==nil ? event.delta:nil,
                                stageId:event.stageId,
                                stageDelta:event.stageId != nil ? event.delta:nil,
                                fileRead:event.fileRead?.path,
                                toolEvent:event.toolEvent
                            )
                            if needTimer {scheduleFlush()}
                        } else {
                            DispatchQueue.main.async{
                                if self.runningTickets[stepId]==id && !self.stoppingSteps.contains(stepId) {
                                    if let pending=batch.drain() {self.receiveStepBatch(stepId,pending)}
                                    self.receiveStep(stepId,event)
                                }
                            }
                        }
                    }
                    buffer.removeSubrange(...index)
                }
                if buffer.count>2500000{p.terminate();break}
            }
            p.waitUntilExit()
            _ = errGroup.wait(timeout:.now()+0.2)
            errLock.lock()
            let rawErr=String(decoding:errTail,as:UTF8.self)
            errLock.unlock()
            let errHint=rawErr.split(whereSeparator:{$0.isNewline})
                .map{String($0).trimmingCharacters(in:.whitespacesAndNewlines)}
                .last(where:{!$0.isEmpty})
                .map{String($0.prefix(140))} ?? ""
            DispatchQueue.main.async{
                if self.runningTickets[stepId]==id {
                    if self.stoppingSteps.remove(stepId) != nil {
                        self.completeStep(stepId,status:.stopped,message:"本地连接进程已退出。已发出的请求可能计费，请核对后再决定是否重发。")
                        return
                    }
                    if let tail=batch.drain() {self.receiveStepBatch(stepId,tail)}
                    let msg:String
                    if !errHint.isEmpty {
                        Self.appendHostErrorLog("exit=\(p.terminationStatus) runner=\(plan.runner.rawValue) \(errHint)")
                        msg="连接意外结束（\(errHint)），请核对是否执行。"
                    } else {
                        msg="连接意外结束，请核对是否执行。"
                    }
                    self.completeStep(stepId,status:.interrupted,message:msg)
                }
            }
        }
    }

    private func receiveScan(_ event:HostEvent){
        if let error=event.error{completeScan(.failed,error);return}
        guard event.done==true else{return}
        guard let models=event.models,!models.isEmpty else{completeScan(.failed,"未获取到模型。");return}
        catalogs[draft.runner]=models
        manual[draft.runner]=floor(Date().timeIntervalSince1970)
        cached.remove(draft.runner)
        if !draft.model.isEmpty && currentModel==nil{
            completeScan(.received,"原模型已不在目录中，请重新选择。");return
        }
        if !draft.effort.isEmpty && currentModel?.levels.contains(draft.effort) != true{
            completeScan(.received,"原推理档位已不可用，请重新选择。");return
        }
        completeScan(.received,"已读取 \(models.count) 个模型")
    }

    private func completeScan(_ status:Outcome,_ message:String){
        scanTicket=nil;scanProcess=nil;scanning=false;scanStartedAt=nil
        unlockIfIdle()
        banner=message
    }

    private func mergeStage(_ evt:StageEvent,into list:inout [StageTrace]){
        if let idx=list.firstIndex(where:{$0.id==evt.id}){
            if let v=evt.index {list[idx].index=v}
            if let v=evt.total {list[idx].total=v}
            if let v=evt.title {list[idx].title=v}
            if let v=evt.role {list[idx].role=v}
            if let v=evt.model {list[idx].model=v}
            if let v=evt.effort {list[idx].effort=v}
            if let v=evt.status {list[idx].status=v}
            if let v=evt.startedAt {list[idx].startedAt=v}
            if let v=evt.endedAt {list[idx].endedAt=v}
            if let v=evt.elapsedMs {list[idx].elapsedMs=v}
            if let v=evt.inputChars {list[idx].inputChars=v}
            if let v=evt.inputPreview {list[idx].inputPreview=v}
            if let v=evt.refs {list[idx].refs=v}
            if let v=evt.output {list[idx].output=v}
            if let v=evt.verdict {list[idx].verdict=v}
            if let v=evt.error {list[idx].error=v}
        } else {
            list.append(StageTrace(
                id:evt.id,
                index:evt.index ?? (list.count+1),
                total:evt.total ?? 3,
                title:evt.title ?? evt.id,
                role:evt.role ?? "",
                model:evt.model ?? "",
                effort:evt.effort ?? "",
                status:evt.status ?? "running",
                startedAt:evt.startedAt,
                endedAt:evt.endedAt,
                elapsedMs:evt.elapsedMs,
                inputChars:evt.inputChars,
                inputPreview:evt.inputPreview,
                refs:evt.refs,
                output:evt.output,
                verdict:evt.verdict,
                error:evt.error
            ))
        }
    }

    private func syncLiveBuffer(_ stepId:UUID,into step:inout RelayStep){
        guard let buf=liveBuffers[stepId] else{return}
        if !buf.text.isEmpty {step.output=buf.text}
        if !buf.stageOutputs.isEmpty,var stages=step.stages {
            for idx in stages.indices {
                if let out=buf.stageOutputs[stages[idx].id],!out.isEmpty {
                    stages[idx].output=out
                }
            }
            step.stages=stages
        }
    }

    private func receiveStepBatch(_ stepId:UUID,_ snap:(phase:String?,textDelta:String,stageDeltas:[(String,String)],fileReads:[String],toolEvents:[ToolTrace])){
        guard let jobId=runningJobIds[stepId] else{return}
        var nextPhase=snap.phase
        var metaChanged=false
        let hasMeta = !snap.fileReads.isEmpty || !snap.toolEvents.isEmpty
        if hasMeta {
            _ = mutateJob(jobId){target in
                guard let i=target.steps.firstIndex(where:{$0.id==stepId}) else{return}
                var updated=target.steps[i]
                if !snap.fileReads.isEmpty {
                    var list=updated.filesRead ?? []
                    var fileDirty=false
                    for path in snap.fileReads {
                        if Self.appendFileRead(path,into:&list) {fileDirty=true}
                    }
                    if fileDirty {updated.filesRead=list;metaChanged=true}
                    if nextPhase==nil,let last=snap.fileReads.last {nextPhase=Self.formatLiveFilePhase(last)}
                }
                if !snap.toolEvents.isEmpty {
                    var list=updated.toolTraces ?? []
                    var toolDirty=false
                    for te in snap.toolEvents {
                        if Self.upsertToolTrace(te,into:&list) {toolDirty=true}
                    }
                    if toolDirty {updated.toolTraces=list;metaChanged=true}
                }
                if metaChanged {target.steps[i]=updated}
            }
        }
        let buf=liveBuffers[stepId] ?? {
            let created=LiveStepBuffer()
            liveBuffers[stepId]=created
            return created
        }()
        var textDirty=false
        if !snap.textDelta.isEmpty {
            buf.text+=snap.textDelta
            textDirty=true
        }
        if !snap.stageDeltas.isEmpty {
            for (sid,delta) in snap.stageDeltas where !delta.isEmpty {
                buf.stageOutputs[sid,default:""]+=delta
            }
            textDirty=true
        }
        if let p=nextPhase,p != jobPhases[jobId] {
            jobPhases[jobId]=p
            if job.id == jobId && p != phase {phase=p}
        }
        if let onProgress {
            let curJob=(job.id == jobId ? job : jobs.first(where:{$0.id==jobId}))
            var liveStages=curJob?.steps.first(where:{$0.id==stepId})?.stages ?? []
            if !buf.stageOutputs.isEmpty {
                for idx in liveStages.indices {
                    if let out=buf.stageOutputs[liveStages[idx].id],!out.isEmpty {
                        liveStages[idx].output=out
                    }
                }
            }
            onProgress(jobPhases[jobId] ?? phase,buf.text,liveStages)
        }
        if (metaChanged || textDirty) && Date().timeIntervalSince(jobLastWrite[jobId] ?? .distantPast)>3.0 {
            jobLastWrite[jobId]=Date()
            if var snapshot=(job.id == jobId ? job : jobs.first(where:{$0.id==jobId})) {
                var activeItems:[(ord:Int,step:RelayStep)]=[]
                for idx in snapshot.steps.indices where runningJobIds[snapshot.steps[idx].id] == jobId {
                    syncLiveBuffer(snapshot.steps[idx].id,into:&snapshot.steps[idx])
                    activeItems.append((ord:idx,step:snapshot.steps[idx]))
                }
                scheduleStepCheckpoint(activeItems,jobId:jobId,updated:Date())
            }
        }
    }

    private func receiveStep(_ stepId:UUID,_ event:HostEvent){
        if let error=event.error{completeStep(stepId,status:.failed,message:error);return}
        guard let jobId=runningJobIds[stepId] else{return}
        var updatedStep:RelayStep?
        var nextPhase=event.phase
        let updatedJob=mutateJob(jobId){target in
            guard let i=target.steps.firstIndex(where:{$0.id==stepId}) else{return}
            var updated=target.steps[i]
            if let preview=event.payloadPreview{updated.payloadPreview=preview}
            if let chars=event.inputChars{updated.inputChars=chars}
            if let model=event.model{updated.plan.model=model}
            if let fr=event.fileRead {
                var list=updated.filesRead ?? []
                if Self.appendFileRead(fr.path,into:&list) {updated.filesRead=list}
                if nextPhase==nil {nextPhase=Self.formatLiveFilePhase(fr.path)}
            }
            if let te=event.toolEvent {
                var list=updated.toolTraces ?? []
                if Self.upsertToolTrace(te,into:&list) {updated.toolTraces=list}
            }
            if let stageEvt=event.stage {
                var list=updated.stages ?? []
                mergeStage(stageEvt,into:&list)
                updated.stages=list
                if let out=stageEvt.output,let buf=liveBuffers[stepId] {
                    buf.stageOutputs[stageEvt.id]=out
                }
            }
            if let stageId=event.stageId,let delta=event.delta {
                let buf=liveBuffers[stepId] ?? {
                    let created=LiveStepBuffer()
                    liveBuffers[stepId]=created
                    return created
                }()
                if buf.stageOutputs[stageId] == nil,let existing=updated.stages?.first(where:{$0.id==stageId})?.output,!existing.isEmpty {
                    buf.stageOutputs[stageId]=existing
                }
                buf.stageOutputs[stageId,default:""]+=delta
            } else if let delta=event.delta {
                let buf=liveBuffers[stepId] ?? {
                    let created=LiveStepBuffer()
                    liveBuffers[stepId]=created
                    return created
                }()
                buf.text+=delta
            }
            if event.done==true {
                syncLiveBuffer(stepId,into:&updated)
                if let priorUsage=preResumeUsage.removeValue(forKey:stepId) {
                    updated.usage=event.usage.map{Self.mergeDetailedUsage(priorUsage,$0)} ?? priorUsage
                } else {
                    updated.usage=event.usage
                }
                if updated.nativeScope != nil {updated.nativeSession=event.nativeSession}
                if let finalFiles=event.filesRead,!finalFiles.isEmpty {
                    var list=updated.filesRead ?? []
                    for f in finalFiles {Self.appendFileRead(f,into:&list)}
                    updated.filesRead=list
                }
                if let finalTools=event.toolTraces,!finalTools.isEmpty {
                    var list=updated.toolTraces ?? []
                    for te in finalTools {Self.upsertToolTrace(te,into:&list)}
                    updated.toolTraces=list
                }
                if let finalStages=event.stages,!finalStages.isEmpty {updated.stages=finalStages}
                if let ms=event.elapsedMs {updated.elapsedMs=ms}
                if let c=event.stageCriteria {updated.stageCriteria=c}
                if let p=event.stageProposal {updated.stageProposal=p}
                if let vv=event.verifyVerdict {updated.verifyVerdict=vv}
                if let vi=event.verifyIssues {updated.verifyIssues=vi}
                if event.paused==true {
                    updated.pausedAfterStage=event.pausedAfterStage
                    if let pkt=event.packet {updated.packet=pkt}
                    if let v=event.verdict {updated.verdict=v}
                    if let result=event.text,!result.isEmpty {updated.output=result}
                } else if let result=event.text,!result.isEmpty {
                    updated.packet=event.packet
                    updated.verdict=event.verdict
                    updated.pausedAfterStage=nil
                    updated.output=result
                }
                liveBuffers.removeValue(forKey:stepId)
            }
            target.steps[i]=updated
            updatedStep=updated
        }
        guard let updatedJob,let updated=updatedStep else{return}
        if let p=nextPhase,p != jobPhases[jobId] {
            jobPhases[jobId]=p
            if job.id == jobId && p != phase {phase=p}
        }
        if let onProgress {
            let liveText=liveBuffers[stepId]?.text ?? updated.output
            var liveStages=updated.stages ?? []
            if let buf=liveBuffers[stepId],!buf.stageOutputs.isEmpty {
                for idx in liveStages.indices {
                    if let out=buf.stageOutputs[liveStages[idx].id],!out.isEmpty {
                        liveStages[idx].output=out
                    }
                }
            }
            onProgress(jobPhases[jobId] ?? phase,liveText,liveStages)
        }
        if event.done==true {
            if event.paused==true {
                completeStep(stepId,status:.paused,message:"已在第 \(event.pausedAfterStage ?? 1) 步暂停，可核对或微调后继续。")
                return
            }
            if let result=event.text,!result.isEmpty {
                let timing=event.elapsedMs.map{String(format:" · %.1f 秒",Double($0)/1000)} ?? ""
                if event.verdict=="hold"{completeStep(stepId,status:.received,message:"审阅有异议，请核对后再决定。");return}
                if event.executed==true{
                    switch event.verifyVerdict {
                    case "pass":
                        completeStep(stepId,status:.received,message:"多模型协作已交付并通过第 5 步独立验收"+timing+"。")
                    case "fail":
                        completeStep(stepId,status:.received,message:"第 5 步独立验收未通过"+timing+"，请核查问题并可一键定向修复。")
                    case "uncertain":
                        completeStep(stepId,status:.received,message:"多模型协作已交付（独立验收待人工确认）"+timing+"。")
                    default:
                        completeStep(stepId,status:.received,message:"多模型协作已落地交付"+timing+"，请核对产物。")
                    }
                    return
                }
                if event.verdict=="ready"{completeStep(stepId,status:.received,message:"工程计划已生成"+timing+"，可直接点击执行或核对。");return}
                completeStep(stepId,status:.received,message:"回复已收到"+timing+"，可继续接力或勾选上下文。")
                return
            }
            if !updated.output.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                completeStep(stepId,status:.received,message:"回复已收到，可继续接力或勾选上下文。")
            } else {
                completeStep(stepId,status:.failed,message:"未收到正文，请重试。")
            }
            return
        }
        if Date().timeIntervalSince(jobLastWrite[jobId] ?? .distantPast)>3.0 {
            jobLastWrite[jobId]=Date()
            var snapshot=updatedJob
            var activeItems:[(ord:Int,step:RelayStep)]=[]
            for idx in snapshot.steps.indices where runningJobIds[snapshot.steps[idx].id] == jobId {
                syncLiveBuffer(snapshot.steps[idx].id,into:&snapshot.steps[idx])
                activeItems.append((ord:idx,step:snapshot.steps[idx]))
            }
            scheduleStepCheckpoint(activeItems,jobId:jobId,updated:Date())
        }
    }

    private func completeStep(_ stepId:UUID,status:Outcome,message:String){
        let runner=runningRunners.removeValue(forKey:stepId)
        runningTickets.removeValue(forKey:stepId)
        runningProcs.removeValue(forKey:stepId)
        preResumeUsage.removeValue(forKey:stepId)
        stepStartedAt.removeValue(forKey:stepId)
        stoppingSteps.remove(stepId)
        let jobId=runningJobIds.removeValue(forKey:stepId)
        let remainingForJob=jobId.map{jid in runningJobIds.values.filter{$0==jid}.count} ?? 0
        if let jid=jobId,remainingForJob==0 {
            jobPhases.removeValue(forKey:jid)
            jobStartedAt.removeValue(forKey:jid)
            jobLastWrite.removeValue(forKey:jid)
        }
        refreshBusyState()
        guard let jobId else{
            liveBuffers.removeValue(forKey:stepId)
            return
        }
        var completedStep:RelayStep?
        guard let updatedJob=mutateJob(jobId,{target in
            guard let i=target.steps.firstIndex(where:{$0.id==stepId}) else{return}
            syncLiveBuffer(stepId,into:&target.steps[i])
            target.steps[i].status=status
            target.steps[i].note=message
            target.updated=Date()
            completedStep=target.steps[i]
        }),let finishedStep=completedStep else{
            liveBuffers.removeValue(forKey:stepId)
            return
        }
        liveBuffers.removeValue(forKey:stepId)
        if runner == .deepseek || (runner == .brain && !finishedStep.plan.chain.heliumReview) {pet.requestQuota("sync")}
        let committed=persist(updatedJob,changedSteps:[stepId],finishing:true)
        if job.id == jobId {banner=message}
        if remainingForJob == 0 {
            let groupHasSuccess:Bool=(status == .received || status == .paused) || (finishedStep.parallelGroupId.map{pg in
                updatedJob.steps.contains{$0.parallelGroupId == pg && ($0.status == .received || $0.status == .paused)}
            } ?? false)
            if job.id == jobId {
                if (keepConversation || nativeScope != nil) && groupHasSuccess {syncAutoContext()}
            }
            returned?(updatedJob,committed)
            if job.id == jobId && effectiveWorkspaceTurbo && groupHasSuccess {
                onTurboStepCompleted?()
            }
            if committed && unsavedResults[jobId]==nil && groupHasSuccess && !updatedJob.isSideChat {
                if returned == nil {triggerAutoTitleIfNeeded(for:jobId)}
                if job.id == jobId && autoCompactEnabled && Bundle.main.bundleIdentifier == "org.nixia.harness.public" && contextBudgetInfo(for:updatedJob).needsCompaction {
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.3){[weak self] in
                        guard let self,self.job.id == jobId,self.editable,!self.compactingJobIds.contains(jobId) else{return}
                        self.compactConversation(manual:false)
                    }
                }
            }
            if automatic && !anyBusy && worker==nil {DispatchQueue.main.async{[weak self] in self?.advance()}}
            if !pet.exiting {
                let prefix=job.id == jobId ? "" : "「\(updatedJob.name)」"
                let event=prefix+(status == .paused ? "协作 · 步间暂停" : finishedStep.verdict=="hold" ? "协作 · 待裁决":finishedStep.plan.runner.label+" · "+status.label)
                if status == .received || status == .paused{pet.celebrate(event)}else{pet.note(event)}
            }
        }
    }

    private func requestTermination(_ process:Process){
        guard process.isRunning else{return}
        process.terminate()
        DispatchQueue.main.asyncAfter(deadline:.now()+3){
            if process.isRunning {Darwin.kill(process.processIdentifier,SIGKILL)}
        }
    }

    private func cancelSteps(_ ids:[UUID]){
        for sid in ids where !stoppingSteps.contains(sid) {
            if let p=runningProcs[sid] {
                stoppingSteps.insert(sid)
                if let jid=runningJobIds[sid], !runningJobIds.contains(where:{$0.value==jid && !stoppingSteps.contains($0.key)}) {jobPhases[jid]="正在停止，等待本地进程退出…"}
                requestTermination(p)
            } else {
                completeStep(sid,status:.stopped,message:"已停止等待，请核对外部程序状态。")
            }
        }
        refreshBusyState()
    }

    func stopStep(_ id:UUID){
        guard canStopStep(id) else{return}
        cancelSteps([id])
    }

    func stop(){
        guard busy else{return}
        if scanning {
            if let p=scanProcess,!stoppingScan {
                stoppingScan=true
                phase="正在停止读取…"
                requestTermination(p)
            }
            return
        }
        cancelSteps(runningJobIds.filter{$0.value==job.id}.map(\.key))
    }

    func stopAll(){
        if scanning {stop()}
        cancelSteps(Array(runningTickets.keys))
    }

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
