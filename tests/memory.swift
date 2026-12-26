let notesFolder=directory.appendingPathComponent("memory")
let notes=Coordinator(folder:notesFolder)
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
m.pending=false;m.relayBusy=false;m.limits=Limits()
notes.newDraft(text:"动画",via:.deepseek)
notes.nameSpace("妮夏开发")
let notesID=notes.space!.id
let firstTask=notes.job.id
var memo=ProjectMemory()
memo[.next]="验证重启恢复"
memo[.goal]="低内存桌宠"
memo[.constraints]="只手动切换模型"
memo[.decisions]="保留暖色主题"
memo[.progress]="任务中心已上线"
assert(notes.saveMemory(memo,workspace:notesID,enabled:true)==nil)
assert(notes.projectMemory.revision==1 && notes.memoryRef?.preview.hasPrefix("【目标】低内存桌宠")==true)
assert(notes.saveMemory(memo,workspace:notesID,enabled:true) != nil)
var huge=notes.projectMemory
huge[.goal]=String(repeating:"月",count:1450)
assert(notes.saveMemory(huge,workspace:notesID,enabled:true) != nil)
notes.newSpaceTask(notes.space!)
let otherTask=notes.job.id
notes.setRunner(.deepseek)
notes.draft.text="下一步是什么"
notes.submit();waitForTask{!notes.busy}
assert(notes.step?.output.contains("低内存桌宠")==true && notes.step?.contextRefs?.first?.isMemory==true)
try preview(MemoryPanel(desk:notes,space:notes.space!),480,516,"memory-preview")
let oldSnapshot=notes.memoryRef
let privateChat=notes.openSideChat(from:notes.step,excerpt:"仅供讨论")!
assert(notes.memoryRef==nil && !notes.includesMemory)
assert(notes.saveMemory(notes.projectMemory,workspace:notesID,enabled:true) != nil)
notes.switchTo(notes.jobs.first{$0.id==firstTask}!)
notes.draft.text="队列快照"
notes.enqueue()
assert(notes.waiting.first?.queuedMemory==oldSnapshot)
notes.switchTo(notes.jobs.first{$0.id==otherTask}!)
var edited=notes.projectMemory
edited[.goal]="新版目标"
assert(notes.saveMemory(edited,workspace:notesID,enabled:false)==nil)
assert(notes.memoryRef==nil && notes.step?.contextRefs?.first==oldSnapshot)
notes.beginQueue();waitForTask{notes.count==0}
assert(notes.jobs.first{$0.id==firstTask}?.steps.last?.output.contains("低内存桌宠")==true)
let reopenedNotes=Coordinator(folder:notesFolder)
reopenedNotes.select(reopenedNotes.jobs.first{$0.id==otherTask}!)
assert(reopenedNotes.memoryRef==nil && reopenedNotes.projectMemory.revision==2)
reopenedNotes.select(reopenedNotes.jobs.first{$0.id==firstTask}!)
assert(reopenedNotes.memoryRef?.preview.contains("新版目标")==true)
reopenedNotes.setRunner(.brain)
reopenedNotes.setStepGate(true)
reopenedNotes.draft.text="冻结记忆测试"
reopenedNotes.submit();waitForTask{!reopenedNotes.busy}
let pausedMemo=reopenedNotes.step!
assert(pausedMemo.status == .paused)
var cleared=reopenedNotes.projectMemory
cleared.fields=[:]
assert(reopenedNotes.saveMemory(cleared,workspace:notesID,enabled:true)==nil)
assert(reopenedNotes.memoryRef==nil)
reopenedNotes.resumeBrainStep(pausedMemo.id);waitForTask{!reopenedNotes.preparingGit && !reopenedNotes.busy}
assert(reopenedNotes.step?.pausedAfterStage==2)
reopenedNotes.newDraft(text:"独立任务")
assert(reopenedNotes.memoryRef==nil)
print("4.3.1 memory: shared context, private isolation, stale edit, length cap, opt-out, queue/restart and paused snapshots OK")
