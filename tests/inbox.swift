let mailDir=directory.appendingPathComponent("mail")
let box=Coordinator(folder:mailDir)
m.info=["at":Date().timeIntervalSince1970*1000,"left":90,"weekly":75]
m.pending=false;m.relayBusy=false;m.limits=Limits()
box.newDraft(via:.brain)
box.nameSpace("妮夏开发")
let origin=box.job.id
let mailSpace=box.space!
let reviewTask=WorkMail(recipient:"Flash",body:"复核动画方案，找出可能导致内存峰值升高的环节。",source:"桌宠动画 · @Neon",excerpt:"动画帧按需加载，后台暂停刷新。")
assert(box.postMail(reviewTask)==nil && !box.busy && box.job.steps.isEmpty)
assert(box.postMail(reviewTask) != nil)
assert(box.postMail(WorkMail(recipient:"Carbon",body:"测试",excerpt:"")) != nil)
let leadingAtErr=box.postMail(WorkMail(recipient:"Flash",body:"@MainActor 并发告警排查",excerpt:""))
assert(leadingAtErr != nil && leadingAtErr!.contains("正文开头"))
assert(box.openMailCount==1)
box.draft.text="已有草稿"
assert(box.openMail(reviewTask.id,prepare:true) != nil && box.draft.text=="已有草稿")
box.draft.text=""
box.newSpaceTask(mailSpace)
let sibling=box.job.id
assert(box.mailRows.count==1)
box.draft.text="保留工程笔记"
assert(box.openMail(reviewTask.id,prepare:true)==nil && box.job.id==origin)
assert(box.job.steps.isEmpty && !box.busy && box.outgoing.runner == .deepseek && box.selectedContextIds.isEmpty)
assert(box.mailRows.first?.prepared==true && box.archiveMail(reviewTask.id) != nil)
assert(box.jobs.first{$0.id==sibling}?.draft.text=="保留工程笔记")
box.draft.text="@Neon 不允许改派"
assert(!box.available)
box.cancelMailDraft()
assert(box.draft.mailID==nil && box.mailRows.first?.prepared==false)
assert(box.draft.text=="@Neon 不允许改派")
box.draft.text=""
assert(box.openMail(reviewTask.id,prepare:true)==nil)
box.cancelMailDraft()
assert(box.draft.text.isEmpty)
assert(box.openMail(reviewTask.id,prepare:true)==nil)
let inboxRestore=Coordinator(folder:mailDir)
inboxRestore.select(inboxRestore.jobs.first{$0.id==origin}!)
assert(inboxRestore.draft.mailID==reviewTask.id && inboxRestore.validMail)
inboxRestore.submit();waitForTask{!inboxRestore.busy}
assert(inboxRestore.mailRows.first?.delivered==true && inboxRestore.step?.plan.mailID==reviewTask.id)
assert(inboxRestore.draft.mailID==nil && inboxRestore.draft.runner == .brain)
assert(inboxRestore.openMail(reviewTask.id,prepare:true) != nil)
assert(inboxRestore.archiveMail(reviewTask.id)==nil && inboxRestore.mailRows.first?.mail.closed==true)
assert(inboxRestore.archiveMail(reviewTask.id)==nil)
let secondMail=WorkMail(recipient:"Neon",body:"根据审阅意见补充低内存模式的设计。",excerpt:"")
assert(inboxRestore.postMail(secondMail)==nil)
try preview(InboxPanel(desk:inboxRestore),498,458,"inbox-preview")
inboxRestore.newDraft()
assert(inboxRestore.mailRows.isEmpty)
inboxRestore.select(inboxRestore.jobs.first{$0.id==origin}!)
let _=inboxRestore.openSideChat(from:inboxRestore.step,excerpt:"私聊")
assert(inboxRestore.mailRows.isEmpty && inboxRestore.postMail(secondMail) != nil)
print("4.4 inbox: local only, draft safety, workspace visibility, private isolation, resume, result and archive OK")
