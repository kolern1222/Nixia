import Foundation
import SQLite3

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
            var needsMigration=false
            while true {
                let result=sqlite3_step(stmt)
                if result==SQLITE_DONE {break}
                guard result==SQLITE_ROW,let key=sqlite3_column_text(stmt,0),
                      let bytes=sqlite3_column_blob(stmt,1) else{throw Fault.database}
                let payload=Data(bytes:bytes,count:Int(sqlite3_column_bytes(stmt,1)))
                let old=try JSONDecoder().decode(Job.self,from:payload)
                guard old.id.uuidString==String(cString:key),sqlite3_column_int(stmt,2)==0,
                      Set(old.steps.map(\.id)).count==old.steps.count else{throw Fault.invalidRecord}
                needsMigration=true
            }
            guard needsMigration else{
                guard sqlite3_exec(db,"COMMIT",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
                return
            }
            let migrate="""
            INSERT INTO step(job_id,step_id,ord,payload)
              SELECT j.id,upper(json_extract(e.value,'$.id')),e.key,CAST(e.value AS BLOB)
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
    private func prepareStepReader(single:Bool=false) throws -> OpaquePointer {
        var stmt:OpaquePointer?
        let query=single
            ? "SELECT step_id,payload FROM step WHERE job_id=? AND step_id=?"
            : "SELECT step_id,payload FROM step WHERE job_id=? ORDER BY ord ASC"
        guard sqlite3_prepare_v2(db,query,-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
        guard let stmt else{throw Fault.database}
        return stmt
    }

    private func previousStepsUnlocked(jobId:String,ids:Set<UUID>) throws -> [RelayStep] {
        let stmt=try prepareStepReader(single:true)
        defer{sqlite3_finalize(stmt)}
        let decoder=JSONDecoder()
        var previous:[RelayStep]=[]
        for id in ids {
            previous.append(contentsOf:try readStepsUnlocked(jobId:jobId,statement:stmt,decoder:decoder,stepId:id))
        }
        return previous
    }

    private func readStepsUnlocked(jobId:String,statement stmt:OpaquePointer,decoder:JSONDecoder,stepId:UUID?=nil) throws -> [RelayStep] {
        guard sqlite3_reset(stmt)==SQLITE_OK else{throw Fault.database}
        let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt,1,jobId,-1,transient)==SQLITE_OK else{throw Fault.database}
        if let stepId {
            guard sqlite3_bind_text(stmt,2,stepId.uuidString,-1,transient)==SQLITE_OK else{throw Fault.database}
        }
        var steps:[RelayStep]=[]
        while true {
            let code=sqlite3_step(stmt)
            if code==SQLITE_DONE{return steps}
            guard code==SQLITE_ROW,let blob=sqlite3_column_blob(stmt,1),let key=sqlite3_column_text(stmt,0) else{throw Fault.database}
            let data=Data(bytes:blob,count:Int(sqlite3_column_bytes(stmt,1)))
            let step=try decoder.decode(RelayStep.self,from:data)
            guard step.id.uuidString==String(cString:key) else{throw Fault.invalidRecord}
            steps.append(step)
        }
    }
    private func readUnlocked(id:UUID?=nil) throws -> [Job] {
        var stmt:OpaquePointer?
        let query=id==nil ? "SELECT id,payload,updated FROM job ORDER BY updated DESC" : "SELECT id,payload,updated FROM job WHERE id=?"
        guard sqlite3_prepare_v2(db,query,-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
        defer{sqlite3_finalize(stmt)}
        if let id {
            guard sqlite3_bind_text(stmt,1,id.uuidString,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))==SQLITE_OK else{throw Fault.database}
        }
        let stepReader=try prepareStepReader()
        defer{sqlite3_finalize(stepReader)}
        let decoder=JSONDecoder()
        var jobs:[Job]=[]
        while true {
            let code=sqlite3_step(stmt)
            if code==SQLITE_DONE{return jobs}
            guard code==SQLITE_ROW,let blob=sqlite3_column_blob(stmt,1),let key=sqlite3_column_text(stmt,0) else{throw Fault.database}
            let data=Data(bytes:blob,count:Int(sqlite3_column_bytes(stmt,1)))
            var job=try decoder.decode(Job.self,from:data)
            guard job.id.uuidString==String(cString:key) else{throw Fault.invalidRecord}
            // Streaming checkpoints touch only the ordering column.
            let timestamp=sqlite3_column_double(stmt,2)
            if timestamp.isFinite && timestamp>job.updated.timeIntervalSince1970 {
                job.updated=Date(timeIntervalSince1970:timestamp)
            }
            let splitSteps=try readStepsUnlocked(jobId:job.id.uuidString,statement:stepReader,decoder:decoder)
            if !splitSteps.isEmpty {job.steps=splitSteps}
            jobs.append(job)
        }
    }
    private func upsertStepsUnlocked(_ job:Job,only ids:Set<UUID>?=nil) throws {
        guard ids?.isEmpty != true else{return}
        let jobId=job.id.uuidString
        let encoder=JSONEncoder()
        var pending=ids ?? []
        var stmt:OpaquePointer?
        guard sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO step(job_id,step_id,ord,payload) VALUES(?,?,?,?)",-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
        defer{sqlite3_finalize(stmt)}
        let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        for (ord,step) in job.steps.enumerated() {
            if ids != nil && pending.remove(step.id)==nil {continue}
            let data=try encoder.encode(step)
            guard sqlite3_reset(stmt)==SQLITE_OK else{throw Fault.database}
            guard sqlite3_bind_text(stmt,1,jobId,-1,transient)==SQLITE_OK,
                  sqlite3_bind_text(stmt,2,step.id.uuidString,-1,transient)==SQLITE_OK,
                  sqlite3_bind_int(stmt,3,Int32(ord))==SQLITE_OK,
                  data.withUnsafeBytes({sqlite3_bind_blob(stmt,4,$0.baseAddress,Int32($0.count),transient)})==SQLITE_OK,
                  sqlite3_step(stmt)==SQLITE_DONE else{throw Fault.database}
        }
        guard pending.isEmpty else{throw Fault.invalidRecord}
    }
    private func writeUnlocked(_ job:Job,changedSteps:Set<UUID>?=nil) throws {
        // 使用 SAVEPOINT，兼顾独立调用与 save/detach 的外层 BEGIN IMMEDIATE 事务。
        guard sqlite3_exec(db,"SAVEPOINT write_job",nil,nil,nil)==SQLITE_OK else{throw Fault.database}
        do {
            let jobId=job.id.uuidString
            var meta=job
            meta.steps=[]
            var stmt:OpaquePointer?
            guard sqlite3_prepare_v2(db,"INSERT INTO job VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET updated=max(job.updated,excluded.updated),payload=excluded.payload",-1,&stmt,nil)==SQLITE_OK else{throw Fault.database}
            defer{sqlite3_finalize(stmt)}
            let data=try JSONEncoder().encode(meta)
            let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
            guard sqlite3_bind_text(stmt,1,jobId,-1,transient)==SQLITE_OK,
                  sqlite3_bind_double(stmt,2,job.updated.timeIntervalSince1970)==SQLITE_OK,
                  data.withUnsafeBytes({sqlite3_bind_blob(stmt,3,$0.baseAddress,Int32($0.count),transient)})==SQLITE_OK,
                  sqlite3_step(stmt)==SQLITE_DONE else{throw Fault.database}
            if let changedSteps {
                // Append/update only. Other running steps may already be newer on disk.
                try upsertStepsUnlocked(job,only:changedSteps)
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
                try upsertStepsUnlocked(job)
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
    func readJob(_ id:UUID) throws -> Job? {
        try queue.sync{try readUnlocked(id:id).first}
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
                    let previous=(try? previousStepsUnlocked(jobId:job.id.uuidString,ids:ids)) ?? []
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
