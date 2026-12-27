let directory=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("db")
let db=try Ledger(folder:directory)
var job=Job()
job.record(Plan(runner:.codex,text:"本地测试🌙"))
job.steps.append(RelayStep(plan:job.draft,output:"部分输出"))
try db.write(job)
let restored=try db.restore()
assert(restored.count==1 && restored[0].steps[0].status == .interrupted)
assert(restored[0].steps[0].output=="部分输出")
let permissions=try FileManager.default.attributesOfItem(atPath:directory.appendingPathComponent("tasks.sqlite").path)
assert((permissions[.posixPermissions] as? NSNumber)?.intValue==0o600)
try db.remove(job.id)
let desk=Coordinator(folder:directory)
func drain(_ d:Double){
    let end=Date().addingTimeInterval(d)
    while Date()<end && desk.busy{RunLoop.current.run(until:Date().addingTimeInterval(0.04))}
    precondition(!desk.busy,"relay did not complete")
}
m.pending=false;m.relayBusy=false;m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":18]
desk.newDraft(text:"请设计一个周末读书计划",via:.codex)
assert(!desk.available && desk.blockedByQuota)
desk.setRunner(.deepseek)
desk.save()
assert(desk.saved && !desk.dirty)
desk.submit()
assert(desk.busy && m.relayBusy)
drain(4)
assert(desk.step?.status == .received && desk.step?.output=="我想在周末用两天读完一篇短文，每天只安排 20 分钟。")
desk.transfer(desk.step!)
assert(desk.draft.text.contains("我想在周末用两天读完一篇短文，每天只安排 20 分钟。") && desk.dirty)
desk.setRunner(.acp)
desk.refresh();drain(4)
assert(desk.choices.first?.levels == ["low","medium"] && desk.banner.contains("解码失败 1 条"))
desk.draft.text="把下面的想法整理为周末两天的计划。\n\n我想在周末用两天读完一篇短文，每天只安排 20 分钟。"
desk.draft.model="gemini-helium"
desk.draft.effort="medium"
precondition(desk.available,desk.banner+" "+(m.guardReason(.acp) ?? "model unavailable"))
desk.submit();drain(4)
precondition(desk.job.steps.count==2 && desk.step?.status == .received,desk.banner)
assert(desk.step?.plan.runner == .acp)
let reload=Coordinator(folder:directory)
assert(reload.jobs.count==1 && reload.jobs.first?.steps.count==2)
reload.select(reload.jobs[0])
assert(reload.draft.text.isEmpty)
reload.draft.text=reload.job.steps.last!.plan.text
assert(reload.isDuplicate)
reload.draft.text="新的任务"
assert(!reload.isDuplicate)
reload.draft=reload.job.draft
reload.finish()
assert(reload.job.finished && !reload.editable)
reload.finish()
reload.draft.text="单元测试：停止"
reload.submit()
RunLoop.current.run(until:Date().addingTimeInterval(0.4))
reload.stop()
assert(reload.busy && !reload.canMutateGit)
waitForTask{!reload.busy}
assert(!reload.busy && reload.step?.status == .stopped && !m.relayBusy)
RunLoop.current.run(until:Date().addingTimeInterval(0.25))
assert(reload.step?.status == .stopped)
reload.delete()
assert(reload.jobs.isEmpty)
let afterDelete=try db.read()
assert(afterDelete.isEmpty)
print("SQLite recovery, permissions, streaming handoff, stop, reload, completion and deletion OK")

// Render the real SwiftUI views off screen from synthetic data. No account requests.
func preview<V:View>(_ view:V,_ w:CGFloat,_ h:CGFloat,_ name:String) throws {
    if let selected=ProcessInfo.processInfo.environment["NIXIA_PREVIEW"],selected != name,!(selected=="switch" && name.hasPrefix("switch-")) {return}
    let host=NSHostingView(rootView:view)
    let frame=NSRect(x:0,y:0,width:w,height:h)
    let panel=NSPanel(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:false)
    panel.appearance=NSAppearance(named:.aqua)
    panel.contentView=host
    host.frame=frame
    host.layoutSubtreeIfNeeded()
    RunLoop.current.run(until:Date().addingTimeInterval(0.16))
    guard let bitmap=host.bitmapImageRepForCachingDisplay(in:frame) else{fatalError("bitmap")}
    host.cacheDisplay(in:frame,to:bitmap)
    try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name+".png"))
    panel.orderOut(nil)
}
m.info=["at":Date().timeIntervalSince1970*1000,"left":82,"weekly":75]
m.channel = .smart;m.tab=2;m.draft="整理一下我这周的读书笔记。"
try preview(RelayView(desk:desk,m:m),980,660,"relay-preview")
try preview(RelayView(desk:reload,m:m),980,660,"relay-empty")
try preview(Board(m:m),350,476,"board-preview")
try preview(Pocket(m:m),322,m.pocketHeight,"pocket-preview")

let ms=Date().timeIntervalSince1970*1000
func slot(_ value:Double,_ label:String)->Info{["value":value,"until":ms+3600000,"reset":label]}
let money:Info=["currency":"CNY","total":"86.27","paid":"80.27","grant":"6.00"]
let live:Info=[
    "codex":["stamp":ms,"source":"账户","five":slot(63,"3h45m 后重置"),"week":slot(51,"6d1h 后重置")] as Info,
    "gemini":["stamp":ms,"five":slot(91.4,"1h9m 后重置"),"week":slot(87.2,"4d6h 后重置")] as Info,
    "ds":["stamp":ms,"balances":[money],"available":true] as Info
]
m.info=["at":ms,"left":63,"weekly":51,"accounts":live,"dsToday":["total":12934,"input":10001,"output":2933,"calls":8,"relay":2,"chat":4,"recommend":2],"week":"3.1M","today":"210K","month":"17.3M","hit":93,"history":(0..<126).map{Double($0*11%71)}]
m.tab=1
m.info["dsh"]=["installed":true,"currency":"CNY","stamp":ms,"balance":86.27,"today":0.19] as Info
try preview(Board(m:m),350,476,"quota-preview")
reload.newDraft(text:"请帮我把周末读书计划整理成两条。",via:.dsh)
try preview(RelayView(desk:reload,m:m),980,660,"dsh-preview")
assert(m.guardReason(.dsh)==nil)
try preview(QuotaPage(m:m,tab:1),312,308,"quota-stats")
try preview(QuotaPage(m:m,tab:2),312,308,"quota-controls")
assert(m.account("gemini").value("week")==87.2)
assert(m.account("ds").money(money,"total")=="¥86.27")
assert(m.guardReason(.deepseek)==nil && m.guardReason(.acp)==nil)
m.limits=Limits(codex:30,agy:15,dsTokens:10000)
assert(m.guardReason(.deepseek) != nil)
m.channel = .smart
assert(!m.canSend)
m.info["left"]=28
assert(m.guardReason(.codex) != nil)
m.info["left"]=72
m.info["weekly"]=0
assert(m.guardReason(.codex) != nil)
var exhausted=live
exhausted["gemini"]=["stamp":ms,"five":slot(80,"1h"),"week":slot(13.5,"1d")] as Info
m.info["accounts"]=exhausted
assert(m.guardReason(.acp) != nil && m.guardReason(.agy)==nil)
print("Swift quota rules: low weekly, advisory and enforced thresholds, smart classification and task guards OK")
assert(m.routeChoices.isEmpty)
m.limits=Limits(codex:20,agy:15,dsTokens:0)
assert(m.routeChoices == [.deepseek])
m.info["weekly"]=23
assert(m.routeChoices == [.codex,.deepseek])
m.info["dsh"]=["installed":true,"balance":0,"stamp":ms] as Info
assert(m.guardReason(.dsh) != nil)
reload.newDraft(text:"请帮我把周末读书计划整理成两条。",via:.deepseek)
let dsRows:[Info]=[["id":"deepseek-flash","name":"DeepSeek Flash","levels":["off","low","high","max"]],["id":"deepseek-v4-pro","name":"DeepSeek V4 Pro","levels":["off","low","high","max"]],["id":"future","name":"future","levels":[String]()]]
let models:Info=["models":dsRows,"updated":ms/1000,"stale":false]
reload.syncCatalog(["catalog":["deepseek":models]])
assert(reload.choices.count==1 && reload.currentModel == .flash)
reload.draft.model="future"
reload.draft.effort="high"
assert(reload.invalidSelection && !reload.available)
reload.draft.model="deepseek-v4-pro"
assert(reload.invalidSelection)
reload.setRunner(.deepseek)
assert(reload.available)
try preview(RelayView(desk:reload,m:m),980,660,"single-preview")
m.limits=Limits()
reload.setRunner(.brain)
assert(!reload.invalidSelection)
reload.draft.text="设计一只适合暖色桌面的陪伴小龙，安静工作时翻书，任务完成时轻轻挥手。"
try preview(RelayView(desk:reload,m:m),980,660,"catalog-preview")
print("Shared catalog, stale selections and protected route filtering OK")
let batchFolder=directory.appendingPathComponent("batch")
let staging=Coordinator(folder:batchFolder)
func schedule(_ owner:Coordinator,_ text:String,_ via:Runner = .deepseek){
    owner.newDraft(text:text,via:via)
    precondition(owner.canQueue)
    owner.enqueue()
}
func waitForTask(_ done:()->Bool){
    let limit=Date().addingTimeInterval(7)
    while !done() && Date()<limit{RunLoop.current.run(until:Date().addingTimeInterval(0.04))}
    precondition(done())
}
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":12,"weekly":52]
schedule(staging,"检查导入脚本的边界条件",.codex)
schedule(staging,"把读书笔记整理成一页摘要")
schedule(staging,"拟三份周末活动海报的文案",.acp)
let batch=Coordinator(folder:batchFolder)
assert(batch.count==3 && !batch.automatic && batch.waiting.first?.draft.runner == .codex)
batch.beginQueue()
assert(!batch.automatic && batch.active==nil && batch.count==3)
try preview(QueuePanel(desk:batch),372,358,"queue-preview")
batch.resumeOnQuota=true;batch.beginQueue()
assert(batch.automatic && batch.active==nil)
m.info["left"]=77
batch.advance()
assert(batch.active?.draft.runner == .codex && !batch.available)
batch.pauseQueue()
batch.draft.text="正在编辑的新草稿"
waitForTask{batch.active==nil}
assert(batch.count==2 && batch.jobs.first?.steps.last?.status == .received)
let removed=batch.waiting.last!
batch.withdraw(removed.id)
assert(batch.count==1 && batch.jobs.first?.queuedAt==nil)
batch.beginQueue()
waitForTask{batch.count==0}
assert(batch.draft.text=="正在编辑的新草稿" && batch.jobs.first?.draft.runner == .deepseek)
schedule(batch,"测试报错")
schedule(batch,"不该自动重发")
batch.beginQueue()
waitForTask{batch.active==nil}
assert(!batch.automatic && batch.count==1 && batch.jobs.first?.steps.last?.status == .failed)
batch.beginQueue()
waitForTask{batch.count==0}
schedule(batch,"单元测试：停止")
batch.beginQueue()
batch.stopQueue()
waitForTask{batch.active==nil}
assert(!batch.automatic && batch.jobs.first?.steps.last?.status == .stopped)
let finalBatch=Coordinator(folder:batchFolder)
assert(finalBatch.count==0 && finalBatch.jobs.count==6 && !m.relayBusy)
print("FIFO, draft isolation, quota hold, explicit resume, withdrawal, restart, failed and stopped tasks OK")
let pilot=Coordinator(folder:directory.appendingPathComponent("planning"))
m.info=["at":Date().timeIntervalSince1970*1000,"left":77,"weekly":52]
pilot.newDraft(text:"调整任务中心的界面",via:.brain)
assert(pilot.available && !pilot.canQueue)
pilot.submit();waitForTask{!pilot.busy}
assert(pilot.step?.verdict=="ready" && pilot.step?.packet=="保留原来的队列入口")
try preview(RelayView(desk:pilot,m:m),980,660,"plan-preview")
pilot.setRunner(.acp)
pilot.draft.model="gemini-4-carbon"
assert(pilot.invalidSelection && !pilot.available)
pilot.draft.model="gemini-4-hydrogen"
assert(pilot.invalidSelection && !pilot.available)
print("Plan-only handoff and retired model protection OK")
let fixed=ProjectRoute(heliumReview:true,neonLead:true)
pilot.setRunner(.brain)
pilot.draft.text="调整任务中心的界面"
m.info["accounts"]=["ds":["stamp":Date().timeIntervalSince1970*1000,"available":false] as Info] as Info
assert(pilot.blockedByQuota)
pilot.assign(fixed)
assert(pilot.available && !pilot.blockedByQuota && pilot.draft.chain==fixed)
assert(pilot.step?.packet=="保留原来的队列入口")
pilot.setRunner(.deepseek)
assert(pilot.blockedByQuota)
pilot.setRunner(.brain)
assert(pilot.draft.chain==fixed)
let reopened=Coordinator(folder:directory.appendingPathComponent("planning"))
reopened.select(reopened.jobs[0])
assert(reopened.draft.chain==fixed)
try preview(RoutePanel(desk:reopened,initial:fixed){},358,320,"routes")
reopened.newDraft(text:"新任务",via:.brain)
assert(reopened.draft.chain == ProjectRoute() && reopened.blockedByQuota)
print("Per-job routing, quota independence, historical packets and reopening OK")

// v42 Harness tests: Step Gate pause/resume, cross-model context, parallel dual-model, fork v1/v2, side chat + bring-back, Markdown export
let hDir=directory.appendingPathComponent("harness")
let harness=Coordinator(folder:hDir)
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
harness.newDraft(text:"设计一个支持步间暂停的鉴权模块",via:.brain)
harness.setStepGate(true)
assert(harness.job.gateEnabled)
harness.submit();waitForTask{!harness.busy}
assert(harness.step?.status == .paused && harness.step?.pausedAfterStage == 1)
assert(harness.step?.stages?.count == 1)
let pausedId=harness.step!.id
// v451: 步间暂停恢复时若 AGY 额度掉到保护线以下必须拦截，不改状态也不发起请求
let savedInfo=m.info
m.limits=Limits(codex:20,agy:90,dsTokens:0)
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75,"accounts":["gemini":["stamp":Date().timeIntervalSince1970*1000,"five":["value":50.0,"until":Date().timeIntervalSince1970*1000+3600000,"reset":"1h"],"week":["value":50.0,"until":Date().timeIntervalSince1970*1000+3600000,"reset":"1d"]] as Info] as Info]
harness.resumeBrainStep(pausedId,editedCriteria:"不应放行")
assert(!harness.busy && harness.step?.status == .paused && harness.banner == "AGY 接力额度保护中")
m.limits=Limits()
m.info=savedInfo
harness.resumeBrainStep(pausedId,editedCriteria:"1. 必须兼容旧版 Token")
waitForTask{!harness.preparingGit && !harness.busy}
assert(harness.step?.status == .paused && harness.step?.pausedAfterStage == 2)
harness.resumeBrainStep(pausedId,editedCriteria:nil,editedProposal:"已按兼容方案修订")
waitForTask{!harness.preparingGit && !harness.busy}
assert(harness.step?.status == .paused && harness.step?.pausedAfterStage == 3)
harness.resumeBrainStep(pausedId,editedCriteria:nil,editedProposal:nil,editedPacket:"保留原来的队列入口")
waitForTask{!harness.preparingGit && !harness.busy}
assert(harness.step?.status == .received && harness.step?.verdict == "ready" && harness.step?.stages?.count == 4)
// Multi-model cross-reading context (keepConversation auto-selects recent turns!)
assert(harness.keepConversation && harness.selectedContextIds.contains(pausedId))
harness.setRunner(.acp)
harness.draft.text="结合上一步工程计划列出边界测试"
harness.submit();waitForTask{!harness.busy}
assert(harness.draft.text.isEmpty)
assert(harness.step?.contextRefs?.count == 1 && harness.step?.output.contains("已读取 1 条前序上下文") == true)
assert(harness.step?.payloadPreview?.contains("附带 1 条上下文") == true)
// Verify startNewProject & switchTo preserve existing conversation & unsent drafts without blocking
harness.draft.text="未发出的追问草稿"
let prevJobId=harness.job.id
harness.startNewProject()
assert(harness.job.id != prevJobId && !harness.saved && harness.job.steps.isEmpty)
assert(harness.jobs.first(where:{$0.id==prevJobId})?.draft.text == "未发出的追问草稿")
harness.switchTo(harness.jobs.first(where:{$0.id==prevJobId})!)
assert(harness.job.id == prevJobId && harness.draft.text == "未发出的追问草稿")
// Verify default full Turbo on fresh task, then bind workspace -> Turbo & safe file attachment rejects .env
assert(harness.effectiveWorkspaceMode == "turbo" && harness.effectiveWorkspaceRead && harness.effectiveWorkspaceTurbo)
let wsUrl=directory.appendingPathComponent("sample-project")
try FileManager.default.createDirectory(at:wsUrl,withIntermediateDirectories:true)
let codeFile=wsUrl.appendingPathComponent("App.swift")
let envFile=wsUrl.appendingPathComponent(".env")
try "let version = 42\n".write(to:codeFile,atomically:true,encoding:.utf8)
try "API_KEY=secret\n".write(to:envFile,atomically:true,encoding:.utf8)
harness.bindWorkspace(wsUrl)
assert(harness.effectiveWorkspaceTurbo && harness.effectiveWorkspaceMode == "turbo")
assert(harness.attachFile(codeFile) && !harness.attachFile(envFile))
assert(harness.attachedFiles.count == 1 && harness.listWorkspaceFiles().count == 1)
// v451: scanViaGit 路径下真实 git 仓库可正常列出受跟踪文件
let gitWs=directory.appendingPathComponent("git-sample")
try FileManager.default.createDirectory(at:gitWs,withIntermediateDirectories:true)
let gInit=Process();gInit.executableURL=URL(fileURLWithPath:"/usr/bin/git");gInit.arguments=["-C",gitWs.path,"init","-q"];try gInit.run();gInit.waitUntilExit()
try "print(1)\n".write(to:gitWs.appendingPathComponent("main.py"),atomically:true,encoding:.utf8)
harness.bindWorkspace(gitWs)
assert(harness.listWorkspaceFiles().contains{$0.lastPathComponent=="main.py"})
harness.bindWorkspace(wsUrl)
// Parallel dual-model compare
harness.parallelMode=true
harness.draft.runner = .deepseek
harness.secondRunner = .acp
harness.draft.text="对比两种缓存淘汰策略"
harness.selectLatestContext()
assert(harness.canSubmitParallel)
harness.submitParallel();waitForTask{!harness.busy}
assert(harness.job.steps.count == 4 && harness.attachedFiles.isEmpty)
assert(harness.job.steps[2].filesRead == ["App.swift"])
assert(harness.job.steps[2].parallelGroupId != nil && harness.job.steps[2].parallelGroupId == harness.job.steps[3].parallelGroupId)
// Fork step v1 -> v2
let targetFork=harness.job.steps[1].id
harness.forkStep(targetFork,runner:.deepseek,model:"",effort:"low",editedText:"改用 Flash 重跑边界测试")
waitForTask{!harness.preparingGit && !harness.busy}
let forkedStep=harness.step!
assert(forkedStep.branchGroupId != nil && forkedStep.branchIndex == 2)
// Side chat pulled from a specific excerpt & brought back to main thread
let mainJobId=harness.job.id
let side=harness.openSideChat(from:harness.job.steps[0],excerpt:"只单独讨论旧版 Token 迁移时的降级兼容策略",titleHint:"Token 迁移私聊",runner:.deepseek)
assert(side != nil && harness.job.isSideChat && harness.job.parentJobId == mainJobId && harness.includeSideExcerpt)
harness.draft.text="如果旧客户端没带版本号怎么办？"
harness.submit();waitForTask{!harness.busy}
assert(harness.step?.contextRefs?.first?.stepNumber == 0)
let brought=harness.bringBackToMain(step:harness.step!,customSummary:"私聊结论：旧客户端缺省按 v1 兼容解析，记录告警不拒绝。")
assert(brought && harness.job.id == mainJobId && harness.step?.status == .note && harness.selectedContextIds.contains(harness.step!.id))
let exported=harness.exportMarkdown()
assert(exported.contains("设计一个支持步间暂停的鉴权模块") && exported.contains("私聊结论"))
try preview(RelayView(desk:harness,m:m),980,660,"harness-preview")
print("v42 Harness: step gate, context cross-reading, parallel compare, fork v1/v2, side chat & bring-back, export OK")

// v452: 多对话并发不锁死（对话 A 运行时可切换、新建并并发发送对话 B，互不串写、互不误停）
let conc=Coordinator(folder:directory.appendingPathComponent("concurrent"))
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
conc.newDraft(text:"对话 A 长任务",via:.deepseek)
conc.save()
let jobA=conc.job
conc.newDraft(text:"对话 B 独立任务",via:.deepseek)
conc.save()
let jobB=conc.job
conc.switchTo(jobA)
conc.draft.text="单元测试：停止"
conc.submit()
RunLoop.current.run(until:Date().addingTimeInterval(0.35))
assert(conc.busy && conc.isJobBusy(jobA.id) && conc.anyBusy && m.relayBusy)
conc.switchTo(jobB)
assert(conc.job.id == jobB.id && !conc.busy && conc.editable && conc.isJobBusy(jobA.id) && conc.anyBusy && m.relayBusy)
assert(conc.unboundTurboConflict && !conc.availableIgnoringQuota)
conc.setWorkspaceMode("off")
conc.draft.text="请用 Flash 正常回复对话 B"
conc.submit()
waitForTask{!conc.busy}
assert(conc.step?.status == .received && conc.job.id == jobB.id && conc.isJobBusy(jobA.id))
conc.startNewProject()
assert(!conc.busy && conc.editable && conc.job.id != jobA.id && conc.job.id != jobB.id && conc.isJobBusy(jobA.id))
conc.switchTo(jobA)
assert(conc.busy && conc.isJobBusy(jobA.id))
conc.stop()
waitForTask{!conc.busy}
assert(!conc.busy && conc.activeJobIds.isEmpty && !conc.anyBusy && !m.relayBusy)
assert(conc.jobs.first(where:{$0.id==jobB.id})?.steps.last?.status == .received)
print("v452 multi-conversation concurrency: switch, new task, concurrent submit, isolated stop OK")

// v452: Markdown 原生解析与中文标点旁加粗、代码保护、表格与离屏渲染回归
let mdSample="""
# 一级标题
## 二级 **重点**
### 三级

普通段落含 **第 1 步（Flash）**、**「加粗」**、`code`、~~删除~~、*斜体*、[链接](https://example.com)。

- 第一项
  - 子项
1. 有序一

> 引用内容

---

| 阶段 | 模型 |
| --- | --- |
| 设计 | **Neon** |

```swift
let a = 1
```
"""
let mdBlocks=MarkdownParser.blocks(mdSample)
assert(mdBlocks.contains{if case .heading(1,_) = $0 {return true};return false})
assert(mdBlocks.contains{if case .heading(2,_) = $0 {return true};return false})
assert(mdBlocks.contains{if case .heading(3,_) = $0 {return true};return false})
assert(mdBlocks.contains{if case .codeBlock("swift",_) = $0 {return true};return false})
assert(mdBlocks.contains{if case .quote(_) = $0 {return true};return false})
assert(mdBlocks.contains{if case .divider = $0 {return true};return false})
assert(mdBlocks.contains{if case .table(let h,let r) = $0 {return h.count==2 && r.count==1};return false})
assert(mdBlocks.filter{if case .listItem = $0 {return true};return false}.count == 3)
let unclosedCode=MarkdownParser.blocks("```python\nprint(1)")
assert(unclosedCode == [.codeBlock(language:"python",code:"print(1)")])
let inlineRendered=MarkdownParser.inline("**第 1 步（Flash）**正常 **「重点」**与 `code` ~~删除~~ *斜体* [链接](https://example.com)")
assert(String(inlineRendered.characters) == "第 1 步（Flash）正常 「重点」与 code 删除 斜体 链接")
let protectedRendered=MarkdownParser.inline("__init__ 与 2 * 3")
assert(String(protectedRendered.characters) == "__init__ 与 2 * 3")
let mdHost=NSHostingView(rootView:MarkdownTextView(mdSample,isStreaming:true).frame(width:520))
mdHost.layoutSubtreeIfNeeded()
try preview(MarkdownTextView(mdSample,isStreaming:false).padding(16).background(cream),560,640,"markdown-preview")
// v457: 多行换行表格回归，确保嵌套 NSScrollView 不发生纵向裁切且末行完整参与高度计算。
let wrappedTable="""
| 项目 | 说明 | 状态 |
|---|---|---|
| 第一行短项 | 正常单行说明 | 正常 |
| 第二行超长描述项 | 这是一段非常非常长的中文与英文混合说明文字，用于验证单元格宽度达到上限后自动折成多行时的高度计算是否正确，不能吞掉最后一行。`MarkdownTableView` | 已验证 |
| 第三行末行锚点 | **末行必须完整显示** | 完成 |
"""
let tableHost=NSHostingView(rootView:MarkdownTextView(wrappedTable,isStreaming:false).frame(width:520))
tableHost.layoutSubtreeIfNeeded()
assert(tableHost.fittingSize.height >= 140,"Wrapped table fitting height too small: \(tableHost.fittingSize.height)")
func verifyNoVerticalClip(_ v:NSView){
    if let sv=v as? NSScrollView,let doc=sv.documentView {
        assert(doc.frame.height <= sv.contentView.bounds.height + 0.5,"Table scroll view clipped vertically: doc=\(doc.frame.height) clip=\(sv.contentView.bounds.height)")
    }
    for sub in v.subviews {verifyNoVerticalClip(sub)}
}
verifyNoVerticalClip(tableHost)
print("v452 Markdown parser, Chinese punctuation bold, identifier protection & view render OK")

// v453: FileLinkResolver、Markdown 文件链接/裸 URL 与 WorkbenchController 回归（不拉起真实 WKWebView 进程）
let wsResolved=wsUrl.standardizedFileURL.resolvingSymlinksInPath().path
let appResolved=FileLinkResolver.parseTarget("App.swift",workspace:wsResolved)
assert(appResolved?.url.lastPathComponent == "App.swift" && appResolved?.lineRange == nil)
let appLine1=FileLinkResolver.parseTarget("App.swift:1",workspace:wsResolved)
assert(appLine1?.lineRange == 1...1)
let appRange=FileLinkResolver.parseTarget("App.swift#L1-L2",workspace:wsResolved)
assert(appRange?.lineRange == 1...2)
assert(FileLinkResolver.parseTarget("读取: App.swift",workspace:wsResolved)?.url.lastPathComponent == "App.swift")
assert(FileLinkResolver.parseTarget("改动: App.swift",workspace:wsResolved)?.url.lastPathComponent == "App.swift")
let encodedFileURL=FileLinkResolver.makeFileURL(appRange!)
let roundTripped=FileLinkResolver.decodeFileURL(encodedFileURL)
assert(roundTripped?.url.lastPathComponent == "App.swift" && roundTripped?.lineRange == 1...2)
assert(FileLinkResolver.parseTarget(".env",workspace:wsResolved) == nil)
assert(FileLinkResolver.parseTarget("~/.ssh/id_rsa",workspace:wsResolved) == nil)
assert(FileLinkResolver.parseTarget("secrets.json",workspace:wsResolved) == nil)
assert(FileLinkResolver.parseTarget("nonexistent_xyz.swift",workspace:wsResolved) == nil)
let linkedAttr=MarkdownParser.inline("[源码](App.swift#L1-L2) 与 `App.swift:1` 及 https://example.com/a，结束",workspacePath:wsResolved)
let foundLinks=linkedAttr.runs.compactMap(\.link)
assert(foundLinks.count == 3)
assert(foundLinks[0].isFileURL && foundLinks[0].fragment == "L1-L2")
assert(foundLinks[1].isFileURL && foundLinks[1].fragment == "L1")
assert(foundLinks[2].absoluteString == "https://example.com/a")
let envAttr=MarkdownParser.inline("敏感 `.env` 不链接",workspacePath:wsResolved)
assert(envAttr.runs.compactMap(\.link).isEmpty)
let wb=WorkbenchController()
wb.openFile(codeFile,lineRange:1...1)
assert(wb.isOpen && wb.tab == .preview && wb.previewLines.count >= 1 && wb.highlightRange == 1...1)
try preview(WorkbenchPane(controller:wb,desk:harness,workArea:900,paneWidth:420,actualFraction:420.0/900.0),420,560,"workbench-preview")
wb.openFile(envFile)
assert(wb.previewError != nil && wb.previewLines.isEmpty)
wb.openAddress("localhost:3000")
let req1=wb.navRequest?.id
assert(wb.isOpen && wb.tab == .browser && wb.hasBrowserSession && req1 != nil && wb.currentURL?.absoluteString == "http://localhost:3000")
wb.openAddress("localhost:5173/app")
let req2=wb.navRequest?.id
assert(req2 != nil && req2 != req1 && wb.currentURL?.absoluteString == "http://localhost:5173/app")
wb.openAddress("example.com/docs")
assert(wb.currentURL?.absoluteString == "https://example.com/docs")
wb.openAddress("https://example.com/文档")
assert(wb.currentURL != nil && wb.currentURL?.host == "example.com")
wb.openAddress("c++ & swift 教程")
assert(wb.currentURL?.host == "www.bing.com" && wb.currentURL?.query?.contains("q=") == true)
let savedLast=wb.lastVisitedURL
assert(wb.paneFraction == 0.48)
wb.toggleWide();assert(wb.paneFraction == 0.72)
wb.toggleWide();assert(wb.paneFraction == 0.48)
wb.zoomIn();assert(!wb.autoFitWidth && abs(wb.pageZoom-1.1)<0.001)
wb.zoomOut();wb.zoomOut();assert(abs(wb.pageZoom-0.9)<0.001)
wb.resetZoom();assert(!wb.autoFitWidth && wb.pageZoom == 1.0)
for _ in 0..<20 {wb.zoomIn()};assert(wb.pageZoom == 2.0)
for _ in 0..<30 {wb.zoomOut()};assert(wb.pageZoom == 0.45)
wb.resetZoom()
wb.toggleAutoFit();assert(wb.autoFitWidth && wb.pageZoom == 1.0)
wb.applyAutoFit(measuredContentWidth:1100,viewportWidth:636)
assert(wb.detectedNaturalWidth == 1100 && abs(wb.pageZoom-(632.0/1100.0))<0.01)
wb.updateViewportWidth(931)
assert(abs(wb.pageZoom-(927.0/1100.0))<0.01)
wb.updateViewportWidth(1150)
assert(abs(wb.pageZoom-1.0)<0.001)
wb.updateViewportWidth(500)
assert(abs(wb.pageZoom-(496.0/1100.0))<0.01)
wb.zoomIn();assert(!wb.autoFitWidth)
wb.toggleAutoFit();assert(wb.autoFitWidth && wb.detectedNaturalWidth == nil && wb.pageZoom == 1.0)
wb.applyAutoFit(measuredContentWidth:1100,viewportWidth:636)
wb.resetForNewNavigation();assert(wb.detectedNaturalWidth == nil && wb.pageZoom == 1.0)
wb.applyAutoFit(measuredContentWidth:636,viewportWidth:636)
assert(wb.detectedNaturalWidth == nil && abs(wb.pageZoom-1.0)<0.001)
wb.toggleWide();assert(wb.paneFraction == 0.72)
wb.toggleWide();assert(wb.paneFraction == 0.48)
import WebKit
let testWV=WKWebView(frame:.zero)
let testContainer=BrowserContainerNSView(webView:testWV)
assert(testContainer.translatesAutoresizingMaskIntoConstraints && testWV.translatesAutoresizingMaskIntoConstraints)
var reportedWidths:[CGFloat]=[]
testContainer.onWidthChange={reportedWidths.append($0)}
testContainer.setFrameSize(NSSize(width:636,height:520))
assert(testWV.frame == testContainer.bounds && reportedWidths.last == 636)
testContainer.setFrameSize(NSSize(width:931,height:520))
assert(testWV.frame == testContainer.bounds && reportedWidths.last == 931)
let testDivider=SplitDividerNSView(frame:NSRect(x:0,y:0,width:6,height:200))
testDivider.controller=wb
testDivider.actualFraction=0.62
assert(testDivider.actualFraction == 0.62)
wb.openAddress("https://example.com/teardown-check")
var hideNotified=false
let hideObs=NotificationCenter.default.addObserver(forName:nixiaRelayWindowDidHide,object:nil,queue:.main){_ in
    hideNotified=true
    wb.teardownBrowser()
}
NotificationCenter.default.post(name:nixiaRelayWindowDidHide,object:nil)
NotificationCenter.default.removeObserver(hideObs)
assert(hideNotified && !wb.hasBrowserSession && wb.navRequest == nil && wb.activeWebView == nil)
wb.closePane()
assert(!wb.isOpen && !wb.hasBrowserSession && wb.navRequest == nil && wb.activeWebView == nil && wb.lastVisitedURL == URL(string:"https://example.com/teardown-check") && wb.detectedNaturalWidth == nil)
print("v456 FileLinkResolver, auto-fit zoom, BrowserContainerNSView sync, divider, hide-teardown OK")

// v458: ToolTrace upsert, AGENTS.md detection, full-text search + snippet, retryStep, GitDiffHelper & rollbackStep
var traces:[ToolTrace]=[]
assert(Coordinator.upsertToolTrace(ToolTrace(id:"t1",kind:"command",title:"执行命令",detail:"echo hi",status:"running"),into:&traces))
assert(Coordinator.upsertToolTrace(ToolTrace(id:"t1",kind:"command",title:"执行命令",detail:"echo hi",output:"hi",exitCode:0,durationMs:12,status:"done"),into:&traces))
assert(traces.count==1 && traces[0].status=="done" && traces[0].exitCode==0)

let gitTmp=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v458-git-repo")
try FileManager.default.createDirectory(at:gitTmp,withIntermediateDirectories:true)
func gitTest(_ args:[String])->Int32 {
    let p=Process()
    p.executableURL=URL(fileURLWithPath:"/usr/bin/git")
    p.arguments=["-C",gitTmp.path]+args
    p.standardOutput=FileHandle.nullDevice
    p.standardError=FileHandle.nullDevice
    try! p.run();p.waitUntilExit()
    return p.terminationStatus
}
assert(gitTest(["init"])==0)
assert(gitTest(["config","user.email","test@example.com"])==0)
assert(gitTest(["config","user.name","Test"])==0)
try "line1\nline2\n".write(to:gitTmp.appendingPathComponent("demo.txt"),atomically:true,encoding:.utf8)
try "Always use SwiftUI warm theme.".write(to:gitTmp.appendingPathComponent("AGENTS.md"),atomically:true,encoding:.utf8)
assert(gitTest(["add","."])==0)
assert(gitTest(["commit","-m","init"])==0)

let prodDesk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v458-db"))
prodDesk.startNewProject(via:.deepseek)
prodDesk.bindWorkspace(gitTmp)
assert(prodDesk.detectedRuleFiles.contains{$0.name=="AGENTS.md"})
let snap=Coordinator.captureGitSnapshot(workspace:gitTmp.path)
assert(snap != nil && !(snap!.ref.isEmpty))

// Simulate Turbo file edit + untracked file
try "line1\nline2-changed\n".write(to:gitTmp.appendingPathComponent("demo.txt"),atomically:true,encoding:.utf8)
let addedURL=gitTmp.appendingPathComponent("temp_extra.txt")
try "extra".write(to:addedURL,atomically:true,encoding:.utf8)
let gChanges=GitDiffHelper.loadChanges(gitTmp.path)
assert(gChanges.contains{$0.path=="demo.txt" && $0.status=="M" && $0.added>=1 && $0.deleted>=1})
assert(gChanges.contains{$0.path=="temp_extra.txt" && $0.isUntracked})
let diffText=GitDiffHelper.loadDiff(gitTmp.path,file:gChanges.first{$0.path=="demo.txt"}!)
assert(diffText.contains("-line2") && diffText.contains("+line2-changed"))

// Test rollbackStep restores tracked edit and trashes untracked file
let db458URL=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v458-db")
let db458=try Ledger(folder:db458URL)
var rbJob=prodDesk.job
var rbStep=RelayStep(plan:Plan(runner:.codex,text:"unique-needle-token-v458"))
rbStep.status = .failed
rbStep.output="some body text with searchkeyword458 inside"
rbStep.preSnapshotIdentity=snap!.identity
rbStep.preSnapshotRef=snap!.ref
rbStep.preUntracked=snap!.untracked
rbJob.steps=[rbStep]
rbJob.title="标题不含正文关键词"
try db458.write(rbJob)
let prodReload=Coordinator(folder:db458URL)
prodReload.select(prodReload.jobs.first{$0.id==rbJob.id}!)
assert(!prodReload.groups(matching:"searchkeyword458").isEmpty)
assert(prodReload.searchSnippet(for:prodReload.job,matching:"searchkeyword458") != nil)
prodReload.rollbackStep(rbStep.id)
let restoredDemo=try String(contentsOf:gitTmp.appendingPathComponent("demo.txt"),encoding:.utf8)
assert(restoredDemo == "line1\nline2\n")
assert(!FileManager.default.fileExists(atPath:addedURL.path))
print("v458 ToolTrace, AGENTS.md, full-text search, GitDiffHelper & rollbackStep OK")

// v459: TaskUsageSummary 费用估算、任务手动/自动命名、上下文比例压缩与边界隔离回归
let usageURL=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v459-usage-db")
let usageDesk=Coordinator(folder:usageURL)
usageDesk.startNewProject(via:.deepseek)
var uJob=usageDesk.job
var dsStep1=RelayStep(plan:Plan(runner:.deepseek,model:"deepseek-flash",text:"hi 你好，帮我优化一下数据库查询性能"))
dsStep1.status = .received
dsStep1.output="已完成索引优化建议。"
dsStep1.usage=InputUsage(input:100_000,cached:40_000,output:20_000,contextWindow:64_000)
var dsStep2=RelayStep(plan:Plan(runner:.deepseek,model:"deepseek-flash",text:"继续检查慢查询日志"))
dsStep2.status = .received
dsStep2.output="发现两条未命中索引的 SQL。"
dsStep2.usage=InputUsage(input:50_000,cached:0,output:10_000,contextWindow:64_000)
var cxStep3=RelayStep(plan:Plan(runner:.codex,model:"gpt-5",text:"补充单元测试"))
cxStep3.status = .received
cxStep3.output=String(repeating:"这是一段比较长的代码实现与说明输出。",count:220)
uJob.steps=[dsStep1,dsStep2,cxStep3]
let uDB=try Ledger(folder:usageURL)
try uDB.write(uJob)
let uReload=Coordinator(folder:usageURL)
uReload.select(uReload.jobs.first{$0.id==uJob.id}!)
let sum=uReload.taskUsageSummary()
// DS cost: step1 (40k*0.5 + 60k*2.0 + 20k*3.0)/1e6 = 0.20; step2 (50k*2.0 + 10k*3.0)/1e6 = 0.13 => 0.33
assert(abs(sum.deepseekCostCNY - 0.33) < 0.001,"Unexpected DS cost: \(sum.deepseekCostCNY)")
assert(sum.deepseekCached == 40_000 && sum.deepseekInput == 150_000 && sum.deepseekOutput == 30_000)
assert(sum.estimatedSteps == 1 && sum.codexTokens > 0)
let cleanedTitle=Coordinator.smartCleanTitle(prompt:"hi 你好，帮我优化一下数据库查询性能",reply:"已完成")
assert(cleanedTitle == "优化一下数据库查询性能","Unexpected smart title: \(cleanedTitle)")
uReload.renameJob(uJob.id,title:"自定义数据库调优")
assert(uReload.job.title == "自定义数据库调优" && uReload.job.titleManual == true)
uReload.triggerAutoTitleIfNeeded(for:uJob.id)
assert(uReload.job.title == "自定义数据库调优")
uReload.compactThresholdRatio=0.75
var longStep=RelayStep(plan:Plan(runner:.codex,text:"需求"))
longStep.status = .received
longStep.output=String(repeating:"中文测试内容ABCDEFGH",count:6200)
var nativeTestJob=uReload.job
nativeTestJob.steps.append(longStep)
let budgetBefore=uReload.contextBudgetInfo(for:nativeTestJob)
assert(budgetBefore.ratio >= 0.75 && budgetBefore.needsCompaction,"Expected needsCompaction: ratio=\(budgetBefore.ratio)")
uReload.compactConversation(manual:true,allowLLM:false)
assert(uReload.job.steps.last?.isCompaction == true && uReload.job.steps.last?.status == .note)
let compactId=uReload.job.steps.last!.id
uReload.syncAutoContext()
assert(uReload.sendingContextIds.contains(compactId))
assert(!uReload.sendingContextIds.contains(dsStep1.id))
// 原生模式下手动压缩应轮换 nativeEpochs
let epochURL=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v459-native-compact")
let epochDB=try Ledger(folder:epochURL)
var nJob=Job()
nJob.workspacePath=gitTmp.path
nJob.workspaceMode="turbo"
nJob.allowWorkspaceRead=true
nJob.draft.runner = .codex
let oldEpoch=UUID()
nJob.nativeEpochs=["codex":oldEpoch]
var ns1=RelayStep(plan:Plan(runner:.codex,text:"step1"));ns1.status = .received;ns1.output="ok1"
var ns2=RelayStep(plan:Plan(runner:.codex,text:"step2"));ns2.status = .received;ns2.output="ok2"
nJob.steps=[ns1,ns2]
try epochDB.write(nJob)
let nDesk=Coordinator(folder:epochURL)
nDesk.select(nDesk.jobs.first{$0.id==nJob.id}!)
assert(nDesk.nativeScope != nil)
nDesk.compactConversation(manual:true,allowLLM:false)
assert(nDesk.job.nativeEpochs?["codex"] != oldEpoch)
print("v459 TaskUsageSummary, rename/auto-title, ratio compaction & native epoch rotation OK")

// v460: 2-4 模型并行扩展、rollbackStep 520未跟踪文件/暂存保护、ShellSnippetRunner 防死锁、精确分账+auxUsage+结构化5节摘要
let p4URL=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v460-parallel-db")
let p4Desk=Coordinator(folder:p4URL)
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
p4Desk.newDraft(text:"对比四种缓存淘汰方案的延迟、内存与命中率",via:.deepseek)
p4Desk.parallelMode=true
p4Desk.parallelPeers=[
    ParallelPeer(runner:.acp,model:"",effort:""),
    ParallelPeer(runner:.codex,model:"",effort:"")
]
p4Desk.addParallelPeer()
assert(p4Desk.parallelModelCount == 4)
p4Desk.addParallelPeer()
assert(p4Desk.parallelModelCount == 4,"Should cap parallel models at 4")
p4Desk.updateParallelPeer(p4Desk.parallelPeers[2].id,runner:.deepseek,effort:"low")
assert(p4Desk.canSubmitParallel,p4Desk.parallelQuotaReason ?? "cannot submit parallel 4")
p4Desk.submitParallel();waitForTask{!p4Desk.busy}
assert(p4Desk.job.steps.count == 4)
let pgIds=Set(p4Desk.job.steps.compactMap(\.parallelGroupId))
assert(pgIds.count == 1 && p4Desk.job.steps.allSatisfy{$0.status == .received})
let p4StepIds=p4Desk.job.steps.map(\.id)
p4Desk.selectContextSteps(p4StepIds,include:false)
assert(p4Desk.sendingContextIds.isEmpty)
p4Desk.selectContextSteps(p4StepIds,include:true)
assert(p4StepIds.allSatisfy{p4Desk.sendingContextIds.contains($0)})
p4Desk.draft.text="总结四位模型的共识与分歧"
p4Desk.parallelMode=false
p4Desk.setRunner(.deepseek)
p4Desk.submit();waitForTask{!p4Desk.busy}
let followRefs=p4Desk.step?.contextRefs ?? []
assert(followRefs.count == 4)
assert(followRefs.contains{$0.speaker.hasPrefix("模型 A · ")})
assert(followRefs.contains{$0.speaker.hasPrefix("模型 B · ")})
assert(followRefs.contains{$0.speaker.hasPrefix("模型 C · ")})
assert(followRefs.contains{$0.speaker.hasPrefix("模型 D · ")})
p4Desk.parallelMode=true
try preview(RelayView(desk:p4Desk,m:m),1060,720,"parallel4-preview")

// rollbackStep: 520 pre-existing untracked files + newly staged file + truncated guard
let rbGit=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v460-rb-git")
try FileManager.default.createDirectory(at:rbGit,withIntermediateDirectories:true)
func gitRb(_ args:[String])->Int32 {
    let p=Process()
    p.executableURL=URL(fileURLWithPath:"/usr/bin/git")
    p.arguments=["-C",rbGit.path]+args
    p.standardOutput=FileHandle.nullDevice
    p.standardError=FileHandle.nullDevice
    try! p.run();p.waitUntilExit()
    return p.terminationStatus
}
assert(gitRb(["init"])==0)
assert(gitRb(["config","user.email","test@example.com"])==0)
assert(gitRb(["config","user.name","Test"])==0)
try "base-v1\n".write(to:rbGit.appendingPathComponent("base.txt"),atomically:true,encoding:.utf8)
assert(gitRb(["add","base.txt"])==0)
assert(gitRb(["commit","-m","init"])==0)
for idx in 0..<520 {
    try "keep-\(idx)".write(to:rbGit.appendingPathComponent(String(format:"old_%03d.txt",idx)),atomically:true,encoding:.utf8)
}
let snap520=Coordinator.captureGitSnapshot(workspace:rbGit.path)
assert(snap520 != nil && !snap520!.truncated && snap520!.untracked.count == 520,"Unexpected snap520: \(String(describing:snap520?.untracked.count))")
try "base-v2\n".write(to:rbGit.appendingPathComponent("base.txt"),atomically:true,encoding:.utf8)
let newUntrackedURL=rbGit.appendingPathComponent("new_untracked.txt")
try "temp".write(to:newUntrackedURL,atomically:true,encoding:.utf8)
let newStagedURL=rbGit.appendingPathComponent("new_staged.txt")
try "staged".write(to:newStagedURL,atomically:true,encoding:.utf8)
assert(gitRb(["add","new_staged.txt"])==0)
let rb460URL=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v460-rb-db")
let rb460DB=try Ledger(folder:rb460URL)
var rb460Job=Job()
rb460Job.workspacePath=rbGit.path
rb460Job.workspaceMode="turbo"
rb460Job.allowWorkspaceRead=true
var rb460Step=RelayStep(plan:Plan(runner:.codex,text:"edit"))
rb460Step.status = .received
rb460Step.preSnapshotIdentity=snap520!.identity
rb460Step.preSnapshotRef=snap520!.ref
rb460Step.preUntracked=snap520!.untracked
rb460Step.preUntrackedTruncated=snap520!.truncated
rb460Job.steps=[rb460Step]
try rb460DB.write(rb460Job)
let rb460Desk=Coordinator(folder:rb460URL)
rb460Desk.select(rb460Desk.jobs.first{$0.id==rb460Job.id}!)
rb460Desk.rollbackStep(rb460Step.id)
let rb460Restored=try String(contentsOf:rbGit.appendingPathComponent("base.txt"),encoding:.utf8)
assert(rb460Restored == "base-v1\n")
assert(!FileManager.default.fileExists(atPath:newUntrackedURL.path),"new_untracked should be trashed")
assert(!FileManager.default.fileExists(atPath:newStagedURL.path),"new_staged should be unstaged and trashed")
assert(FileManager.default.fileExists(atPath:rbGit.appendingPathComponent("old_519.txt").path),"old_519 must remain intact")
assert(FileManager.default.fileExists(atPath:rbGit.appendingPathComponent("old_000.txt").path),"old_000 must remain intact")
// Truncated snapshot guard skips trashing untracked files
try "base-v3\n".write(to:rbGit.appendingPathComponent("base.txt"),atomically:true,encoding:.utf8)
let keepGuardURL=rbGit.appendingPathComponent("keep_when_truncated.txt")
try "keep".write(to:keepGuardURL,atomically:true,encoding:.utf8)
var truncJob=rb460Desk.job
var truncStep=RelayStep(plan:Plan(runner:.codex,text:"trunc"))
truncStep.status = .received
truncStep.preSnapshotIdentity=snap520!.identity
truncStep.preSnapshotRef=snap520!.ref
truncStep.preUntracked=[]
truncStep.preUntrackedTruncated=true
truncJob.steps=[truncStep]
try rb460DB.write(truncJob)
rb460Desk.select(truncJob)
let rb460Reload=Coordinator(folder:rb460URL)
rb460Reload.select(rb460Reload.jobs.first{$0.id==truncJob.id}!)
rb460Reload.rollbackStep(truncStep.id)
let truncRestored=try String(contentsOf:rbGit.appendingPathComponent("base.txt"),encoding:.utf8)
assert(truncRestored == "base-v1\n")
assert(FileManager.default.fileExists(atPath:keepGuardURL.path),"Untracked must be preserved when snapshot truncated")
assert(rb460Reload.banner.contains("已跳过自动清理"))

// ShellSnippetRunner: >160 KB stderr before stdout must NOT deadlock & must stay bounded
let shellStart=Date()
var shellDone=false
var shellCode:Int32 = -1
var shellOut=""
ShellSnippetRunner.run(
    code:"/usr/bin/python3 -c \"import sys; sys.stderr.write('E'*180000); sys.stderr.flush(); print('STDOUT_OK')\"",
    cwd:CommandLine.arguments[1],
    timeout:8
){code,out in
    shellCode=code
    shellOut=out
    shellDone=true
}
let shellLimit=Date().addingTimeInterval(8)
while !shellDone && Date()<shellLimit {RunLoop.current.run(until:Date().addingTimeInterval(0.05))}
let shellElapsed=Date().timeIntervalSince(shellStart)
assert(shellDone && shellElapsed < 5.0,"ShellSnippetRunner deadlocked or slow: \(shellElapsed)s")
assert(shellCode == 0,"Unexpected shell exit code: \(shellCode)")
assert(shellOut.contains("STDOUT_OK") && shellOut.contains("已截断"),"Unexpected shell output tail")
assert(shellOut.count <= 16_020,"Shell output exceeded cap: \(shellOut.count)")

// A background descendant holds both output descriptors for five seconds.
do {
    var finished=false
    ShellSnippetRunner.run(code:"/bin/sh -c 'sleep 5 & echo parent-done'",cwd:CommandLine.arguments[1]){code,out in
        assert(code==0 && out.contains("parent-done"))
        finished=true
    }
    let until=Date().addingTimeInterval(4)
    while !finished && Date()<until {RunLoop.current.run(until:Date().addingTimeInterval(0.05))}
    assert(finished)
}

// Exact Brain per-provider usage + auxUsage + 5-section localCompactSummary
var exactJob=Job()
var bStep=RelayStep(plan:Plan(runner:.brain,text:"设计并落地模块"))
bStep.status = .received
bStep.output="交付完成"
bStep.filesRead=["写入: App.swift"]
bStep.toolTraces=[ToolTrace(id:"t1",kind:"command",title:"执行命令",detail:"swift build",output:"error: missing import",exitCode:1,status:"failed")]
bStep.usage=InputUsage(input:1800,cached:370,output:720,contextWindow:200_000,deepseekInput:300,deepseekCached:70,deepseekOutput:120,agyTokens:700,codexTokens:1400)
exactJob.steps=[bStep]
exactJob.auxUsage=InputUsage(input:1000,cached:200,output:200)
let exactSum=rb460Reload.taskUsageSummary(for:exactJob)
assert(exactSum.deepseekInput == 1300 && exactSum.deepseekCached == 270 && exactSum.deepseekOutput == 320)
assert(exactSum.agyTokens == 700 && exactSum.codexTokens == 1400 && exactSum.totalTokens == 3720)
assert(abs(exactSum.deepseekCostCNY - 0.003155) < 0.000001,"Unexpected exact DS CNY: \(exactSum.deepseekCostCNY)")
let summary5=Coordinator.localCompactSummary(steps:[bStep])
for header in ["【目标】","【已确认事实与结论】","【已改文件与验证结果】","【踩坑与约束】","【下一步待办】"] {
    assert(summary5.contains(header),"Missing structured compact header: \(header)")
}
print("v460 4-model parallel, rollbackStep 520/staged/truncated guard, ShellSnippetRunner anti-deadlock, exact usage & 5-section compact OK")

// v461: 统一敏感路径拦截目录外 .ssh/config、Plan 12k/16k 上限、rollbackStep 异步保留 staged/unstaged 分离、Ledger 并发写、并行去重与一键汇总
assert(Plan(runner:.deepseek,text:String(repeating:"字",count:16000)).valid)
assert(!Plan(runner:.deepseek,text:String(repeating:"字",count:16001)).valid)
let fakeHomeSSH=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(".ssh")
try FileManager.default.createDirectory(at:fakeHomeSSH,withIntermediateDirectories:true)
let fakeSSHConfig=fakeHomeSSH.appendingPathComponent("config")
try "Host demo\n".write(to:fakeSSHConfig,atomically:true,encoding:.utf8)
assert(!p4Desk.attachFile(fakeSSHConfig),"attachFile must reject outside-workspace .ssh/config")

// rollbackStep async preserves staged/unstaged separation
let sepGit=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v461-sep-git")
try FileManager.default.createDirectory(at:sepGit,withIntermediateDirectories:true)
func gitSep(_ args:[String])->(code:Int32,out:String) {
    let p=Process()
    p.executableURL=URL(fileURLWithPath:"/usr/bin/git")
    p.arguments=["-C",sepGit.path]+args
    let out=Pipe()
    p.standardOutput=out
    p.standardError=FileHandle.nullDevice
    try! p.run()
    let data=out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus,String(decoding:data,as:UTF8.self))
}
assert(gitSep(["init"]).code==0)
assert(gitSep(["config","user.email","test@example.com"]).code==0)
assert(gitSep(["config","user.name","Test"]).code==0)
try "head-v0\n".write(to:sepGit.appendingPathComponent("base.txt"),atomically:true,encoding:.utf8)
assert(gitSep(["add","base.txt"]).code==0)
assert(gitSep(["commit","-m","init"]).code==0)
try "staged-v1\n".write(to:sepGit.appendingPathComponent("base.txt"),atomically:true,encoding:.utf8)
assert(gitSep(["add","base.txt"]).code==0)
try "work-v2\n".write(to:sepGit.appendingPathComponent("base.txt"),atomically:true,encoding:.utf8)
let sepSnap=Coordinator.captureGitSnapshot(workspace:sepGit.path)!
assert(sepSnap.indexRef != nil)
try "ai-v3\n".write(to:sepGit.appendingPathComponent("base.txt"),atomically:true,encoding:.utf8)
let sepDBURL=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v461-sep-db")
let sepDB=try Ledger(folder:sepDBURL)
var sepJob=Job()
sepJob.workspacePath=sepGit.path
sepJob.workspaceMode="turbo"
sepJob.allowWorkspaceRead=true
var sepStep=RelayStep(plan:Plan(runner:.codex,text:"edit"))
sepStep.status = .received
sepStep.preSnapshotIdentity=sepSnap.identity
sepStep.preSnapshotRef=sepSnap.ref
sepStep.preIndexRef=sepSnap.indexRef
sepStep.preUntracked=sepSnap.untracked
sepStep.preUntrackedTruncated=sepSnap.truncated
sepJob.steps=[sepStep]
try sepDB.write(sepJob)
let sepDesk=Coordinator(folder:sepDBURL)
sepDesk.select(sepDesk.jobs.first{$0.id==sepJob.id}!)
sepDesk.rollbackStep(sepStep.id,async:true)
waitForTask{!sepDesk.rollingBack}
let sepWork=try String(contentsOf:sepGit.appendingPathComponent("base.txt"),encoding:.utf8)
assert(sepWork == "work-v2\n","Expected work-v2, got: \(sepWork)")
let sepStaged=gitSep(["show",":base.txt"])
assert(sepStaged.code==0 && sepStaged.out == "staged-v1\n","Expected staged-v1 in index, got: \(sepStaged.out)")

// Ledger internal serial queue concurrency stress
let concGroup=DispatchGroup()
let concErrorsLock=NSLock()
var concErrors=0
for w in 0..<2 {
    concGroup.enter()
    DispatchQueue.global(qos:.userInitiated).async{
        for iter in 0..<20 {
            do {
                var j=Job()
                j.title="w\(w)-\(iter)"
                try sepDB.write(j)
                _ = try sepDB.read()
            } catch {
                concErrorsLock.lock();concErrors+=1;concErrorsLock.unlock()
            }
        }
        concGroup.leave()
    }
}
concGroup.wait()
assert(concErrors == 0,"Ledger concurrent access failed: \(concErrors)")

// prepareParallelSynthesis & deduplication in buildContext (via parallel preview + follow-up)
p4Desk.prepareParallelSynthesis(p4StepIds)
assert(!p4Desk.parallelMode && p4Desk.draft.text.contains("提炼核心共识"))
p4Desk.submit();waitForTask{!p4Desk.busy}
assert(p4Desk.step?.contextRefs?.count == 4)
print("v461 unified sensitive path, 16k limit, async staged/unstaged rollback, Ledger concurrency & parallel synthesis OK")

// v462: 并行 Turbo Git Worktree 独立隔离、差异查看、采纳合入、冲突保护与清理
let wtRepo=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v462-wt-repo")
try FileManager.default.createDirectory(at:wtRepo,withIntermediateDirectories:true)
func gitWT(_ dir:String,_ args:[String])->(code:Int32,out:String) {
    let p=Process()
    p.executableURL=URL(fileURLWithPath:"/usr/bin/git")
    p.arguments=["-C",dir]+args
    let out=Pipe()
    p.standardOutput=out
    p.standardError=FileHandle.nullDevice
    try! p.run()
    let data=out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus,String(decoding:data,as:UTF8.self))
}
assert(gitWT(wtRepo.path,["init"]).code==0)
assert(gitWT(wtRepo.path,["config","user.email","test@example.com"]).code==0)
assert(gitWT(wtRepo.path,["config","user.name","Test"]).code==0)
try "committed-v0\n".write(to:wtRepo.appendingPathComponent("app.txt"),atomically:true,encoding:.utf8)
assert(gitWT(wtRepo.path,["add","app.txt"]).code==0)
assert(gitWT(wtRepo.path,["commit","-m","init"]).code==0)
// 用户未提交脏改动必须完整进入每个隔离 worktree，且隔离 diff 仅展示模型新增改动
try "user-dirty\n".write(to:wtRepo.appendingPathComponent("app.txt"),atomically:true,encoding:.utf8)
let wtDesk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v462-wt-db"))
wtDesk.newDraft(text:"并行重构 app.txt",via:.deepseek)
wtDesk.bindWorkspace(wtRepo)
assert(wtDesk.effectiveGitRoot != nil)
wtDesk.parallelMode=true
wtDesk.parallelWorktreeIsolation=true
wtDesk.parallelPeers=[ParallelPeer(runner:.acp,model:"",effort:"")]
assert(wtDesk.parallelUsesWorktree)
wtDesk.submitParallel();waitForTask{!wtDesk.busy}
assert(wtDesk.job.steps.count == 2)
let stepA=wtDesk.job.steps[0]
let stepB=wtDesk.job.steps[1]
guard let wtA=stepA.worktreePath,let wtB=stepB.worktreePath,wtA != wtB else{
    fatalError("Expected two distinct worktree paths")
}
let wtAContent=try String(contentsOf:URL(fileURLWithPath:wtA).appendingPathComponent("app.txt"),encoding:.utf8)
assert(wtAContent == "user-dirty\n")
let wtBContent=try String(contentsOf:URL(fileURLWithPath:wtB).appendingPathComponent("app.txt"),encoding:.utf8)
assert(wtBContent == "user-dirty\n")
// 模拟模型 A 改 app.txt + 新建 from_a.txt；模型 B 改同一行制造冲突
try "model-a-edit\n".write(to:URL(fileURLWithPath:wtA).appendingPathComponent("app.txt"),atomically:true,encoding:.utf8)
try "hello from A\n".write(to:URL(fileURLWithPath:wtA).appendingPathComponent("from_a.txt"),atomically:true,encoding:.utf8)
try "model-b-conflict\n".write(to:URL(fileURLWithPath:wtB).appendingPathComponent("app.txt"),atomically:true,encoding:.utf8)
let repoStillDirty=try String(contentsOf:wtRepo.appendingPathComponent("app.txt"),encoding:.utf8)
assert(repoStillDirty == "user-dirty\n")
let changesA=GitDiffHelper.loadChanges(wtA)
assert(changesA.contains{$0.path=="app.txt"} && changesA.contains{$0.path=="from_a.txt"})
let wtWB=WorkbenchController()
wtWB.openChangesForDirectory(wtA,label:"模型 A")
waitForTask{!wtWB.gitLoading}
assert(wtWB.tab == .changes && wtWB.overrideGitLabel == "模型 A" && wtWB.gitChanges.count == 2)
wtDesk.parallelMode=true
wtDesk.draft.text="再发起一轮并行对比"
try preview(RelayView(desk:wtDesk,m:m),1060,720,"worktree-preview")
// 合入模型 A
wtDesk.applyWorktree(stepA.id,async:true)
waitForTask{wtDesk.applyingWorktreeStepId == nil}
let repoAfterA=try String(contentsOf:wtRepo.appendingPathComponent("app.txt"),encoding:.utf8)
assert(repoAfterA == "model-a-edit\n")
let copiedFromA=try String(contentsOf:wtRepo.appendingPathComponent("from_a.txt"),encoding:.utf8)
assert(copiedFromA == "hello from A\n")
assert(wtDesk.job.steps[0].worktreeApplied == true)
// 模型 B 同行冲突不得破坏主工作区
wtDesk.applyWorktree(stepB.id,async:false)
assert(wtDesk.banner.contains("冲突"))
let repoAfterConflict=try String(contentsOf:wtRepo.appendingPathComponent("app.txt"),encoding:.utf8)
assert(repoAfterConflict == "model-a-edit\n")
// 清理整组 worktree
let pgWT=stepA.parallelGroupId!
wtDesk.cleanupParallelWorktrees(pgWT)
assert(!FileManager.default.fileExists(atPath:wtA) && !FileManager.default.fileExists(atPath:wtB))
assert(wtDesk.job.steps.allSatisfy{$0.worktreeCleaned == true})
let wtList=gitWT(wtRepo.path,["worktree","list","--porcelain"]).out
assert(wtList.components(separatedBy:"worktree ").count == 2,"Expected only main worktree remaining, got:\n\(wtList)")
print("v462 parallel git worktree isolation, diff view, apply, conflict safety & cleanup OK")

// v463: 额度保护软确认与一键越过（单发、并行、不支持并行入口、步间暂停放行、执行计划、分叉与快聊）
let qDesk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v463-quota-db"))
let savedQuotaInfo=m.info
let savedQuotaLimits=m.limits
m.limits=Limits(codex:20,agy:20,dsTokens:0)
m.info=[
    "at":Date().timeIntervalSince1970*1000,
    "left":15,
    "weekly":50,
    "accounts":[
        "gemini":[
            "stamp":Date().timeIntervalSince1970*1000,
            "five":["value":80.0,"until":Date().timeIntervalSince1970*1000+3600000,"reset":"1h"],
            "week":["value":80.0,"until":Date().timeIntervalSince1970*1000+3600000,"reset":"1d"]
        ] as Info
    ] as Info
]
// 快聊同样支持越过额度保护
m.channel = .codex
m.draft="快聊测试越过额度"
assert(!m.canSend && m.canSendIgnoringQuota && m.askGuard != nil)
// 单发 Codex 低于保护线：默认被拦截，显式越过后放行
qDesk.newDraft(text:"单发低额度测试",via:.codex)
assert(!qDesk.available && qDesk.blockedByQuota && qDesk.availableIgnoringQuota)
qDesk.submit()
assert(!qDesk.busy && qDesk.job.steps.isEmpty)
qDesk.submit(bypassQuota:true);waitForTask{!qDesk.busy}
assert(qDesk.job.steps.count == 1 && qDesk.job.steps[0].status == .received)
// 并行模式下 Codex 低于保护线：默认不可点，显式越过后正常并发
qDesk.parallelMode=true
qDesk.draft.runner = .deepseek
qDesk.parallelPeers=[ParallelPeer(runner:.codex,model:"",effort:"")]
qDesk.draft.text="低额度下并行对比两种实现方案"
assert(!qDesk.canSubmitParallel && qDesk.parallelQuotaOnlyReason != nil && qDesk.parallelUnsupportedReason == nil && qDesk.canSubmitParallelIgnoringQuota)
try preview(RelayView(desk:qDesk,m:m),1060,720,"quota-override-preview")
qDesk.submitParallel()
assert(!qDesk.busy && qDesk.job.steps.count == 1)
qDesk.submitParallel(bypassQuota:true);waitForTask{!qDesk.busy}
assert(qDesk.job.steps.count == 3 && qDesk.job.steps[1].parallelGroupId != nil && qDesk.job.steps[1].parallelGroupId == qDesk.job.steps[2].parallelGroupId)
// 不支持并行的入口（brain）即使忽略额度也不允许并发
qDesk.parallelMode=true
qDesk.draft.runner = .brain
qDesk.draft.text="不支持并行的入口"
assert(qDesk.parallelUnsupportedReason != nil && !qDesk.canSubmitParallelIgnoringQuota)
qDesk.parallelMode=false
// 步间暂停放行：AGY 低于保护线时默认拦截，显式越过后恢复执行
let qGate=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v463-gate-db"))
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
qGate.newDraft(text:"低额度越过暂停放行",via:.brain)
qGate.setStepGate(true)
qGate.submit();waitForTask{!qGate.busy}
assert(qGate.step?.status == .paused && qGate.step?.pausedAfterStage == 1)
let qPausedId=qGate.step!.id
m.limits=Limits(codex:20,agy:90,dsTokens:0)
m.info=[
    "at":Date().timeIntervalSince1970*1000,
    "left":15,
    "weekly":50,
    "accounts":[
        "gemini":[
            "stamp":Date().timeIntervalSince1970*1000,
            "five":["value":50.0,"until":Date().timeIntervalSince1970*1000+3600000,"reset":"1h"],
            "week":["value":50.0,"until":Date().timeIntervalSince1970*1000+3600000,"reset":"1d"]
        ] as Info
    ] as Info
]
assert(qGate.resumeQuotaReason(for:qGate.step!) == "AGY 接力额度保护中")
qGate.resumeBrainStep(qPausedId,editedCriteria:"默认应拦截")
assert(!qGate.busy && qGate.step?.status == .paused)
qGate.resumeBrainStep(qPausedId,editedCriteria:"允许越过继续",bypassQuota:true);waitForTask{!qGate.preparingGit && !qGate.busy}
assert(qGate.step?.status == .paused && qGate.step?.pausedAfterStage == 2)
// 分叉与执行计划在低额度下显式越过
let qPlanStep=RelayStep(plan:Plan(runner:.brain,text:"测试计划"),status:.received,packet:"修改 A 并运行测试",verdict:"ready")
qGate.forkStep(qPausedId,runner:.codex,editedText:"越过分叉测试",bypassQuota:false)
assert(!qGate.busy && qGate.banner == "Codex 低额度保护中")
qGate.forkStep(qPausedId,runner:.codex,editedText:"越过分叉测试",bypassQuota:true);waitForTask{!qGate.preparingGit && !qGate.busy}
assert(qGate.step?.status == .received && qGate.step?.plan.text == "越过分叉测试")
qGate.executePlan(from:qPlanStep,via:.codex,bypassQuota:false)
assert(!qGate.busy && qGate.banner == "Codex 低额度保护中")
qGate.executePlan(from:qPlanStep,via:.codex,bypassQuota:true);waitForTask{!qGate.preparingGit && !qGate.busy}
assert(qGate.step?.status == .received && qGate.step?.plan.runner == .codex)
m.limits=savedQuotaLimits
m.info=savedQuotaInfo
print("v463 soft quota override (single, parallel, unsupported block, gate resume, fork, execPlan, quick-chat) OK")

// v464: Worktree 合入冲突预检、软链越界拦截、敏感补丁排除、异步切任务隔离与有界 Diff
let v464Root=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v464-wt-repo")
let v464Outside=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v464-outside")
try FileManager.default.createDirectory(at:v464Root,withIntermediateDirectories:true)
try FileManager.default.createDirectory(at:v464Outside,withIntermediateDirectories:true)
assert(gitWT(v464Root.path,["init"]).code==0)
assert(gitWT(v464Root.path,["config","user.email","test@example.com"]).code==0)
assert(gitWT(v464Root.path,["config","user.name","Test"]).code==0)
try "base-v0\n".write(to:v464Root.appendingPathComponent("main.txt"),atomically:true,encoding:.utf8)
try "OLD_SECRET=0\n".write(to:v464Root.appendingPathComponent(".env"),atomically:true,encoding:.utf8)
assert(gitWT(v464Root.path,["add","-f","main.txt",".env"]).code==0)
assert(gitWT(v464Root.path,["commit","-m","init"]).code==0)
let v464WT=Coordinator.createIsolatedWorktree(repoRoot:v464Root.path,baseRef:"HEAD",groupId:UUID(),tag:"A")!
defer{Coordinator.removeIsolatedWorktree(repoRoot:v464Root.path,worktreePath:v464WT)}
// 1) 主工作区已有同名未跟踪文件时必须在 git apply 之前就拒收，main.txt 保持不变
try "wt-main\n".write(to:URL(fileURLWithPath:v464WT).appendingPathComponent("main.txt"),atomically:true,encoding:.utf8)
try "wt-new\n".write(to:URL(fileURLWithPath:v464WT).appendingPathComponent("clash.txt"),atomically:true,encoding:.utf8)
try "main-user-new\n".write(to:v464Root.appendingPathComponent("clash.txt"),atomically:true,encoding:.utf8)
let clashRes=Coordinator.performApplyWorktree(repoRoot:v464Root.path,worktreePath:v464WT)
assert(!clashRes.ok && clashRes.banner.contains("同名未跟踪文件"))
let mainAfterClash=try String(contentsOf:v464Root.appendingPathComponent("main.txt"),encoding:.utf8)
let clashAfterClash=try String(contentsOf:v464Root.appendingPathComponent("clash.txt"),encoding:.utf8)
assert(mainAfterClash == "base-v0\n")
assert(clashAfterClash == "main-user-new\n")
try FileManager.default.removeItem(at:v464Root.appendingPathComponent("clash.txt"))
try FileManager.default.removeItem(at:URL(fileURLWithPath:v464WT).appendingPathComponent("clash.txt"))
// 2) 主仓库内存在指向仓库外的父目录软链时必须拦截，不得写穿仓库
let symOut=v464Root.appendingPathComponent("symdir")
try FileManager.default.createSymbolicLink(at:symOut,withDestinationURL:v464Outside)
try FileManager.default.createDirectory(at:URL(fileURLWithPath:v464WT).appendingPathComponent("symdir"),withIntermediateDirectories:true)
try "escaped\n".write(to:URL(fileURLWithPath:v464WT).appendingPathComponent("symdir/pwn.txt"),atomically:true,encoding:.utf8)
let symRes=Coordinator.performApplyWorktree(repoRoot:v464Root.path,worktreePath:v464WT)
assert(!symRes.ok && symRes.banner.contains("符号链接"))
assert(!FileManager.default.fileExists(atPath:v464Outside.appendingPathComponent("pwn.txt").path))
let mainAfterSym=try String(contentsOf:v464Root.appendingPathComponent("main.txt"),encoding:.utf8)
assert(mainAfterSym == "base-v0\n")
try FileManager.default.removeItem(at:symOut)
try FileManager.default.removeItem(at:URL(fileURLWithPath:v464WT).appendingPathComponent("symdir"))
// 3) 敏感已跟踪文件（.env）必须从 git apply 补丁中排除，但普通改动正常合入
try "NEW_SECRET=LEAK\n".write(to:URL(fileURLWithPath:v464WT).appendingPathComponent(".env"),atomically:true,encoding:.utf8)
let cleanRes=Coordinator.performApplyWorktree(repoRoot:v464Root.path,worktreePath:v464WT)
assert(cleanRes.ok && cleanRes.banner.contains("已自动跳过 1 个敏感文件"))
let mainAfterClean=try String(contentsOf:v464Root.appendingPathComponent("main.txt"),encoding:.utf8)
let envAfterClean=try String(contentsOf:v464Root.appendingPathComponent(".env"),encoding:.utf8)
assert(mainAfterClean == "wt-main\n")
assert(envAfterClean == "OLD_SECRET=0\n")
// 4) 异步 applyWorktree 期间切换任务不得把 worktreeApplied 写串到新任务
let raceDesk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v464-race-db"))
raceDesk.newDraft(text:"任务 A",via:.deepseek)
raceDesk.bindWorkspace(v464Root)
raceDesk.parallelMode=true
raceDesk.parallelWorktreeIsolation=true
raceDesk.parallelPeers=[ParallelPeer(runner:.acp,model:"",effort:"")]
raceDesk.submitParallel();waitForTask{!raceDesk.busy}
let raceJobId=raceDesk.job.id
let raceStepId=raceDesk.job.steps[0].id
let raceWT=raceDesk.job.steps[0].worktreePath!
try "race-ok\n".write(to:URL(fileURLWithPath:raceWT).appendingPathComponent("race_file.txt"),atomically:true,encoding:.utf8)
raceDesk.applyWorktree(raceStepId,async:true)
raceDesk.newDraft(text:"任务 B",via:.deepseek)
let otherJobId=raceDesk.job.id
waitForTask{raceDesk.applyingWorktreeStepId == nil}
assert(raceDesk.jobs.first(where:{$0.id==raceJobId})?.steps.first(where:{$0.id==raceStepId})?.worktreeApplied == true)
assert(raceDesk.job.id == otherJobId && raceDesk.job.steps.isEmpty)
Coordinator.removeIsolatedWorktree(repoRoot:v464Root.path,worktreePath:raceWT)
// 5) 扩展敏感路径与有界 GitDiffHelper.loadDiff
assert(FileLinkResolver.isSensitive("/Users/test/.zsh_history"))
assert(FileLinkResolver.isSensitive("/Users/test/.bash_history"))
assert(FileLinkResolver.isSensitive("/Users/test/.docker/config.json"))
assert(FileLinkResolver.isSensitive("/Users/test/.pypirc"))
try (0..<5000).map{"line-\($0)-" + String(repeating:"x",count:40)}.joined(separator:"\n").write(to:v464Root.appendingPathComponent("big.txt"),atomically:true,encoding:.utf8)
assert(gitWT(v464Root.path,["add","big.txt"]).code==0)
assert(gitWT(v464Root.path,["commit","-m","big"]).code==0)
try (0..<5000).map{"changed-\($0)-" + String(repeating:"y",count:40)}.joined(separator:"\n").write(to:v464Root.appendingPathComponent("big.txt"),atomically:true,encoding:.utf8)
let bigDiff=GitDiffHelper.loadDiff(v464Root.path,file:GitChangeFile(path:"big.txt",status:"M",added:5000,deleted:5000,isUntracked:false))
assert(bigDiff.contains("已截断"))
print("v464 worktree preflight conflict/symlink/sensitive-patch, async race, sensitive paths & bounded diff OK")

// v470: Ledger 独立 step 表与旧库透明迁移、Brain hold->Stage 2 修订闭环、Stage 5 独立验收与一键定向修复
import SQLite3
func rawSQL(_ path:String,_ fn:(OpaquePointer)->Void) {
    var handle:OpaquePointer?
    assert(sqlite3_open_v2(path,&handle,SQLITE_OPEN_READWRITE,nil)==SQLITE_OK)
    defer{sqlite3_close(handle)}
    fn(handle!)
}
let v470DBURL=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v470-ledger")
let v470DB=try Ledger(folder:v470DBURL)
var legacyJob=Job()
legacyJob.record(Plan(runner:.deepseek,text:"旧格式任务"))
legacyJob.steps=[
    RelayStep(plan:legacyJob.draft,status:.received,output:"旧步骤 1"),
    RelayStep(plan:legacyJob.draft,status:.received,output:"旧步骤 2")
]
// 直接向 job 表写入旧格式（embedded steps，step 表为空）验证零破坏读取迁移
rawSQL(v470DBURL.appendingPathComponent("tasks.sqlite").path){h in
    let data=try! JSONEncoder().encode(legacyJob)
    var st:OpaquePointer?
    assert(sqlite3_prepare_v2(h,"INSERT INTO job VALUES(?,?,?)",-1,&st,nil)==SQLITE_OK)
    defer{sqlite3_finalize(st)}
    let tr=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
    assert(sqlite3_bind_text(st,1,legacyJob.id.uuidString,-1,tr)==SQLITE_OK)
    assert(sqlite3_bind_double(st,2,legacyJob.updated.timeIntervalSince1970)==SQLITE_OK)
    assert(data.withUnsafeBytes({sqlite3_bind_blob(st,3,$0.baseAddress,Int32($0.count),tr)})==SQLITE_OK)
    assert(sqlite3_step(st)==SQLITE_DONE)
}
let migratedRead=try v470DB.read()
assert(migratedRead.count==1 && migratedRead[0].steps.count==2 && migratedRead[0].steps[1].output=="旧步骤 2")
// 4.9.2: even a callback before reopening must leave embedded steps intact.
var delayed492=legacyJob
delayed492.title="late title"
delayed492.updated=Date()
try v470DB.writeJobMeta(delayed492)
let afterMeta492=try v470DB.read()
assert(afterMeta492.first?.steps==legacyJob.steps)
let legacyPath492=v470DBURL.appendingPathComponent("tasks.sqlite").path
rawSQL(legacyPath492){h in
    assert(sqlite3_exec(h,"CREATE TRIGGER fail492 BEFORE INSERT ON step WHEN NEW.ord=1 BEGIN SELECT RAISE(ABORT,'fail'); END",nil,nil,nil)==SQLITE_OK)
}
do {
    _ = try Ledger(folder:v470DBURL)
    fatalError("Migration should have rolled back")
} catch Ledger.Fault.database {}
let afterFail492=try v470DB.read()
assert(afterFail492.first?.steps==legacyJob.steps)
rawSQL(legacyPath492){h in
    assert(sqlite3_exec(h,"DROP TRIGGER fail492",nil,nil,nil)==SQLITE_OK)
}
for _ in 1...2 {
    let reopened=try Ledger(folder:v470DBURL)
    let recovered=try reopened.restore()
    assert(recovered.first?.steps==legacyJob.steps && recovered.first?.title=="late title")
}
print("v492 legacy metadata, rollback on second insert and idempotent migration OK")
rawSQL(v470DBURL.appendingPathComponent("tasks.sqlite").path){h in
    var st:OpaquePointer?
    assert(sqlite3_prepare_v2(h,"SELECT payload FROM job WHERE id=?",-1,&st,nil)==SQLITE_OK)
    defer{sqlite3_finalize(st)}
    assert(sqlite3_bind_text(st,1,legacyJob.id.uuidString,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))==SQLITE_OK)
    assert(sqlite3_step(st)==SQLITE_ROW)
    let blob=sqlite3_column_blob(st,0)!
    let meta=try! JSONDecoder().decode(Job.self,from:Data(bytes:blob,count:Int(sqlite3_column_bytes(st,0))))
    assert(meta.steps.isEmpty)
    var cSt:OpaquePointer?
    assert(sqlite3_prepare_v2(h,"SELECT COUNT(*) FROM step WHERE job_id=?",-1,&cSt,nil)==SQLITE_OK)
    defer{sqlite3_finalize(cSt)}
    assert(sqlite3_bind_text(cSt,1,legacyJob.id.uuidString,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))==SQLITE_OK)
    assert(sqlite3_step(cSt)==SQLITE_ROW && sqlite3_column_int(cSt,0)==2)
}
var patchedStep0=legacyJob.steps[0]
patchedStep0.output="增量更新后的步骤 1"
try v470DB.writeSteps([(ord:0,step:patchedStep0)],jobId:legacyJob.id,updated:Date())
let afterInc=try v470DB.read()
assert(afterInc[0].steps[0].output=="增量更新后的步骤 1" && afterInc[0].steps[1].output=="旧步骤 2")
try v470DB.remove(legacyJob.id)
rawSQL(v470DBURL.appendingPathComponent("tasks.sqlite").path){h in
    var cSt:OpaquePointer?
    assert(sqlite3_prepare_v2(h,"SELECT COUNT(*) FROM step WHERE job_id=?",-1,&cSt,nil)==SQLITE_OK)
    defer{sqlite3_finalize(cSt)}
    assert(sqlite3_bind_text(cSt,1,legacyJob.id.uuidString,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))==SQLITE_OK)
    assert(sqlite3_step(cSt)==SQLITE_ROW && sqlite3_column_int(cSt,0)==0)
}

// Brain hold -> Stage 2 定向修订闭环
let v470Desk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v470-brain-db"))
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
v470Desk.newDraft(text:"模拟质询修订",via:.brain)
v470Desk.submit();waitForTask{!v470Desk.busy}
assert(v470Desk.step?.verdict=="hold")
let holdStepId=v470Desk.step!.id
m.limits=Limits(codex:20,agy:90,dsTokens:0)
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75,"accounts":["gemini":["stamp":Date().timeIntervalSince1970*1000,"five":["value":50.0,"until":Date().timeIntervalSince1970*1000+3600000,"reset":"1h"],"week":["value":50.0,"until":Date().timeIntervalSince1970*1000+3600000,"reset":"1d"]] as Info] as Info]
v470Desk.assign(ProjectRoute(heliumReview:true,verifyDelivery:true))
assert(v470Desk.reviseQuotaReason(for:v470Desk.step!) != nil)
v470Desk.reviseHeldBrainStep(holdStepId,feedback:"补充 401/403 边界说明")
assert(!v470Desk.busy && v470Desk.step?.verdict=="hold")
v470Desk.reviseHeldBrainStep(holdStepId,feedback:"补充 401/403 边界说明",bypassQuota:true);waitForTask{!v470Desk.preparingGit && !v470Desk.busy}
assert(v470Desk.step?.verdict=="ready" && v470Desk.step?.stageProposal?.contains("401/403") == true)

// Brain Stage 5 独立验收通过 / 失败与定向修复
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
v470Desk.newDraft(text:"正常带验收任务",via:.brain)
v470Desk.assign(ProjectRoute(verifyDelivery:true))
v470Desk.submit();waitForTask{!v470Desk.busy}
assert(v470Desk.step?.stages?.count==5 && v470Desk.step?.verifyVerdict=="pass")
v470Desk.newDraft(text:"验收失败测试",via:.brain)
v470Desk.assign(ProjectRoute(verifyDelivery:true))
v470Desk.submit();waitForTask{!v470Desk.busy}
assert(v470Desk.step?.verifyVerdict=="fail" && v470Desk.step?.verifyIssues?.count==2)
let failedVerifyStep=v470Desk.step!
try preview(RelayView(desk:v470Desk,m:m),1060,760,"v470-brain-loop-preview")
m.info=["at":Date().timeIntervalSince1970*1000,"left":15,"weekly":50]
v470Desk.fixVerificationIssues(from:failedVerifyStep,via:.codex,bypassQuota:false)
assert(!v470Desk.busy && v470Desk.banner == "Codex 低额度保护中")
v470Desk.fixVerificationIssues(from:failedVerifyStep,via:.codex,bypassQuota:true);waitForTask{!v470Desk.preparingGit && !v470Desk.busy}
assert(v470Desk.step?.plan.runner == .codex && v470Desk.step?.plan.text.contains("缺少单元测试覆盖") == true && v470Desk.step?.plan.text.contains("未处理空路径边界") == true)
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
print("v470 Ledger split step table, legacy migration, hold revision loop & Stage 5 verify/fix OK")

// v471: writeJobMeta 不覆写 step 表、原生压缩摘要跨切换保留、项目规范与附件透传、performApplyWorktree 半失败回滚
let mDBURL=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v471-meta")
let mDB=try Ledger(folder:mDBURL)
var mJob=Job()
mJob.record(Plan(runner:.deepseek,text:"原标题"))
mJob.steps=[RelayStep(plan:mJob.draft,status:.received,output:"珍贵流式正文")]
try mDB.write(mJob)
var mOnly=mJob
mOnly.title="仅更新元数据"
mOnly.steps=[]
try mDB.writeJobMeta(mOnly)
let mRead=try mDB.read()
assert(mRead[0].title=="仅更新元数据" && mRead[0].steps.count==1 && mRead[0].steps[0].output=="珍贵流式正文")

// 原生模式压缩后：摘要立刻进入 sendingContextIds，且切换任务再切回仍保留（直到续发首轮）
let ncWS=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v471-native-ws")
try FileManager.default.createDirectory(at:ncWS,withIntermediateDirectories:true)
try "ALWAYS_CHINESE_V471\n".write(to:ncWS.appendingPathComponent("AGENTS.md"),atomically:true,encoding:.utf8)
let noteFile=ncWS.appendingPathComponent("spec.txt")
try "SPEC_CONTENT_V471\n".write(to:noteFile,atomically:true,encoding:.utf8)
let ncDesk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v471-native-db"))
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
ncDesk.newDraft(text:"第一轮原生",via:.codex)
ncDesk.bindWorkspace(ncWS)
ncDesk.changeNative(true)
ncDesk.submit();waitForTask{!ncDesk.busy}
ncDesk.draft.text="第二轮原生"
ncDesk.submit();waitForTask{!ncDesk.busy}
let ncJobId=ncDesk.job.id
ncDesk.compactConversation(manual:true,allowLLM:false)
let compStep=ncDesk.job.steps.last(where:{$0.isCompaction == true})!
assert(ncDesk.sendingContextIds.contains(compStep.id))
ncDesk.newDraft(text:"临时切走",via:.deepseek)
ncDesk.switchTo(ncDesk.jobs.first(where:{$0.id==ncJobId})!)
assert(ncDesk.sendingContextIds.contains(compStep.id))

// attachFile + AGENTS.md 在 executePlan / forkStep 中持续保留路径与元数据一致性
let carryDesk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v471-carry-db"))
carryDesk.newDraft(text:"携带规范测试",via:.brain)
carryDesk.bindWorkspace(ncWS)
assert(carryDesk.attachFile(noteFile))
carryDesk.submit();waitForTask{!carryDesk.busy}
let origStep=carryDesk.step!
assert(origStep.attachedFilePaths == [noteFile.standardizedFileURL.resolvingSymlinksInPath().path])
carryDesk.forkStep(origStep.id,runner:.codex,editedText:"分叉携带测试")
waitForTask{!carryDesk.preparingGit && !carryDesk.busy}
assert(carryDesk.step?.attachedFilePaths == origStep.attachedFilePaths)
assert(carryDesk.step?.contextRefs?.contains(where:{$0.stepNumber == -2}) == true)

// performApplyWorktree 在复制新增文件失败时自动 git apply -R 回滚已跟踪补丁
let roRepo=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v471-ro-repo")
try FileManager.default.createDirectory(at:roRepo,withIntermediateDirectories:true)
assert(gitWT(roRepo.path,["init"]).code==0)
assert(gitWT(roRepo.path,["config","user.email","test@example.com"]).code==0)
assert(gitWT(roRepo.path,["config","user.name","Test"]).code==0)
try "base-v0\n".write(to:roRepo.appendingPathComponent("main.txt"),atomically:true,encoding:.utf8)
assert(gitWT(roRepo.path,["add","main.txt"]).code==0)
assert(gitWT(roRepo.path,["commit","-m","init"]).code==0)
let roSub=roRepo.appendingPathComponent("readonly_sub")
try FileManager.default.createDirectory(at:roSub,withIntermediateDirectories:true)
let roWT=Coordinator.createIsolatedWorktree(repoRoot:roRepo.path,baseRef:"HEAD",groupId:UUID(),tag:"R")!
defer{
    try? FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:roSub.path)
    Coordinator.removeIsolatedWorktree(repoRoot:roRepo.path,worktreePath:roWT)
}
try "wt-modified\n".write(to:URL(fileURLWithPath:roWT).appendingPathComponent("main.txt"),atomically:true,encoding:.utf8)
try FileManager.default.createDirectory(at:URL(fileURLWithPath:roWT).appendingPathComponent("readonly_sub"),withIntermediateDirectories:true)
try "cannot-copy\n".write(to:URL(fileURLWithPath:roWT).appendingPathComponent("readonly_sub/new.txt"),atomically:true,encoding:.utf8)
try FileManager.default.setAttributes([.posixPermissions:0o555],ofItemAtPath:roSub.path)
let roRes=Coordinator.performApplyWorktree(repoRoot:roRepo.path,worktreePath:roWT)
try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:roSub.path)
// 注意：以非 root 身份运行时 chmod 0555 会让 copyItem 失败并触发 git apply -R 回滚
if geteuid() != 0 {
    assert(!roRes.ok && roRes.banner.contains("已自动回滚"))
    let mainRestored=try String(contentsOf:roRepo.appendingPathComponent("main.txt"),encoding:.utf8)
    assert(mainRestored == "base-v0\n")
}
print("v471 writeJobMeta, native compact persistence, rule/file carry & atomic worktree rollback OK")

// v480: fullNative 持久化 + NativeScope 失效 + Workspace 继承 + ProjectRoute.leadEffort + Markdown inline 缓存一致性
let v480Desk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v480-db"))
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
v480Desk.newDraft(text:"满血模式测试",via:.codex)
v480Desk.bindWorkspace(ncWS)
assert(!v480Desk.effectiveFullNative)
v480Desk.changeNative(true)
let scopeOff=v480Desk.nativeScope
assert(scopeOff?.fullNative == nil)
v480Desk.setFullNative(true)
assert(v480Desk.effectiveFullNative)
let scopeOn=v480Desk.nativeScope
assert(scopeOn?.fullNative == true)
assert(scopeOff != scopeOn)
v480Desk.nameSpace("满血工作区")
assert(v480Desk.space?.fullNative == true)
let inheritedJob=v480Desk.space!.task()
assert(inheritedJob.fullNative == true && inheritedJob.fullNativeEnabled)
let v480Reopen=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v480-db"))
assert(v480Reopen.spaces.first?.fullNative == true)
assert(v480Reopen.jobs.first(where:{$0.workspaceID == v480Desk.space?.id})?.fullNativeEnabled == true)

// ProjectRoute.effectiveLeadEffort 校验与 executePlan 透传
var astraRoute=ProjectRoute(neonLead:false,leadEffort:"xhigh")
assert(astraRoute.effectiveLeadEffort == "xhigh")
astraRoute.leadEffort="bogus"
assert(astraRoute.effectiveLeadEffort == "medium")
var neonRoute=ProjectRoute(neonLead:true,leadEffort:"xhigh")
assert(neonRoute.effectiveLeadEffort == "high")
neonRoute.leadEffort="low"
assert(neonRoute.effectiveLeadEffort == "low")
v480Desk.detachTask()
v480Desk.newDraft(text:"主控档位测试",via:.brain)
v480Desk.bindWorkspace(ncWS)
v480Desk.setFullNative(true)
v480Desk.assign(ProjectRoute(neonLead:false,verifyDelivery:true,leadEffort:"xhigh"))
assert(v480Desk.draft.chain.effectiveLeadEffort == "xhigh")
v480Desk.submit();waitForTask{!v480Desk.busy}
let v480BrainStep=v480Desk.step!
v480Desk.executePlan(from:v480BrainStep,via:.codex)
waitForTask{!v480Desk.preparingGit && !v480Desk.busy}
assert(v480Desk.step?.plan.effort == "xhigh")

// MarkdownParser.inline 缓存命中与不同权重/工作区键隔离
let mdA1=MarkdownParser.inline("加粗 **测试** 与 `code`",fontSize:13,baseWeight:.regular,color:ink,workspacePath:nil)
let mdA2=MarkdownParser.inline("加粗 **测试** 与 `code`",fontSize:13,baseWeight:.regular,color:ink,workspacePath:nil)
let mdB=MarkdownParser.inline("加粗 **测试** 与 `code`",fontSize:13,baseWeight:.bold,color:ink,workspacePath:nil)
assert(mdA1 == mdA2)
assert(mdA1 != mdB)

let previewRoute=ProjectRoute(neonLead:false,verifyDelivery:true,leadEffort:"xhigh")
try preview(RoutePanel(desk:v480Desk,initial:previewRoute){},372,390,"v480-fullpower-preview")
print("v480 fullNative, NativeScope, Workspace inherit, leadEffort & Markdown inline cache OK")

// v481: 工作树回滚防护、已提交改动按 worktreeBaseRef 合入、fullNative 私聊/同步/默认偏好、附件 128KB、canQueue 防护、缓存跳过
let v481Repo=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v481-wt-repo")
try FileManager.default.createDirectory(at:v481Repo,withIntermediateDirectories:true)
assert(gitWT(v481Repo.path,["init"]).code==0)
assert(gitWT(v481Repo.path,["config","user.email","test@example.com"]).code==0)
assert(gitWT(v481Repo.path,["config","user.name","Test"]).code==0)
try "v0\n".write(to:v481Repo.appendingPathComponent("app.txt"),atomically:true,encoding:.utf8)
assert(gitWT(v481Repo.path,["add","app.txt"]).code==0)
assert(gitWT(v481Repo.path,["commit","-m","init"]).code==0)
let v481Base=gitWT(v481Repo.path,["rev-parse","HEAD"]).out.trimmingCharacters(in:.whitespacesAndNewlines)
try "keep-me\n".write(to:v481Repo.appendingPathComponent("before.txt"),atomically:true,encoding:.utf8)
let v481WT=Coordinator.createIsolatedWorktree(repoRoot:v481Repo.path,baseRef:v481Base,groupId:UUID(),tag:"C")!
defer{Coordinator.removeIsolatedWorktree(repoRoot:v481Repo.path,worktreePath:v481WT)}
try "committed-in-wt\n".write(to:URL(fileURLWithPath:v481WT).appendingPathComponent("app.txt"),atomically:true,encoding:.utf8)
assert(gitWT(v481WT,["add","app.txt"]).code==0)
assert(gitWT(v481WT,["commit","-m","wt commit"]).code==0)
do {
    let missing=Coordinator.performApplyWorktree(repoRoot:v481Repo.path,worktreePath:v481WT,baseRef:"missing-v481")
    assert(!missing.ok && missing.banner.contains("基线"))
    let original=try String(contentsOf:v481Repo.appendingPathComponent("app.txt"),encoding:.utf8)
    assert(original=="v0\n")
}
let applyCommitRes=Coordinator.performApplyWorktree(repoRoot:v481Repo.path,worktreePath:v481WT,baseRef:v481Base)
assert(applyCommitRes.ok && applyCommitRes.trackedFiles == 1)
let appAfter=try String(contentsOf:v481Repo.appendingPathComponent("app.txt"),encoding:.utf8)
assert(appAfter == "committed-in-wt\n")
let beforeStillThere=FileManager.default.fileExists(atPath:v481Repo.appendingPathComponent("before.txt").path)
assert(beforeStillThere)

// 并行 worktree 提交后未合入前 preSnapshotRef 为 nil，rollbackStep 不可回滚主仓库
let v481Desk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v481-db"))
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
v481Desk.newDraft(text:"默认满血测试",via:.codex)
v481Desk.defaultFullNative=true
v481Desk.newDraft(text:"已继承默认满血",via:.codex)
assert(v481Desk.effectiveFullNative)
v481Desk.defaultFullNative=false
v481Desk.newDraft(text:"私聊独立满血",via:.codex)
v481Desk.bindWorkspace(v481Repo)
v481Desk.setFullNative(true)
v481Desk.submit();waitForTask{!v481Desk.busy}
let parentJobId=v481Desk.job.id
let side81=v481Desk.openSideChat(from:nil,excerpt:"局部摘录")
assert(side81 != nil && v481Desk.effectiveFullNative)
assert(!v481Desk.canQueue)
v481Desk.setFullNative(false)
assert(!v481Desk.effectiveFullNative)
assert(v481Desk.jobs.first(where:{$0.id==parentJobId})?.fullNativeEnabled == true)

// attachFile 允许 >24KB (40KB)，且有附件时 canQueue == false
let file40k=v481Repo.appendingPathComponent("big40k.swift")
try String(repeating:"let x = 1\n",count:4100).write(to:file40k,atomically:true,encoding:.utf8)
v481Desk.newDraft(text:"大附件测试",via:.deepseek)
assert(v481Desk.attachFile(file40k))
assert(!v481Desk.canQueue)
v481Desk.removeAttachedFile(v481Desk.attachedFiles[0].id)

// executePlan 截断保留工程计划尾部
v481Desk.newDraft(text:String(repeating:"需",count:11000),via:.brain)
v481Desk.bindWorkspace(v481Repo)
v481Desk.submit();waitForTask{!v481Desk.busy}
if var bs=v481Desk.step {
    let longPkt="=== PLAN_START ===\n"+String(repeating:"步",count:7500)+"\n=== PLAN_END_MUST_KEEP ==="
    var cp=v481Desk.job
    if let i=cp.steps.firstIndex(where:{$0.id==bs.id}) {
        cp.steps[i].packet=longPkt
        bs=cp.steps[i]
        _ = v481Desk.persist(cp)
    }
    v481Desk.executePlan(from:bs,via:.codex)
    waitForTask{!v481Desk.preparingGit && !v481Desk.busy}
    assert(v481Desk.step?.plan.text.contains("PLAN_END_MUST_KEEP") == true)
}

// MarkdownParser useCache:false & clearInlineCache 正常
let nc1=MarkdownParser.inline("**流式**",fontSize:13,useCache:false)
let nc2=MarkdownParser.inline("**流式**",fontSize:13,useCache:true)
assert(nc1 == nc2)
MarkdownParser.clearInlineCache()

// sensitiveRegex 精确性验证
assert(!FileLinkResolver.isSensitive(".env.example"))
assert(!FileLinkResolver.isSensitive("src/credentials.ts"))
assert(FileLinkResolver.isSensitive(".env"))
assert(FileLinkResolver.isSensitive(".env.local"))
assert(FileLinkResolver.isSensitive("credentials.json"))
print("v481 worktree commit apply, rollback guard, sideChat fullNative, defaultFullNative, 128KB attach, canQueue, executePlan tail & sensitiveRegex OK")

// v482: compact keepLast 顺序、captureGitSnapshot index.lock 返回 nil、GitDiffHelper baseRef/中文/暂存新增文件还原
let v482Desk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v482-db"))
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
v482Desk.newDraft(text:"第1轮",via:.deepseek)
for round in 1...4 {
    v482Desk.draft.text="第\(round)轮消息"
    v482Desk.submit();waitForTask{!v482Desk.busy}
}
let keptId=v482Desk.job.steps.last!.id
v482Desk.compactConversation(manual:true,allowLLM:false)
let compIdx=v482Desk.job.steps.firstIndex(where:{$0.isCompaction == true})!
let keptIdx=v482Desk.job.steps.firstIndex(where:{$0.id == keptId})!
assert(compIdx < keptIdx)
v482Desk.syncAutoContext()
assert(v482Desk.sendingContextIds.contains(keptId))

let v482Repo=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v482-git-repo")
try FileManager.default.createDirectory(at:v482Repo,withIntermediateDirectories:true)
assert(gitWT(v482Repo.path,["init"]).code==0)
assert(gitWT(v482Repo.path,["config","user.email","t@e.com"]).code==0)
assert(gitWT(v482Repo.path,["config","user.name","T"]).code==0)
try "base\n".write(to:v482Repo.appendingPathComponent("a.txt"),atomically:true,encoding:.utf8)
assert(gitWT(v482Repo.path,["add","a.txt"]).code==0)
assert(gitWT(v482Repo.path,["commit","-m","init"]).code==0)
let v482Base=gitWT(v482Repo.path,["rev-parse","HEAD"]).out.trimmingCharacters(in:.whitespacesAndNewlines)

// index.lock + 工作区有未提交修改导致 stash create 失败时返回 nil 而非 HEAD
try "dirty-uncommitted\n".write(to:v482Repo.appendingPathComponent("a.txt"),atomically:true,encoding:.utf8)
let lockURL=v482Repo.appendingPathComponent(".git/index.lock")
try "".write(to:lockURL,atomically:true,encoding:.utf8)
assert(Coordinator.captureGitSnapshot(workspace:v482Repo.path) == nil)
try FileManager.default.removeItem(at:lockURL)
try "base\n".write(to:v482Repo.appendingPathComponent("a.txt"),atomically:true,encoding:.utf8)

// 中文路径与暂存新增文件 (A) 还原
try "中文内容\n".write(to:v482Repo.appendingPathComponent("测试.txt"),atomically:true,encoding:.utf8)
assert(gitWT(v482Repo.path,["add","测试.txt"]).code==0)
let chgCN=GitDiffHelper.loadChanges(v482Repo.path)
assert(chgCN.contains(where:{$0.path=="测试.txt" && $0.status=="A"}))
if let fCN=chgCN.first(where:{$0.path=="测试.txt"}) {
    assert(GitDiffHelper.revertFile(v482Repo.path,file:fCN))
    assert(!FileManager.default.fileExists(atPath:v482Repo.appendingPathComponent("测试.txt").path))
}

// baseRef 可见隔离目录内已 commit 的改动
let v482WT=Coordinator.createIsolatedWorktree(repoRoot:v482Repo.path,baseRef:v482Base,groupId:UUID(),tag:"V")!
defer{Coordinator.removeIsolatedWorktree(repoRoot:v482Repo.path,worktreePath:v482WT)}
try "wt-committed\n".write(to:URL(fileURLWithPath:v482WT).appendingPathComponent("a.txt"),atomically:true,encoding:.utf8)
assert(gitWT(v482WT,["add","a.txt"]).code==0)
assert(gitWT(v482WT,["commit","-m","wt commit"]).code==0)
let wtChg=GitDiffHelper.loadChanges(v482WT,baseRef:v482Base)
assert(wtChg.contains(where:{$0.path=="a.txt"}))
if let af=wtChg.first(where:{$0.path=="a.txt"}) {
    assert(GitDiffHelper.loadDiff(v482WT,file:af,baseRef:v482Base).contains("wt-committed"))
}
print("v482 compact keepLast, index.lock snapshot nil, quotepath/staged-A revert & worktree baseRef diff OK")

// v490: 零成本默认命名、非原生压缩上限按通道分档且不计入临时附件、虚拟机自由模式、视觉预览
let v490Desk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v490-db"))
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":82,"weekly":74]
assert(!v490Desk.aiAutoTitleEnabled)
assert(!v490Desk.vmRelaxedMode)
v490Desk.newDraft(text:"省额度测试",via:.deepseek)
var v490EnvDir=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v490-vm")
try FileManager.default.createDirectory(at:v490EnvDir,withIntermediateDirectories:true)
let envFile90=v490EnvDir.appendingPathComponent(".env")
try "VM_SECRET=1\n".write(to:envFile90,atomically:true,encoding:.utf8)
let fakeDBDir=v490EnvDir.appendingPathComponent("Library/Application Support/Nixia")
try FileManager.default.createDirectory(at:fakeDBDir,withIntermediateDirectories:true)
let fakeDB=fakeDBDir.appendingPathComponent("tasks.sqlite")
try "sqlite".write(to:fakeDB,atomically:true,encoding:.utf8)

// 默认关闭时拒绝 .env，开启 vmRelaxedMode 后放行 .env 与 ~，但仍保护 tasks.sqlite
assert(!v490Desk.attachFile(envFile90))
v490Desk.vmRelaxedMode=true
assert(v490Desk.defaultFullNative)
assert(v490Desk.attachFile(envFile90))
assert(!v490Desk.attachFile(fakeDB))
assert(FileLinkResolver.isCoreProtected(".config/nixia/secrets.json"))
// 临时大附件不计入历史压缩占比
let big40=v490EnvDir.appendingPathComponent("big40.swift")
try String(repeating:"let a = 1234567890\n",count:2500).write(to:big40,atomically:true,encoding:.utf8)
let budgetNoAttach=v490Desk.contextBudgetInfo()
assert(v490Desk.attachFile(big40))
let budgetWithAttach=v490Desk.contextBudgetInfo()
assert(budgetNoAttach.usedTokens == budgetWithAttach.usedTokens)
assert(budgetWithAttach.effectiveLimit == 32_000)
// 恢复默认偏好，防止污染后续用例
v490Desk.vmRelaxedMode=false
v490Desk.defaultFullNative=false

// 渲染 v490 视觉预览（墨底主按钮、1px 细线、工作过程分类摘要、底部紧凑仪表微条）
var pJob=Job()
pJob.title="Nixia 界面与省额度升级"
pJob.workspacePath=v490EnvDir.path
pJob.workspaceMode="turbo"
pJob.draft=Plan(runner:.codex,text:"")
var pStep=RelayStep(plan:Plan(runner:.codex,model:"gpt-6.3-astra",effort:"medium",text:"检查当前项目的 Token 消耗与 UI 结构"))
pStep.status = .received
pStep.elapsedMs=14200
pStep.usage=InputUsage(input:24800,cached:19400,output:820,contextWindow:200000)
pStep.toolTraces=[
    ToolTrace(id:"t1",kind:"read",title:"读取文件",detail:"Coordinator.swift",durationMs:120,status:"done"),
    ToolTrace(id:"t2",kind:"search",title:"搜索文件",detail:"effectiveLimit",durationMs:340,status:"done"),
    ToolTrace(id:"t3",kind:"edit",title:"编辑文件",detail:"Theme.swift",durationMs:80,status:"done"),
    ToolTrace(id:"t4",kind:"command",title:"执行命令",detail:"node tests/test-host.mjs",durationMs:1800,status:"done")
]
pStep.output="已完成 **省额度** 与 **视觉降噪** 改造：\n\n- 折叠旧工具输出，减少重复前缀 Token\n- 新增 `read_files` 批量读取工具\n- 统一 **1px 细线** + 高对比墨底主按钮"
pJob.steps=[pStep]
v490Desk.select(pJob)
try preview(RelayView(desk:v490Desk,m:m),1080,720,"v490-visual-preview")
print("v490 pruning/budget, local auto-title default, vmRelaxed & visual preview OK")

// v491: smartCleanTitle 词边界、原生压缩保留 keepLast、contextBudgetInfo 按 runner 隔离、
// performApplyWorktree vmRelaxed、共享工作区解绑清规则、显式 ID finish/delete、FileLinkResolver & revertGitFile 保护
assert(Coordinator.smartCleanTitle(prompt:"History bug",reply:"") == "History bug")
assert(Coordinator.smartCleanTitle(prompt:"High CPU usage",reply:"") == "High CPU usage")
assert(Coordinator.smartCleanTitle(prompt:"Hi, fix bug",reply:"") == "fix bug")

let v491WS=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v491-ws")
try FileManager.default.createDirectory(at:v491WS,withIntermediateDirectories:true)
try "RULE_V491\n".write(to:v491WS.appendingPathComponent("AGENTS.md"),atomically:true,encoding:.utf8)
try "ENV_V491=1\n".write(to:v491WS.appendingPathComponent(".env"),atomically:true,encoding:.utf8)
let v491FakeDB=v491WS.appendingPathComponent("Library/Application Support/NixiaPublic/tasks.sqlite")
try FileManager.default.createDirectory(at:v491FakeDB.deletingLastPathComponent(),withIntermediateDirectories:true)
try "db".write(to:v491FakeDB,atomically:true,encoding:.utf8)

assert(FileLinkResolver.parseTarget(".env",workspace:v491WS.path,vmRelaxed:false) == nil)
assert(FileLinkResolver.parseTarget(".env",workspace:v491WS.path,vmRelaxed:true) != nil)
assert(FileLinkResolver.parseTarget("Library/Application Support/NixiaPublic/tasks.sqlite",workspace:v491WS.path,vmRelaxed:true) == nil)

let v491Desk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v491-db"))
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
v491Desk.newDraft(text:"原生保留测试",via:.codex)
v491Desk.bindWorkspace(v491WS)
v491Desk.changeNative(true)
for r in 1...4 {
    v491Desk.draft.text="轮次 \(r)"
    v491Desk.submit();waitForTask{!v491Desk.busy}
}
let v491Kept=v491Desk.job.steps.last!.id
let v491JobId=v491Desk.job.id
v491Desk.compactConversation(manual:true,allowLLM:false)
let v491Comp=v491Desk.job.steps.first(where:{$0.isCompaction == true})!
v491Desk.newDraft(text:"切走",via:.deepseek)
v491Desk.switchTo(v491Desk.jobs.first(where:{$0.id==v491JobId})!)
assert(v491Desk.sendingContextIds.contains(v491Comp.id))
assert(v491Desk.sendingContextIds.contains(v491Kept))

// contextBudgetInfo 原生分支不跨 runner 串账
var crossJob=Job()
crossJob.workspacePath=v491WS.path
crossJob.workspaceMode="readonly"
crossJob.draft=Plan(runner:.codex,text:"")
var agyStep=RelayStep(plan:Plan(runner:.acp,model:"gemini-4-helium",text:"大 AGY"))
agyStep.status = .received
agyStep.nativeScope=NativeScope(epoch:UUID(),workspace:nil,path:v491WS.path,mode:"readonly",model:"gemini-4-helium",memoryRevision:nil)
agyStep.usage=InputUsage(input:190000,cached:0,output:5000,contextWindow:1000000)
crossJob.steps=[agyStep]
v491Desk.select(crossJob)
v491Desk.changeNative(true)
assert(v491Desk.contextBudgetInfo().usedTokens == 0)

// 共享工作区 unbindWorkspace 清空 detectedRuleFiles
v491Desk.newDraft(text:"规则清理测试",via:.deepseek)
v491Desk.bindWorkspace(v491WS)
assert(!v491Desk.detectedRuleFiles.isEmpty)
v491Desk.nameSpace("测试空间")
v491Desk.unbindWorkspace()
assert(v491Desk.detectedRuleFiles.isEmpty)

// 显式 ID finish/delete 不影响当前选中任务
v491Desk.detachTask()
v491Desk.newDraft(text:"任务一",via:.deepseek)
v491Desk.save()
let job1Id=v491Desk.job.id
v491Desk.newDraft(text:"任务二",via:.deepseek)
v491Desk.save()
let job2Id=v491Desk.job.id
v491Desk.finish(jobId:job1Id)
assert(v491Desk.jobs.first(where:{$0.id==job1Id})?.finished == true)
assert(v491Desk.job.id == job2Id && !v491Desk.job.finished)
v491Desk.delete(jobId:job1Id)
assert(!v491Desk.jobs.contains(where:{$0.id==job1Id}))
assert(v491Desk.job.id == job2Id)

// performApplyWorktree vmRelaxed 允许合入 .env 但仍保护 tasks.sqlite
let v491Repo=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v491-repo")
let v491Repo2=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v491-repo2")
try FileManager.default.createDirectory(at:v491Repo,withIntermediateDirectories:true)
try FileManager.default.createDirectory(at:v491Repo2,withIntermediateDirectories:true)
for repo in [v491Repo,v491Repo2] {
    assert(gitWT(repo.path,["init"]).code==0)
    assert(gitWT(repo.path,["config","user.email","t@e.com"]).code==0)
    assert(gitWT(repo.path,["config","user.name","T"]).code==0)
    try "OLD=0\n".write(to:repo.appendingPathComponent(".env"),atomically:true,encoding:.utf8)
    assert(gitWT(repo.path,["add",".env"]).code==0)
    assert(gitWT(repo.path,["commit","-m","init"]).code==0)
}
let v491WT=Coordinator.createIsolatedWorktree(repoRoot:v491Repo.path,baseRef:"HEAD",groupId:UUID(),tag:"V")!
defer{Coordinator.removeIsolatedWorktree(repoRoot:v491Repo.path,worktreePath:v491WT)}
try "NEW=1\n".write(to:URL(fileURLWithPath:v491WT).appendingPathComponent(".env"),atomically:true,encoding:.utf8)
let wtBlocked=Coordinator.performApplyWorktree(repoRoot:v491Repo.path,worktreePath:v491WT,vmRelaxed:false)
assert(!wtBlocked.ok)
let wtAllowed=Coordinator.performApplyWorktree(repoRoot:v491Repo.path,worktreePath:v491WT,vmRelaxed:true)
assert(wtAllowed.ok)
let envAfter91=try String(contentsOf:v491Repo.appendingPathComponent(".env"),encoding:.utf8)
assert(envAfter91 == "NEW=1\n")

// WorkbenchController.revertGitFile 拒绝用陈旧 gitRoot 还原新仓库
let wb91=WorkbenchController()
wb91.refreshGitChanges(workspace:v491Repo.path)
waitForTask{!wb91.gitLoading && wb91.gitRoot != nil}
assert(!wb91.revertGitFile(GitChangeFile(path:".env",status:"M",added:1,deleted:1,isUntracked:false),workspace:v491Repo2.path))
let envAfterRevertGuard=try String(contentsOf:v491Repo.appendingPathComponent(".env"),encoding:.utf8)
assert(envAfterRevertGuard == "NEW=1\n")
print("v491 smartCleanTitle, native compact keepLast, runner budget isolation, unbind rules, explicit ID finish/delete, worktree vmRelaxed & revertGitFile guard OK")

// v495: DB 失败不误删 worktree、并行卡片 fork/retry 同组可切换、排队冻结上下文与透传 spaces、
// Git 重命名 R 还原、isCoreProtected 精确性、performLoad/openAddress/MarkdownParser.inline 响应 vmRelaxedMode
let v495FakeWT=Coordinator.worktreeRootDir.appendingPathComponent("KEEP-ME-DB-FAIL")
try FileManager.default.createDirectory(at:v495FakeWT,withIntermediateDirectories:true)
let oldTime=Date().addingTimeInterval(-90000)
try FileManager.default.setAttributes([.modificationDate:oldTime],ofItemAtPath:v495FakeWT.path)
let badDBDir=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v495-bad-db")
try FileManager.default.createDirectory(at:badDBDir,withIntermediateDirectories:true)
try "not a sqlite database".write(to:badDBDir.appendingPathComponent("tasks.sqlite"),atomically:true,encoding:.utf8)
let badDesk=Coordinator(folder:badDBDir)
assert(badDesk.store == nil)
Thread.sleep(forTimeInterval:0.25)
assert(FileManager.default.fileExists(atPath:v495FakeWT.path))
try? FileManager.default.removeItem(at:v495FakeWT)

// 并行卡片分叉/重试保持同组且 branchVariants 可见
let v495Desk=Coordinator(folder:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v495-db"))
m.limits=Limits()
m.info=["at":Date().timeIntervalSince1970*1000,"left":85,"weekly":75]
v495Desk.newDraft(text:"并行分叉测试",via:.deepseek)
v495Desk.parallelMode=true
v495Desk.parallelPeers=[ParallelPeer(runner:.acp,model:"",effort:"")]
v495Desk.submitParallel();waitForTask{!v495Desk.busy}
let p0Id=v495Desk.job.steps[0].id
let pgId=v495Desk.job.steps[0].parallelGroupId!
v495Desk.forkStep(p0Id,runner:.deepseek,editedText:"重试分支 v2")
waitForTask{!v495Desk.preparingGit && !v495Desk.busy}
let pSlots=v495Desk.timelineSlots
assert(pSlots.count == 1 && pSlots[0].id == pgId && pSlots[0].steps.count == 2)
let activeP0=pSlots[0].steps[0]
assert(v495Desk.branchVariants(for:activeP0).count == 2)

// 排队冻结上下文 ID
v495Desk.parallelMode=false
v495Desk.newDraft(text:"第一轮记忆材料",via:.deepseek)
v495Desk.submit();waitForTask{!v495Desk.busy}
let ctxStepId=v495Desk.job.steps[0].id
v495Desk.toggleContext(ctxStepId)
if !v495Desk.sendingContextIds.contains(ctxStepId) {v495Desk.toggleContext(ctxStepId)}
assert(v495Desk.sendingContextIds.contains(ctxStepId))
v495Desk.draft.text="队列第二轮继续"
v495Desk.enqueue()
let queuedJob=v495Desk.waiting.first!
assert(queuedJob.queuedContextIds?.contains(ctxStepId) == true)

// FileLinkResolver.isCoreProtected 精确性（不误拦普通同名文档）
assert(!FileLinkResolver.isCoreProtected("tests/tasks.sqlite.md"))
assert(FileLinkResolver.isCoreProtected("/Users/test/Library/Application Support/NixiaPublic/tasks.sqlite"))
assert(FileLinkResolver.isCoreProtected("/Users/test/Library/Application Support/NixiaPublic/tasks.sqlite-wal"))

// Git 重命名 R 还原
let rRepo=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v495-rename-repo")
try FileManager.default.createDirectory(at:rRepo,withIntermediateDirectories:true)
assert(gitWT(rRepo.path,["init"]).code==0)
assert(gitWT(rRepo.path,["config","user.email","t@e.com"]).code==0)
assert(gitWT(rRepo.path,["config","user.name","T"]).code==0)
try "rename-me\n".write(to:rRepo.appendingPathComponent("old.txt"),atomically:true,encoding:.utf8)
assert(gitWT(rRepo.path,["add","old.txt"]).code==0)
assert(gitWT(rRepo.path,["commit","-m","init"]).code==0)
assert(gitWT(rRepo.path,["mv","old.txt","new.txt"]).code==0)
let rChanges=GitDiffHelper.loadChanges(rRepo.path)
let rFile=rChanges.first(where:{$0.status=="R" && $0.path=="new.txt"})!
assert(rFile.oldPath == "old.txt")
assert(GitDiffHelper.loadDiff(rRepo.path,file:rFile).contains("rename from old.txt"))
assert(GitDiffHelper.revertFile(rRepo.path,file:rFile))
assert(FileManager.default.fileExists(atPath:rRepo.appendingPathComponent("old.txt").path))
assert(!FileManager.default.fileExists(atPath:rRepo.appendingPathComponent("new.txt").path))

// MarkdownParser.inline 随 vmRelaxedMode 切换 .env 链接缓存键
let envWS95=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v495-env-ws")
try FileManager.default.createDirectory(at:envWS95,withIntermediateDirectories:true)
try "K=1\n".write(to:envWS95.appendingPathComponent(".env"),atomically:true,encoding:.utf8)
defaults.set(false,forKey:"vmRelaxedMode")
let mdEnvOff=MarkdownParser.inline("查看 `.env`",fontSize:13,workspacePath:envWS95.path)
defaults.set(true,forKey:"vmRelaxedMode")
let mdEnvOn=MarkdownParser.inline("查看 `.env`",fontSize:13,workspacePath:envWS95.path)
assert(mdEnvOff != mdEnvOn)
defaults.set(false,forKey:"vmRelaxedMode")
print("v495 DB-fail worktree guard, parallel fork/retry grouping, queued context freeze, coreProtected precision, rename revert & Markdown vmRelaxed cache OK")

// v496: 零子进程 findGitRoot、QueueLiveBuffer 与 O(1) 衍生缓存、blocks 缓存、元数据写入保步骤、异步 submit/cleanupWorktree
let v496Base=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v496-git")
let v496Repo=v496Base.appendingPathComponent("repo")
let v496Sub=v496Repo.appendingPathComponent("a/b/c")
let v496Link=v496Base.appendingPathComponent("sublink")
let v496NonGit=v496Base.appendingPathComponent("nongit")
let v496FakeGit=v496Base.appendingPathComponent("fakegit")
try FileManager.default.createDirectory(at:v496Sub,withIntermediateDirectories:true)
try FileManager.default.createDirectory(at:v496NonGit,withIntermediateDirectories:true)
try FileManager.default.createDirectory(at:v496FakeGit.appendingPathComponent(".git"),withIntermediateDirectories:true)
assert(gitWT(v496Repo.path,["init"]).code==0)
assert(gitWT(v496Repo.path,["config","user.email","t@e.com"]).code==0)
assert(gitWT(v496Repo.path,["config","user.name","T"]).code==0)
try "hello\n".write(to:v496Repo.appendingPathComponent("README.md"),atomically:true,encoding:.utf8)
assert(gitWT(v496Repo.path,["add","README.md"]).code==0)
assert(gitWT(v496Repo.path,["commit","-m","init"]).code==0)
try FileManager.default.createSymbolicLink(at:v496Link,withDestinationURL:v496Sub)
let realRoot=v496Repo.standardizedFileURL.resolvingSymlinksInPath().path
assert(GitDiffHelper.findGitRoot(v496Repo.path) == realRoot)
assert(GitDiffHelper.findGitRoot(v496Sub.path) == realRoot)
assert(GitDiffHelper.findGitRoot(v496Link.path) == realRoot)
assert(GitDiffHelper.findGitRoot(v496NonGit.path) == nil)
assert(GitDiffHelper.findGitRoot(v496FakeGit.path) == nil)
let v496Head=gitWT(v496Repo.path,["rev-parse","HEAD"]).out.trimmingCharacters(in:.whitespacesAndNewlines)
let v496WT=Coordinator.createIsolatedWorktree(repoRoot:realRoot,baseRef:v496Head,groupId:UUID(),tag:"A")!
let v496WTReal=URL(fileURLWithPath:v496WT).standardizedFileURL.resolvingSymlinksInPath().path
assert(GitDiffHelper.findGitRoot(v496WT) == v496WTReal)
Coordinator.removeIsolatedWorktree(repoRoot:realRoot,worktreePath:v496WT)

// QueueLiveBuffer 与 draft.text 不递增 jobMutationTick；衍生缓存命中与失效
let v496DB=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("v496-db")
let v496Desk=Coordinator(folder:v496DB)
v496Desk.newDraft(text:"缓存测试第一轮",via:.deepseek)
v496Desk.bindWorkspace(v496Repo)
v496Desk.setWorkspaceMode("turbo")
v496Desk.submit(asyncGit:true)
waitForTask{!v496Desk.preparingGit && !v496Desk.busy}
assert(v496Desk.job.steps.count == 1)
assert(v496Desk.job.steps[0].preSnapshotRef != nil)
let tickBefore=v496Desk.jobMutationTick
v496Desk.activePhase="阶段 1"
v496Desk.activeOutput="流式输出…"
v496Desk.activeStages=[]
assert(v496Desk.jobMutationTick == tickBefore)
v496Desk.draft.text="正在打字不会递增 tick"
assert(v496Desk.jobMutationTick == tickBefore)
let usage1=v496Desk.taskUsageSummary()
let usage2=v496Desk.taskUsageSummary()
let budget1=v496Desk.contextBudgetInfo()
let budget2=v496Desk.contextBudgetInfo()
let slots1=v496Desk.timelineSlots
let slots2=v496Desk.timelineSlots
assert(usage1 == usage2 && budget1 == budget2 && slots1.map(\.id) == slots2.map(\.id))
assert(v496Desk.cachedTaskUsage?.tick == tickBefore)
assert(v496Desk.cachedContextBudget != nil && v496Desk.cachedTimelineSlots?.tick == tickBefore)
v496Desk.trimTransientMemory()
assert(v496Desk.cachedTaskUsage==nil && v496Desk.cachedContextBudget==nil && v496Desk.cachedTimelineSlots==nil)
assert(v496Desk.taskUsageSummary()==usage1 && v496Desk.contextBudgetInfo()==budget1)
assert(v496Desk.timelineSlots.map(\.id)==slots1.map(\.id))
let oldRatio=v496Desk.compactThresholdRatio
v496Desk.compactThresholdRatio=0.60
let budget3=v496Desk.contextBudgetInfo()
assert(budget3.threshold == 0.60 && budget3 != budget1)
v496Desk.compactThresholdRatio=oldRatio

// 元数据写入保步骤（setStepGate / renameJob / finish）
let j496Id=v496Desk.job.id
let s496Id=v496Desk.job.steps[0].id
v496Desk.setStepGate(true)
v496Desk.renameJob(j496Id,title:"v496 元数据保步骤")
v496Desk.finish(jobId:j496Id)
let v496Reload=try Ledger(folder:v496DB).restore().first(where:{$0.id == j496Id})!
assert(v496Reload.title == "v496 元数据保步骤")
assert(v496Reload.stepGate == true)
assert(v496Reload.finished == true)
assert(v496Reload.steps.count == 1 && v496Reload.steps[0].id == s496Id)

// 异步 cleanupWorktree
v496Desk.finish(jobId:j496Id)
let v496WT2=Coordinator.createIsolatedWorktree(repoRoot:realRoot,baseRef:v496Head,groupId:UUID(),tag:"B")!
var wtJob=v496Desk.job
wtJob.steps[0].worktreePath=v496WT2
wtJob.steps[0].worktreeBaseRepo=realRoot
wtJob.steps[0].worktreeCleaned=false
assert(v496Desk.persist(wtJob,changedSteps:[s496Id]))
v496Desk.cleanupWorktree(s496Id,async:true)
waitForTask{!v496Desk.preparingGit}
assert(v496Desk.job.steps[0].worktreeCleaned == true)
assert(!FileManager.default.fileExists(atPath:v496WT2))

// MarkdownParser.blocks 缓存与清空
let mdSample96="# 标题\n\n第一段 **加粗**\n\n- 项 1"
let b1=MarkdownParser.blocks(mdSample96,useCache:true)
let b2=MarkdownParser.blocks(mdSample96,useCache:true)
assert(b1 == b2 && b1.count == 3)
MarkdownParser.clearInlineCache()
let b3=MarkdownParser.blocks(mdSample96,useCache:true)
assert(b3 == b1)
print("v496 zero-subprocess findGitRoot, QueueLiveBuffer, O(1) caches, blocks cache, meta-only persist & async submit/cleanupWorktree OK")

var recentTraceWindow=[ToolTrace]()
for i in 1...201 {
    Coordinator.upsertToolTrace(ToolTrace(id:String(i),kind:"command",title:"test",status:"done"),into:&recentTraceWindow)
}
assert(recentTraceWindow.count==160 && recentTraceWindow.first?.id=="42" && recentTraceWindow.last?.id=="201")

do {
    let stream=MarkdownParser.Stream()
    for sample in ["标题\n\n段落\n\n~~~swift\nlet a=1\n\nlet b=2\n~~~\n尾", "a|b\n--|--\n1|2\n\n> q\n> r\n\n# h", "a\r\n\r\nb", "😀\n\n中\n\n改"] {
        var partial=""
        for ch in sample {
            partial.append(ch)
            assert(stream.blocks(partial)==MarkdownParser.blocks(partial,useCache:false))
        }
    }
}

do {
    let stream=MarkdownParser.Stream()
    var md="正文\n\n~~~~swift\n"
    _=stream.blocks(md)
    for n in 0..<500 {
        md+="let a\(n)=\(n)\n"
        let current=stream.blocks(md)
        if n%50==0 {assert(current==MarkdownParser.blocks(md,useCache:false))}
    }
    for fragment in ["~~","~","~","x","\n","~~~~","\n","尾部"] {
        md+=fragment
        assert(stream.blocks(md)==MarkdownParser.blocks(md,useCache:false))
    }
}

do {
    let heading="   # 标题"
    let quote="   > 引用"
    let parse:(String)->[MarkdownBlock]={MarkdownParser.blocks($0,useCache:false)}
    assert(parse(heading)==[.heading(level:1,text:"标题")])
    assert(parse(quote)==[.quote(lines:["引用"])])
    assert(parse(" "+heading)==[.paragraph(text:" "+heading)])
    assert(parse(" "+quote)==[.paragraph(text:" "+quote)])
    assert(parse("   ~~~swift\n内容\n    ~~~\n   ~~~")==[.codeBlock(language:"swift",code:"内容\n    ~~~")])
}

do {
    let stream=MarkdownParser.Stream()
    var source="# Summary\n---\n"
    for n in 1...300 {
        source+="\(n). 条目 \(n)\n"
        let live=stream.blocks(source)
        if n%25==0 {assert(live==MarkdownParser.blocks(source,useCache:false))}
    }
    for part in ["- a|b\n","---|","---\n","c|d","\n\n","## 新标题\n","- 修改"] {
        source+=part
        assert(stream.blocks(source)==MarkdownParser.blocks(source,useCache:false))
    }
    source="# 标题已变更\n- 修订"
    assert(stream.blocks(source)==MarkdownParser.blocks(source,useCache:false))
}

do {
    MarkdownParser.clearInlineCache()
    let first=MarkdownParser.inline("c",workspacePath:"/tmp/a|b")
    let second=MarkdownParser.inline("b|c",workspacePath:"/tmp/a")
    assert(String(first.characters)=="c")
    assert(String(second.characters)=="b|c")
    assert(second==MarkdownParser.inline("b|c",workspacePath:"/tmp/a",useCache:false))
}

do {
    let plain=String(repeating:"中文段落🙂 \n",count:2000)
    let rendered=MarkdownParser.inline(plain,useCache:false)
    assert(String(rendered.characters)==plain)
    assert(rendered.runs.allSatisfy{$0.link==nil})
    let valid="https://example.com/wiki/(test)"
    let suffix=String(repeating:")].",count:2000)
    let linked=MarkdownParser.inline(valid+suffix,useCache:false)
    assert(String(linked.characters)==valid+suffix)
    assert(linked.runs.compactMap{$0.link}.first?.absoluteString==valid)
}

do {
    let ticks=String(repeating:"\u{60}",count:20000)
    assert(String(MarkdownParser.inline(ticks,useCache:false).characters)==ticks)
    let t="\u{60}"
    for (source,expected) in [(t+t+t+"abc"+t+t,t+"abc"),(t+t+"a"+t+"b"+t+t,"a"+t+"b"),("**"+t+"a*b"+t+"**","a*b")] {
        assert(String(MarkdownParser.inline(source,useCache:false).characters)==expected)
    }
}

do {
    let states:[Outcome]=[.running,.received,.opened,.failed,.stopped,.interrupted,.manual,.paused,.note]
    var item=RelayStep(plan:Plan(runner:.deepseek,text:"context"))
    for status in states {
        item.status=status
        for body in [""," \n\t","\u{00A0}\u{2028}"," 文字 ","\u{0301}","🙂","\u{200B}"] {
            item.output=body
            let eligible=[Outcome.received,.manual,.note,.paused].contains(status)
            assert(item.isContextCandidate == (eligible && !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty))
        }
    }
}

do {
    let owner=Coordinator(folder:directory.appendingPathComponent("timeline-cache"))
    var first=RelayStep(plan:Plan(runner:.deepseek,text:"one"))
    let group=UUID()
    first.branchGroupId=group
    var second=RelayStep(plan:Plan(runner:.deepseek,text:"two"))
    second.branchGroupId=group
    owner.job.steps=[first,second]
    let variants=owner.branchVariants(for:first)
    assert(owner.stepIndex(second.id)==2 && owner.timelineSlots.first?.steps.first?.id==second.id)
    assert(owner.branchVariants(for:second)==variants && owner.stepIndex(first.id)==1)
    owner.selectBranch(group,first.id)
    assert(owner.timelineSlots.first?.steps.first?.id==first.id)
    owner.job.steps.removeFirst()
    assert(owner.cachedTimelineSlots==nil && owner.stepIndex(first.id)==0 && owner.stepIndex(second.id)==1)
    assert(owner.timelineSlots.count==1 && owner.branchVariants(for:second)==[second])
    owner.job=Job()
    assert(owner.cachedTimelineSlots==nil && owner.timelineSlots.isEmpty)
}
