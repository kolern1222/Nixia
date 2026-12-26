import Foundation
import SQLite3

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

// 每次快照写入独立落盘；首次发起外部请求前任务记录即持久化。
final class Ledger {
    enum Fault:Error {case database, invalidRecord}
    private let pending:PendingResults
    private(set) var pendingOnLoad:[UUID:Set<UUID>]=[:]
    private(set) var skippedRecovery=0
    private var hasPending=false
    private var db:OpaquePointer?
    private let queue=DispatchQueue(label:"nixia.ledger.sqlite",qos:.userInitiated)
    static var folder:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("NixiaPublic",isDirectory:true)
    }
    init(folder:URL=Ledger.folder)throws {
        pending=PendingResults(folder:folder)
        let fs=FileManager.default
        try fs.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let location=folder.appendingPathComponent("tasks.sqlite").path
        guard sqlite3_open_v2(location,&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE|SQLITE_OPEN_FULLMUTEX,nil)==SQLITE_OK else{throw Fault.database}
        try fs.setAttributes([.posixPermissions:0o600],ofItemAtPath:location)
        sqlite3_busy_timeout(db,2000)
        guard sqlite3_exec(db,"PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA temp_store=MEMORY; PRAGMA cache_size=-1024; PRAGMA wal_autocheckpoint=100; CREATE TABLE IF NOT EXISTS workspace(id TEXT PRIMARY KEY, payload BLOB NOT NULL); CREATE TABLE IF NOT EXISTS job(id TEXT PRIMARY KEY, updated REAL NOT NULL, payload BLOB NOT NULL); CREATE TABLE IF NOT EXISTS step(job_id TEXT NOT NULL, step_id TEXT NOT NULL, ord INTEGER NOT NULL, payload BLOB NOT NULL, PRIMARY KEY(job_id, step_id)); CREATE INDEX IF NOT EXISTS idx_step_job ON step(job_id, ord);",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
        try migrateEmbeddedSteps()
    }

    // Move embedded steps before any title or usage callback can update the job.
    // Keep unknown JSON fields. Ambiguous mixed layouts must not be overwritten.
    private func migrateEmbeddedSteps() throws {
        guard sqlite3_exec(db,"BEGIN IMMEDIATE",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
        do {
            let sql="""
            SELECT id,payload,EXISTS(SELECT 1 FROM step WHERE job_id=job.id)
            FROM job WHERE json_array_length(CAST(payload AS TEXT),'$.steps')>0
            """
            var stmt:OpaquePointer?
            guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
            defer{sqlite3_finalize(stmt)}
            while true {
                let result=sqlite3_step(stmt)
                if result==SQLITE_DONE {break}
                guard result==SQLITE_ROW,let key=sqlite3_column_text(stmt,0),
                      let bytes=sqlite3_column_blob(stmt,1) else{throw Fault.database}
                let payload=Data(bytes:bytes,count:Int(sqlite3_column_bytes(stmt,1)))
                let old=try JSONDecoder().decode(Job.self,from:payload)
                guard old.id.uuidString==String(cString:key),sqlite3_column_int(stmt,2)==0,
                      Set(old.steps.map(\.id)).count==old.steps.count else{throw Fault.invalidRecord}
            }
            let migrate="""
            INSERT INTO step(job_id,step_id,ord,payload)
              SELECT j.id,json_extract(e.value,'$.id'),e.key,CAST(e.value AS BLOB)
              FROM job AS j, json_each(CAST(j.payload AS TEXT),'$.steps') AS e
              WHERE json_array_length(CAST(j.payload AS TEXT),'$.steps')>0;
            UPDATE job SET payload=CAST(json_set(CAST(payload AS TEXT),'$.steps',json('[]')) AS BLOB)
              WHERE json_array_length(CAST(payload AS TEXT),'$.steps')>0;
            COMMIT;
            """
            guard sqlite3_exec(db,migrate,nil,nil,nil)==SQLITE_OK else{throw Fault.database}
        } catch {
            sqlite3_exec(db,"ROLLBACK",nil,nil,nil)
            throw error
        }
    }
    deinit {_ = queue.sync{sqlite3_close(db)}}
    private func readStepsUnlocked(jobId:String) throws -> [RelayStep] {
        var stmt:OpaquePointer?
        guard sqlite3_prepare_v2(db,"SELECT step_id,payload FROM step WHERE job_id=? ORDER BY ord ASC",-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
        defer{sqlite3_finalize(stmt)}
        let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt,1,jobId,-1,transient)==SQLITE_OK else{throw Fault.database}
        var steps:[RelayStep]=[]
        while true {
            let code=sqlite3_step(stmt)
            if code==SQLITE_DONE{return steps}
            guard code==SQLITE_ROW,let blob=sqlite3_column_blob(stmt,1),let key=sqlite3_column_text(stmt,0) else{throw Fault.database}
            let data=Data(bytes:blob,count:Int(sqlite3_column_bytes(stmt,1)))
            let step=try JSONDecoder().decode(RelayStep.self,from:data)
            guard step.id.uuidString==String(cString:key) else{throw Fault.invalidRecord}
            steps.append(step)
        }
    }
    private func readUnlocked() throws -> [Job] {
        var stmt:OpaquePointer?
        guard sqlite3_prepare_v2(db,"SELECT id,payload,updated FROM job ORDER BY updated DESC",-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
        defer{sqlite3_finalize(stmt)}
        var jobs:[Job]=[]
        while true {
            let code=sqlite3_step(stmt)
            if code==SQLITE_DONE{return jobs}
            guard code==SQLITE_ROW,let blob=sqlite3_column_blob(stmt,1),let key=sqlite3_column_text(stmt,0) else{throw Fault.database}
            let data=Data(bytes:blob,count:Int(sqlite3_column_bytes(stmt,1)))
            var job=try JSONDecoder().decode(Job.self,from:data)
            guard job.id.uuidString==String(cString:key) else{throw Fault.invalidRecord}
            // Streaming checkpoints touch only the ordering column.
            let timestamp=sqlite3_column_double(stmt,2)
            if timestamp.isFinite && timestamp>job.updated.timeIntervalSince1970 {
                job.updated=Date(timeIntervalSince1970:timestamp)
            }
            let splitSteps=try readStepsUnlocked(jobId:job.id.uuidString)
            if !splitSteps.isEmpty {job.steps=splitSteps}
            jobs.append(job)
        }
    }
    private func upsertStepUnlocked(jobId:String,ord:Int,step:RelayStep) throws {
        var stmt:OpaquePointer?
        guard sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO step(job_id,step_id,ord,payload) VALUES(?,?,?,?)",-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
        defer{sqlite3_finalize(stmt)}
        let data=try JSONEncoder().encode(step)
        let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt,1,jobId,-1,transient)==SQLITE_OK,
              sqlite3_bind_text(stmt,2,step.id.uuidString,-1,transient)==SQLITE_OK,
              sqlite3_bind_int(stmt,3,Int32(ord))==SQLITE_OK,
              data.withUnsafeBytes({sqlite3_bind_blob(stmt,4,$0.baseAddress,Int32($0.count),transient)})==SQLITE_OK,
              sqlite3_step(stmt)==SQLITE_DONE else{throw Fault.database}
    }
    private func writeUnlocked(_ job:Job,changedSteps:Set<UUID>?=nil) throws {
        // 使用 SAVEPOINT，兼顾独立调用与 save/detach 的外层 BEGIN IMMEDIATE 事务。
        guard sqlite3_exec(db,"SAVEPOINT write_job",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
        do {
            let jobId=job.id.uuidString
            var meta=job
            meta.steps=[]
            var stmt:OpaquePointer?
            guard sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO job VALUES(?,?,?)",-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
            defer{sqlite3_finalize(stmt)}
            let data=try JSONEncoder().encode(meta)
            let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
            guard sqlite3_bind_text(stmt,1,jobId,-1,transient)==SQLITE_OK,
                  sqlite3_bind_double(stmt,2,job.updated.timeIntervalSince1970)==SQLITE_OK,
                  data.withUnsafeBytes({sqlite3_bind_blob(stmt,3,$0.baseAddress,Int32($0.count),transient)})==SQLITE_OK,
                  sqlite3_step(stmt)==SQLITE_DONE else{throw Fault.database}
            if let changedSteps {
                // Append/update only. Other running steps may already be newer on disk.
                var pending=changedSteps
                for (ord,step) in job.steps.enumerated() where pending.remove(step.id) != nil {
                    try upsertStepUnlocked(jobId:jobId,ord:ord,step:step)
                }
                guard pending.isEmpty else{throw Fault.invalidRecord}
                var count:OpaquePointer?
                guard sqlite3_prepare_v2(db,"SELECT count(*) FROM step WHERE job_id=?",-1,&count,nil)==SQLITE_OK else{throw Fault.database}
                defer{sqlite3_finalize(count)}
                guard sqlite3_bind_text(count,1,jobId,-1,transient)==SQLITE_OK,
                      sqlite3_step(count)==SQLITE_ROW,Int(sqlite3_column_int(count,0))==job.steps.count else{throw Fault.invalidRecord}
            } else {
                var delStmt:OpaquePointer?
                guard sqlite3_prepare_v2(db,"DELETE FROM step WHERE job_id=?",-1,&delStmt,nil)==SQLITE_OK else{throw Fault.database}
                defer{sqlite3_finalize(delStmt)}
                guard sqlite3_bind_text(delStmt,1,jobId,-1,transient)==SQLITE_OK,
                      sqlite3_step(delStmt)==SQLITE_DONE else{throw Fault.database}
                for (ord,step) in job.steps.enumerated() {
                    try upsertStepUnlocked(jobId:jobId,ord:ord,step:step)
                }
            }
            guard sqlite3_exec(db,"RELEASE SAVEPOINT write_job",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
        } catch {
            sqlite3_exec(db,"ROLLBACK TO SAVEPOINT write_job; RELEASE SAVEPOINT write_job",nil,nil,nil)
            throw error
        }
    }
    // 增量更新单条或多条运行中的步骤，避免流式期间反复全量重写整条 Job BLOB。
    func writeSteps(_ items:[(ord:Int,step:RelayStep)],jobId:UUID,updated:Date) throws {
        guard !items.isEmpty else{return}
        try queue.sync {
            guard sqlite3_exec(db,"BEGIN IMMEDIATE",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
            do {
                let idStr=jobId.uuidString
                let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
                var changed=false
                // Checkpoints may update existing steps only. A delayed streaming
                // write must never recreate a removed step or reopen a finished one.
                var patch:OpaquePointer?
                let sql="""
                UPDATE step SET payload=? WHERE job_id=? AND step_id=? AND ord=?
                AND (?=0 OR json_extract(CAST(payload AS TEXT),'$.status')='running')
                """
                guard sqlite3_prepare_v2(db,sql,-1,&patch,nil)==SQLITE_OK else{throw Fault.database}
                defer{sqlite3_finalize(patch)}
                for item in items {
                    let data=try JSONEncoder().encode(item.step)
                    guard sqlite3_reset(patch)==SQLITE_OK,
                          data.withUnsafeBytes({sqlite3_bind_blob(patch,1,$0.baseAddress,Int32($0.count),transient)})==SQLITE_OK,
                          sqlite3_bind_text(patch,2,idStr,-1,transient)==SQLITE_OK,
                          sqlite3_bind_text(patch,3,item.step.id.uuidString,-1,transient)==SQLITE_OK,
                          sqlite3_bind_int64(patch,4,Int64(item.ord))==SQLITE_OK,
                          sqlite3_bind_int(patch,5,item.step.status == .running ? 1:0)==SQLITE_OK,
                          sqlite3_step(patch)==SQLITE_DONE else{throw Fault.database}
                    if sqlite3_changes(db)>0 {changed=true}
                }
                if changed {
                    var updStmt:OpaquePointer?
                    guard sqlite3_prepare_v2(db,"UPDATE job SET updated=max(updated,?) WHERE id=?",-1,&updStmt,nil)==SQLITE_OK else{throw Fault.database}
                    defer{sqlite3_finalize(updStmt)}
                    guard sqlite3_bind_double(updStmt,1,updated.timeIntervalSince1970)==SQLITE_OK,
                          sqlite3_bind_text(updStmt,2,idStr,-1,transient)==SQLITE_OK,
                          sqlite3_step(updStmt)==SQLITE_DONE else{throw Fault.database}
                    guard sqlite3_changes(db)>0 else{throw Fault.invalidRecord}
                }
                guard sqlite3_exec(db,"COMMIT",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
            } catch {
                sqlite3_exec(db,"ROLLBACK",nil,nil,nil)
                throw error
            }
        }
    }
    func read() throws -> [Job] {
        try queue.sync{try readUnlocked()}
    }
    func spaces() throws -> [Workspace] {
        try queue.sync {
            var stmt:OpaquePointer?
            guard sqlite3_prepare_v2(db,"SELECT id,payload FROM workspace ORDER BY rowid DESC",-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
            defer{sqlite3_finalize(stmt)}
            var result:[Workspace]=[]
            while true {
                let code=sqlite3_step(stmt)
                if code==SQLITE_DONE{return result}
                guard code==SQLITE_ROW,let blob=sqlite3_column_blob(stmt,1),let key=sqlite3_column_text(stmt,0) else{throw Fault.database}
                let space=try JSONDecoder().decode(Workspace.self,from:Data(bytes:blob,count:Int(sqlite3_column_bytes(stmt,1))))
                guard space.id.uuidString==String(cString:key) else{throw Fault.invalidRecord}
                result.append(space)
            }
        }
    }
    // 在单个事务中原子更新工作区及其全部成员任务（含局部私聊分支）。
    func save(_ space:Workspace, members:[Job]) throws {
        try queue.sync {
            guard sqlite3_exec(db,"BEGIN IMMEDIATE",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
            do {
                var stmt:OpaquePointer?
                guard sqlite3_prepare_v2(db,"INSERT INTO workspace VALUES(?,?) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload",-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
                defer{sqlite3_finalize(stmt)}
                let data=try JSONEncoder().encode(space)
                let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
                guard sqlite3_bind_text(stmt,1,space.id.uuidString,-1,transient)==SQLITE_OK,
                      data.withUnsafeBytes({sqlite3_bind_blob(stmt,2,$0.baseAddress,Int32($0.count),transient)})==SQLITE_OK,
                      sqlite3_step(stmt)==SQLITE_DONE else{throw Fault.database}
                for member in members {
                    guard member.workspaceID==space.id,member.workspacePath==space.path,member.draft.route==space.route else{throw Fault.invalidRecord}
                    try writeUnlocked(member)
                }
                guard sqlite3_exec(db,"COMMIT",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
            } catch {
                sqlite3_exec(db,"ROLLBACK",nil,nil,nil)
                throw error
            }
        }
    }
    func detach(_ members:[Job], removing empty:UUID?=nil) throws {
        try queue.sync {
            guard sqlite3_exec(db,"BEGIN IMMEDIATE",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
            do {
                for member in members {
                    guard member.workspaceID==nil else{throw Fault.invalidRecord}
                    try writeUnlocked(member)
                }
                if let empty {
                    var stmt:OpaquePointer?
                    guard sqlite3_prepare_v2(db,"DELETE FROM workspace WHERE id=?",-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
                    defer{sqlite3_finalize(stmt)}
                    guard sqlite3_bind_text(stmt,1,empty.uuidString,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))==SQLITE_OK,
                          sqlite3_step(stmt)==SQLITE_DONE else{throw Fault.database}
                }
                guard sqlite3_exec(db,"COMMIT",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
            } catch {
                sqlite3_exec(db,"ROLLBACK",nil,nil,nil)
                throw error
            }
        }
    }
    func restore() throws -> [Job] {
        try queue.sync {
            var jobs=try readUnlocked()
            skippedRecovery=0
            let entries=try pending.entries(skipped:&skippedRecovery)
            pendingOnLoad=[:]
            hasPending = !entries.isEmpty
            let groups=Dictionary(grouping:entries,by:{$0.jobID})
            let known=Set(jobs.map{$0.id})
            skippedRecovery+=entries.filter{!known.contains($0.jobID)}.count
            for i in jobs.indices {
                let id=jobs[i].id
                var changed=Set<UUID>()
                for item in groups[id] ?? [] {
                    guard let n=jobs[i].steps.firstIndex(where:{$0.id==item.result.id}) else{skippedRecovery+=1;continue}
                    let old=jobs[i].steps[n]
                    if old==item.result {pending.clear(id,steps:[old.id]);continue}
                    guard old.at==item.result.at,
                          old==item.previous || (item.previous==nil && old.status == .running) else{skippedRecovery+=1;continue}
                    jobs[i].steps[n]=item.result
                    jobs[i].updated=max(jobs[i].updated,item.updated)
                    changed.insert(old.id)
                }
                let interrupted=Set(jobs[i].steps.filter{$0.status == .running}.map{$0.id})
                if jobs[i].recover(){changed.formUnion(interrupted)}
                guard !changed.isEmpty else{continue}
                do{
                    try writeUnlocked(jobs[i],changedSteps:changed)
                    if groups[id] != nil {pending.clear(id,steps:changed)}
                }catch{
                    guard groups[id] != nil else{throw error}
                    pendingOnLoad[id]=changed
                }
            }
            return jobs
        }
    }
    // 仅更新 job 元数据（标题、更新时间、auxUsage 等），绝不触碰或覆盖 step 分表中的流式正文。
    func writeJobMeta(_ job:Job) throws {
        try queue.sync {
            let jobId=job.id.uuidString
            // A delayed title callback must never replace queue state, drafts or steps.
            let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
            var read:OpaquePointer?
            guard sqlite3_prepare_v2(db,"SELECT payload FROM job WHERE id=?",-1,&read,nil)==SQLITE_OK else{throw Fault.database}
            defer{sqlite3_finalize(read)}
            guard sqlite3_bind_text(read,1,jobId,-1,transient)==SQLITE_OK else{throw Fault.database}
            let result=sqlite3_step(read)
            if result==SQLITE_DONE {return}
            guard result==SQLITE_ROW,let bytes=sqlite3_column_blob(read,0) else{throw Fault.database}
            let original=Data(bytes:bytes,count:Int(sqlite3_column_bytes(read,0)))
            var meta=try JSONDecoder().decode(Job.self,from:original)
            guard meta.queuedAt==job.queuedAt,meta.updated<=job.updated else{return}
            if meta.titleManual != true || job.titleManual == true {
                meta.title=job.title
                meta.titleManual=job.titleManual
            }
            if let usage=job.auxUsage {
                if let existing=meta.auxUsage {
                    let oldTotal=max(0,existing.input)+max(0,existing.output ?? 0)
                    let newTotal=max(0,usage.input)+max(0,usage.output ?? 0)
                    if newTotal>=oldTotal {meta.auxUsage=usage}
                } else {
                    meta.auxUsage=usage
                }
            }
            meta.updated=max(meta.updated,job.updated)
            let data=try JSONEncoder().encode(meta)
            var updStmt:OpaquePointer?
            guard sqlite3_prepare_v2(db,"UPDATE job SET updated=max(updated,?), payload=? WHERE id=?",-1,&updStmt,nil)==SQLITE_OK else{throw Fault.database}
            defer{sqlite3_finalize(updStmt)}
            guard sqlite3_bind_double(updStmt,1,job.updated.timeIntervalSince1970)==SQLITE_OK,
                  data.withUnsafeBytes({sqlite3_bind_blob(updStmt,2,$0.baseAddress,Int32($0.count),transient)})==SQLITE_OK,
                  sqlite3_bind_text(updStmt,3,jobId,-1,transient)==SQLITE_OK,
                  sqlite3_step(updStmt)==SQLITE_DONE else{throw Fault.database}
        }
    }
    func write(_ job:Job,changedSteps:Set<UUID>?=nil,protectResult:Bool=false) throws {
        try queue.sync{
            do{try writeUnlocked(job,changedSteps:changedSteps)}
            catch{
                if protectResult,let ids=changedSteps {
                    hasPending=true
                    let previous=(try? readStepsUnlocked(jobId:job.id.uuidString)) ?? []
                    try pending.save(job,ids:ids,previous:previous)
                }
                throw error
            }
            if hasPending {pending.clear(job.id,steps:changedSteps ?? Set(job.steps.map{$0.id}))}
        }
    }
    func remove(_ id:UUID) throws {try removeFamily([id])}
    func removeFamily(_ ids:[UUID]) throws {
        try queue.sync {
            guard sqlite3_exec(db,"BEGIN IMMEDIATE",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
            do {
                let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
                for id in ids {
                    let idStr=id.uuidString
                    var sStmt:OpaquePointer?
                    guard sqlite3_prepare_v2(db,"DELETE FROM step WHERE job_id=?",-1,&sStmt,nil)==SQLITE_OK else{throw Fault.database}
                    defer{sqlite3_finalize(sStmt)}
                    guard sqlite3_bind_text(sStmt,1,idStr,-1,transient)==SQLITE_OK,sqlite3_step(sStmt)==SQLITE_DONE else{throw Fault.database}
                    var stmt:OpaquePointer?
                    guard sqlite3_prepare_v2(db,"DELETE FROM job WHERE id=?",-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
                    defer{sqlite3_finalize(stmt)}
                    guard sqlite3_bind_text(stmt,1,idStr,-1,transient)==SQLITE_OK,sqlite3_step(stmt)==SQLITE_DONE else{throw Fault.database}
                }
                guard sqlite3_exec(db,"COMMIT",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
            } catch {
                sqlite3_exec(db,"ROLLBACK",nil,nil,nil)
                throw error
            }
        }
    }
}
