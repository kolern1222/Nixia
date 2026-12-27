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
                  let data=BoundedFile.read(resolved,limit:bytes),data.count==bytes,!data.contains(0),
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
            self.startStep(committedTurn.id,jobId:targetCopy.id,ticket:ticket,plan:sentPlan,context:ctxPayloads.isEmpty ? nil:ctxPayloads,files:filesToSend.isEmpty ? nil:filesToSend,images:imagesToSend.isEmpty ? nil:imagesToSend,stopAfterStage:stopStage,resume:nil,bypassQuota:bypassQuota)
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
                self.startStep(st.id,jobId:targetCopy.id,ticket:t,plan:st.plan,context:ctxPayloads.isEmpty ? nil:ctxPayloads,files:filesToSend.isEmpty ? nil:filesToSend,images:imagesToSend.isEmpty ? nil:imagesToSend,stopAfterStage:nil,resume:nil,bypassQuota:bypassQuota)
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

    // Preserve all critical handoff material under the existing host task
    // scalar/context UTF-16 limits. Wrapping fragments preserves whitespace
    // through the host's per-item trim.
    private static let handoffMarker="（本段完整内容见随附交接材料，按片段序号连续拼接正文）"
    private static func completeHandoffContext(_ context:[ContextItemPayload])->Bool {
        guard !context.isEmpty,context.count<=12 else{return false}
        let memory=context.filter{$0.isMemory==true}
        let pieces=context.filter{$0.isMemory != true}
        guard memory.count<=1,!pieces.isEmpty else{return false}
        let existingUnits=memory.reduce(0){$0+min(6000,$1.text.utf16.count)}
        var remaining=32000-existingUnits
        for (index,piece) in pieces.enumerated() {
            let number=index+1
            guard piece.speaker=="本轮交接材料",piece.label=="完整交接 \(number)/\(pieces.count)",
                  piece.text.hasPrefix("[交接片段 \(number)]\n"),
                  piece.text.hasSuffix("\n[/交接片段]") else{return false}
        }
        for piece in pieces.reversed() {
            let size=piece.text.utf16.count
            guard remaining>80,size<=min(6000,remaining) else{return false}
            remaining-=size
        }
        return true
    }

    private func followupPayload(header:String,brief:String,sections:[String],moveOrder:[Int],context:[ContextItemPayload])->(text:String,context:[ContextItemPayload])? {
        let maxTask=Plan.maxLength-200
        var blocks=[brief]+sections
        func compose()->String {header+blocks[0]+"\n"+blocks.dropFirst().joined(separator:"\n")}
        var result=compose()
        if result.unicodeScalars.count<=maxTask {return (result,context)}
        var moved:[(index:Int,text:String)]=[]
        for index in moveOrder {
            if result.unicodeScalars.count<=maxTask {break}
            let piece=blocks[index]
            guard !piece.isEmpty else{continue}
            moved.append((index,index==0 ? "=== 原始需求 ===\n"+piece:piece))
            blocks[index]="\n"+Self.handoffMarker+"\n"
            result=compose()
        }
        guard result.unicodeScalars.count<=maxTask else{return nil}
        let sorted=moved.sorted{$0.index<$1.index}
        let material=sorted.map{$0.text}.joined(separator:"\n")
        guard material.utf16.count<=32000 else{return nil}
        var chunks:[String]=[]
        var chunk=""
        var units=0
        for character in material {
            let value=String(character)
            let width=value.utf16.count
            if units+width>5900 && !chunk.isEmpty {chunks.append(chunk);chunk="";units=0}
            if width<=5900 {
                chunk.append(character)
                units+=width
            } else {
                // A single oversized grapheme may contain thousands of
                // scalars. Preserve its scalar sequence in ordered pieces.
                for scalar in value.unicodeScalars {
                    let scalarWidth=scalar.value>0xFFFF ? 2:1
                    if units+scalarWidth>5900 {chunks.append(chunk);chunk="";units=0}
                    chunk.unicodeScalars.append(scalar)
                    units+=scalarWidth
                }
            }
        }
        if !chunk.isEmpty {chunks.append(chunk)}
        var pieces:[ContextItemPayload]=[]
        for (index,body) in chunks.enumerated() {
            pieces.append(ContextItemPayload(speaker:"本轮交接材料",label:"完整交接 \(index+1)/\(chunks.count)",
                text:"[交接片段 \(index+1)]\n"+body+"\n[/交接片段]",isMemory:false))
        }
        guard Self.completeHandoffContext(context+pieces) else{return nil}
        return (result,context+pieces)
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
        let tailSections=[
            source.stageCriteria.map{"\n=== 验收标准 ===\n"+$0} ?? "",
            "\n=== 工程计划 ===\n"+pkt
        ]
        let header="请严格按照以下原始需求、验收标准与工程计划，直接在本机动手落地实现（创建或修改真实文件并完成自检），不要只回复纸面计划。\n\n=== 原始需求 ===\n"
        let (existingContext,baseRefs)=buildContext(for:[],includeExcerpt:false,memory:memoryRef)
        guard let handoff=followupPayload(header:header,brief:source.plan.clean,sections:tailSections,moveOrder:[0,1,2],context:existingContext) else{
            banner="交接材料超出现有任务和上下文容量，无法完整发送。请先精简材料。";return
        }
        let payload=handoff.context
        let matchesChainLead = runner == (source.plan.chain.neonLead ? .acp : .codex)
        let execEffort = matchesChainLead ? source.plan.chain.effectiveLeadEffort : (runner == .acp ? "high":"medium")
        let execPlan=Plan(runner:runner,model:runner == .acp ? "gemini-4-neon":"",effort:execEffort,text:handoff.text)
        var copy=job
        var turn=RelayStep(plan:execPlan)
        let n=stepIndex(source.id)
        var turnRefs=baseRefs+[ContextRef(id:source.id,stepNumber:n,speaker:source.speakerTitle,label:"第 \(n) 步计划",preview:String(pkt.prefix(120)))]
        let carriedFiles=projectRulePayloads(refs:&turnRefs)+reloadAttachedFilePayloads(from:source.attachedFilePaths)
        if payload.count>existingContext.count {turn.handoffContext=payload}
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
        startStep(turn.id,jobId:copy.id,ticket:ticket,plan:execPlan,context:payload.isEmpty ? nil:payload,files:carriedFiles.isEmpty ? nil:carriedFiles,stopAfterStage:nil,resume:nil,bypassQuota:bypassQuota)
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
        startStep(stepId,jobId:copy.id,ticket:ticket,plan:original.plan,context:ctxPayloads.isEmpty ? nil:ctxPayloads,files:carriedFiles.isEmpty ? nil:carriedFiles,stopAfterStage:nextStop,resume:resume,bypassQuota:bypassQuota)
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
        startStep(stepId,jobId:copy.id,ticket:ticket,plan:original.plan,context:ctxPayloads.isEmpty ? nil:ctxPayloads,files:carriedFiles.isEmpty ? nil:carriedFiles,stopAfterStage:nextStop,resume:resume,bypassQuota:bypassQuota)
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
        let fixHeader="第 5 步独立验收发现了以下未通过项。请仅针对这些问题在当前工作区完成定向修复并自行验证，不要引入无关改动。\n\n=== 原始需求 ===\n"
        let fixTail=[
            source.stageCriteria.map{"\n=== 验收标准 ===\n"+$0} ?? "",
            numbered,
            verifyOutput.isEmpty ? "" : "\n=== 独立验收汇报 ===\n"+verifyOutput
        ]
        let (existingContext,baseRefs)=buildContext(for:[],includeExcerpt:false,memory:memoryRef)
        guard let handoff=followupPayload(header:fixHeader,brief:source.plan.clean,sections:fixTail,moveOrder:[0,3,1,2],context:existingContext) else{
            banner="交接材料超出现有任务和上下文容量，无法完整发送。请先精简材料。";return
        }
        let payload=handoff.context
        let matchesChainLead = runner == (source.plan.chain.neonLead ? .acp : .codex)
        let fixEffort = matchesChainLead ? source.plan.chain.effectiveLeadEffort : (runner == .acp ? "high":"medium")
        let fixPlan=Plan(runner:runner,model:runner == .acp ? "gemini-4-neon":"",effort:fixEffort,text:handoff.text)
        var copy=job
        var turn=RelayStep(plan:fixPlan)
        let n=stepIndex(source.id)
        var turnRefs=baseRefs+[ContextRef(id:source.id,stepNumber:n,speaker:source.speakerTitle,label:"第 \(n) 步验收问题",preview:String((issues.first ?? verifyOutput).prefix(120)))]
        let carriedFiles=projectRulePayloads(refs:&turnRefs)+reloadAttachedFilePayloads(from:source.attachedFilePaths)
        if payload.count>existingContext.count {turn.handoffContext=payload}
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
        startStep(turn.id,jobId:copy.id,ticket:ticket,plan:fixPlan,context:payload.isEmpty ? nil:payload,files:carriedFiles.isEmpty ? nil:carriedFiles,stopAfterStage:nil,resume:nil,bypassQuota:bypassQuota)
    }

    func forkQuotaReason(_ step:RelayStep,runner:Runner)->String? {
        runner == .brain ? brainGuard(step.plan.chain,startingAt:1):pet.m.guardReason(runner)
    }

    func forkStep(_ stepId:UUID,runner:Runner,model:String="",effort:String="",editedText:String?=nil,bypassQuota:Bool=false,preparation:SnapshotPreparation = .pending){
        guard editable,executionAllowed,!pet.m.pending,let i=job.steps.firstIndex(where:{$0.id==stepId}) else{return}
        guard !invalidModel(runner,model,effort) else{banner="目标模型或推理档位不可用。";return}
        let originalStep=job.steps[i]
        let frozenHandoff=originalStep.handoffContext
        let usesHandoff=originalStep.plan.text.contains(Self.handoffMarker) || frozenHandoff != nil
        if usesHandoff {
            guard let frozenHandoff,Self.completeHandoffContext(frozenHandoff),
                  originalStep.plan.text.contains(Self.handoffMarker),
                  (editedText ?? originalStep.plan.text).contains(Self.handoffMarker),
                  runner != .brain,runner != .agy else{
                banner="此入口无法完整重发分段交接材料，请从原工程计划或验收问题入口重新执行。";return
            }
        }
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
        let forkMemory:ContextRef?
        if frozenHandoff != nil {forkMemory=original.contextRefs?.first(where:{$0.isMemory})}
        else {forkMemory=runner == .agy ? nil:memoryRef}
        fork.handoffContext=frozenHandoff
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
        let ctxPayloads:[ContextItemPayload]
        if let frozenHandoff {ctxPayloads=frozenHandoff}
        else {ctxPayloads=buildContext(for:refIds,includeExcerpt:original.contextRefs?.contains(where:{$0.stepNumber==0}) == true,memory:forkMemory).0}
        let stopStage=(runner == .brain && copy.gateEnabled) ? 1 : nil
        startStep(fork.id,jobId:copy.id,ticket:ticket,plan:newPlan,context:ctxPayloads.isEmpty ? nil:ctxPayloads,files:carriedFiles.isEmpty ? nil:carriedFiles,stopAfterStage:stopStage,resume:nil,bypassQuota:bypassQuota)
    }

    func retryStep(_ stepId:UUID,bypassQuota:Bool=false){
        guard editable,let s=job.steps.first(where:{$0.id==stepId}) else{return}
        forkStep(stepId,runner:s.plan.runner,model:s.plan.model,effort:s.plan.effort,editedText:s.plan.text,bypassQuota:bypassQuota)
    }
}
