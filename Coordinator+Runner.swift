import AppKit
import SwiftUI

extension Coordinator {
    // MARK: - 执行与流式调度引擎（按对话 jobId 隔离，支持多对话并发）
    private func lockScan()->UUID{
        let id=UUID()
        scanning=true;scanTicket=id;scanStartedAt=Date();failure=false
        banner="";phase="正在读取模型与推理档位…"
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

    func handoff(_ stepId:UUID,_ id:UUID){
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

    func startStep(_ stepId:UUID,ticket id:UUID,plan:Plan,context:[ContextItemPayload]?,files:[FileItemPayload]?,images:[ImageItemPayload]?=nil,stopAfterStage:Int?,resume:ResumePayload?,bypassQuota:Bool=false){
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
                        let isStreamOnly = event.usage==nil && event.error==nil && event.done != true && event.stage==nil && event.payloadPreview==nil && event.inputChars==nil && event.model==nil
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
                    if let tail=batch.drain() {self.receiveStepBatch(stepId,tail)}
                    if self.stoppingSteps.remove(stepId) != nil {
                        self.completeStep(stepId,status:.stopped,message:"本地连接进程已退出。已发出的请求可能计费，请核对后再决定是否重发。")
                        return
                    }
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
            if event.done != true,updated.plan.runner == .deepseek,let usage=event.usage {
                updated.usage=usage
            }
            if event.done==true {
                syncLiveBuffer(stepId,into:&updated)
                if let priorUsage=preResumeUsage.removeValue(forKey:stepId) {
                    updated.usage=event.usage.map{Self.mergeDetailedUsage(priorUsage,$0)} ?? priorUsage
                } else {
                    updated.usage=event.usage ?? updated.usage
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
}
