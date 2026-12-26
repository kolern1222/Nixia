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
            do{try input.fileHandleForWriting.write(contentsOf:JSONEncoder().encode(req))}catch{}
            try? input.fileHandleForWriting.close()
            let deadline=DispatchWorkItem{if p.isRunning {p.terminate()}}
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+12,execute:deadline)
            let data=out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            deadline.cancel()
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
            do{try input.fileHandleForWriting.write(contentsOf:JSONEncoder().encode(req))}catch{}
            try? input.fileHandleForWriting.close()
            let deadline=DispatchWorkItem{if p.isRunning {p.terminate()}}
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+25,execute:deadline)
            let data=out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            deadline.cancel()
            let response=Self.compactResponse(data)
            DispatchQueue.main.async{
                commitSummary(response.text ?? fallback,response.usage,response.text==nil)
            }
        }
    }
    func stepIndex(_ id:UUID)->Int {
        (job.steps.firstIndex{$0.id==id} ?? -1) + 1
    }

    struct TimelineSlot:Identifiable {
        let id:UUID
        let steps:[RelayStep]
        let branchGroupId:UUID?
        let variants:[RelayStep]
    }

    func branchVariants(for step:RelayStep)->[RelayStep] {
        guard let bg=step.branchGroupId else{return []}
        return job.steps.filter{$0.branchGroupId == bg}
    }

    var timelineSlots:[TimelineSlot] {
        if let cached=cachedTimelineSlots,cached.tick==jobMutationTick,cached.branches==activeBranch {
            return cached.slots
        }
        var parallelBuckets:[UUID:[RelayStep]]=[:]
        var branchBuckets:[UUID:[RelayStep]]=[:]
        for s in job.steps {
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
        cachedTimelineSlots=(tick:jobMutationTick,branches:activeBranch,slots:result)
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
                lastWrite=Date()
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
            lastWrite=Date()
            return true
        }catch{
            if finishing,let changedSteps {unsavedResults[value.id,default:[]].formUnion(changedSteps)}
            else {fault="写入失败。请保留窗口并重试保存。"}
            return false
        }
    }
    func scheduleMetaCheckpoint(_ snapshot:Job){
        guard let store,!failure else{return}
        lastWrite=Date()
        checkpointQueue.async{
            try? store.writeJobMeta(snapshot)
        }
    }
    func scheduleStepCheckpoint(_ items:[(ord:Int,step:RelayStep)],jobId:UUID,updated:Date){
        guard let store,!failure,!items.isEmpty else{return}
        lastWrite=Date()
        checkpointQueue.async{
            try? store.writeSteps(items,jobId:jobId,updated:updated)
        }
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
