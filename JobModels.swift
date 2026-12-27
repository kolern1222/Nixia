import Foundation

enum Runner:String,Codable,CaseIterable {
    case deepseek,dsh,codex,agy,acp,brain
    var label:String {
        switch self {
        case .brain:return "协作"
        case .deepseek:return "DS API"
        case .dsh:return "DSH"
        case .codex:return "Codex"
        case .agy:return "AGY 桌面"
        case .acp:return "AGY 接力"
        }
    }
    var hint:String {
        switch self {
        case .brain:return "Gemini 设计 · 独立审阅 · 流式透明交接"
        case .deepseek:return "API 单独计费，实时流式输出"
        case .dsh:return "使用 DSH 自身账户计费，不计入妮夏 API Token 限额"
        case .codex:return "App Server · 可选原生接续，使用 Codex 额度"
        case .agy:return "交给本机 Antigravity，回复需手动带回"
        case .acp:return "本机 AGY · 可选原生接续，使用 AGY 额度"
        }
    }
}
struct Choice:Codable,Identifiable,Equatable {
    var id:String
    var name:String
    var levels:[String]
    static let flash=Choice(id:"deepseek-flash",name:"DeepSeek Flash",levels:["off","low","high","max"])
}
struct ProjectRoute:Codable,Equatable {
    var light=false
    var heliumReview=false
    var neonLead=false
    var verifyDelivery:Bool?=nil
    var leadEffort:String?=nil
    var verifyEnabled:Bool {verifyDelivery == true}
    var effectiveLeadEffort:String {
        let allowed=neonLead ? ["low","high"] : ["low","medium","high","xhigh"]
        if let e=leadEffort?.lowercased(),allowed.contains(e) {return e}
        return neonLead ? "high" : "medium"
    }
    var design:String {light ? "Helium":"Neon"}
    var review:String {heliumReview ? "Helium":"Flash"}
    var lead:String {neonLead ? "Neon":"Astra"}
    var appName:String {neonLead ? "AGY":"Codex"}
    var cost:String {
        if verifyEnabled {
            return heliumReview ? "3–4 次 AGY · 不调用 DS API":"1 次 AGY · 2–3 次 Flash API"
        }
        return heliumReview ? "3 次 AGY · 不调用 DS API":"1 次 AGY · 2 次 Flash API"
    }
}
struct Plan:Codable,Equatable {
    static let maxLength=16000
    static let brainMaxLength=12000
    var mailID:UUID?
    var route:ProjectRoute?
    var chain:ProjectRoute{route ?? ProjectRoute(light:runner == .brain && model=="helium")}
    var runner:Runner = .deepseek
    var model=""
    var effort=""
    var text=""
    var clean:String{text.trimmingCharacters(in:.whitespacesAndNewlines)}
    var length:Int{clean.unicodeScalars.count}
    var valid:Bool{(1...Self.maxLength).contains(length)}
}
enum Outcome:String,Codable {
    case running,received,opened,failed,stopped,interrupted,manual,paused,note
    var label:String {
        switch self {
        case .running:return "进行中"
        case .received:return "已回复"
        case .opened:return "已打开 · 待核对"
        case .failed:return "未完成"
        case .stopped:return "已停止等待"
        case .interrupted:return "中断 · 待核对"
        case .manual:return "已手动补录"
        case .paused:return "暂停 · 待确认"
        case .note:return "私聊结论"
        }
    }
}
struct StageTrace:Codable,Identifiable,Equatable {
    var id:String
    var index:Int=0
    var total:Int=0
    var title:String=""
    var role:String=""
    var model:String=""
    var effort:String=""
    var status:String="pending"
    var startedAt:Double?
    var endedAt:Double?
    var elapsedMs:Int?
    var inputChars:Int?
    var inputPreview:String?
    var refs:[String]?
    var output:String?
    var verdict:String?
    var error:String?
    init(id:String,index:Int=0,total:Int=0,title:String="",role:String="",model:String="",effort:String="",status:String="pending",startedAt:Double?=nil,endedAt:Double?=nil,elapsedMs:Int?=nil,inputChars:Int?=nil,inputPreview:String?=nil,refs:[String]?=nil,output:String?=nil,verdict:String?=nil,error:String?=nil){
        self.id=id;self.index=index;self.total=total;self.title=title;self.role=role;self.model=model;self.effort=effort;self.status=status
        self.startedAt=startedAt;self.endedAt=endedAt;self.elapsedMs=elapsedMs;self.inputChars=inputChars;self.inputPreview=inputPreview;self.refs=refs;self.output=output;self.verdict=verdict;self.error=error
    }
    init(from decoder:Decoder) throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        id=try c.decode(String.self,forKey:.id)
        index=try c.decodeIfPresent(Int.self,forKey:.index) ?? 0
        total=try c.decodeIfPresent(Int.self,forKey:.total) ?? 0
        title=try c.decodeIfPresent(String.self,forKey:.title) ?? id
        role=try c.decodeIfPresent(String.self,forKey:.role) ?? ""
        model=try c.decodeIfPresent(String.self,forKey:.model) ?? ""
        effort=try c.decodeIfPresent(String.self,forKey:.effort) ?? ""
        status=try c.decodeIfPresent(String.self,forKey:.status) ?? "pending"
        startedAt=try c.decodeIfPresent(Double.self,forKey:.startedAt)
        endedAt=try c.decodeIfPresent(Double.self,forKey:.endedAt)
        elapsedMs=try c.decodeIfPresent(Int.self,forKey:.elapsedMs)
        inputChars=try c.decodeIfPresent(Int.self,forKey:.inputChars)
        inputPreview=try c.decodeIfPresent(String.self,forKey:.inputPreview)
        refs=try c.decodeIfPresent([String].self,forKey:.refs)
        output=try c.decodeIfPresent(String.self,forKey:.output)
        verdict=try c.decodeIfPresent(String.self,forKey:.verdict)
        error=try c.decodeIfPresent(String.self,forKey:.error)
    }
    var statusLabel:String {
        switch status {
        case "running":return "进行中"
        case "done":return "完成"
        case "hold":return "待裁决"
        case "failed":return "失败"
        case "pass":return "验收通过"
        case "fail":return "验收未通过"
        case "uncertain":return "待人工确认"
        default:return "等待"
        }
    }
}
struct ContextRef:Codable,Identifiable,Equatable {
    var id:UUID
    var isMemory:Bool {stepNumber == -1}
    var stepNumber:Int
    var speaker:String
    var label:String
    var preview:String
}
struct NativeScope:Codable,Equatable {
    let epoch:UUID
    let workspace:UUID?
    let path:String?
    let mode:String
    let model:String
    let memoryRevision:Int?
    var fullNative:Bool?=nil
}
struct NativeSession:Codable,Equatable {
    let runner:Runner
    let id:String
    let turnId:String?
    let model:String
    let mode:String
    let cwd:String
}
struct InputUsage:Codable,Equatable {
    let input:Int
    let cached:Int
    var output:Int?=nil
    var reasoning:Int?=nil
    var contextWindow:Int?=nil
    var deepseekInput:Int?=nil
    var deepseekCached:Int?=nil
    var deepseekOutput:Int?=nil
    var agyTokens:Int?=nil
    var codexTokens:Int?=nil
}
struct ToolTrace:Codable,Identifiable,Equatable {
    var id:String
    var kind:String
    var title:String
    var detail:String?
    var output:String?
    var exitCode:Int?
    var durationMs:Int?
    var status:String
}
struct RelayStep:Codable,Identifiable,Equatable {
    var isContextCandidate:Bool {
        guard status == .received || status == .manual || status == .note || status == .paused else{return false}
        let whitespace=CharacterSet.whitespacesAndNewlines
        return output.unicodeScalars.contains{!whitespace.contains($0)}
    }

    var id=UUID()
    var at=Date()
    var plan:Plan
    var status:Outcome = .running
    var output=""
    var note=""
    var packet:String?
    var verdict:String?
    // Harness 扩展字段（均设为可选以向后兼容旧版 tasks.sqlite）
    var stages:[StageTrace]?
    var contextRefs:[ContextRef]?
    // Material moved out of the manual handoff prompt must survive retry/fork.
    var handoffContext:[ContextItemPayload]?
    var addressedTo:String?
    var nativeScope:NativeScope?
    var nativeSession:NativeSession?
    var continuedFrom:UUID?
    var usage:InputUsage?
    var payloadPreview:String?
    var inputChars:Int?
    var elapsedMs:Int?
    var branchGroupId:UUID?
    var branchIndex:Int?
    var pausedAfterStage:Int?
    var stageCriteria:String?
    var stageProposal:String?
    var parallelGroupId:UUID?
    var sourceSideJobId:UUID?
    var filesRead:[String]?
    var toolTraces:[ToolTrace]?
    var preSnapshotIdentity:String?
    var preSnapshotRef:String?
    var preIndexRef:String?
    var untrackedBackup:[String:UntrackedBackup]?
    var untrackedBackupFull:Bool?
    var preUntracked:[String]?
    var preUntrackedTruncated:Bool?
    var worktreePath:String?
    var worktreeBaseRepo:String?
    var worktreeBaseRef:String?=nil
    var worktreeApplied:Bool?
    var worktreeCleaned:Bool?
    var verifyVerdict:String?
    var verifyIssues:[String]?
    var attachedFilePaths:[String]?
    var attachedImages:[String]?
    var isCompaction:Bool?
    var recipientLabel:String {
        if isCompaction == true {return "上下文摘要"}
        return addressedTo.map{"@"+$0} ?? plan.runner.label
    }
    var speakerTitle:String {
        if isCompaction == true {return "上下文压缩摘要"}
        if status == .note {return "私聊结论"}
        if plan.runner == .brain {return plan.model.isEmpty ? "协作规划":plan.model}
        if !plan.model.isEmpty {return plan.runner.label+" · "+plan.model}
        return plan.runner.label
    }
}
enum MemoryField:String,CaseIterable,Identifiable {
    case goal="目标", constraints="约束", decisions="决策", progress="进度", next="待办"
    var id:String {rawValue}
}
struct ProjectMemory:Codable,Equatable {
    static let limit=1400
    var fields:[String:String]=[:]
    var revision=0
    var updated:Date?
    subscript(_ field:MemoryField)->String {
        get {fields[field.rawValue] ?? ""}
        set {fields[field.rawValue]=newValue}
    }
    var text:String {
        MemoryField.allCases.compactMap{ field -> String? in
            let value=self[field].trimmingCharacters(in:.whitespacesAndNewlines)
            return value.isEmpty ? nil : "【"+field.rawValue+"】"+value
        }.joined(separator:"\n")
    }
    var valid:Bool {text.utf16.count<=Self.limit}
    mutating func normalize(){
        for field in MemoryField.allCases {
            let value=self[field].trimmingCharacters(in:.whitespacesAndNewlines)
            fields[field.rawValue]=value.isEmpty ? nil:value
        }
    }
}
struct Workspace:Codable,Identifiable,Equatable {
    var id=UUID()
    var name:String
    var path:String?
    var route:ProjectRoute
    var memory:ProjectMemory?
    var initialMode:String
    var gate:Bool
    var fullNative:Bool?=nil

    // 工作区共用目录与成员链路；权限模式与步间暂停保持按任务独立设置。
    func apply(to job:inout Job) {
        job.workspaceID=id
        job.workspacePath=path
        if path == nil && job.workspaceMode=="readonly" {job.workspaceMode="off";job.allowWorkspaceRead=false}
        job.draft.route=route
        if job.draft.runner == .brain {job.draft.model=""}
    }
    func task()->Job {
        var job=Job()
        job.workspaceMode=initialMode
        job.allowWorkspaceRead=initialMode != "off"
        job.stepGate=gate
        job.fullNative=fullNative
        job.draft.runner = .brain
        apply(to:&job)
        return job
    }
}

struct WorkflowPreference:Codable,Equatable {
    var model:String
    var effort:String
}
struct Job:Codable,Identifiable,Equatable {
    var workflowPreferences:[String:WorkflowPreference]?
    var mail:[WorkMail]?
    var workspaceID:UUID?
    var nativeEpochs:[String:UUID]?
    var useMemory:Bool?
    var queuedMemory:ContextRef?
    var queuedContextIds:[UUID]?
    var auxUsage:InputUsage?
    var id=UUID()
    var updated=Date()
    var title=""
    var titleManual:Bool?
    var draft=Plan()
    var steps:[RelayStep]=[]
    var queuedAt:Date?
    var finished=false
    // Harness 扩展字段（均设为可选以向后兼容旧版 tasks.sqlite）
    var parentJobId:UUID?
    var sourceStepId:UUID?
    var sourceLabel:String?
    var sourceExcerpt:String?
    var stepGate:Bool?
    var independentDirectory:Bool?
    var workspacePath:String?
    var allowWorkspaceRead:Bool?
    var workspaceMode:String? // "turbo" | "readonly" | "machine-readonly" | "off"
    var fullNative:Bool?=nil
    var fullNativeEnabled:Bool {fullNative == true}
    var isSideChat:Bool {parentJobId != nil}
    var gateEnabled:Bool {stepGate ?? false}
    var resolvedWorkspaceMode:String {
        if let ws=workspacePath,!ws.isEmpty {
            if let m=workspaceMode,["turbo","readonly","machine-readonly","off"].contains(m){return m}
            return allowWorkspaceRead == false ? "off" : "turbo"
        }
        if workspaceMode=="readonly" {return "off"}
        if let m=workspaceMode,["turbo","machine-readonly","off"].contains(m){return m}
        return allowWorkspaceRead == false ? "off" : "turbo"
    }
    var workspaceReadEnabled:Bool {resolvedWorkspaceMode != "off"}
    var workspaceName:String {workspacePath.map{URL(fileURLWithPath:$0).lastPathComponent} ?? ""}
    var label:String{queuedAt != nil ? "排队中":finished ? "已完成":steps.last?.status.label ?? "草稿"}
    var name:String{title.isEmpty ? (isSideChat ? "私聊分支":"新任务"):title}
    mutating func record(_ plan:Plan) {
        if title.isEmpty{title=String(plan.clean.prefix(while:{!$0.isNewline}).prefix(42))}
        draft=plan
        updated=Date()
    }
    mutating func recover()->Bool {
        var changed=false
        for index in steps.indices where steps[index].status == .running {
            steps[index].status = .interrupted
            steps[index].note="上次运行被中断，请先核对服务端状态。没有自动重发。"
            if var list=steps[index].stages {
                for j in list.indices where list[j].status == "running" {
                    list[j].status = "failed"
                    list[j].error = "上次运行中断"
                }
                steps[index].stages=list
            }
            changed=true
        }
        if changed {queuedAt=nil;queuedMemory=nil}
        return changed
    }
}
