let dispatchDirectory=directory.appendingPathComponent("dispatch")
let roster=Coordinator(folder:dispatchDirectory)
m.info=["at":Date().timeIntervalSince1970*1000,"left":86,"weekly":72]
m.pending=false;m.relayBusy=false;m.limits=Limits()
roster.newDraft(via:.brain)
roster.nameSpace("妮夏工作室")
roster.assign(ProjectRoute(light:true,heliumReview:true,neonLead:true))
let baseline=roster.draft
assert(Address("联系 a@b.com")==nil && Address("说明 @Neon") == nil)
assert(Address("  ＠nEoN：请检查，")?.body=="请检查，")
assert(Address("@Flash请复核")?.member == .flash)
roster.draft.text="@@main struct Example {}"
assert(roster.address==nil && roster.outgoing.text=="@main struct Example {}")
for bad in ["@", "@Nobody 你好","@AstraX 嗨","@主控","@Flash @Astra 任务","@Carbon 做事","@Hydrogen 做事"]{
    roster.draft.text=bad
    assert(roster.addressError != nil && !roster.available && !roster.canQueue && !roster.canSubmitParallel)
}
for (alias,runner,model) in [("主控",Runner.acp,"gemini-neon"),("设计",.acp,"gemini-helium"),("审阅",.acp,"gemini-helium"),("Neon",.acp,"gemini-neon"),("Astra",.codex,""),("Flash",.deepseek,"deepseek-flash"),("协作",.brain,"")]{
    roster.draft.text="@"+alias+" 帮我检查"
    assert(roster.outgoing.runner==runner && roster.outgoing.model==model && roster.outgoing.clean=="帮我检查")
}
roster.addressTo(.neon)
roster.addressTo(nil)
assert(roster.draft.text=="帮我检查")
m.info["left"]=12
roster.addressTo(.astra)
assert(!roster.available && roster.blockedByQuota)
roster.addressTo(.neon)
assert(roster.available)
m.info["left"]=86
roster.draft.text="@Neon 设计一套低内存动画方案"
roster.changeNative(true)
roster.submit();waitForTask{!roster.busy}
assert(roster.draft==baseline && roster.step?.addressedTo=="Neon" && roster.step?.plan.clean=="设计一套低内存动画方案")
let neonAnchor=roster.step!.id
roster.draft.text="@Helium 设计一套低内存动画方案"
assert(!roster.isDuplicate)
roster.draft.text="＠Helium：列出待办"
assert(roster.nativePrevious==nil)
roster.submit();waitForTask{!roster.busy}
assert(roster.step?.plan.model=="gemini-helium")
roster.draft.text="@Neon 根据待办精简方案"
assert(roster.nativePrevious?.id==neonAnchor && roster.sendingContextIds.isEmpty)
roster.toggleContext(roster.job.steps[1].id)
roster.submit();waitForTask{!roster.busy}
assert(roster.step?.continuedFrom==neonAnchor && roster.step?.contextRefs?.count==1)
roster.draft.text="@Flash 请独立审阅方案，列出内存风险。"
try preview(RelayView(desk:roster,m:m),980,660,"mentions-preview")
roster.parallelMode=true
assert(!roster.sendingParallel && !roster.canSubmitParallel)
roster.submit();waitForTask{!roster.busy}
assert(roster.step?.plan.runner == .deepseek && roster.step?.plan.model=="deepseek-flash" && roster.draft==baseline)
assert(roster.job.steps.count==4 && roster.parallelMode)
roster.parallelMode=false
let restoredRoster=Coordinator(folder:dispatchDirectory)
restoredRoster.select(restoredRoster.rootJobs.first!)
assert(restoredRoster.job.steps.first?.addressedTo=="Neon")
restoredRoster.draft.text="@Neon 继续"
assert(restoredRoster.nativePrevious?.id==roster.job.steps[2].id)
// 4.4.2: 目录刷新把 gemini-neon 映射为 gemini-4-neon 后仍保持原生接续不断链
restoredRoster.catalogs[.acp]=[Choice(id:"gemini-4-neon",name:"Neon",levels:["high"]),Choice(id:"gemini-4-helium",name:"Helium",levels:["low"])]
assert(restoredRoster.outgoing.model=="gemini-4-neon" && restoredRoster.nativePrevious?.id==roster.job.steps[2].id)
let _=restoredRoster.openSideChat(from:restoredRoster.step,excerpt:"局部材料")
restoredRoster.draft.text="@全体 讨论"
assert(!restoredRoster.available && restoredRoster.addressError != nil)
let fallback=Coordinator(folder:dispatchDirectory.appendingPathComponent("catalog"))
fallback.newDraft(text:"@Neon 校验模型",via:.deepseek)
fallback.catalogs[.acp]=[Choice(id:"gemini-5-helium",name:"Helium",levels:["low"])]
assert(fallback.invalidSelection && !fallback.available)
fallback.catalogs[.acp]?.append(Choice(id:"gemini-5-neon",name:"Neon",levels:["high"]))
assert(fallback.outgoing.model=="gemini-5-neon" && fallback.available)
fallback.addressTo(.team)
assert(fallback.outgoing.runner == .brain && fallback.available)
fallback.setStepGate(true)
fallback.submit();waitForTask{!fallback.busy}
assert(fallback.step?.status == .paused && fallback.step?.plan.runner == .brain && fallback.draft.runner == .deepseek)
print("4.3.3 dispatch: aliases, role overrides, unavailable quota, private chat, parallel exclusion, history and per-model resume OK")
