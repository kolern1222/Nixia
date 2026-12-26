import AppKit
import SwiftUI

extension Coordinator {
    // MARK: - 累计 Token / 缓存命中率 / DeepSeek 费用估算
    private static let dsPriceHitPerM:Double=0.5
    private static let dsPriceMissPerM:Double=2.0
    private static let dsPriceOutPerM:Double=3.0

    static func estimateTokens(_ text:String)->Int {
        guard !text.isEmpty else{return 0}
        var cjk=0
        var other=0
        for scalar in text.unicodeScalars {
            let v=scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3000...0x303F).contains(v) || (0xFF00...0xFFEF).contains(v) {
                cjk+=1
            } else {
                other+=1
            }
        }
        return max(1,Int(ceil(Double(cjk)*0.70 + Double(other)*0.28)))
    }

    static func formatTokenCount(_ n:Int)->String {
        if n>=1_000_000 {return String(format:"%.1fM",Double(n)/1_000_000.0)}
        if n>=10_000 {return String(format:"%.0fk",Double(n)/1000.0)}
        if n>=1000 {return String(format:"%.1fk",Double(n)/1000.0)}
        return "\(n)"
    }

    static func formatCNY(_ amount:Double)->String {
        if amount<=0 {return "¥0"}
        if amount<0.01 {return String(format:"¥%.4f",amount)}
        return String(format:"¥%.2f",amount)
    }

    static func mergeDetailedUsage(_ base:InputUsage?,_ add:InputUsage)->InputUsage {
        guard let base else{return add}
        func sumOpt(_ a:Int?,_ b:Int?)->Int? {
            if a == nil && b == nil {return nil}
            return max(0,a ?? 0)+max(0,b ?? 0)
        }
        return InputUsage(
            input:max(0,base.input)+max(0,add.input),
            cached:max(0,base.cached)+max(0,add.cached),
            output:sumOpt(base.output,add.output),
            reasoning:sumOpt(base.reasoning,add.reasoning),
            contextWindow:add.contextWindow ?? base.contextWindow,
            deepseekInput:sumOpt(base.deepseekInput,add.deepseekInput),
            deepseekCached:sumOpt(base.deepseekCached,add.deepseekCached),
            deepseekOutput:sumOpt(base.deepseekOutput,add.deepseekOutput),
            agyTokens:sumOpt(base.agyTokens,add.agyTokens),
            codexTokens:sumOpt(base.codexTokens,add.codexTokens)
        )
    }

    private static func mergeUsage(_ base:InputUsage?,_ add:InputUsage)->InputUsage {
        let bIn=max(0,base?.input ?? 0)
        let bCache=max(0,base?.cached ?? 0)
        let bOut=max(0,base?.output ?? 0)
        let aIn=max(0,add.input)
        let aCache=min(aIn,max(0,add.cached))
        let aOut=max(0,add.output ?? 0)
        return InputUsage(input:bIn+aIn,cached:bCache+aCache,output:bOut+aOut)
    }

    private func recordAuxUsage(_ usage:InputUsage?,for jobId:UUID){
        guard let usage,usage.input>0 || (usage.output ?? 0)>0 else{return}
        if let updated=mutateJob(jobId,{t in
            t.auxUsage=Self.mergeUsage(t.auxUsage,usage)
            t.updated=Date()
        }) {
            scheduleMetaCheckpoint(updated)
        }
    }

    func taskUsageSummary(for target:Job?=nil)->TaskUsageSummary {
        if target == nil,let cached=cachedTaskUsage,cached.tick==jobMutationTick {
            return cached.value
        }
        let j=target ?? job
        var sum=TaskUsageSummary()
        for s in j.steps where s.isCompaction != true {
            let inTok:Int
            let cacheTok:Int
            let outTok:Int
            if let u=s.usage {
                inTok=max(0,u.input)
                cacheTok=min(inTok,max(0,u.cached))
                outTok=max(0,u.output ?? Self.estimateTokens(s.output))
            } else {
                let rawIn=s.inputChars.map{max(1,Int(ceil(Double($0)*0.45)))} ?? Self.estimateTokens(s.plan.text)
                inTok=rawIn
                cacheTok=0
                outTok=Self.estimateTokens(s.output)
                sum.estimatedSteps+=1
            }
            let stepTotal=inTok+outTok
            sum.totalInput+=inTok
            sum.totalCached+=cacheTok
            sum.totalOutput+=outTok
            sum.totalTokens+=stepTotal
            switch s.plan.runner {
            case .deepseek:
                sum.deepseekInput+=inTok
                sum.deepseekCached+=cacheTok
                sum.deepseekOutput+=outTok
                let miss=max(0,inTok-cacheTok)
                sum.deepseekCostCNY += (Double(cacheTok)*Self.dsPriceHitPerM + Double(miss)*Self.dsPriceMissPerM + Double(outTok)*Self.dsPriceOutPerM)/1_000_000.0
            case .codex:
                sum.codexTokens+=stepTotal
            case .acp,.agy:
                sum.agyTokens+=stepTotal
            case .dsh:
                sum.dshTokens+=stepTotal
            case .brain:
                if let u=s.usage,(u.deepseekInput != nil || u.agyTokens != nil || u.codexTokens != nil) {
                    let dsIn=max(0,u.deepseekInput ?? 0)
                    let dsCache=min(dsIn,max(0,u.deepseekCached ?? 0))
                    let dsOut=max(0,u.deepseekOutput ?? 0)
                    if dsIn>0 || dsOut>0 {
                        sum.deepseekInput+=dsIn
                        sum.deepseekCached+=dsCache
                        sum.deepseekOutput+=dsOut
                        let miss=max(0,dsIn-dsCache)
                        sum.deepseekCostCNY += (Double(dsCache)*Self.dsPriceHitPerM + Double(miss)*Self.dsPriceMissPerM + Double(dsOut)*Self.dsPriceOutPerM)/1_000_000.0
                    }
                    if let agy=u.agyTokens,agy>0 {sum.agyTokens+=agy}
                    if let cx=u.codexTokens,cx>0 {sum.codexTokens+=cx}
                } else if s.plan.chain.heliumReview {
                    let stage4Done=s.stages?.contains(where:{$0.id=="execute" && $0.status=="done"}) == true
                    if stage4Done && !s.plan.chain.neonLead {sum.codexTokens+=stepTotal}
                    else {sum.agyTokens+=stepTotal}
                } else {
                    let stage4Done=s.stages?.contains(where:{$0.id=="execute" && $0.status=="done"}) == true
                    if !stage4Done {
                        sum.deepseekInput+=inTok
                        sum.deepseekCached+=cacheTok
                        sum.deepseekOutput+=outTok
                        let miss=max(0,inTok-cacheTok)
                        sum.deepseekCostCNY += (Double(cacheTok)*Self.dsPriceHitPerM + Double(miss)*Self.dsPriceMissPerM + Double(outTok)*Self.dsPriceOutPerM)/1_000_000.0
                    } else {
                        let dsIn=min(inTok,max(200,inTok/4))
                        let dsOut=min(outTok,max(100,outTok/5))
                        sum.deepseekInput+=dsIn
                        sum.deepseekOutput+=dsOut
                        sum.deepseekCostCNY += (Double(dsIn)*Self.dsPriceMissPerM + Double(dsOut)*Self.dsPriceOutPerM)/1_000_000.0
                        let rem=max(0,stepTotal-dsIn-dsOut)
                        if s.plan.chain.neonLead {sum.agyTokens+=rem}
                        else {sum.codexTokens+=rem}
                    }
                }
            }
        }
        if let aux=j.auxUsage {
            let aIn=max(0,aux.input)
            let aCache=min(aIn,max(0,aux.cached))
            let aOut=max(0,aux.output ?? 0)
            sum.totalInput+=aIn
            sum.totalCached+=aCache
            sum.totalOutput+=aOut
            sum.totalTokens+=aIn+aOut
            sum.deepseekInput+=aIn
            sum.deepseekCached+=aCache
            sum.deepseekOutput+=aOut
            let miss=max(0,aIn-aCache)
            sum.deepseekCostCNY += (Double(aCache)*Self.dsPriceHitPerM + Double(miss)*Self.dsPriceMissPerM + Double(aOut)*Self.dsPriceOutPerM)/1_000_000.0
        }
        if target == nil {
            cachedTaskUsage=(tick:jobMutationTick,value:sum)
        }
        return sum
    }

    // MARK: - 任务手动重命名与首轮自动智能命名
    func renameJob(_ jobId:UUID,title:String){
        if active?.id==jobId {worker?.renameJob(jobId,title:title);return}
        let cleaned=title.replacingOccurrences(of:"\r",with:" ").replacingOccurrences(of:"\n",with:" ").trimmingCharacters(in:.whitespacesAndNewlines)
        guard !cleaned.isEmpty else{return}
        let clipped=String(cleaned.prefix(48))
        if isJobBusy(jobId) {
            if let updated=mutateJob(jobId,{t in
                t.title=clipped
                t.titleManual=true
                t.updated=Date()
            }) {
                scheduleMetaCheckpoint(updated)
            }
            if job.id == jobId {banner="已重命名任务为「\(clipped)」"}
            return
        }
        guard var target=(job.id == jobId ? job : jobs.first(where:{$0.id==jobId})) else{return}
        let wasSaved=jobs.contains{$0.id==jobId}
        target.title=clipped
        target.titleManual=true
        target.updated=Date()
        if persist(target,changedSteps:(wasSaved || target.steps.isEmpty) ? [] : nil),job.id == jobId {
            banner="已重命名任务为「\(clipped)」"
        }
    }

    static func smartCleanTitle(prompt:String,reply:String)->String {
        var line=prompt.split(whereSeparator:{$0.isNewline}).map{String($0)}.first(where:{!$0.trimmingCharacters(in:.whitespaces).isEmpty}) ?? ""
        line=line.trimmingCharacters(in:.whitespacesAndNewlines)
        let asciiPrefixes=["hi","hello","hey"]
        let cjkPrefixes=["你好","嗨","请问","麻烦","帮我","帮忙","能不能","可以","试着","现在","我想","我需要","请"]
        var changed=true
        while changed {
            changed=false
            let lower=line.lowercased()
            for p in asciiPrefixes {
                if lower.hasPrefix(p) {
                    let after=line.dropFirst(p.count)
                    if let next=after.first,next.isASCII && (next.isLetter || next.isNumber) {continue}
                    let trimmed=after.drop(while:{$0.isWhitespace || "，,、：:。.!！?？".contains($0)})
                    if !trimmed.isEmpty {
                        line=String(trimmed)
                        changed=true
                        break
                    }
                }
            }
            if changed {continue}
            for p in cjkPrefixes {
                if lower.hasPrefix(p) {
                    let after=line.dropFirst(p.count)
                    let trimmed=after.drop(while:{$0.isWhitespace || "，,、：:。.!！?？".contains($0)})
                    if !trimmed.isEmpty {
                        line=String(trimmed)
                        changed=true
                        break
                    }
                }
            }
        }
        line=line.trimmingCharacters(in:CharacterSet(charactersIn:"，,、：:。.!！?？\"“”'‘’`"))
        if line.count<2 {
            line=reply.split(whereSeparator:{$0.isNewline}).first.map{String($0.prefix(20)).trimmingCharacters(in:.whitespaces)} ?? "新任务"
        }
        return String(line.prefix(20))
    }

    static func readAuxiliaryResponse(_ process:Process,input:Pipe,output:Pipe,request:HostRequest,timeout:TimeInterval)->Data {
        let deadline=DispatchWorkItem {
            guard process.isRunning else{return}
            process.terminate()
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+3){
                if process.isRunning {Darwin.kill(process.processIdentifier,SIGKILL)}
            }
        }
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+timeout,execute:deadline)
        defer {deadline.cancel()}
        do {try input.fileHandleForWriting.write(contentsOf:JSONEncoder().encode(request))}
        catch {if process.isRunning {process.terminate()}}
        try? input.fileHandleForWriting.close()
        let data=ProcessOutput.drain(process,streams:[(output.fileHandleForReading,Int.max)])[0].data
        process.waitUntilExit()
        return data
    }

    func triggerAutoTitleIfNeeded(for jobId:UUID){
        guard autoRenameEnabled else{return}
        guard let target=(job.id == jobId ? job : jobs.first(where:{$0.id==jobId})),
              !target.isSideChat,target.titleManual != true else{return}
        let received=target.steps.filter{$0.status == .received}
        let firstGroup=received.first?.parallelGroupId
        let isFirstRound = received.count == 1 || (received.count > 1 && firstGroup != nil && received.allSatisfy{$0.parallelGroupId == firstGroup})
        guard isFirstRound,let first=received.first else{return}
        let rawPrompt=first.plan.clean
        let rawReply=String(first.output.prefix(400))
        let cleaned=Self.smartCleanTitle(prompt:rawPrompt,reply:rawReply)
        if !cleaned.isEmpty,target.title != cleaned,target.title.count>20 || target.title.lowercased().hasPrefix("hi") || target.title.hasPrefix("你好") || target.title.hasPrefix("请问") || target.title.hasPrefix("帮我") || target.title.isEmpty {
            if let updated=mutateJob(jobId,{t in
                guard t.titleManual != true else{return}
                t.title=cleaned
                t.updated=Date()
            }) {
                scheduleMetaCheckpoint(updated)
            }
        }
        guard aiAutoTitleEnabled,
              Bundle.main.bundleIdentifier == "org.nixia.harness.public",
              pet.m.guardReason(.deepseek) == nil else{return}
        let snippet="用户：\(String(rawPrompt.prefix(400)))\n回复摘要：\(rawReply)"
        let p=pet.process("agent-host"),out=Pipe(),input=Pipe()
        let req=HostRequest(dsTokens:String(pet.m.limits.dsTokens),codexFloor:String(pet.m.limits.codex),action:"title",kind:"deepseek",model:"",reviewer:"",effort:"off",text:snippet)
        p.standardInput=input;p.standardOutput=out
        do{try p.run()}catch{return}
        DispatchQueue.global(qos:.utility).async{
            let data=Self.readAuxiliaryResponse(p,input:input,output:out,request:req,timeout:12)
            var smartTitle=""
            var titleUsage:InputUsage?
            for line in data.split(separator:10) {
                if let evt=try? JSONDecoder().decode(HostEvent.self,from:line),evt.done==true {
                    if let t=evt.text,!t.isEmpty {smartTitle=t}
                    if let u=evt.usage {titleUsage=u}
                }
            }
            let finalTitle=smartTitle.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !finalTitle.isEmpty || titleUsage != nil else{return}
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                if self.active?.id==jobId {
                    self.worker?.recordAuxUsage(titleUsage,for:jobId)
                    return
                }
                if let titleUsage {self.recordAuxUsage(titleUsage,for:jobId)}
                guard !finalTitle.isEmpty,
                      let current=(self.job.id == jobId ? self.job : self.jobs.first(where:{$0.id==jobId})),
                      current.titleManual != true else{return}
                if let updated=self.mutateJob(jobId,{t in
                    guard t.titleManual != true else{return}
                    t.title=String(finalTitle.prefix(24))
                    t.updated=Date()
                }) {
                    self.scheduleMetaCheckpoint(updated)
                }
            }
        }
    }

    // MARK: - 按模型上下文比例自动/手动压缩
    static func modelContextLimit(for runner:Runner,model:String,reportedWindow:Int?)->Int {
        if let w=reportedWindow,w>=8000 {return w}
        switch runner {
        case .deepseek,.dsh:return 64_000
        case .codex:return 200_000
        case .acp,.brain,.agy:return 1_000_000
        }
    }

    func contextBudgetInfo(for target:Job?=nil)->ContextBudgetInfo {
        let j=target ?? job
        let runner=j.id == job.id ? outgoing.runner : j.draft.runner
        let model=j.id == job.id ? outgoing.model : j.draft.model
        let isCurrent = (target == nil)
        let activeScope = j.id == job.id ? nativeScope : nil
        let mem=isCurrent ? memoryRef : nil
        let cacheKey:String? = isCurrent
            ? "\(jobMutationTick)|\(runner.rawValue)|\(model)|\(activeScope?.epoch.uuidString ?? "")|\(activeScope?.model ?? "")|\(effectiveWorkspacePath ?? "")|\(effectiveWorkspaceMode)|\(effectiveFullNative ? 1:0)|\(compactThresholdRatio)|\(mem?.label ?? "")|\(mem?.preview.utf8.count ?? 0)"
            : nil
        if let cacheKey,let cached=cachedContextBudget,cached.key==cacheKey {
            return cached.value
        }
        let reportedWin=j.steps.reversed().compactMap{s -> Int? in
            s.plan.runner == runner && s.plan.model == model && s.nativeScope == activeScope ? s.usage?.contextWindow : nil
        }.first
        let modelLimit=Self.modelContextLimit(for:runner,model:model,reportedWindow:reportedWin)
        let lastCompactIdx=j.steps.lastIndex(where:{$0.isCompaction == true})
        let tailSteps:ArraySlice<RelayStep>=lastCompactIdx.map{j.steps[$0...]} ?? j.steps[...]
        let uncompactedCount=tailSteps.filter{s in
            s.isCompaction != true &&
            (s.status == .received || s.status == .manual || s.status == .note || s.status == .paused) &&
            !s.output.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }.count
        let isNative=(j.id == job.id && activeScope != nil)
        let nonNativeCap:Int = {
            switch runner {
            case .deepseek,.dsh:return 32_000
            case .codex:return 48_000
            case .acp,.brain,.agy:return 64_000
            }
        }()
        let effectiveLimit=isNative ? modelLimit : min(modelLimit,nonNativeCap)
        var used=0
        if isNative {
            if let latestNative=tailSteps.reversed().first(where:{$0.plan.runner == runner && $0.nativeScope == activeScope && $0.usage != nil}),let u=latestNative.usage {
                used=max(0,u.input+(u.output ?? 0))
            }
        } else {
            for s in tailSteps {
                if s.isCompaction == true {
                    used+=Self.estimateTokens(s.output)
                } else if s.status == .received || s.status == .manual || s.status == .note || s.status == .paused {
                    used+=Self.estimateTokens(s.plan.text)+Self.estimateTokens(s.output)
                }
            }
            if j.id == job.id,let mem=memoryRef {
                used+=Self.estimateTokens(mem.preview)
            }
        }
        let ratio=effectiveLimit>0 ? min(1.0,Double(used)/Double(effectiveLimit)) : 0
        let needs=ratio>=compactThresholdRatio && uncompactedCount>=3
        let info=ContextBudgetInfo(
            usedTokens:used,
            effectiveLimit:effectiveLimit,
            modelLimit:modelLimit,
            isNative:isNative,
            ratio:ratio,
            threshold:compactThresholdRatio,
            uncompactedCount:uncompactedCount,
            needsCompaction:needs
        )
        if let cacheKey {
            cachedContextBudget=(key:cacheKey,value:info)
        }
        return info
    }

    func latestTelemetry(for target:Job?=nil)->(tps:Double?,cachePct:Int?,elapsedSec:Double?,outputTokens:Int,cacheTokens:Int,inputTokens:Int) {
        let j=target ?? job
        guard let last=j.steps.reversed().first(where:{$0.status == .received && $0.usage != nil}),let u=last.usage else{
            return (nil,nil,nil,0,0,0)
        }
        let outTok=u.output ?? 0
        let sec=last.elapsedMs.flatMap{$0>=300 ? Double($0)/1000.0 : nil}
        let tps=(sec != nil && outTok>0) ? (Double(outTok)/sec!) : nil
        let cachePct=u.input>0 ? Int(round(Double(min(u.cached,u.input))/Double(u.input)*100)) : nil
        return (tps,cachePct,sec,outTok,u.cached,u.input)
    }

    static func localCompactSummary(steps:[RelayStep])->String {
        let goals=steps.prefix(3).compactMap{s -> String? in
            let q=s.plan.clean.replacingOccurrences(of:"\n",with:" ")
            return q.isEmpty ? nil : String(q.prefix(80))
        }
        var facts:[String]=[]
        for (i,s) in steps.suffix(6).enumerated() {
            let line=s.output.split(whereSeparator:{$0.isNewline}).map{String($0.trimmingCharacters(in:.whitespaces))}.first(where:{!$0.isEmpty}) ?? ""
            if !line.isEmpty {facts.append("- [\(s.speakerTitle) #\(i+1)] \(String(line.prefix(120)))")}
        }
        var files:[String]=[]
        var seenFiles=Set<String>()
        for f in steps.flatMap({$0.filesRead ?? []}) {
            if seenFiles.insert(f).inserted {files.append(f)}
            if files.count>=12 {break}
        }
        var caveats:[String]=[]
        for s in steps {
            for tr in (s.toolTraces ?? []) where tr.status=="failed" {
                let desc=(tr.detail ?? tr.title)+"："+String((tr.output ?? "执行失败").prefix(80))
                caveats.append("- "+desc)
                if caveats.count>=6 {break}
            }
            if s.status == .failed || s.status == .paused || s.verdict == "hold" {
                let note=s.note.isEmpty ? s.status.label : s.note
                caveats.append("- [\(s.speakerTitle)] \(String(note.prefix(80)))")
            }
            if caveats.count>=6 {break}
        }
        var nextTodos:[String]=[]
        if let last=steps.last {
            if last.status == .failed || last.status == .stopped || last.status == .interrupted {
                nextTodos.append("- 复核并重试「\(last.speakerTitle)」未完成步骤：\(String(last.plan.clean.prefix(60)))")
            } else if last.status == .paused {
                nextTodos.append("- 确认暂停阶段内容后继续放行后续协作步骤")
            } else if last.verdict == "hold" {
                nextTodos.append("- 根据审阅异议决策下一步实现方案")
            }
        }
        let sections=[
            "【目标】\n"+(goals.isEmpty ? "无" : goals.joined(separator:"；")),
            "【已确认事实与结论】\n"+(facts.isEmpty ? "无" : facts.joined(separator:"\n")),
            "【已改文件与验证结果】\n"+(files.isEmpty ? "无" : files.joined(separator:"、")),
            "【踩坑与约束】\n"+(caveats.isEmpty ? "无" : caveats.joined(separator:"\n")),
            "【下一步待办】\n"+(nextTodos.isEmpty ? "无" : nextTodos.joined(separator:"\n"))
        ]
        let joined=sections.joined(separator:"\n\n")
        return String(joined.prefix(2600))
    }

    // Usage is cumulative. A final frame supersedes progress, never adds to it.
    static func compactResponse(_ data:Data)->(text:String?,usage:InputUsage?){
        var text:String?
        var usage:InputUsage?
        for line in data.split(separator:10) {
            guard let event=try? JSONDecoder().decode(HostEvent.self,from:line) else{continue}
            if let u=event.usage {usage=u}
            if event.done==true,let t=event.text,!t.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {text=t}
        }
        return (text,usage)
    }

    func compactConversation(manual:Bool,allowLLM:Bool = (Bundle.main.bundleIdentifier == "org.nixia.harness.public")){
        let targetId=job.id
        guard editable,!compactingJobIds.contains(targetId) else{return}
        let lastCompactIdx=job.steps.lastIndex(where:{$0.isCompaction == true})
        let startIdx=lastCompactIdx ?? 0
        let eligible=job.steps[startIdx...].filter{s in
            (s.status == .received || s.status == .manual || s.status == .note || s.status == .paused) &&
            !s.output.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }
        let nonCompactCount=eligible.filter{$0.isCompaction != true}.count
        let minRequired=manual ? 2 : 3
        guard nonCompactCount>=minRequired else{
            if manual {banner="至少需要 \(minRequired) 条有效对话步骤后再压缩。"}
            return
        }
        let budget=contextBudgetInfo()
        let keepLast:RelayStep? = nonCompactCount>=4 ? eligible.last(where:{$0.isCompaction != true}) : nil
        let toSummarize=eligible.filter{$0.id != keepLast?.id}
        let summaryCount=toSummarize.filter{$0.isCompaction != true}.count
        guard !toSummarize.isEmpty else{return}
        let nativeRunnerToRotate:String? = (nativeScope != nil) ? outgoing.runner.rawValue : nil

        let sourceSteps=job.steps
        let sourceEpochs=job.nativeEpochs
        let sourceRunner=job.draft.runner
        let sourceMode=effectiveWorkspaceMode
        let sourcePath=effectiveWorkspacePath
        let commitSummary:(String,InputUsage?,Bool)->Void={ [weak self] summaryText,compactUsage,remoteFallback in
            guard let self else{return}
            self.compactingJobIds.remove(targetId)
            guard var current=(self.job.id == targetId ? self.job : self.jobs.first(where:{$0.id==targetId})),
                  !self.isJobBusy(targetId),current.queuedAt==nil,self.active?.id != targetId,
                  !current.finished,current.steps==sourceSteps,current.nativeEpochs==sourceEpochs,
                  current.draft.runner==sourceRunner,current.resolvedWorkspaceMode==sourceMode,current.workspacePath==sourcePath else{
                if let cu=compactUsage {self.recordAuxUsage(cu,for:targetId)}
                if self.job.id==targetId {self.banner="任务已变化，未套用旧摘要。"}
                return
            }
            if let cu=compactUsage,cu.input>0 || (cu.output ?? 0)>0 {
                current.auxUsage=Self.mergeUsage(current.auxUsage,cu)
            }
            let pct=Int(round(budget.ratio*100))
            let label=manual
                ? "手动压缩上下文（已汇总 \(summaryCount) 步）"
                : "自动压缩上下文（占比 \(pct)%，已汇总 \(summaryCount) 步）"
            var noteStep=RelayStep(plan:Plan(runner:current.draft.runner,text:label))
            noteStep.status = .note
            noteStep.isCompaction=true
            noteStep.output=summaryText.trimmingCharacters(in:.whitespacesAndNewlines)
            noteStep.note="完整历史仍保留在上方时间轴；后续对话默认从本摘要继续"
            if remoteFallback {
                noteStep.note += compactUsage==nil ? " · 已使用本地摘要，远端未返回用量，费用未知。" : " · 已使用本地摘要，已记录远端用量。"
            }
            if let kept=keepLast,let ki=current.steps.firstIndex(where:{$0.id==kept.id}) {
                current.steps.insert(noteStep,at:ki)
            } else {
                current.steps.append(noteStep)
            }
            if let runnerRaw=nativeRunnerToRotate {
                var epochs=current.nativeEpochs ?? [:]
                epochs[runnerRaw]=UUID()
                current.nativeEpochs=epochs
            }
            current.updated=Date()
            guard self.persist(current) else{return}
            if self.job.id == targetId {
                var nextIds:Set<UUID>=[noteStep.id]
                if let kept=keepLast {nextIds.insert(kept.id)}
                self.selectedContextIds=nextIds
                self.autoSelection=(self.nativeScope != nil) ? []:nextIds
                self.contextClearedManually=false
                self.shown=noteStep.id
                self.banner=manual ? "已压缩前序 \(summaryCount) 步为上下文摘要。":"上下文达到 \(pct)%，已自动压缩前序 \(summaryCount) 步。"
            }
        }

        let fallback=Self.localCompactSummary(steps:toSummarize)
        guard allowLLM,pet.m.guardReason(.deepseek) == nil else{
            commitSummary(fallback,nil,false)
            return
        }
        compactingJobIds.insert(targetId)
        if job.id == targetId {banner="正在压缩前序上下文…"}
        let rawBlocks:[(idx:Int,isCompact:Bool,text:String)]=toSummarize.enumerated().map{i,s in
            let header=s.isCompaction == true ? "[前序摘要]" : "[\(s.speakerTitle)] 提问：\(String(s.plan.clean.prefix(600)))"
            let body=String(s.output.prefix(2400))
            return (i,s.isCompaction == true,"\(header)\n回答：\(body)")
        }
        var budgetLeft=32000
        var compactUsed=0
        var keptBlocks:[(idx:Int,text:String)]=[]
        for b in rawBlocks where b.isCompact {
            let cap=min(4000-compactUsed,budgetLeft)
            guard cap>80 else{continue}
            let clipped=String(b.text.prefix(cap))
            compactUsed+=clipped.count
            budgetLeft-=clipped.count
            keptBlocks.append((b.idx,clipped))
        }
        for b in rawBlocks.reversed() where !b.isCompact {
            guard budgetLeft>80 else{break}
            let clipped=String(b.text.prefix(budgetLeft))
            budgetLeft-=clipped.count
            keptBlocks.append((b.idx,clipped))
        }
        keptBlocks.sort{$0.idx<$1.idx}
        let transcript=keptBlocks.map(\.text).joined(separator:"\n\n---\n\n")
        let p=pet.process("agent-host"),out=Pipe(),input=Pipe()
        let req=HostRequest(dsTokens:String(pet.m.limits.dsTokens),codexFloor:String(pet.m.limits.codex),action:"compact",kind:"deepseek",model:"",reviewer:"",effort:"off",text:transcript)
        p.standardInput=input;p.standardOutput=out
        do{try p.run()}catch{
            commitSummary(fallback,nil,false)
            return
        }
        DispatchQueue.global(qos:.utility).async{
            let data=Self.readAuxiliaryResponse(p,input:input,output:out,request:req,timeout:25)
            let response=Self.compactResponse(data)
            DispatchQueue.main.async{
                commitSummary(response.text ?? fallback,response.usage,response.text==nil)
            }
        }
    }
}
