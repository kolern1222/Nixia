
let team=Coordinator(folder:directory.appendingPathComponent("team"))
m.info=["at":Date().timeIntervalSince1970*1000,"left":90,"weekly":75]
m.pending=false;m.relayBusy=false;m.limits=Limits()
team.newDraft(text:"接手测试",via:.codex)
team.bindWorkspace(directory)
team.setWorkspaceMode("readonly")
team.changeNative(true)
team.submit();waitForTask{!team.busy}
assert(team.links.count==1)
let rootLink=team.links[0].id
team.draft.text="保留"
let nativeRows=[ExternalTurn(question:"新任务",answer:"已交付",turnId:"next")]
assert(team.absorb(rootLink,nativeRows)==nil)
assert(team.nativePrevious?.nativeSession?.turnId=="next" && team.draft.text=="保留")
assert(team.absorb(rootLink,nativeRows) != nil && team.job.steps.count==2)
assert(team.absorb(team.links[0].id,nativeRows) != nil)
let studioBatch="@设计 设计原型\n@审阅 检查风险\n@主控 实施"
assert(team.dispatchOrders(studioBatch)==nil && team.openMailCount==3)
assert(team.dispatchOrders(studioBatch) != nil && team.dispatchOrders("@Neon 设计\n@Carbon 检查") != nil)
assert(team.openMailCount==3 && team.prepareLead("汇总") != nil)
team.draft.text=""
assert(team.prepareLead("汇总")==nil && team.draft.text=="@Astra 汇总" && !team.busy)
team.changeNative(false)
assert(team.links.isEmpty)
team.draft.route=ProjectRoute(light:true,heliumReview:true,neonLead:true)
assert(team.orders(studioBatch)?.map{$0.recipient}==["Helium","Helium","Neon"])
try preview(Studio(desk:team),570,510,"studio-preview")
print("Studio native sync, duplicate prevention, draft retention, manual route and atomic dispatch OK")

let switchDB=directory.appendingPathComponent("quick-switch")
let quickDesk=Coordinator(folder:switchDB)
quickDesk.newDraft(via:.codex)
quickDesk.bindWorkspace(directory)
quickDesk.setWorkspaceMode("readonly")
let switchID=quickDesk.job.id
quickDesk.attachedFiles=[AttachedFile(path:"example",fullPath:"/tmp/example",content:"abc",bytes:3)]
quickDesk.draft.model="codex-test"
quickDesk.draft.effort="high"
assert(quickDesk.switchWorkflow(.acp,carrying:"接着完成页面布局"))
quickDesk.draft.model="gemini-4-neon"
assert(quickDesk.switchWorkflow(.dsh))
assert(quickDesk.draft.model.isEmpty && quickDesk.draft.effort.isEmpty)
quickDesk.draft.effort="low"
assert(quickDesk.switchWorkflow(.codex,carrying:"不要覆盖"))
assert(quickDesk.draft.model=="codex-test" && quickDesk.draft.effort=="high" && quickDesk.draft.text=="接着完成页面布局")
assert(quickDesk.attachedFiles.count==1 && quickDesk.job.id==switchID && quickDesk.effectiveWorkspaceMode=="readonly" && quickDesk.job.steps.isEmpty && !quickDesk.busy)
let switchReload=Coordinator(folder:switchDB)
switchReload.select(switchReload.rootJobs.first!)
assert(switchReload.switchWorkflow(.acp) && switchReload.draft.model=="gemini-4-neon")
assert(switchReload.switchWorkflow(.dsh) && switchReload.draft.effort=="low")
switchReload.draft.text="@Flash 审阅"
assert(!switchReload.switchWorkflow(.codex) && switchReload.draft.runner == .dsh)
switchReload.draft.text="下一轮"
switchReload.parallelMode=true
assert(switchReload.switchWorkflow(.acp) && !switchReload.parallelMode)
m.tab=0;m.channel = .codex;m.draft="接着完成页面布局"
try preview(VStack{Board(m:m);Pocket(m:m)},360,690,"switch-panels")
try preview(RelayView(desk:switchReload,m:m),980,660,"switch-harness")
try preview(RelayView(desk:switchReload,m:m),840,560,"switch-narrow")
print("Workflow switching, draft conflicts, route isolation, manual mode and preferences after reload OK")

team.clearContext()
team.draft.text="切换测试"
team.toggleContext(rootLink)
assert(team.switchWorkflow(.dsh) && team.sendingContextIds==[rootLink])
assert(team.switchWorkflow(.acp) && team.sendingContextIds==[rootLink])
team.clearContext()
assert(team.switchWorkflow(.codex) && team.sendingContextIds.isEmpty)
print("Manual context and clearing survive switches")

let brainSeed=switchReload.draft.text
assert(switchReload.switchWorkflow(.brain))
assert(switchReload.outgoing.runner == .brain && switchReload.draft.text==brainSeed)
assert(switchReload.draft.chain.lead=="Astra" && switchReload.draft.chain.review=="Flash")
try preview(RelayView(desk:switchReload,m:m),840,560,"switch-brain")
switchReload.assign(ProjectRoute(light:false,heliumReview:true,neonLead:true))
for provider:Runner in [.dsh,.codex,.acp] {
    assert(switchReload.switchWorkflow(provider))
    assert(switchReload.switchWorkflow(.brain))
    assert(switchReload.outgoing.chain.lead=="Neon" && switchReload.outgoing.chain.review=="Helium")
    assert(switchReload.draft.text==brainSeed && !switchReload.busy && switchReload.job.steps.isEmpty)
}
print("Brain entry and manual role assignments survive all three workflow round trips")

let bugDesk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("regression483"))
bugDesk.newDraft(text:"first",via:.codex)
bugDesk.save()
let bugID=bugDesk.job.id
bugDesk.draft.text="新草稿"
bugDesk.attachedImages=[AttachedImage(name:"demo",path:"/tmp/test",mimeType:"image/png",bytes:5,thumbnail:nil)]
bugDesk.parallelMode=true
let branch483=bugDesk.openSideChat(from:nil,excerpt:"section")!
assert(bugDesk.attachedImages.isEmpty && !bugDesk.parallelMode)
bugDesk.draft.text="side"
var result483=RelayStep(plan:Plan(runner:.deepseek,text:"foo"))
result483.status = .received
result483.output="result"
assert(bugDesk.bringBackToMain(step:result483))
assert(bugDesk.job.id==bugID && bugDesk.draft.text=="新草稿" && bugDesk.attachedImages.count==1)
assert(bugDesk.jobs.first(where:{$0.id==branch483.id})?.draft.text=="side")
bugDesk.draft.text=""
assert(bugDesk.prepareLead("foo") != nil && !bugDesk.canImport)
bugDesk.draft.text="before finish"
bugDesk.finish()
assert(bugDesk.job.draft.text=="before finish")
bugDesk.newDraft(text:"test",via:.brain)
m.limits=Limits(codex:20,agy:0,dsTokens:0)
m.info=["at":Date().timeIntervalSince1970*1000,"left":10,"weekly":80]
bugDesk.setWorkspaceMode("turbo")
bugDesk.setStepGate(true)
assert(bugDesk.brainGuard(ProjectRoute(),startingAt:1)==nil)
bugDesk.setStepGate(false)
assert(bugDesk.brainGuard(ProjectRoute(),startingAt:1) != nil)
print("Draft, attachment isolation and Brain gate regressions OK")
bugDesk.prepareParallelSynthesis([result483.id])
assert(bugDesk.draft.text=="test")
let regression483Dir=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("prune483")
try FileManager.default.createDirectory(at:regression483Dir,withIntermediateDirectories:true)
let kept483=regression483Dir.appendingPathComponent("img-keep.png")
let old483=regression483Dir.appendingPathComponent("img-old.png")
let other483=regression483Dir.appendingPathComponent("personal.png")
for url in [kept483,old483,other483] {
    try Data([1]).write(to:url)
    try FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSince1970:0)],ofItemAtPath:url.path)
}
bugDesk.attachedImages=[AttachedImage(name:"demo",path:kept483.path,mimeType:"image/png",bytes:1,thumbnail:nil)]
bugDesk.startNewProject()
bugDesk.pruneOldAttachments(in:regression483Dir)
assert(FileManager.default.fileExists(atPath:kept483.path))
assert(FileManager.default.fileExists(atPath:other483.path))
assert(!FileManager.default.fileExists(atPath:old483.path))
let thumb483=Coordinator.previewImage(preview,maxEdge:48)!
assert(max(thumb483.size.width,thumb483.size.height)<=48)
bugDesk.switchTo(bugDesk.jobs.first{$0.id==bugID}!)
bugDesk.finish()
let count483=bugDesk.job.steps.count
bugDesk.forkStep(bugDesk.job.steps.last!.id,runner:.brain,editedText:String(repeating:"字",count:12001),bypassQuota:true)
assert(bugDesk.job.steps.count==count483 && !bugDesk.busy)
print("Attachment cleanup, downsampling, parallel synthesis and fork validation OK")

// v484: identical commits in two clones must never make rollback interchangeable.
let dir484=directory.appendingPathComponent("regression484")
let desk484=Coordinator(folder:dir484)
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":80,"weekly":80]
let clone484=directory.appendingPathComponent("copy484")
assert(gitWT(directory.path,["clone","-q",wtRepo.path,clone484.path]).code==0)
let snap484=Coordinator.captureGitSnapshot(workspace:clone484.path)!
var step484=RelayStep(plan:Plan(runner:.codex,text:"test"))
step484.status = .received
step484.output="original"
desk484.applySnapshot(snap484,to:&step484)
desk484.newDraft(text:"pending",via:.deepseek)
desk484.bindWorkspace(wtRepo)
desk484.job.steps=[step484]
assert(desk484.persist(desk484.job))
let before484=try Data(contentsOf:wtRepo.appendingPathComponent("app.txt"))
desk484.rollbackStep(step484.id)
assert(desk484.banner.contains("不一致"))
let after484=try Data(contentsOf:wtRepo.appendingPathComponent("app.txt"))
assert(before484==after484)
desk484.job.steps[0].preSnapshotIdentity=nil
desk484.rollbackStep(step484.id)
assert(desk484.banner.contains("旧快照"))
desk484.transfer(step484)
assert(desk484.draft.text=="pending")
desk484.setWorkspaceMode("readonly")
desk484.unbindWorkspace()
assert(desk484.effectiveWorkspaceMode=="off")
desk484.bindWorkspace(wtRepo)
assert(desk484.effectiveWorkspaceMode=="off")
let owner484=desk484.job.id
let branch484=desk484.openSideChat(from:nil,excerpt:"test")!
desk484.bindWorkspace(clone484)
assert(desk484.job.workspaceName==clone484.lastPathComponent)
desk484.unbindWorkspace()
assert(desk484.effectiveWorkspacePath==nil && desk484.effectiveWorkspaceMode=="off")
assert(desk484.parentJob?.workspaceName==wtRepo.lastPathComponent)
desk484.switchTo(desk484.parentJob!)
var sql484:OpaquePointer?
assert(sqlite3_open(dir484.appendingPathComponent("tasks.sqlite").path,&sql484)==SQLITE_OK)
assert(sqlite3_exec(sql484,"CREATE TRIGGER interrupt_delete BEFORE DELETE ON job WHEN OLD.id='\(owner484.uuidString)' BEGIN SELECT RAISE(ABORT,'stop'); END",nil,nil,nil)==SQLITE_OK)
desk484.delete()
let survived484=try desk484.store!.read()
assert(survived484.contains{$0.id==owner484} && survived484.contains{$0.id==branch484.id})
assert(sqlite3_exec(sql484,"DROP TRIGGER interrupt_delete",nil,nil,nil)==SQLITE_OK)
sqlite3_close(sql484)
desk484.delete()
let empty484=try desk484.store!.read()
assert(empty484.isEmpty)
print("v484 cross-clone rollback, legacy snapshots, draft, permissions, private path and atomic deletion OK")
let q484=Coordinator(folder:directory.appendingPathComponent("queue484"))
q484.newDraft(text:"单元测试后台",via:.deepseek)
q484.bindWorkspace(wtRepo)
q484.enqueue()
q484.beginQueue()
assert(q484.active != nil && m.relayBusy)
q484.newDraft(text:"前台",via:.deepseek)
q484.bindWorkspace(wtRepo)
assert(q484.queueConflict && !q484.availableIgnoringQuota)
q484.bindWorkspace(clone484)
assert(!q484.queueConflict && q484.available)
q484.submit()
assert(q484.busy && !q484.canMutateGit)
waitForTask{!q484.busy}
assert(q484.step?.status == .received && m.relayBusy)
q484.stopQueue()
waitForTask{q484.active==nil}
assert(!m.relayBusy && q484.canMutateGit)
q484.draft.text="second"
q484.submit();waitForTask{!q484.busy}
q484.compactConversation(manual:true,allowLLM:true)
assert(q484.compactingJobIds.contains(q484.job.id))
q484.job.steps.append(step484)
waitForTask{q484.compactingJobIds.isEmpty}
assert(q484.job.steps.last?.id==step484.id && !q484.job.steps.contains{$0.isCompaction==true})
q484.rollingBack=true
assert(!q484.executionAllowed && !q484.canMutateGit)
q484.rollingBack=false
q484.applyingWorktreeStepId=step484.id
assert(!q484.executionAllowed && !q484.canMutateGit)
q484.applyingWorktreeStepId=nil
print("v484 queue concurrency, Git exclusion and stale compaction OK")

// v485: delayed callbacks cannot change intent, resurrect deleted tasks or requeue interrupted work.
let ledger485=try Ledger(folder:directory.appendingPathComponent("late485"))
var queued485=Job()
queued485.queuedAt=Date()
queued485.draft.text="already sent"
try ledger485.write(queued485)
var sent485=queued485
sent485.queuedAt=nil
sent485.steps=[RelayStep(plan:queued485.draft)]
sent485.draft.text=""
try ledger485.write(sent485)
queued485.title="late title"
queued485.updated=Date()
try ledger485.writeJobMeta(queued485)
let persisted485=try ledger485.read().first!
assert(persisted485.queuedAt==nil && persisted485.draft.text.isEmpty)
sent485.queuedAt=Date()
try ledger485.write(sent485)
let recovered485=try ledger485.restore().first!
assert(recovered485.queuedAt==nil && recovered485.steps.first?.status == .interrupted)
try ledger485.remove(queued485.id)
try ledger485.writeJobMeta(queued485)
let deleted485=try ledger485.read()
assert(deleted485.isEmpty)
print("v485 stale queue metadata, interrupted recovery and late callbacks after deletion OK")
let q485=Coordinator(folder:directory.appendingPathComponent("cancel485"))
q485.newDraft(text:"单元测试延迟停止",via:.deepseek)
q485.save()
let main485=q485.job.id
let side485=q485.openSideChat(from:nil,excerpt:"question")!
q485.switchTo(q485.parentJob!)
q485.enqueue()
q485.switchTo(side485)
assert(!q485.bringBackToMain(step:step484))
q485.beginQueue()
assert(q485.active?.id==main485 && q485.unboundTurboConflict)
assert(!q485.bringBackToMain(step:step484))
let proc485=q485.worker!.runningProcs.values.first!
waitForTask{q485.activeOutput.contains("开始")}
q485.stopQueue()
assert(q485.active != nil && !q485.canMutateGit)
waitForTask{q485.active==nil}
assert(!proc485.isRunning && q485.canMutateGit)
assert(q485.parentJob?.steps.last?.status == .stopped)
assert(q485.parentJob?.steps.last?.output.hasSuffix("停止尾片")==true)
assert(q485.parentJob?.steps.last?.usage?.input==7)
let cancelledUsage485=try q485.store!.read().first{$0.id==main485}!
assert(cancelledUsage485.steps.last?.usage?.output==3 && cancelledUsage485.steps.last?.status == .stopped)
assert(cancelledUsage485.steps.last?.note.contains("解码失败 1 条")==true)
assert(q485.bringBackToMain(step:step484))
assert(q485.job.steps.count==2 && q485.job.steps.last?.status == .note)
print("v485 queued parent protected, unbound Turbo conflict, exit before unlock OK")
let git485=directory.appendingPathComponent("git485")
try FileManager.default.createDirectory(at:git485,withIntermediateDirectories:true)
for args in [["init"],["config","user.name","Test"],["config","user.email","test@example.com"]] {
    assert(gitWT(git485.path,args).code==0)
}
let missing485=git485.appendingPathComponent("gone.txt")
try "base".write(to:missing485,atomically:true,encoding:.utf8)
assert(gitWT(git485.path,["add","."]).code==0)
assert(gitWT(git485.path,["commit","-qm","base"]).code==0)
try FileManager.default.removeItem(at:missing485)
let saved485=Coordinator.captureGitSnapshot(workspace:git485.path)!
try "recreated".write(to:missing485,atomically:true,encoding:.utf8)
q485.bindWorkspace(git485)
var step485=RelayStep(plan:Plan(text:"git"))
q485.applySnapshot(saved485,to:&step485)
q485.job.steps.append(step485)
let indexLock485=git485.appendingPathComponent(".git/index.lock")
try Data().write(to:indexLock485)
q485.rollbackStep(step485.id)
assert(q485.banner.contains("未开始") && FileManager.default.fileExists(atPath:missing485.path))
try FileManager.default.removeItem(at:indexLock485)
q485.rollbackStep(step485.id)
assert(!FileManager.default.fileExists(atPath:missing485.path),q485.banner)
assert(gitWT(git485.path,["status","--short"]).out==" D gone.txt\n")
assert(q485.banner.contains("已核对"),q485.banner)
print("v485 locked index, empty working tree and restored unstaged deletion OK")
