import AppKit
import ImageIO
import SwiftUI

struct WorkspaceFileEntry:Identifiable,Equatable {
    var id:String {url.path}
    let url:URL
    let rel:String
    let lowerRel:String
    var relPath:String {rel}
    var fullPath:String {url.path}
    var lowerName:String {url.lastPathComponent.lowercased()}
}

struct AttachedFile:Identifiable,Equatable {
    let id=UUID()
    let path:String
    let fullPath:String
    let content:String
    let bytes:Int
    var sizeText:String {
        bytes>=1024 ? String(format:"%.1f KB",Double(bytes)/1024) : "\(bytes) B"
    }
}

struct AttachedImage:Identifiable,Equatable {
    let id=UUID()
    let name:String
    let path:String
    let mimeType:String
    let bytes:Int
    let thumbnail:NSImage?
    var sizeText:String {
        bytes>=1024 ? String(format:"%.1f KB",Double(bytes)/1024) : "\(bytes) B"
    }
    static func == (lhs:AttachedImage,rhs:AttachedImage)->Bool {
        lhs.id == rhs.id && lhs.path == rhs.path && lhs.bytes == rhs.bytes
    }
}

struct ImageItemPayload:Encodable {
    var path:String
    var mimeType:String
    var name:String
}

struct ProjectRuleFile:Identifiable,Equatable {
    var id:String {path}
    let name:String
    let path:String
    let content:String
    let bytes:Int
}

struct ParallelPeer:Identifiable,Equatable {
    var id=UUID()
    var runner:Runner = .acp
    var model=""
    var effort=""
}

final class LiveStepBuffer:ObservableObject {
    @Published var text:String
    @Published var stageOutputs:[String:String]
    init(text:String="",stageOutputs:[String:String]=[:]){
        self.text=text
        self.stageOutputs=stageOutputs
    }
}

final class QueueLiveBuffer:ObservableObject {
    @Published var phase=""
    @Published var output=""
    @Published var stages:[StageTrace]=[]
}

struct TaskUsageSummary:Equatable {
    var totalInput=0
    var totalCached=0
    var totalOutput=0
    var totalTokens=0
    var estimatedSteps=0
    var deepseekInput=0
    var deepseekCached=0
    var deepseekOutput=0
    var deepseekCostCNY:Double=0
    var codexTokens=0
    var agyTokens=0
    var dshTokens=0
    var cacheHitRate:Double? {
        guard totalInput>0,totalCached>0 else{return nil}
        return min(1.0,Double(totalCached)/Double(totalInput))
    }
}

struct ContextBudgetInfo:Equatable {
    let usedTokens:Int
    let effectiveLimit:Int
    let modelLimit:Int
    let isNative:Bool
    let ratio:Double
    let threshold:Double
    let uncompactedCount:Int
    let needsCompaction:Bool
}

struct FileReadEvent:Decodable {
    var path:String
    var bytes:Int?
}

struct StageEvent:Decodable {
    var id:String
    var index:Int?
    var total:Int?
    var title:String?
    var role:String?
    var model:String?
    var effort:String?
    var status:String?
    var startedAt:Double?
    var endedAt:Double?
    var elapsedMs:Int?
    var inputChars:Int?
    var inputPreview:String?
    var refs:[String]?
    var output:String?
    var verdict:String?
    var error:String?
}

struct HostEvent:Decodable {
    var nativeSession:NativeSession?
    var usage:InputUsage?
    var phase:String?
    var delta:String?
    var stageId:String?
    var stage:StageEvent?
    var fileRead:FileReadEvent?
    var filesRead:[String]?
    var toolEvent:ToolTrace?
    var toolTraces:[ToolTrace]?
    var payloadPreview:String?
    var inputChars:Int?
    var error:String?
    var elapsedMs:Int?
    var packet:String?
    var verdict:String?
    var executed:Bool?
    var verifyVerdict:String?
    var verifyIssues:[String]?
    var paused:Bool?
    var pausedAfterStage:Int?
    var stageCriteria:String?
    var stageProposal:String?
    var stages:[StageTrace]?
    var model:String?
    var models:[Choice]?
    var done:Bool?
    var text:String?
}

struct ResumePayload:Encodable {
    var afterStage:Int
    var criteria:String?
    var proposal:String?
    var packet:String?
    var stages:[StageTrace]?
    var reviseFeedback:String?=nil
}

struct ContextItemPayload:Encodable {
    var speaker:String
    var label:String
    var text:String
    var isMemory:Bool?
}

struct FileItemPayload:Encodable {
    var path:String
    var content:String
}

struct HostRequest:Encodable {
    var dsTokens:String
    var codexFloor:String
    var action:String
    var kind:String
    var model:String
    var reviewer:String
    var lead:String?
    var leadEffort:String?=nil
    var autoExecute:Bool?
    var verifyDelivery:Bool?=nil
    var preSnapshotRef:String?=nil
    var effort:String
    var text:String
    var context:[ContextItemPayload]?
    var files:[FileItemPayload]?
    var images:[ImageItemPayload]?
    var workspacePath:String?
    var allowWorkspaceRead:Bool?
    var workspaceMode:String?
    var fullNative:Bool?=nil
    var vmRelaxed:Bool?=nil
    var stopAfterStage:Int?
    var resume:ResumePayload?
    var native:Bool?
    var priorSession:NativeSession?
    var bypassQuota:Bool?=nil
}

private let elementSlugRegex = try! NSRegularExpression(pattern:"^gemini-(?:\\d+(?:\\.\\d+)?-)?(?:helium|neon)$",options:[.caseInsensitive])

func isElementSlug(_ s:String)->Bool {
    let range=NSRange(s.utf16.startIndex..<s.utf16.endIndex,in:s)
    return elementSlugRegex.firstMatch(in:s,options:[],range:range) != nil
}

func isSensitivePath(_ nameOrRel:String)->Bool {
    FileLinkResolver.isSensitive(nameOrRel)
}

final class Coordinator:ObservableObject {
    @Published var jobs:[Job]=[]
    private(set) var jobMutationTick:UInt64=0
    var cachedTaskUsage:(tick:UInt64,value:TaskUsageSummary)?
    var cachedContextBudget:(key:String,value:ContextBudgetInfo)?
    var cachedTimelineSlots:(tick:UInt64,branches:[UUID:UUID],slots:[TimelineSlot])?
    @Published var job=Job() {
        didSet {jobMutationTick &+= 1}
    }
    @Published var draft=Plan() {
        didSet {
            if draft.text != oldValue.text,address != nil,keepConversation,nativeScope == nil,
               selectedContextIds.isEmpty,!contextClearedManually,draft.mailID == nil,!availableContextSteps.isEmpty {
                syncAutoContext()
            }
        }
    }
    @Published var banner=""
    @Published var phase=""
    @Published var shown:UUID?
    @Published var busy=false
    @Published private(set) var activeJobIds:Set<UUID>=[]
    @Published var catalogs:[Runner:[Choice]]=[.deepseek:[.flash]]
    @Published private var storageFault=""
    // Completed replies already live in jobs. Retain only the IDs still owed to SQLite.
    @Published var unsavedResults:[UUID:Set<UUID>]=[:]
    var fault:String {
        get {unsavedResults.isEmpty ? storageFault : "有 \(unsavedResults.count) 个任务的结果尚未保存，请勿退出。"}
        set {storageFault=newValue}
    }
    @Published var cached:Set<Runner>=[]
    // Harness 对话上下文、附件、分叉与并行状态
    @Published var keepConversation=true {
        didSet {
            if keepConversation {contextClearedManually=false;syncAutoContext()}
        }
    }
    @Published var selectedContextIds:Set<UUID>=[]
    var autoSelection=Set<UUID>()
    var contextClearedManually=false
    @Published var includeSideExcerpt=true
    // Keep pending attachments local to their task for this app session.
    var parkedAttachments:[UUID:([AttachedFile],[AttachedImage])]=[:]
    var hasPendingAttachments:Bool {!attachedFiles.isEmpty || !attachedImages.isEmpty}
    func swapAttachments(to target:UUID){
        if job.id==target {return}
        if saved && hasPendingAttachments {parkedAttachments[job.id]=(attachedFiles,attachedImages)}
        let pending=parkedAttachments.removeValue(forKey:target)
        attachedFiles=pending?.0 ?? []
        attachedImages=pending?.1 ?? []
    }
    @Published var attachedFiles:[AttachedFile]=[]
    @Published var attachedImages:[AttachedImage]=[]
    @Published var detectedRuleFiles:[ProjectRuleFile]=[]
    @Published var includeProjectRules=true
    @Published var autoRenameEnabled:Bool = defaults.object(forKey:"autoRenameEnabled") as? Bool ?? true {
        didSet {defaults.set(autoRenameEnabled,forKey:"autoRenameEnabled")}
    }
    @Published var autoCompactEnabled:Bool = defaults.object(forKey:"autoCompactEnabled") as? Bool ?? false {
        didSet {defaults.set(autoCompactEnabled,forKey:"autoCompactEnabled")}
    }
    @Published var compactThresholdRatio:Double = max(0.40,min(0.95,defaults.object(forKey:"compactThresholdRatio") as? Double ?? 0.75)) {
        didSet {
            let clamped=max(0.40,min(0.95,compactThresholdRatio))
            if clamped != compactThresholdRatio {compactThresholdRatio=clamped;return}
            defaults.set(clamped,forKey:"compactThresholdRatio")
        }
    }
    @Published var parallelWorktreeIsolation:Bool = defaults.object(forKey:"parallelWorktreeIsolation") as? Bool ?? true {
        didSet {defaults.set(parallelWorktreeIsolation,forKey:"parallelWorktreeIsolation")}
    }
    @Published var defaultFullNative:Bool = defaults.object(forKey:"defaultFullNative") as? Bool ?? false {
        didSet {defaults.set(defaultFullNative,forKey:"defaultFullNative")}
    }
    @Published var aiAutoTitleEnabled:Bool = defaults.object(forKey:"aiAutoTitleEnabled") as? Bool ?? false {
        didSet {defaults.set(aiAutoTitleEnabled,forKey:"aiAutoTitleEnabled")}
    }
    @Published var vmRelaxedMode:Bool = defaults.object(forKey:"vmRelaxedMode") as? Bool ?? false {
        didSet {
            defaults.set(vmRelaxedMode,forKey:"vmRelaxedMode")
            workspaceCache=nil
            if vmRelaxedMode && !defaultFullNative {defaultFullNative=true}
        }
    }

    func isBlockedPath(_ path:String)->Bool {
        vmRelaxedMode ? FileLinkResolver.isCoreProtected(path) : isSensitivePath(path)
    }
    @Published var applyingWorktreeStepId:UUID?=nil
    @Published var preparingGit=false
    @Published var effectiveGitRoot:String?=nil
    @Published var compactingJobIds:Set<UUID>=[]
    @Published var rollingBack=false
    var preResumeUsage:[UUID:InputUsage]=[:]
    @Published var activeBranch:[UUID:UUID]=[:]
    @Published var activeStartedAt:Date?
    static let maxParallelModels=4
    @Published var parallelMode=false
    @Published var parallelPeers:[ParallelPeer]=[ParallelPeer(runner:.acp)]
    var secondRunner:Runner {
        get {parallelPeers.first?.runner ?? .acp}
        set {ensureFirstPeer();parallelPeers[0].runner=newValue}
    }
    var secondModel:String {
        get {parallelPeers.first?.model ?? ""}
        set {ensureFirstPeer();parallelPeers[0].model=newValue}
    }
    var secondEffort:String {
        get {parallelPeers.first?.effort ?? ""}
        set {ensureFirstPeer();parallelPeers[0].effort=newValue}
    }
    private func ensureFirstPeer(){
        if parallelPeers.isEmpty {parallelPeers=[ParallelPeer(runner:.acp)]}
    }
    var parallelModelCount:Int {1+max(1,parallelPeers.count)}
    func addParallelPeer(){
        guard parallelPeers.count < Self.maxParallelModels - 1 else{return}
        let used=Set([draft.runner]+parallelPeers.map(\.runner))
        let preferred:[Runner]=[.codex,.acp,.deepseek,.dsh]
        let pick=preferred.first{!used.contains($0)} ?? .deepseek
        parallelPeers.append(ParallelPeer(runner:pick))
    }
    func removeParallelPeer(_ id:UUID){
        guard parallelPeers.count>1 else{return}
        parallelPeers.removeAll{$0.id==id}
    }
    func updateParallelPeer(_ id:UUID,runner:Runner?=nil,model:String?=nil,effort:String?=nil){
        guard let idx=parallelPeers.firstIndex(where:{$0.id==id}) else{return}
        if let r=runner {
            parallelPeers[idx].runner=r
            parallelPeers[idx].model=""
            parallelPeers[idx].effort=""
        }
        if let m=model {
            parallelPeers[idx].model=m
            if effort==nil {parallelPeers[idx].effort=""}
        }
        if let e=effort {parallelPeers[idx].effort=e}
    }
    var onTurboStepCompleted:(()->Void)?
    // 后台队列实时遥测状态（独立发布缓冲，避免 8.3 Hz 触发整个 Coordinator 重绘）
    let queueLive=QueueLiveBuffer()
    var activePhase:String {
        get {queueLive.phase}
        set {if queueLive.phase != newValue {queueLive.phase=newValue}}
    }
    var activeOutput:String {
        get {queueLive.output}
        set {if queueLive.output != newValue {queueLive.output=newValue}}
    }
    var activeStages:[StageTrace] {
        get {queueLive.stages}
        set {if queueLive.stages != newValue {queueLive.stages=newValue}}
    }
    @Published var activeQueueStarted:Date?
    @Published var observingQueue=false

    var manual:[Runner:Double]=[:]
    var scanTicket:UUID?
    var scanProcess:Process?
    var scanStartedAt:Date?
    @Published var stoppingSteps=Set<UUID>()
    var stoppingScan=false
    var runningProcs:[UUID:Process]=[:]
    var runningTickets:[UUID:UUID]=[:]
    var runningRunners:[UUID:Runner]=[:]
    var runningJobIds:[UUID:UUID]=[:]
    var jobPhases:[UUID:String]=[:]
    var jobStartedAt:[UUID:Date]=[:]
    var jobLastWrite:[UUID:Date]=[:]
    var liveBuffers:[UUID:LiveStepBuffer]=[:]

    func activeLiveBuffer(for stepId:UUID)->LiveStepBuffer? {liveBuffers[stepId]}

    func isJobBusy(_ id:UUID)->Bool {activeJobIds.contains(id)}
    func canStopStep(_ id:UUID)->Bool {
        runningJobIds[id]==job.id && runningRunners[id] != .agy && !stoppingSteps.contains(id)
    }
    var canStopCurrent:Bool {
        scanning ? !stoppingScan : runningJobIds.keys.contains(where:canStopStep)
    }
    var anyBusy:Bool {scanning || !runningTickets.isEmpty}

    func refreshBusyState(){
        let activeIds=Set(runningJobIds.values)
        if activeJobIds != activeIds {activeJobIds=activeIds}
        let currentBusy=scanning || activeIds.contains(job.id)
        if busy != currentBusy {busy=currentBusy}
        if !scanning {phase=jobPhases[job.id] ?? ""}
        activeStartedAt=scanning ? scanStartedAt : jobStartedAt[job.id]
        if returned==nil {pet.m.relayBusy=anyBusy || worker != nil || gitMutationBusy}
    }

    @discardableResult
    func mutateJob(_ jobId:UUID,_ body:(inout Job)->Void)->Job? {
        if job.id == jobId {
            body(&job)
            if let idx=jobs.firstIndex(where:{$0.id==jobId}) {jobs[idx]=job}
            return job
        }
        guard let idx=jobs.firstIndex(where:{$0.id==jobId}) else{return nil}
        body(&jobs[idx])
        return jobs[idx]
    }

    func syncCatalog(_ info:Info){
        guard !scanning,let shared=info["catalog"] as? Info else{return}
        for runner in [Runner.codex,.acp,.deepseek] {
            guard let item=shared[runner.rawValue] as? Info,
                  let rows=item["models"] as? [Info],
                  let stamp=(item["updated"] as? NSNumber)?.doubleValue,
                  stamp >= (manual[runner] ?? 0),
                  let raw=try? JSONSerialization.data(withJSONObject:rows),
                  let parsed=try? JSONDecoder().decode([Choice].self,from:raw),!parsed.isEmpty else{continue}
            let rowsToUse = runner == .deepseek ? [Choice.flash]:parsed
            if catalogs[runner] != rowsToUse{catalogs[runner]=rowsToUse}
            let stale=item["stale"] as? Bool ?? true
            if stale != cached.contains(runner){if stale{cached.insert(runner)}else{cached.remove(runner)}}
        }
    }
    @Published var automatic=false
    @Published var active:Job?
    @Published var queueNote=""
    @Published var resumeOnQuota=false
    var worker:Coordinator?
    var returned:((Job,Bool)->Void)?
    var onProgress:((String,String,[StageTrace])->Void)?
    init(storage:Ledger){store=storage}
    init(folder:URL=Ledger.folder){
        do{
            let db=try Ledger(folder:folder)
            spaces=try db.spaces()
            jobs=try db.restore()
            unsavedResults=db.pendingOnLoad
            if db.skippedRecovery>0 {banner="有 \(db.skippedRecovery) 条恢复记录不匹配或已损坏，已保留原文件，未覆盖历史。"}
            store=db
        }catch{fault="本地任务库无法读取。已暂停写入和发送。"}
        refreshProjectRules()
        refreshEffectiveGitRoot()
        if store != nil {
            let activeWTs=Set(jobs.flatMap(\.steps).compactMap{s in
                (s.worktreeCleaned != true) ? s.worktreePath : nil
            })
            DispatchQueue.global(qos:.utility).async{
                Self.pruneStaleWorktrees(activePaths:activeWTs)
            }
        }
    }
    var store:Ledger?
    let checkpointQueue=DispatchQueue(label:"nixia.ledger.checkpoint",qos:.utility)
    var lastWrite=Date.distantPast
    var scanning=false
    var failure=false
    struct WorkspaceScanCache {
        let root:String
        let builtAt:Date
        let entries:[WorkspaceFileEntry]
        let truncated:Bool
    }
    var workspaceCache:WorkspaceScanCache?
    var workspaceScanTicket:UUID?
    var quickScanInFlightRoot:String?
    @Published var workspaceCacheVersion:Int=0
    var stepStartedAt:[UUID:Date]=[:]

    var step:RelayStep?{job.steps.first{$0.id==shown} ?? job.steps.last}
    var dirty:Bool{draft != job.draft}
    var saved:Bool{jobs.contains{$0.id==job.id}}
    var choices:[Choice]{catalogs[draft.runner] ?? []}
    func choices(for runner:Runner)->[Choice]{catalogs[runner] ?? []}
    var currentModel:Choice?{
        let id=draft.runner == .deepseek && draft.model.isEmpty ? Choice.flash.id:draft.model
        return choices.first{$0.id==id}
    }
    var gitMutationBusy:Bool {rollingBack || applyingWorktreeStepId != nil || preparingGit}
    var canMutateGit:Bool {unsavedResults.isEmpty && !gitMutationBusy && !anyBusy && worker==nil && !pet.m.pending}
    var queueRoot:String?
    var unboundTurboConflict:Bool {
        guard effectiveWorkspaceTurbo else{return false}
        let currentUnbound = effectiveWorkspacePath == nil
        func isUnboundTurbo(_ candidate:Job)->Bool {
            guard candidate.resolvedWorkspaceMode=="turbo" else{return false}
            if candidate.workspacePath != nil {return false}
            if candidate.independentDirectory != true,let parent=candidate.parentJobId,
               jobs.first(where:{$0.id==parent})?.workspacePath != nil {return false}
            return true
        }
        if currentUnbound {
            if let active,active.id != job.id,active.resolvedWorkspaceMode=="turbo" {return true}
            return jobs.contains { candidate in
                candidate.id != job.id && activeJobIds.contains(candidate.id) && candidate.resolvedWorkspaceMode=="turbo"
            }
        } else {
            if let active,active.id != job.id,isUnboundTurbo(active) {return true}
            return jobs.contains { candidate in
                candidate.id != job.id && activeJobIds.contains(candidate.id) && isUnboundTurbo(candidate)
            }
        }
    }
    var queueConflict:Bool {
        guard let active else{return false}
        if active.id==job.id {return true}
        guard active.resolvedWorkspaceMode=="turbo" || effectiveWorkspaceTurbo,
              let path=effectiveGitRoot ?? effectiveWorkspacePath,let other=queueRoot else{return false}
        return path==other || path.hasPrefix(other+"/") || other.hasPrefix(path+"/")
    }
    var executionAllowed:Bool {!compactingJobIds.contains(job.id) && !gitMutationBusy && !queueConflict && !unboundTurboConflict}
    var editable:Bool{!busy && !job.finished && store != nil}
    var isScan:Bool{busy && scanning}
    var rootJobs:[Job]{jobs.filter{$0.queuedAt==nil && $0.parentJobId==nil}}
    func sideChats(for parentId:UUID)->[Job]{jobs.filter{$0.queuedAt==nil && $0.parentJobId==parentId}}
    var parentJob:Job?{job.parentJobId.flatMap{pid in jobs.first{$0.id==pid}}}

    var effectiveWorkspacePath:String? {
        if let p=job.workspacePath,!p.isEmpty {return p}
        if job.independentDirectory != true,let p=parentJob?.workspacePath,!p.isEmpty {return p}
        return nil
    }
    var effectiveWorkspaceMode:String {
        if job.workspacePath != nil || job.workspaceMode != nil {return job.resolvedWorkspaceMode}
        if let p=parentJob {return p.resolvedWorkspaceMode}
        return job.resolvedWorkspaceMode
    }
    var effectiveWorkspaceRead:Bool {effectiveWorkspaceMode != "off"}
    var effectiveWorkspaceTurbo:Bool {effectiveWorkspaceMode == "turbo"}
    var effectiveFullNative:Bool {
        if let f=job.fullNative {return f}
        if let p=parentJob {return p.fullNativeEnabled}
        return false
    }
    var lastWorkspacePath:String? {defaults.string(forKey:"lastWorkspacePath")}
    var parallelUsesWorktree:Bool {
        sendingParallel && effectiveWorkspaceTurbo && parallelWorktreeIsolation && effectiveGitRoot != nil
    }
    func refreshEffectiveGitRoot(){
        guard let ws=effectiveWorkspacePath,!ws.isEmpty else{
            if effectiveGitRoot != nil {effectiveGitRoot=nil}
            return
        }
        let root=GitDiffHelper.findGitRoot(ws)
        if effectiveGitRoot != root {effectiveGitRoot=root}
    }
    var effectiveWorkspaceName:String {
        effectiveWorkspacePath.map{URL(fileURLWithPath:$0).lastPathComponent} ?? ""
    }

    var quotaReason:String?{
        let plan=outgoing
        if plan.runner == .brain {return brainGuard(plan.chain,startingAt:1)}
        return pet.m.guardReason(plan.runner)
    }
    var blockedByQuota:Bool{quotaReason != nil}
    var parallelUnsupportedReason:String?{
        guard parallelMode else{return nil}
        let runners=[draft.runner]+parallelPeers.map(\.runner)
        if runners.contains(where:{$0 == .brain || $0 == .agy}) {return "并行对比支持 DS API、DSH、Codex、AGY 接力"}
        return nil
    }
    var parallelQuotaOnlyReason:String?{
        guard parallelMode,parallelUnsupportedReason==nil else{return nil}
        let runners=[draft.runner]+parallelPeers.map(\.runner)
        var seen=Set<Runner>()
        for r in runners where seen.insert(r).inserted {
            if let reason=pet.m.guardReason(r) {return reason}
        }
        return nil
    }
    var parallelQuotaReason:String?{parallelUnsupportedReason ?? parallelQuotaOnlyReason}
    var canSubmitParallelIgnoringQuota:Bool {
        draft.mailID==nil && address==nil && executionAllowed && editable && draft.valid && !invalidSelection && !parallelPeers.isEmpty && parallelPeers.allSatisfy{!invalidModel($0.runner,$0.model,$0.effort)} && parallelUnsupportedReason==nil && !pet.m.pending && fault.isEmpty
    }
    var canSubmitParallel:Bool {
        canSubmitParallelIgnoringQuota && parallelQuotaOnlyReason==nil
    }

    func setStepGate(_ enabled:Bool){
        guard editable else{return}
        if saved {
            var copy=job
            copy.stepGate=enabled
            copy.updated=Date()
            guard persist(copy,changedSteps:[]) else{return}
        } else {
            job.stepGate=enabled
        }
        banner=enabled ? "已开启步间暂停：协作规划每完成一步先停下核对。":"已关闭步间暂停：协作规划将连贯执行 3 步。"
    }

    // MARK: - 工作区绑定、工程记忆与本机文件访问
    @Published var spaces:[Workspace]=[]
    var space:Workspace? {spaces.first{$0.id==job.workspaceID}}
    var projectMemory:ProjectMemory {space?.memory ?? ProjectMemory()}
    var includesMemory:Bool {space != nil && !job.isSideChat && job.useMemory != false}
    var memoryRef:ContextRef? {
        if job.queuedAt != nil {return job.queuedMemory}
        guard includesMemory,let value=space,let memory=value.memory,memory.valid,!memory.text.isEmpty else{return nil}
        return ContextRef(id:value.id,stepNumber:-1,speaker:"工程记忆",label:"版本 "+String(memory.revision),preview:memory.text)
    }
    func saveMemory(_ proposed:ProjectMemory,workspace:UUID,enabled:Bool)->String? {
        guard !busy,!job.isSideChat,let store,var value=space,value.id==workspace,
              let index=spaces.firstIndex(where:{$0.id==workspace}) else{return "工作区已切换或任务正在运行。"}
        guard proposed.revision==projectMemory.revision else{return "记忆已更新，请重新打开后编辑。"}
        var memory=proposed
        memory.normalize()
        guard memory.valid else{return "内容过长，请精简后再保存。"}
        if memory.text != projectMemory.text {
            memory.revision+=1
            memory.updated=Date()
            value.memory=memory
        }
        var current=job
        current.useMemory=enabled
        if !current.finished {current.draft=draft}
        value.apply(to:&current)
        do {try checkpointQueue.sync{try store.save(value,members:[current])}} catch {return "保存失败，原记忆未改变。"}
        spaces[index]=value
        job=current
        if let i=jobs.firstIndex(where:{$0.id==current.id}) {jobs[i]=current}
        banner=memory.text.isEmpty ? "工程记忆为空。":"工程记忆已保存 · 版本 "+String(memory.revision)
        return nil
    }
    private static func jobMatchesSearch(_ j:Job,_ query:String)->Bool {
        if j.name.localizedCaseInsensitiveContains(query) {return true}
        return j.steps.contains{s in
            s.plan.text.localizedCaseInsensitiveContains(query) ||
            s.output.localizedCaseInsensitiveContains(query)
        }
    }

    func searchSnippet(for item:Job,matching search:String)->String? {
        let q=search.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !q.isEmpty,!item.name.localizedCaseInsensitiveContains(q) else{return nil}
        for s in item.steps.reversed() {
            for candidate in [s.output,s.plan.text] {
                if let range=candidate.range(of:q,options:[.caseInsensitive]) {
                    let startDist=max(0,candidate.distance(from:candidate.startIndex,to:range.lowerBound)-14)
                    let startIdx=candidate.index(candidate.startIndex,offsetBy:startDist)
                    let endIdx=candidate.index(startIdx,offsetBy:min(52,candidate.distance(from:startIdx,to:candidate.endIndex)))
                    var snippet=String(candidate[startIdx..<endIdx]).replacingOccurrences(of:"\n",with:" ")
                    if startDist>0 {snippet="…"+snippet}
                    if endIdx<candidate.endIndex {snippet+="…"}
                    return snippet
                }
            }
        }
        return nil
    }

    func groups(matching search:String)->[TaskGroup] {
        let q=search.trimmingCharacters(in:.whitespacesAndNewlines)
        let buckets=Dictionary(grouping:rootJobs,by:{$0.workspaceID})
        let groups=spaces.map{TaskGroup(id:$0.id,space:$0,tasks:buckets[$0.id] ?? [])}
        let known=Set(spaces.map(\.id))
        let loose=rootJobs.filter{item in item.workspaceID.map{!known.contains($0)} ?? true}
        return (groups+[TaskGroup(id:nil,space:nil,tasks:loose)]).compactMap{ group in
            var result=group
            if !q.isEmpty && group.space?.name.localizedCaseInsensitiveContains(q) != true {
                result.tasks=group.tasks.filter{root in
                    Self.jobMatchesSearch(root,q) ||
                    sideChats(for:root.id).contains{Self.jobMatchesSearch($0,q)}
                }
            }
            if result.tasks.isEmpty && (group.space==nil || (!q.isEmpty && group.space?.name.localizedCaseInsensitiveContains(q) != true)){return nil}
            return result
        }
    }
    struct TaskGroup:Identifiable {
        var id:UUID?
        var space:Workspace?
        var tasks:[Job]
    }
    @discardableResult func commitSpace(_ value:Workspace,adding root:Job?=nil)->Bool {
        guard !busy,!gitMutationBusy,let store else{return false}
        var members=jobs.filter{ item in
            item.workspaceID==value.id || (root != nil && (item.id==root?.id || item.parentJobId==root?.id))
        }
        if members.contains(where:{$0.queuedAt != nil || $0.id==active?.id || isJobBusy($0.id)}) {
            banner="工作区有排队或运行中的任务，请先等待完成或移出队列。";return false
        }
        if let root {members.removeAll{$0.id==root.id};members.append(root)}
        for i in members.indices {
            if members[i].id==job.id && !job.finished {members[i].draft=draft}
            value.apply(to:&members[i])
        }
        do {try checkpointQueue.sync{try store.save(value,members:members)}} catch {
            fault="工作区保存失败，修改已撤回。";return false
        }
        if let i=spaces.firstIndex(where:{$0.id==value.id}) {spaces[i]=value}
        else {spaces.insert(value,at:0)}
        let ids=Set(members.map(\.id))
        jobs=(jobs.filter{!ids.contains($0.id)}+members).sorted{$0.updated>$1.updated}
        if let current=members.first(where:{$0.id==job.id}) {job=current;draft=current.draft}
        fault=""
        return true
    }
    func nameSpace(_ raw:String) {
        let name=String(raw.trimmingCharacters(in:.whitespacesAndNewlines).prefix(48))
        guard !name.isEmpty,!busy else{return}
        guard !spaces.contains(where:{$0.id != job.workspaceID && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame}) else{
            banner="已有同名工作区，请换一个名称。";return
        }
        if var existing=space {
            existing.name=name
            if commitSpace(existing){banner="已更新工作区名称。"}
        } else if !job.isSideChat {
            let value=Workspace(name:name,path:job.workspacePath,route:draft.chain,initialMode:effectiveWorkspaceMode,gate:job.gateEnabled,fullNative:effectiveFullNative ? true:nil)
            joinSpace(value)
        }
    }
    func joinSpace(_ value:Workspace) {
        guard !busy,job.workspaceID==nil,!job.isSideChat else{return}
        guard job.workspacePath==nil || job.workspacePath==value.path else{banner="任务已绑定其他目录，请先核对目录。";return}
        var root=job
        if !saved && draft.valid {root.record(draft)}
        if commitSpace(value,adding:root){
            refreshEffectiveGitRoot()
            banner="已加入「"+value.name+"」，对话历史保持独立。"
        }
    }
    func detachTask() {
        guard !busy,space != nil,!job.isSideChat,let store else{return}
        var family=jobs.filter{$0.id==job.id || $0.parentJobId==job.id}
        guard !family.contains(where:{$0.queuedAt != nil || $0.id==active?.id || isJobBusy($0.id)}) else{banner="请先等待运行中的任务或队列完成。";return}
        for i in family.indices {
            family[i].workspaceID=nil
            if family[i].id==job.id && !job.finished {family[i].draft=draft}
        }
        do {try checkpointQueue.sync{try store.detach(family)}} catch {fault="移出任务失败，已撤回。";return}
        let updated=Dictionary(uniqueKeysWithValues:family.map{($0.id,$0)})
        jobs=jobs.map{updated[$0.id] ?? $0}
        job=updated[job.id] ?? job
        fault=""
        refreshEffectiveGitRoot()
        banner="已移出工作区，保留目录、成员配置与所有私聊。"
    }
    func removeEmptySpace(_ id:UUID) {
        guard !busy,let store,!jobs.contains(where:{$0.workspaceID==id}) else{banner="请先移出工作区的任务和队列。";return}
        do {try checkpointQueue.sync{try store.detach([],removing:id)}} catch {fault="未能移除空工作区。";return}
        spaces.removeAll{$0.id==id}
        fault=""
    }
    func newSpaceTask(_ value:Workspace) {
        guard !scanning,let current=spaces.first(where:{$0.id==value.id}) else{return}
        autoSaveDraftIfNeeded()
        guard fault.isEmpty else{return}
        let fresh=current.task()
        guard persist(fresh) else{return}
        select(fresh)
        parallelMode=false
        banner="已在「"+current.name+"」新建任务，沿用成员链路与工程目录。"
    }

    func bindWorkspace(_ url:URL){
        guard !busy,!gitMutationBusy else{return}
        let resolved=url.standardizedFileURL.resolvingSymlinksInPath()
        let path=resolved.path
        let home=NSHomeDirectory()
        var isDir:ObjCBool=false
        guard FileManager.default.fileExists(atPath:path,isDirectory:&isDir),isDir.boolValue else{
            banner="所选路径不是有效文件夹。";return
        }
        if path=="/" || (!vmRelaxedMode && path==home) {
            banner="为保护隐私，不能直接绑定根目录或整个主目录，请选择具体的工程文件夹（或在虚拟机自由模式下绑定 ~）。";return
        }
        if var value=space {
            value.path=path
            if commitSpace(value){
                workspaceCache=nil
                defaults.set(path,forKey:"lastWorkspacePath")
                refreshProjectRules()
                refreshEffectiveGitRoot()
                banner="已更新整个工作区的目录，保留各任务权限。"
            }
            return
        }
        var target=job
        if job.isSideChat {target.independentDirectory=true}
        let preserved=effectiveWorkspaceMode
        target.workspacePath=path
        target.allowWorkspaceRead=preserved != "off"
        target.workspaceMode=preserved
        if target.title.isEmpty {target.title=resolved.lastPathComponent}
        target.updated=Date()
        guard persist(target,changedSteps:(saved || target.steps.isEmpty) ? [] : nil) else{return}
        job=target
        workspaceCache=nil
        defaults.set(path,forKey:"lastWorkspacePath")
        refreshProjectRules()
        refreshEffectiveGitRoot()
        banner="已绑定工程目录「\(resolved.lastPathComponent)」，保留当前权限。"
    }

    func setWorkspaceMode(_ mode:String){
        guard !busy,["turbo","readonly","machine-readonly","off"].contains(mode) else{return}
        var target=job
        if job.isSideChat {target.workspacePath=effectiveWorkspacePath;target.independentDirectory=true}
        if mode == "readonly" && target.workspacePath == nil {
            banner="请先选择一个工程目录，或直接使用「整机只读 / Turbo」。";return
        }
        target.workspaceMode=mode
        target.allowWorkspaceRead=(mode != "off")
        target.updated=Date()
        if saved || target.workspacePath != nil {
            guard persist(target,changedSteps:(saved || target.steps.isEmpty) ? [] : nil) else{return}
        }
        job=target
        banner = mode=="turbo" ? "已切换为 Turbo 权限：AGY / Codex / DSH / DS API 全部开放读写与执行。"
            : mode=="readonly" ? "已切换为工程只读：仅允许查看该工程目录源码，禁止写入。"
            : mode=="machine-readonly" ? "已切换为整机只读：全部模型仅可只读查看本机非敏感文件。"
            : "已切换为仅文字模式：不开放本机访问，仅发送手动附加的内容。"
    }

    func setFullNative(_ enabled:Bool){
        guard !busy else{return}
        var target=job
        target.fullNative=enabled ? true:(target.isSideChat ? false:nil)
        target.updated=Date()
        if saved || target.workspacePath != nil || target.isSideChat {
            guard persist(target,changedSteps:(saved || target.steps.isEmpty) ? [] : nil) else{return}
        }
        job=target
        banner = enabled
            ? "已开启原生满血模式：Codex 透传 MCP/联网/插件，AGY 透传默认 Skills/MCP（原生会话将重新建链）。"
            : "已关闭原生满血模式：恢复保守沙箱默认（禁用默认自定义扩展与 Codex 联网）。"
    }

    func unbindWorkspace(){
        guard !gitMutationBusy else{return}
        if var value=space {
            value.path=nil
            if value.initialMode=="readonly" {value.initialMode="off"}
            if commitSpace(value){
                workspaceCache=nil
                refreshProjectRules()
                refreshEffectiveGitRoot()
                banner="工作区已解绑。Turbo 任务保持整机访问，工程只读任务转为仅文字。"
            }
            return
        }
        guard !busy else{return}
        var target=job
        if job.isSideChat {target.workspacePath=effectiveWorkspacePath;target.independentDirectory=true}
        let preserved=effectiveWorkspaceMode=="readonly" ? "off":effectiveWorkspaceMode
        target.workspacePath=nil
        target.allowWorkspaceRead=preserved != "off"
        target.workspaceMode=preserved
        target.updated=Date()
        guard persist(target,changedSteps:(saved || target.steps.isEmpty) ? [] : nil) else{return}
        job=target
        workspaceCache=nil
        refreshProjectRules()
        refreshEffectiveGitRoot()
        banner=preserved=="turbo" ? "已解绑工程目录，当前保持整机 Turbo 权限。":preserved=="off" ? "已解绑，当前仅文字。":"已解绑，当前整机只读。"
    }

    // MARK: - 项目规范自动探测（AGENTS.md / CLAUDE.md / .cursorrules）
    private static let ruleFileNames=["AGENTS.md","CLAUDE.md",".cursorrules",".github/copilot-instructions.md"]

    func refreshProjectRules(){
        guard let ws=effectiveWorkspacePath,!ws.isEmpty else{
            if !detectedRuleFiles.isEmpty {detectedRuleFiles=[]}
            return
        }
        let root=URL(fileURLWithPath:ws)
        var found:[ProjectRuleFile]=[]
        var remain=12288
        for name in Self.ruleFileNames {
            guard remain>128 else{break}
            let url=root.appendingPathComponent(name)
            if isBlockedPath(name) || isBlockedPath(url.lastPathComponent) {continue}
            guard let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
                  info.isRegularFile==true,let size=info.fileSize,size>0,
                  let data=try? Data(contentsOf:url),!data.contains(0),
                  let text=String(data:data,encoding:.utf8) else{continue}
            let clean=text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !clean.isEmpty else{continue}
            let clipped:String
            if clean.utf8.count <= remain {
                clipped=clean
            } else {
                var used=0
                var endIdx=clean.startIndex
                for ch in clean {
                    let b=String(ch).utf8.count
                    if used+b>remain {break}
                    used+=b
                    endIdx=clean.index(after:endIdx)
                }
                clipped=String(clean[..<endIdx])
            }
            let byteCount=clipped.utf8.count
            guard byteCount>0 else{continue}
            remain-=byteCount
            found.append(ProjectRuleFile(name:name,path:url.path,content:clipped,bytes:byteCount))
        }
        detectedRuleFiles=found
    }

    // MARK: - 多模态图片附件（支持 ⌘V 粘贴截图与拖入）
    private static let imageExts:Set<String>=["png","jpg","jpeg","webp","heic","gif","tiff","tif","bmp"]
    private static var attachmentsDirectory:URL {
        let base=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first
            ?? URL(fileURLWithPath:NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("NixiaPublic/attachments",isDirectory:true)
    }

    static func isImageFile(_ url:URL)->Bool {
        imageExts.contains(url.pathExtension.lowercased())
    }

    private static func makeThumbnail(_ image:NSImage,maxEdge:CGFloat=96)->NSImage {
        let sz=image.size
        guard sz.width>0,sz.height>0 else{return image}
        let scale=min(1.0,maxEdge/max(sz.width,sz.height))
        let target=NSSize(width:max(1,round(sz.width*scale)),height:max(1,round(sz.height*scale)))
        let out=NSImage(size:target)
        out.lockFocus()
        image.draw(in:NSRect(origin:.zero,size:target),from:NSRect(origin:.zero,size:sz),operation:.copy,fraction:1.0)
        out.unlockFocus()
        return out
    }

    private static func encodeNormalizedImage(_ image:NSImage,maxEdge:CGFloat=1920)->(data:Data,ext:String,mime:String)? {
        guard let tiff=image.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff) else{return nil}
        let w=CGFloat(rep.pixelsWide),h=CGFloat(rep.pixelsHigh)
        guard w>0,h>0 else{return nil}
        let targetRep:NSBitmapImageRep
        if max(w,h)>maxEdge {
            let scale=maxEdge/max(w,h)
            let nw=max(1,Int(round(w*scale))),nh=max(1,Int(round(h*scale)))
            guard let scaled=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:nw,pixelsHigh:nh,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0) else{return nil}
            NSGraphicsContext.saveGraphicsState()
            if let ctx=NSGraphicsContext(bitmapImageRep:scaled) {
                NSGraphicsContext.current=ctx
                ctx.imageInterpolation = .high
                rep.draw(in:NSRect(x:0,y:0,width:nw,height:nh))
            }
            NSGraphicsContext.restoreGraphicsState()
            targetRep=scaled
        } else {
            targetRep=rep
        }
        if let png=targetRep.representation(using:.png,properties:[:]),png.count<=4*1024*1024 {
            return (png,"png","image/png")
        }
        if let jpg=targetRep.representation(using:.jpeg,properties:[.compressionFactor:0.82]),jpg.count<=4*1024*1024 {
            return (jpg,"jpg","image/jpeg")
        }
        return nil
    }

    static func previewImage(_ source:CGImageSource,maxEdge:Int=1920)->NSImage? {
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:maxEdge]
        guard let pixels=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else{return nil}
        return NSImage(cgImage:pixels,size:NSSize(width:pixels.width,height:pixels.height))
    }

    func pruneOldAttachments(in dir:URL){
        let pending=Set((attachedImages+parkedAttachments.values.flatMap{$0.1}).map{URL(fileURLWithPath:$0.path).lastPathComponent})
        guard let items=try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.contentModificationDateKey],options:[.skipsHiddenFiles]) else{return}
        let cutoff=Date().addingTimeInterval(-7*86400)
        var scored:[(url:URL,date:Date)]=[]
        for url in items {
            guard !pending.contains(url.lastPathComponent),url.lastPathComponent.hasPrefix("img-"),
                  ["png","jpg"].contains(url.pathExtension),
                  (try? url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile)==true else{continue}
            let d=(try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if d<cutoff {
                try? FileManager.default.removeItem(at:url)
            } else {
                scored.append((url,d))
            }
        }
        if scored.count>40 {
            scored.sort{$0.date>$1.date}
            for item in scored.dropFirst(40) {
                try? FileManager.default.removeItem(at:item.url)
            }
        }
    }

    @discardableResult
    func attachImage(from url:URL)->Bool {
        let resolved=url.standardizedFileURL.resolvingSymlinksInPath()
        if isBlockedPath(resolved.path) || isBlockedPath(resolved.lastPathComponent) {
            banner=vmRelaxedMode ? "已保护 Nixia 核心任务数据库。":"已拒绝读取敏感路径。";return false
        }
        if attachedImages.count>=4 {
            banner="单轮最多附带 4 张图片。";return false
        }
        guard let info=try? resolved.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
              info.isRegularFile==true,(info.fileSize ?? 0)>0,(info.fileSize ?? 0)<=15*1024*1024,
              let source=CGImageSourceCreateWithURL(resolved as CFURL,nil),let img=Self.previewImage(source) else{
            banner="无法读取该图片文件（仅支持 ≤15 MB 的常见图片）。";return false
        }
        return attachImage(img,name:resolved.lastPathComponent)
    }

    @discardableResult
    func attachImage(_ image:NSImage,name:String="截图.png")->Bool {
        if attachedImages.count>=4 {
            banner="单轮最多附带 4 张图片。";return false
        }
        guard let encoded=Self.encodeNormalizedImage(image) else{
            banner="图片编码失败或超过 4 MB 限制。";return false
        }
        let dir=Self.attachmentsDirectory
        do {
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            pruneOldAttachments(in:dir)
            let stamp=UUID().uuidString
            let fileURL=dir.appendingPathComponent("img-\(stamp).\(encoded.ext)")
            try encoded.data.write(to:fileURL,options:.atomic)
            let thumb=Self.makeThumbnail(image)
            attachedImages.append(AttachedImage(name:name,path:fileURL.path,mimeType:encoded.mime,bytes:encoded.data.count,thumbnail:thumb))
            banner="已附带图片：\(name)"
            return true
        } catch {
            banner="保存图片附件失败。";return false
        }
    }

    @discardableResult
    func pasteClipboardImage()->Bool {
        let pb=NSPasteboard.general
        if let urls=pb.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],
           let imgURL=urls.first(where:{Self.isImageFile($0)}) {
            return attachImage(from:imgURL)
        }
        if let data=pb.data(forType:.png),let source=CGImageSourceCreateWithData(data as CFData,nil),let img=Self.previewImage(source) {
            return attachImage(img,name:"剪贴板截图-\(attachedImages.count+1).png")
        }
        if let data=pb.data(forType:.tiff),let source=CGImageSourceCreateWithData(data as CFData,nil),let img=Self.previewImage(source) {
            return attachImage(img,name:"剪贴板截图-\(attachedImages.count+1).png")
        }
        return false
    }

    func removeAttachedImage(_ id:UUID){
        attachedImages.removeAll{$0.id==id}
    }

}
