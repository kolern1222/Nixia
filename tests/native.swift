let sessionsDir=directory.appendingPathComponent("native")
let nativeDesk=Coordinator(folder:sessionsDir)
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
m.pending=false;m.relayBusy=false;m.limits=Limits()
nativeDesk.newDraft(text:"开始工作",via:.codex)
nativeDesk.nameSpace("原生接续测试")
let nativeSpace=nativeDesk.space!
var shortMemo=ProjectMemory()
shortMemo[.goal]="复用同一线程"
assert(nativeDesk.saveMemory(shortMemo,workspace:nativeSpace.id,enabled:true)==nil)
assert(nativeDesk.nativeScope==nil && nativeDesk.supportsNative)
nativeDesk.changeNative(true)
assert(!nativeDesk.canQueue)
nativeDesk.submit();waitForTask{!nativeDesk.busy}
assert(nativeDesk.step?.output=="已创建原生会话，本轮引用 1 条材料。" && nativeDesk.step?.usage?.cached==300)
let anchor=nativeDesk.step!.id
let follow=Coordinator(folder:sessionsDir)
follow.select(follow.rootJobs.first!)
assert(follow.nativePrevious?.id==anchor && follow.selectedContextIds.isEmpty)
follow.draft.text="继续"
follow.submit();waitForTask{!follow.busy}
assert(follow.step?.output=="已接续原生会话，本轮额外引用 0 条材料。" && follow.step?.continuedFrom==anchor)
try preview(RelayView(desk:follow,m:m),980,660,"native-preview")
follow.setRunner(.acp)
assert(follow.nativeScope==nil)
follow.changeNative(true)
follow.draft.text="独立的设计方案"
follow.submit();waitForTask{!follow.busy}
assert(follow.step?.output=="已创建原生会话，本轮引用 1 条材料。")
follow.setRunner(.codex)
assert(follow.nativePrevious?.nativeSession?.runner == .codex)
follow.draft.model="changed"
assert(follow.nativePrevious==nil)
follow.draft.model=""
follow.setWorkspaceMode("machine-readonly")
assert(follow.nativePrevious==nil)
follow.draft.text="只读线程"
follow.submit();waitForTask{!follow.busy}
assert(follow.step?.output=="已创建原生会话，本轮引用 1 条材料。")
follow.draft.text="测试报错"
follow.submit();waitForTask{!follow.busy}
assert(follow.nativeBlocked && !follow.available)
follow.changeNative(true)
assert(!follow.nativeBlocked && follow.nativePrevious==nil)
follow.draft.text="重置"
follow.submit();waitForTask{!follow.busy}
assert(follow.step?.output=="已创建原生会话，本轮引用 1 条材料。")
// 4.4.2: 开启原生接续后临时 @Flash 自动补齐连续对话上下文，取消点名回到原生入口仍零重复；分叉不打断原生线程
let nativeBeforeMention=follow.step!.id
assert(follow.nativePrevious?.id==nativeBeforeMention)
follow.draft.text="@Flash 帮我独立复核上一步"
assert(follow.nativeScope==nil && !follow.sendingContextIds.isEmpty)
follow.addressTo(nil)
assert(follow.nativePrevious?.id==nativeBeforeMention && follow.sendingContextIds.isEmpty)
follow.forkStep(nativeBeforeMention,runner:.codex,model:"",effort:"",editedText:"分叉验证")
waitForTask{!follow.preparingGit && !follow.busy}
assert(follow.nativePrevious?.id==nativeBeforeMention)
var newer=follow.projectMemory
newer[.goal]="新版本"
assert(follow.saveMemory(newer,workspace:nativeSpace.id,enabled:true)==nil && follow.nativePrevious==nil)
follow.parallelMode=true
assert(!follow.supportsNative)
follow.parallelMode=false
follow.newSpaceTask(nativeSpace)
follow.setRunner(.codex)
assert(follow.nativeScope==nil)
print("4.3.2+4.4.2 native: opt-in, dedup, restart, isolation, usage, memory, permissions, errors, @mention sync, fork safety and reset OK")
