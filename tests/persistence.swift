
// Persist a sibling checkpoint, then complete only the faster runner.
let parallel492=Coordinator(folder:directory.appendingPathComponent("parallel492"))
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":90,"weekly":75]
parallel492.newDraft(text:"parallel-checkpoint-492",via:.deepseek)
parallel492.setWorkspaceMode("off")
parallel492.nameSpace("保存检查")
let space492=parallel492.space!
let message492=WorkMail(recipient:"Flash",body:"check",excerpt:"")
assert(parallel492.postMail(message492)==nil)
parallel492.parallelMode=true
parallel492.parallelPeers=[ParallelPeer(runner:.acp)]
parallel492.submitParallel()
assert(parallel492.busy && parallel492.job.steps.count==2)
let owner492=parallel492.job.id
var other492=parallel492.job.steps[1]
other492.output="stored sibling stream"
let checkpoint492=Date()
try parallel492.store!.writeSteps([(ord:1,step:other492)],jobId:owner492,updated:checkpoint492)
let stored492=try parallel492.store!.read().first{$0.id==owner492}!
assert(stored492.updated.timeIntervalSince1970>=checkpoint492.timeIntervalSince1970)
parallel492.jobLastWrite[owner492]=Date()
parallel492.newSpaceTask(space492)
assert(parallel492.job.id != owner492 && parallel492.mailRows.contains{$0.id==message492.id})
assert(parallel492.archiveMail(message492.id) != nil)
waitForTask{parallel492.jobs.first{$0.id==owner492}?.steps.first?.status == .received}
let partial492=try parallel492.store!.read().first{$0.id==owner492}!
assert(partial492.steps.count==2 && partial492.steps[1]==other492)
waitForTask{!parallel492.anyBusy}
let final492=try parallel492.store!.read().first{$0.id==owner492}!
assert(final492.steps.allSatisfy{$0.status == .received && !$0.output.isEmpty})
assert(parallel492.archiveMail(message492.id)==nil)
print("v492 sibling checkpoint survives actual parallel completion and background archive OK")

let lane493=Coordinator(folder:directory.appendingPathComponent("lane493"))
lane493.newDraft(text:"parallel-checkpoint-492",via:.deepseek)
lane493.setWorkspaceMode("off")
var history493=lane493.job
let old493=RelayStep(plan:Plan(runner:.agy,text:"old"),status:.opened)
history493.steps=[old493]
assert(lane493.persist(history493))
lane493.parallelMode=true
lane493.parallelPeers=[ParallelPeer(runner:.acp)]
lane493.submitParallel()
lane493.shown=old493.id
assert(lane493.canStopCurrent && !lane493.canStopStep(old493.id))
let target493=lane493.job.steps.last!.id
lane493.stopStep(target493)
assert(!lane493.phase.contains("正在停止"))
assert(!lane493.canStopStep(target493) && lane493.canStopCurrent)
waitForTask{!lane493.busy}
assert(lane493.job.steps[1].status == .received && lane493.job.steps[2].status == .stopped)
print("v493 historical selection and independent cancellation OK")

let folder494=directory.appendingPathComponent("fault494")
let db494=folder494.appendingPathComponent("tasks.sqlite").path
let owner494=Coordinator(folder:folder494)
func blockFinal494(_ block:Bool) {
    rawSQL(db494){ h in
        let sql=block ? "CREATE TRIGGER fail494 BEFORE INSERT ON step WHEN json_extract(CAST(NEW.payload AS TEXT),'$.status')='received' BEGIN SELECT RAISE(ABORT,'fail'); END" : "DROP TRIGGER fail494"
        assert(sqlite3_exec(h,sql,nil,nil,nil)==SQLITE_OK)
    }
}
for queued494 in [false,true] {
    blockFinal494(true)
    let text494=queued494 ? "queue save fault" : "foreground save fault"
    let id494:UUID
    if queued494 {
        schedule(owner494,text494)
        id494=owner494.waiting.first!.id
        owner494.beginQueue()
        assert(owner494.active != nil)
    }else{
        owner494.newDraft(text:text494,via:.deepseek)
        owner494.setWorkspaceMode("off")
        id494=owner494.job.id
        owner494.submit()
        assert(owner494.busy)
    }
    waitForTask{owner494.active==nil && !owner494.anyBusy}
    let result494=owner494.jobs.first{$0.id==id494}!.steps.last!
    assert(result494.status == .received && !result494.output.isEmpty)
    assert(owner494.unsavedResults[id494]==[result494.id])
    owner494.retryResults()
    assert(!owner494.fault.isEmpty)
    owner494.delete(jobId:id494)
    assert(owner494.jobs.contains{$0.id==id494})
    owner494.newDraft(text:"untouched draft",via:.deepseek)
    assert(owner494.persist(owner494.job) && !owner494.fault.isEmpty)
    blockFinal494(false)
    owner494.retryResults()
    assert(owner494.fault.isEmpty && owner494.draft.text=="untouched draft" && !owner494.automatic)
    var late494=result494
    late494.status = .running
    late494.output="stale"
    let orderBefore494=try owner494.store!.read().map{$0.id}
    try owner494.store!.writeSteps([(0,late494),(1,RelayStep(plan:late494.plan))],jobId:id494,updated:Date())
    let orderAfter494=try owner494.store!.read().map{$0.id}
    assert(orderBefore494==orderAfter494)
    let saved494=try owner494.store!.read().first{$0.id==id494}!
    assert(saved494.steps==[result494] && saved494.queuedAt==nil)
}
print("v494 foreground and queue result retry, draft preservation and stale checkpoints OK")

let dir497=directory.appendingPathComponent("guard497")
let desk497=Coordinator(folder:dir497)
desk497.newDraft(text:"original",via:.deepseek)
desk497.bindWorkspace(v496Repo)
desk497.setWorkspaceMode("turbo")
desk497.submit(asyncGit:true)
assert(desk497.preparingGit)
desk497.draft.text="later draft"
waitForTask{!desk497.preparingGit}
assert(desk497.draft.text=="later draft" && desk497.job.steps.isEmpty && !desk497.busy)
desk497.parallelMode=true
desk497.parallelPeers=[ParallelPeer(runner:.acp)]
desk497.submitParallel(asyncGit:true)
assert(desk497.preparingGit)
desk497.attachedFiles=[AttachedFile(path:"test",fullPath:"test",content:"new",bytes:3)]
waitForTask{!desk497.preparingGit}
assert(desk497.attachedFiles.count==1 && desk497.job.steps.isEmpty && !desk497.busy)
desk497.compactingJobIds.insert(desk497.job.id)
assert(!desk497.executionAllowed)
desk497.compactingJobIds.removeAll()
var job497=Job()
job497.draft=Plan(runner:.codex,model:"small",text:"test")
var step497=RelayStep(plan:Plan(runner:.codex,model:"large",text:"old"),status:.received)
step497.usage=InputUsage(input:2200,cached:0,output:200,contextWindow:512000)
step497.worktreePath=Coordinator.worktreeRootDir.appendingPathComponent("missing497").path
job497.steps=[step497]
assert(desk497.contextBudgetInfo(for:job497).modelLimit==200000)
assert(desk497.persist(job497))
desk497.select(job497)
let path497=dir497.appendingPathComponent("tasks.sqlite").path
rawSQL(path497){h in
    assert(sqlite3_exec(h,"CREATE TRIGGER fail497 BEFORE INSERT ON step BEGIN SELECT RAISE(ABORT,'fail'); END",nil,nil,nil)==SQLITE_OK)
}
desk497.cleanupWorktree(step497.id)
assert(desk497.unsavedResults[job497.id]==[step497.id] && desk497.job.steps[0].worktreeCleaned==true)
assert(!desk497.canMutateGit)
rawSQL(path497){h in assert(sqlite3_exec(h,"DROP TRIGGER fail497",nil,nil,nil)==SQLITE_OK)}
desk497.retryResults()
let saved497=try desk497.store!.read().first{$0.id==job497.id}!
assert(saved497.steps[0].worktreeCleaned==true && desk497.unsavedResults.isEmpty)
print("v497 async send, parallel attachments, compaction guard, model window and worktree retry OK")

// The confirmation belongs to the repository that produced the row, even after a refresh.
let repo498=directory.appendingPathComponent("git498")
let repoOther498=directory.appendingPathComponent("other498")
let odd498="new -> name\t中文.txt"
for base in [repo498,repoOther498] {
    try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true)
    for args in [["init"],["config","user.email","test@example.com"],["config","user.name","test"]] {
        assert(gitWT(base.path,args).code==0)
    }
    try "one\ntwo\nthree\nfour\nfive\nsix\n".write(to:base.appendingPathComponent("old.txt"),atomically:true,encoding:.utf8)
    assert(gitWT(base.path,["add","old.txt"]).code==0)
    assert(gitWT(base.path,["commit","-m","init"]).code==0)
    try "preserve".write(to:base.appendingPathComponent("same.txt"),atomically:true,encoding:.utf8)
}
let base498=gitWT(repo498.path,["rev-parse","HEAD"]).out.trimmingCharacters(in:.whitespacesAndNewlines)
assert(gitWT(repo498.path,["mv","old.txt",odd498]).code==0)
try "one\ntwo\nthree\nfour\nfive\nsix\nseven\n".write(to:repo498.appendingPathComponent(odd498),atomically:true,encoding:.utf8)
assert(gitWT(repo498.path,["add",odd498]).code==0)
let changes498=GitDiffHelper.loadChanges(repo498.path)
assert(changes498.contains{$0.path==odd498 && $0.oldPath=="old.txt" && $0.added==1})
let stale498=changes498.first{$0.path=="same.txt"}!
let wb498=WorkbenchController()
wb498.gitRoot=GitDiffHelper.findGitRoot(repoOther498.path)
assert(!wb498.revertGitFile(stale498,workspace:repoOther498.path))
var answer498:Bool?
wb498.revertGitFileAsync(stale498,workspace:repoOther498.path){answer498=$0}
waitForTask{answer498 != nil}
assert(answer498==false && FileManager.default.fileExists(atPath:repoOther498.appendingPathComponent("same.txt").path))
assert(gitWT(repo498.path,["add","same.txt"]).code==0)
assert(gitWT(repo498.path,["commit","-m","add and rename"]).code==0)
let compare498=GitDiffHelper.loadChanges(repo498.path,baseRef:base498)
assert(compare498.contains{$0.path==odd498 && $0.added==1 && $0.oldPath=="old.txt"})
let added498=compare498.first{$0.path=="same.txt"}!
assert(added498.comparisonBase==base498 && added498.comparisonTree != nil)
wb498.gitRoot=GitDiffHelper.findGitRoot(repo498.path)
wb498.overrideGitBaseRef=base498
assert(wb498.revertGitFile(added498,workspace:repo498.path))
assert(gitWT(repo498.path,["diff","--cached","--quiet"]).code==0)
assert(!FileManager.default.fileExists(atPath:repo498.appendingPathComponent("same.txt").path))
print("v498 rename stats, comparison index and stale revert guards OK")

let folder498=directory.appendingPathComponent("recover498")
let path498=folder498.appendingPathComponent("tasks.sqlite").path
let live498=try Ledger(folder:folder498)
var result498=Job()
result498.steps=[RelayStep(plan:Plan(runner:.deepseek,text:"test")),RelayStep(plan:Plan(runner:.acp,text:"sibling"))]
try live498.write(result498)
let id498=result498.steps[0].id
result498.steps[0].status = .received
result498.steps[0].output="saved after crash"
rawSQL(path498){h in assert(sqlite3_exec(h,"CREATE TRIGGER fail498 BEFORE INSERT ON step BEGIN SELECT RAISE(ABORT,'fail'); END",nil,nil,nil)==SQLITE_OK)}
do{
    try live498.write(result498,changedSteps:[id498],protectResult:true)
    assertionFailure("write should fail")
}catch{}
let pending498=PendingResults(folder:folder498)
let corrupt498=pending498.directory.appendingPathComponent("broken.json")
try "broken".write(to:corrupt498,atomically:true,encoding:.utf8)
let blocked498=try Ledger(folder:folder498)
let restored498=try blocked498.restore().first!
assert(restored498.steps[0]==result498.steps[0] && restored498.steps[1].status == .interrupted)
assert(blocked498.pendingOnLoad[result498.id]?.contains(id498)==true && blocked498.skippedRecovery==1)
rawSQL(path498){h in assert(sqlite3_exec(h,"DROP TRIGGER fail498",nil,nil,nil)==SQLITE_OK)}
let complete498=try Ledger(folder:folder498)
let recovered498=try complete498.restore().first!
assert(recovered498.steps[0]==result498.steps[0] && recovered498.steps[1].status == .interrupted)
let files498=try FileManager.default.contentsOfDirectory(atPath:pending498.directory.path)
assert(files498==["broken.json"])
try pending498.save(result498,ids:[id498],previous:[])
result498.steps[0].output="newer disk record"
try live498.write(result498,changedSteps:[id498])
try pending498.save(recovered498,ids:[id498],previous:[])
let newer498=try Ledger(folder:folder498).restore().first!
assert(newer498.steps[0].output=="newer disk record")
print("v498 failed write restart, sibling interruption, corrupt file isolation and stale replay OK")

let compact499=Data("{\"usage\":{\"input\":72,\"cached\":5}}\n{\"error\":\"timeout\"}\n".utf8)
assert(Coordinator.compactResponse(compact499).usage?.input==72)
assert(Coordinator.compactResponse(compact499).text==nil)
let done499=compact499+Data("{\"done\":true,\"text\":\"ok\",\"usage\":{\"input\":72,\"cached\":5}}\n".utf8)
assert(Coordinator.compactResponse(done499).usage?.input==72 && Coordinator.compactResponse(done499).text=="ok")
let desk499=Coordinator(folder:directory.appendingPathComponent("snap499"))
desk499.newDraft(text:"retry snapshot",via:.deepseek)
desk499.bindWorkspace(v496Repo)
desk499.setWorkspaceMode("turbo")
let loose499=v496Repo.appendingPathComponent("loose-local.txt")
let deleted499=v496Repo.appendingPathComponent("deleted-local.txt")
try "original".write(to:loose499,atomically:true,encoding:.utf8)
try "deleted".write(to:deleted499,atomically:true,encoding:.utf8)
desk499.submit(asyncGit:true)
waitForTask{!desk499.preparingGit && !desk499.busy}
let original499=desk499.job.steps.last!
assert(original499.untrackedBackup?["loose-local.txt"] != nil)
try "modified".write(to:loose499,atomically:true,encoding:.utf8)
try FileManager.default.removeItem(at:deleted499)
desk499.rollbackStep(original499.id)
let looseResult499=try String(contentsOf:loose499,encoding:.utf8)
let deletedResult499=try String(contentsOf:deleted499,encoding:.utf8)
assert(looseResult499=="original" && deletedResult499=="deleted")
desk499.retryStep(original499.id,bypassQuota:true)
assert(desk499.preparingGit)
desk499.draft.text="keep this"
waitForTask{!desk499.preparingGit && !desk499.busy}
assert(desk499.job.steps.count==1 && desk499.draft.text=="keep this")
desk499.retryStep(original499.id,bypassQuota:true)
waitForTask{!desk499.preparingGit && !desk499.busy}
assert(desk499.job.steps.count==2 && desk499.job.steps.last?.untrackedBackup?["loose-local.txt"] != nil)
print("v499 rollback of modified and deleted untracked files, async retry and usage fallback OK")
let queued499=Coordinator(folder:directory.appendingPathComponent("queued499"))
queued499.newDraft(text:"queued snapshot",via:.deepseek)
queued499.bindWorkspace(v496Repo)
queued499.setWorkspaceMode("turbo")
let queuedJob499=queued499.job.id
queued499.enqueue()
queued499.beginQueue()
assert(queued499.worker?.preparingGit==true && queued499.active?.id==queuedJob499)
let oldWorker499=queued499.worker!
queued499.stopQueue()
assert(queued499.active==nil && queued499.waiting.first?.id==queuedJob499)
queued499.beginQueue()
waitForTask{queued499.active==nil}
assert(oldWorker499.job.steps.isEmpty && !oldWorker499.busy)
assert(queued499.jobs.first{$0.id==queuedJob499}?.steps.count==1)
assert(queued499.jobs.first{$0.id==queuedJob499}?.steps.first?.status == .received)
print("v499 queued async snapshot, stop during preparation and single restart OK")

let alias499=directory.appendingPathComponent("night-alias")
try FileManager.default.createSymbolicLink(at:alias499,withDestinationURL:v496Repo)
let aliasBackup499=UntrackedBackup.capture(["loose-local.txt"],root:alias499)
assert(aliasBackup499["loose-local.txt"]?.verifiedData()==Data("original".utf8))
let aliasSnapshot499=Coordinator.captureGitSnapshot(workspace:alias499.path)
assert(aliasSnapshot499?.backup["loose-local.txt"]==aliasBackup499["loose-local.txt"])

do {
    let sandbox=URL(fileURLWithPath:CommandLine.arguments[1])
    let filler=sandbox.appendingPathComponent("UntrackedBackup/capacity-test")
    try Data().write(to:filler,options:.withoutOverwriting)
    defer {try? FileManager.default.removeItem(at:filler)}
    let handle=try FileHandle(forWritingTo:filler)
    try handle.truncate(atOffset:134217728)
    try handle.close()
    let names=(1...4).map{"large-\($0)"}
    for name in names {
        try Data(repeating:42,count:2097152).write(to:v496Repo.appendingPathComponent(name))
    }
    defer {for name in names {try? FileManager.default.removeItem(at:v496Repo.appendingPathComponent(name))}}
    let report=UntrackedBackup.captureReport(names+["loose-local.txt"],root:v496Repo)
    assert(report.full && report.items==aliasBackup499)
    assert(aliasBackup499["loose-local.txt"]?.verifiedData()==Data("original".utf8))
}

do {
    let cut=Coordinator(folder:directory.appendingPathComponent("nightUsageCut"))
    cut.newDraft(text:"night-usage-cut",via:.deepseek)
    cut.setWorkspaceMode("off")
    cut.submit()
    waitForTask{!cut.busy}
    let step=cut.job.steps.last!
    assert(step.usage?.input==11 && step.output=="partial")
    let stored=try cut.store!.read().first{$0.id==cut.job.id}!
    assert(stored.steps.last?.usage==step.usage)
}

do {
    let search=Coordinator(folder:directory.appendingPathComponent("nightQuickSearch"))
    search.newDraft(text:"quick",via:.deepseek)
    search.bindWorkspace(v496Repo)
    search.setWorkspaceMode("turbo")
    let paths=(0..<6).map{"a/main.swift.\($0)"}+["z/Main.swift"]
    let entries=paths.map{WorkspaceFileEntry(url:v496Repo.appendingPathComponent($0),rel:$0,lowerRel:$0.lowercased())}
    search.workspaceCache=Coordinator.WorkspaceScanCache(root:search.effectiveWorkspacePath!,builtAt:Date(),entries:entries,truncated:false)
    let matches=search.quickSearchFiles("main.swift")
    assert(matches.count==6 && matches.first?.rel=="z/Main.swift")
    assert(search.quickSearchFiles("",limit:-1).isEmpty)
}

do {
    let scanner=Coordinator(folder:directory.appendingPathComponent("nightScan"))
    scanner.newDraft(text:"scan",via:.deepseek)
    scanner.bindWorkspace(v496Repo)
    scanner.setWorkspaceMode("turbo")
    scanner.trimTransientMemory()
    let previousVersion=scanner.workspaceCacheVersion
    var callbacks=0
    scanner.loadWorkspaceFilesAsync{_,_ in callbacks+=1}
    let pending=scanner.workspaceScan
    scanner.loadWorkspaceFilesAsync(filter:"main"){_,_ in callbacks+=1}
    assert(pending != nil && scanner.workspaceScan === pending)
    waitForTask{callbacks==2}
    assert(scanner.workspaceCacheVersion==previousVersion+1)
    scanner.loadWorkspaceFilesAsync(forceRefresh:true){urls,_ in assert(urls.isEmpty);callbacks+=1}
    scanner.trimTransientMemory()
    waitForTask{callbacks==3}
    assert(scanner.workspaceCache==nil)
}

assert(Coordinator.gitPathLine("/tmp/工程 \n")=="/tmp/工程 ")
assert(Coordinator.gitPathLine("/tmp/a\n\n")=="/tmp/a\n")
assert(Coordinator.gitPathLine("/tmp/b\r\n")=="/tmp/b\r")

do {
    let a=directory.appendingPathComponent("read-limit-a")
    let b=directory.appendingPathComponent("read-limit-b")
    let bytes=Data(repeating:65,count:65536)
    try bytes.write(to:a)
    try bytes.write(to:b)
    assert(BoundedFile.read(a,limit:65536)==bytes)
    assert(BoundedFile.read(a,limit:65535)==nil)
    assert(BoundedFile.identical(a,b))
    try (bytes+Data([1])).write(to:b)
    assert(!BoundedFile.identical(a,b))
    assert(BoundedFile.tail(a,limit:0)==Data())
    assert(BoundedFile.tail(b,limit:2)==Data([65,1]))
    assert(BoundedFile.tail(b,limit:131072)==bytes+Data([1]))
    let item=GitChangeFile(path:b.lastPathComponent,status:"U",added:0,deleted:0,isUntracked:true)
    assert(GitDiffHelper.loadDiff(directory.path,file:item).contains("64 KB"))
}

do {
    let sleeper=Process(),input=Pipe(),output=Pipe()
    sleeper.executableURL=URL(fileURLWithPath:"/bin/sleep")
    sleeper.arguments=["10"]
    sleeper.standardInput=input
    sleeper.standardOutput=output
    let request=HostRequest(dsTokens:"0",codexFloor:"0",action:"compact",kind:"deepseek",model:"",reviewer:"",effort:"off",text:"timeout")
    try sleeper.run()
    let start=Date()
    let result=Coordinator.readAuxiliaryResponse(sleeper,input:input,output:output,request:request,timeout:0.2)
    assert(result.isEmpty && !sleeper.isRunning && Date().timeIntervalSince(start)<6)
}

do {
    let process=Process(),out=Pipe(),err=Pipe()
    process.executableURL=URL(fileURLWithPath:"/bin/sh")
    process.arguments=["-c","printf 123456; printf abc >&2; exit 7"]
    process.standardOutput=out
    process.standardError=err
    try! process.run()
    let parts=ProcessOutput.drain(process,streams:[(out.fileHandleForReading,4),(err.fileHandleForReading,3)])
    process.waitUntilExit()
    assert(process.terminationStatus==7)
    assert(parts[0].data==Data("1234".utf8) && parts[0].truncated)
    assert(parts[1].data==Data("abc".utf8) && !parts[1].truncated)
}

do {
    let process=Process(),pipe=Pipe()
    process.executableURL=URL(fileURLWithPath:"/bin/sh")
    process.arguments=["-c","printf 123456"]
    process.standardOutput=pipe
    try! process.run()
    let part=ProcessOutput.drain(process,streams:[(pipe.fileHandleForReading,3)],stopOnOverflow:true)[0]
    process.waitUntilExit()
    assert(part.data==Data("123".utf8) && part.truncated && part.overflowed)
}

do {
    let child=Process(),input=Pipe(),output=Pipe()
    child.executableURL=URL(fileURLWithPath:"/bin/sh")
    child.arguments=["-c","cat >/dev/null; sleep 5 & printf complete"]
    child.standardInput=input
    child.standardOutput=output
    let request=HostRequest(dsTokens:"0",codexFloor:"0",action:"compact",kind:"deepseek",model:"",reviewer:"",effort:"off",text:"fixture")
    try child.run()
    let start=Date()
    let result=Coordinator.readAuxiliaryResponse(child,input:input,output:output,request:request,timeout:2)
    assert(result==Data("complete".utf8) && !child.isRunning && Date().timeIntervalSince(start)<4)
}

do {
    let root=directory.appendingPathComponent("snapshot-budget")
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    let names=(0..<4).map{"full-\($0)"}
    for name in names {
        try Data(repeating:21,count:2*1024*1024).write(to:root.appendingPathComponent(name))
    }
    try Data([1]).write(to:root.appendingPathComponent("extra"))
    let result=UntrackedBackup.captureReport(names+["extra"],root:root)
    assert(result.items.count==4 && result.items["extra"]==nil && result.full)
    assert(result.items[names[0]]?.verifiedData()?.count==2*1024*1024)
}

do {
    let batch=Coordinator.StreamBatch()
    for i in 0..<500 {
        let event=ToolTrace(id:"a",kind:"command",title:"test",output:String(i),status:"running")
        let first=batch.append(phase:nil,textDelta:"x",stageId:"one",stageDelta:"y",fileRead:"file",toolEvent:event)
        assert(first==(i==0))
    }
    for id in ["b","a"] {
        let event=ToolTrace(id:id,kind:"command",title:"test",status:"done")
        _=batch.append(phase:nil,textDelta:nil,stageId:nil,stageDelta:nil,fileRead:nil,toolEvent:event)
    }
    let result=batch.drain()!
    assert(result.toolEvents.map{$0.id}==["a","b","a"])
    assert(result.toolEvents[0].output=="499")
    assert(result.textDelta.count==500 && result.stageDeltas[0].1.count==500)
    assert(result.fileReads==["file"] && batch.drain()==nil)
}

do {
    var current=Coordinator.StreamBatch()
    _=current.append(phase:nil,textDelta:"old",stageId:"plan",stageDelta:"A",fileRead:nil,toolEvent:nil)
    let prior=Coordinator.StreamBatch.rotate(&current)
    _=current.append(phase:nil,textDelta:"new",stageId:"plan",stageDelta:"B",fileRead:nil,toolEvent:nil)
    let first=prior.drain()!
    assert(first.textDelta=="old" && first.stageDeltas.first?.1=="A")
    assert(prior.drain()==nil)
    let second=current.drain()!
    assert(second.textDelta=="new" && second.stageDeltas.first?.1=="B")
}

do {
    let process=Process(),pipe=Pipe()
    process.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
    process.arguments=["-c","import os,time\nfor b in '{\"delta\":\"夜🌃\"}\\ninvalid\\n{\"delta\":\"尾\"}'.encode(): os.write(1,bytes([b]));time.sleep(0.001)"]
    process.standardOutput=pipe
    try process.run()
    var events:[String]=[]
    var before:[Int]=[]
    let drops=HostEventReader.read(pipe.fileHandleForReading,process:process,limit:1024){event,observed in
        before.append(observed.decode)
        if let text=event.delta {events.append(text)}
    }
    process.waitUntilExit()
    assert(events==["夜🌃","尾"] && before==[0,1] && drops.decode==1 && drops.oversized==0)
}

do {
    let file=directory.appendingPathComponent("preview-84.txt")
    let content=Data("甲\r\n乙\n".utf8)
    try content.write(to:file)
    assert(WorkbenchController.loadPreviewLines(file,limit:content.count)==["甲","乙",""])
    assert(WorkbenchController.loadPreviewLines(file,limit:content.count-1)==nil)
    try Data([0,1]).write(to:file)
    assert(WorkbenchController.loadPreviewLines(file,limit:10)==nil)
}

do {
    let controller=WorkbenchController()
    controller.openChangesForDirectory(repo498.path,label:"compare",baseRef:base498)
    controller.closePane()
    assert(!controller.isOpen && !controller.gitLoading)
    assert(controller.overrideGitPath==nil && controller.overrideGitLabel==nil && controller.overrideGitBaseRef==nil)
    RunLoop.current.run(until:Date().addingTimeInterval(0.1))
    assert(controller.gitRoot==nil && controller.selectedDiffPath==nil)
}

do {
    let root=directory.appendingPathComponent("failed-autosave")
    let owner=Coordinator(folder:root)
    owner.newDraft(text:"fixture",via:.deepseek)
    assert(owner.persist(owner.job))
    let file=root.appendingPathComponent("tasks.sqlite").path
    rawSQL(file){h in
        assert(sqlite3_exec(h,"CREATE TRIGGER fail87 BEFORE UPDATE ON job BEGIN SELECT RAISE(ABORT,'fail'); END",nil,nil,nil)==SQLITE_OK)
    }
    owner.scheduleMetaCheckpoint(owner.job)
    waitForTask{owner.checkpointTickets.isEmpty}
    assert(owner.banner.contains("自动保存失败") && owner.fault.isEmpty)
    rawSQL(file){h in assert(sqlite3_exec(h,"DROP TRIGGER fail87",nil,nil,nil)==SQLITE_OK)}
    owner.scheduleMetaCheckpoint(owner.job)
    waitForTask{owner.checkpointTickets.isEmpty}
    assert(owner.banner.isEmpty)
}

do {
    let root=directory.appendingPathComponent("unborn-preview")
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    assert(gitWT(root.path,["init"]).code==0)
    let name="首个 [ab] 文件.txt"
    try "first staged line\n".write(to:root.appendingPathComponent(name),atomically:true,encoding:.utf8)
    assert(gitWT(root.path,["--literal-pathspecs","add","--",name]).code==0)
    let row=GitDiffHelper.loadChanges(root.path).first{$0.path==name}!
    assert(GitDiffHelper.loadDiff(root.path,file:row).contains("+first staged line"))
}

do {
    let child=Process(),pipe=Pipe()
    child.executableURL=URL(fileURLWithPath:"/bin/sh")
    child.arguments=["-c","sleep 5 & printf '{}'"]
    child.standardOutput=pipe
    try child.run()
    let start=Date()
    let result=ProcessOutput.drain(child,streams:[(pipe.fileHandleForReading,4*1024*1024)],stopOnOverflow:true)[0]
    child.waitUntilExit()
    assert(!result.overflowed && result.data==Data("{}".utf8))
    assert(Date().timeIntervalSince(start)<4)
}

do {
    let child=Process(),pipe=Pipe()
    child.executableURL=URL(fileURLWithPath:"/bin/sh")
    child.arguments=["-c","sleep 5 & printf '{\"delta\":\"end\"}'"]
    child.standardOutput=pipe
    try child.run()
    var deltas:[String]=[]
    let start=Date()
    HostEventReader.read(pipe.fileHandleForReading,process:child,limit:1024){event,_ in
        if let text=event.delta {deltas.append(text)}
    }
    child.waitUntilExit()
    assert(deltas==["end"] && Date().timeIntervalSince(start)<4)
}

do {
    let prior=pet.monitor,wasExiting=pet.exiting
    let child=Process(),pipe=Pipe()
    child.executableURL=URL(fileURLWithPath:"/bin/cat")
    child.standardInput=pipe
    try child.run()
    pet.monitor=child
    pet.exiting=false
    pet.startMonitor()
    assert(pet.monitor===child)
    try pipe.fileHandleForWriting.close()
    child.waitUntilExit()
    pet.exiting=true
    pet.startMonitor()
    assert(pet.monitor===child)
    pet.monitor=prior
    pet.exiting=wasExiting
}

do {
    let preview=WorkbenchController()
    let file=directory.appendingPathComponent("large-scroll.txt")
    let other=directory.appendingPathComponent("other-scroll.txt")
    let content=String(repeating:"0123456789\n",count:8000)
    try content.write(to:file,atomically:true,encoding:.utf8)
    try content.write(to:other,atomically:true,encoding:.utf8)
    preview.openFile(file,lineRange:7000...7001)
    assert(preview.previewTarget==nil)
    waitForTask{preview.previewTarget != nil}
    let first=preview.previewTarget
    assert(first?.range.lowerBound==7000)
    preview.openFile(other,lineRange:7000...7001)
    waitForTask{preview.previewTarget != nil}
    assert(preview.previewTarget != first)
    preview.highlightRange=9000...9000
    assert(preview.previewTarget==nil)
}

do {
    let preview=WorkbenchController()
    preview.previewLines=["# 标题","","正文",""]
    let expected=MarkdownParser.blocks("# 标题\n\n正文\n",useCache:false)
    assert(preview.previewMarkdownBlocks==expected)
    assert(preview.previewMarkdownBlocks==expected)
    preview.previewLines[0]="# 不同"
    assert(preview.previewMarkdownBlocks != expected)
    preview.previewLines=[]
    assert(preview.previewMarkdownBlocks==MarkdownParser.blocks("",useCache:false))
}

do {
    let root=directory.appendingPathComponent("pinned-empty")
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    let url=root.appendingPathComponent("note.txt")
    assert(gitWT(root.path,["init"]).code==0)
    try "old\n".write(to:url,atomically:true,encoding:.utf8)
    assert(gitWT(root.path,["add","note.txt"]).code==0)
    assert(gitWT(root.path,["-c","user.name=Nixia","-c","user.email=test@localhost","commit","-m","initial"]).code==0)
    try "index\n".write(to:url,atomically:true,encoding:.utf8)
    assert(gitWT(root.path,["add","note.txt"]).code==0)
    let row=GitDiffHelper.loadChanges(root.path,baseRef:"HEAD").first!
    try "old\n".write(to:url,atomically:true,encoding:.utf8)
    assert(GitDiffHelper.loadDiff(root.path,file:row).contains("无文本差异"))
    let controller=WorkbenchController()
    controller.openChangesForDirectory(root.path,label:"base",baseRef:"HEAD")
    controller.selectedDiffPath="other.txt"
    controller.selectedDiffText="stale"
    controller.selectDiffFile(row,workspace:root.path)
    assert(controller.selectedDiffText.isEmpty)
    controller.selectedDiffText="stale"
    controller.clearOverrideGit(workspace:root.path)
    assert(controller.selectedDiffPath==nil && controller.selectedDiffText.isEmpty)
    controller.closePane()
}

do {
    let root=directory.appendingPathComponent("git-status-unicode")
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    assert(gitWT(root.path,["init"]).code==0)
    assert(GitDiffHelper.readChanges(root.path)?.isEmpty==true)
    let names=["\u{FFFD}-valid.txt","\u{0301}-leading.txt"]
    for name in names {try "x".write(to:root.appendingPathComponent(name),atomically:true,encoding:.utf8)}
    let rows=GitDiffHelper.readChanges(root.path)!
    assert(Set(rows.map(\.path))==Set(names))
    assert(GitDiffHelper.readChanges(root.path,baseRef:"missing")==nil)
}

// Render aggregate values are computed outside SwiftUI, including unknown-kind duration.
do {
    let kinds: [String] = ["read","search","edit","write","command","unknown"]
    let states: [String] = ["failed","done","running"]
    let counts: [Int] = [0,1,6,159,160,161]
    for count in counts {
        var rows: [ToolTrace] = []
        for i in 0..<count {
            let id: String = String(i)
            let kind: String = kinds[i % kinds.count]
            let status: String = states[i % states.count]
            let duration: Int? = i % 4 == 0 ? nil : i
            let row = ToolTrace(id:id,kind:kind,title:"t",detail:nil,output:nil,
                                exitCode:nil,durationMs:duration,status:status)
            rows.append(row)
        }
        let summary = ToolTimelineSummary(rows)
        // Keep the reference calculations independent of the production single-pass helper.
        let expectedFailures: Int = rows.filter { $0.status == "failed" }.count
        let expectedRunning: ToolTrace? = rows.last { $0.status == "running" }
        let expectedReads: Int = rows.filter { $0.kind == "read" || $0.kind == "search" }.count
        let expectedEdits: Int = rows.filter { $0.kind == "write" || $0.kind == "edit" }.count
        let expectedCommands: Int = rows.filter { $0.kind == "command" }.count
        let durations: [Int] = rows.compactMap { $0.durationMs }
        let expectedTotal: Int = durations.reduce(0) { accumulated, next in accumulated + next }
        assert(summary.failCount == expectedFailures)
        assert(summary.runningTrace == expectedRunning)
        assert(summary.readN == expectedReads)
        assert(summary.editN == expectedEdits)
        assert(summary.cmdN == expectedCommands)
        assert(summary.totalMs == expectedTotal)
    }
}

// Public submit -> local mock process -> original terminal outcome and saved note.
do {
    let testDir=directory.appendingPathComponent("drop-summary")
    let owner=Coordinator(folder:testDir)
    owner.returned={_,_ in}
    m.pending=false; m.limits=Limits()
    let cases:[(String,Outcome,String)]=[("done",.received,"untouched ✓"),("error",.failed,""),("eof",.interrupted,"")]
    for (tag,status,output) in cases {
        owner.newDraft(text:"repair-drop-"+tag,via:.deepseek)
        owner.submit()
        waitForTask{!owner.busy}
        let step=owner.job.steps.last!
        assert(step.status==status && step.output==output && step.note.contains("解码失败 257 条"))
        assert(owner.banner==step.note)
        let records=try owner.store!.read()
        assert(records.first{$0.id==owner.job.id}?.steps.last?.note==step.note)
    }
}

// Deliberately corrupt only an isolated test coordinator's launch registration.
// This branch is not known to arise through a normal submit/parallel/resume.
do {
    for scenario in ["missing-map","wrong-map","stale-ticket","missing-ticket","disk-only","missing-row","terminal-row"] {
        let ledger=try Ledger(folder:directory.appendingPathComponent("launch-"+scenario))
        let worker=Coordinator(storage:ledger)
        let plan=Plan(runner:.codex,text:"repair-drop-done")
        let step=RelayStep(plan:plan)
        var expected=Job()
        expected.steps=[step]
        if scenario=="terminal-row" {expected.steps[0].status = .received;expected.steps[0].output="keep me"}
        let other=Job(),ticket=UUID(),newer=UUID()
        try ledger.write(other)
        if scenario != "missing-row" {try ledger.write(expected)}
        worker.job=other
        worker.jobs=["disk-only","missing-row"].contains(scenario) ? [other] : [other,expected]
        if scenario != "missing-ticket" {worker.runningTickets[step.id]=(scenario=="stale-ticket" ? newer:ticket)}
        worker.runningRunners[step.id] = .codex
        if scenario != "missing-map" {worker.runningJobIds[step.id]=(scenario=="wrong-map" ? other.id:expected.id)}
        var callbacks=0,unrecordable=0
        worker.returned={job,committed in
            callbacks+=1
            assert(job.id==expected.id && committed)
        }
        worker.unrecordableStart={_ in unrecordable+=1}
        worker.startStep(step.id,jobId:expected.id,ticket:ticket,plan:plan,context:nil,files:nil,stopAfterStage:nil,resume:nil)
        if scenario=="stale-ticket" {
            assert(worker.runningTickets[step.id]==newer && worker.runningProcs.isEmpty && callbacks==0 && unrecordable==0)
            continue
        }
        if scenario=="missing-map" {waitForTask{!worker.anyBusy}}
        let finished=try ledger.readJob(expected.id)
        assert(worker.runningTickets.isEmpty && worker.runningJobIds.isEmpty && worker.runningProcs.isEmpty && worker.liveBuffers.isEmpty)
        if scenario=="missing-row" || scenario=="terminal-row" {
            assert(callbacks==0 && unrecordable==1 && !worker.banner.isEmpty)
            if scenario=="missing-row" {assert(finished==nil)}
            else {assert(finished?.steps[0].status == .received && finished?.steps[0].output=="keep me")}
        } else {
            assert(callbacks==1 && unrecordable==0)
            if scenario=="missing-map" {assert(finished?.steps[0].status == .received && finished?.steps[0].output=="untouched ✓")}
            else {assert(finished?.steps[0].status == .failed && finished?.steps[0].output=="")}
        }
        let unrelated=try ledger.readJob(other.id)
        assert(unrelated?.steps.isEmpty==true && worker.job.id==other.id)
    }
}

// Validate append-versus-rotation using a fixture file, never the user's own log.
do {
    let file=directory.appendingPathComponent("rotate-host-test.log")
    try Data(repeating:65,count:270_000).write(to:file)
    DispatchQueue.concurrentPerform(iterations:64){i in HostErrorLog.append("worker-"+String(i),to:file)}
    let bytes=try Data(contentsOf:file)
    let lines=String(decoding:bytes,as:UTF8.self).split(separator:"\n")
    assert(bytes.count<262_144 && lines.count==64)
    for i in 0..<64 {assert(lines.filter{$0.hasSuffix("] worker-"+String(i))}.count==1)}
}

// Hand-off through the actual public manual entry points into a mock host that
// uses the real composeWithContext and checks material counts/end markers.
do {
    let deskD=Coordinator(folder:directory.appendingPathComponent("lossless-followup"))
    m.limits=Limits()
    m.pending=false
    for name in ["EXEC","EXEC_RETRY","FIX","UNICODE","SHORT","TOO_LONG"] {
        deskD.newDraft(text:"fixture",via:.brain)
        let originPlan=Plan(runner:.brain,text:"D_FIXTURE_"+name)
        var source=RelayStep(plan:originPlan,status:.received,output:"existing")
        source.packet="short plan"
        source.stageCriteria="short criteria"
        if name=="EXEC" || name=="EXEC_RETRY" {
            source.stageCriteria=String(repeating:"甲",count:9000)+"EXEC_STD_END"
            source.packet=String(repeating:"乙",count:7800)+"EXEC_PLAN_END"
        }
        if name=="FIX" {
            source.stageCriteria=String(repeating:"丙",count:15900)+"FIX_STD_END"
            source.verifyIssues=["first","FIX_ISSUE_END"]
            source.verifyVerdict="fail"
        }
        if name=="UNICODE" {source.packet=String(repeating:"e\u{0301}",count:9000)+"UNICODE_END"}
        if name=="TOO_LONG" {source.packet=String(repeating:"X",count:50000)}
        var copy=deskD.job
        copy.steps=[source]
        assert(deskD.persist(copy))
        if name=="FIX" {deskD.fixVerificationIssues(from:source,via:.codex,bypassQuota:true,preparation:.ready(nil))}
        else {deskD.executePlan(from:source,via:.codex,bypassQuota:true,preparation:.ready(nil))}
        if name=="TOO_LONG" {
            assert(!deskD.anyBusy && deskD.job.steps.count==1 && deskD.banner.contains("无法完整发送"))
        }else{
            waitForTask{!deskD.anyBusy}
            assert(deskD.job.steps.count==2 && deskD.job.steps.first==source)
            if name=="EXEC_RETRY" {
                let failed=deskD.job.steps.last!
                assert(failed.status == .failed && failed.handoffContext?.isEmpty==false)
                let reopenedD=Coordinator(folder:directory.appendingPathComponent("lossless-followup"))
                reopenedD.returned={_,_ in}
                let saved=reopenedD.jobs.first{$0.id==deskD.job.id}!
                reopenedD.select(saved)
                assert(reopenedD.job.steps.last?.handoffContext==failed.handoffContext)
                reopenedD.retryStep(failed.id,bypassQuota:true)
                waitForTask{!reopenedD.anyBusy}
                let retried=reopenedD.job.steps.last!
                assert(retried.status == .received && retried.output=="handoff fixture intact")
                assert(retried.handoffContext==failed.handoffContext)
                reopenedD.forkStep(retried.id,runner:.acp,model:"gemini-helium",effort:"low",bypassQuota:true,preparation:.ready(nil))
                waitForTask{!reopenedD.anyBusy}
                let switched=reopenedD.job.steps.last!
                assert(switched.status == .received && switched.output=="handoff fixture intact")
                assert(switched.handoffContext==failed.handoffContext)
                let count=reopenedD.job.steps.count
                reopenedD.forkStep(switched.id,runner:.brain,bypassQuota:true,preparation:.ready(nil))
                assert(reopenedD.job.steps.count==count && reopenedD.banner.contains("无法完整重发"))
                var missing=reopenedD.job
                missing.steps[missing.steps.count-1].handoffContext=nil
                assert(reopenedD.persist(missing,changedSteps:[switched.id]))
                reopenedD.retryStep(switched.id,bypassQuota:true)
                assert(reopenedD.job.steps.count==count && reopenedD.banner.contains("无法完整重发"))
            }else{
                assert(deskD.job.steps.last?.status == .received && deskD.job.steps.last?.output=="handoff fixture intact")
            }
        }
    }
}

// Brain usage is cumulative within an invocation and merged with a paused
// invocation's frozen usage exactly once, including failure and cancellation.
do {
    let deskC=Coordinator(folder:directory.appendingPathComponent("brain-cumulative-usage"))
    deskC.returned={_,_ in}
    m.limits=Limits()
    m.pending=false
    for name in ["done","error","stop","resume-done","resume-error","resume-stop","resume-no-final-usage"] {
        deskC.newDraft(text:"C_FIXTURE_"+name,via:.brain)
        deskC.submit(bypassQuota:true)
        let resumed=name.hasPrefix("resume-")
        if resumed {
            waitForTask{!deskC.anyBusy}
            let paused=deskC.job.steps.last!
            assert(paused.status == .paused && paused.usage?.input==100 && paused.usage?.output==40)
            deskC.resumeBrainStep(paused.id,bypassQuota:true,preparation:.ready(nil))
        }
        if name.hasSuffix("stop") {
            let intermediate=resumed ? 120:20
            waitForTask{deskC.job.steps.last?.usage?.input==intermediate}
            deskC.stop()
        }
        waitForTask{!deskC.anyBusy}
        let final=deskC.job.steps.last!
        let expectedInput=resumed ? 150:50
        let expectedOutput=resumed ? 45:5
        let expectedStatus:Outcome=name.hasSuffix("error") ? .failed : (name.hasSuffix("stop") ? .stopped : .received)
        assert(final.status==expectedStatus)
        assert(final.usage?.input==expectedInput && final.usage?.output==expectedOutput)
        assert(final.usage?.deepseekInput==expectedInput && final.usage?.deepseekOutput==expectedOutput)
        let restored=try deskC.store!.readJob(deskC.job.id)
        assert(restored?.steps.last?.usage==final.usage && restored?.steps.last?.status==expectedStatus)
        assert(deskC.preResumeUsage.isEmpty)
    }
}
