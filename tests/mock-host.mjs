let data=''
process.stdin.setEncoding('utf8')
for await(const c of process.stdin)data+=c
const input=JSON.parse(data)
if(input.kind==='codex'||input.kind==='acp'){
  const {resolve}=await import('node:path')
  const {pathToFileURL}=await import('node:url')
  const joined=[input.text,...(input.context||[]).map(c=>c.text)].join('\n')
  if(joined.includes('D_FIXTURE_')){
    const {composeWithContext}=await import(pathToFileURL(resolve('agent-host.mjs')).href)
    const composed=composeWithContext(input.text,input.context,input.files)
    const expect=(ok)=>{if(!ok)throw Error('handoff material dropped')}
    expect([...input.text].length<=15800)
    if(joined.includes('D_FIXTURE_EXEC')){
      expect(composed.includes('EXEC_STD_END')&&composed.includes('EXEC_PLAN_END'))
      expect((composed.match(/甲/g)||[]).length===9000 && (composed.match(/乙/g)||[]).length===7800)
    }else if(joined.includes('D_FIXTURE_FIX')){
      expect(composed.includes('FIX_STD_END')&&composed.includes('FIX_ISSUE_END'))
      expect((composed.match(/丙/g)||[]).length===15900)
    }else if(joined.includes('D_FIXTURE_UNICODE')){
      expect(composed.includes('UNICODE_END') && (composed.match(/e\u0301/g)||[]).length===9000)
    }else if(joined.includes('D_FIXTURE_SHORT')){
      const exact='请严格按照以下原始需求、验收标准与工程计划，直接在本机动手落地实现（创建或修改真实文件并完成自检），不要只回复纸面计划。\n\n=== 原始需求 ===\nD_FIXTURE_SHORT\n\n=== 验收标准 ===\nshort criteria\n\n=== 工程计划 ===\nshort plan'
      expect(input.text===exact)
    }else{throw Error('unexpected impossible handoff was sent')}
    if(joined.includes('D_FIXTURE_EXEC_RETRY')){
      const fs=await import('node:fs')
      const marker=new URL('handoff-retry-fixture-seen',import.meta.url)
      if(!fs.existsSync(marker)){
        fs.writeFileSync(marker,'first failed')
        console.log(JSON.stringify({error:'fixture failed before delivery'}))
        process.exit(1)
      }
    }
    console.log(JSON.stringify({done:true,text:'handoff fixture intact'}))
    process.exit(0)
  }
}
// Only the local mock emits these fixtures. No configured model is contacted.
if (input.action === 'run' && ['repair-drop-done','repair-drop-error','repair-drop-eof'].includes(input.text)) {
  for (let i=0;i<257;i++) console.log('not-json')
  if (input.text === 'repair-drop-done') console.log(JSON.stringify({done:true,text:'untouched ✓'}))
  if (input.text === 'repair-drop-error') console.log(JSON.stringify({error:'fixture failed'}))
  process.stdout.end()
  await new Promise(resolve => process.stdout.once('finish',resolve))
  process.exit(0)
}
if(input.text==="单元测试延迟停止")process.on("SIGTERM",()=>setTimeout(()=>{
  console.log('invalid cancelled fixture')
  console.log(JSON.stringify({delta:'停止尾片'}))
  console.log(JSON.stringify({usage:{input:7,cached:0,output:3}}))
  console.log(JSON.stringify({done:true,text:'late completion'}))
  process.stdout.end(()=>process.exit(130))
},300))
if(input.text==="冻结记忆测试" && !input.context?.[0]?.text.includes("新版目标")) throw Error("missing snapshot")
if(input.kind==='brain' && input.text.startsWith('C_FIXTURE_')){
  const name=input.text.slice('C_FIXTURE_'.length)
  const usage=(i,o)=>({input:i,cached:0,output:o,deepseekInput:i,deepseekCached:0,deepseekOutput:o})
  const send=e=>console.log(JSON.stringify(e))
  if(name.startsWith('resume-')&&!input.resume){
    send({usage:usage(100,40)})
    send({done:true,paused:true,pausedAfterStage:1,stageCriteria:'criterion',text:'paused',usage:usage(100,40)})
    process.exit(0)
  }
  if(name.endsWith('stop')){
    process.on('SIGTERM',()=>{
      send({usage:usage(50,5)})
      send({done:true,text:'late completion',usage:usage(50,5)})
      process.stdout.end(()=>process.exit(130))
    })
  }
  send({usage:usage(20,2)})
  if(name.endsWith('stop'))await new Promise(resolve=>setTimeout(resolve,5000))
  send({usage:usage(50,5)})
  if(name.endsWith('error'))send({error:'fixture interrupted'})
  else if(name.endsWith('no-final-usage'))send({done:true,text:'ok'})
  else send({done:true,text:'ok',usage:usage(50,5)})
  process.stdout.end(()=>process.exit(name.endsWith('error')?1:0))
  await new Promise(()=>{})
}
if(input.kind==="brain"){
  const criteria=input.resume?.criteria||'1. 兼容旧库 2. 不自动重发 3. 权限 0600'
  const proposal=input.resume?.proposal||'保留原来的队列入口，增加三栏时间轴与局部私聊分支。'
  const total=input.autoExecute?(input.verifyDelivery?5:4):3
  const stages=[]
  if(!input.resume?.afterStage){
    const s1={id:'criteria',index:1,total,title:'独立拟定验收标准',role:'审阅 · Flash',model:'deepseek-flash',effort:'off',status:'running',startedAt:Date.now(),inputChars:input.text.length,inputPreview:input.text,refs:['需求']}
    console.log(JSON.stringify({phase:'1 / '+total+'   Flash 独立拟定验收标准',stage:s1}))
    s1.status='done';s1.elapsedMs=1200;s1.output=criteria
    console.log(JSON.stringify({stage:s1}))
    stages.push(s1)
    if(input.stopAfterStage===1){
      console.log(JSON.stringify({done:true,paused:true,pausedAfterStage:1,model:'Helium · Flash',stageCriteria:criteria,stages,text:'独立标准（暂停）\n'+criteria}))
      process.exit(0)
    }
  } else {
    stages.push({id:'criteria',index:1,total,title:'独立拟定验收标准',role:'审阅 · Flash',model:'deepseek-flash',effort:'off',status:'done',elapsedMs:1200,output:criteria,refs:['需求']})
  }
  const revisedProposal=input.resume?.reviseFeedback ? ('修订后方案：'+input.resume.reviseFeedback) : proposal
  if((input.resume?.afterStage||0)<2){
    const s2={id:'design',index:2,total,title:input.resume?.reviseFeedback?'修订设计方案':'制定设计方案',role:'设计 · Neon',model:'gemini-4-neon',effort:'high',status:'running',startedAt:Date.now(),inputChars:input.text.length,inputPreview:input.text,refs:input.resume?.reviseFeedback?['需求','审阅质询修订']:['需求']}
    console.log(JSON.stringify({phase:'2 / '+total+'   Neon 设计方案',stage:s2}))
    console.log(JSON.stringify({stageId:'design',delta:revisedProposal}))
    s2.status='done';s2.elapsedMs=2400;s2.output=revisedProposal
    console.log(JSON.stringify({stage:s2}))
    stages.push(s2)
    if(input.stopAfterStage===2){
      console.log(JSON.stringify({done:true,paused:true,pausedAfterStage:2,model:'Neon · Flash',stageCriteria:criteria,stageProposal:revisedProposal,stages,text:'方案（暂停）\n'+revisedProposal}))
      process.exit(0)
    }
  } else {
    stages.push({id:'design',index:2,total,title:'制定设计方案',role:'设计 · Neon',model:'gemini-4-neon',effort:'high',status:'done',elapsedMs:2400,output:revisedProposal,refs:['需求']})
  }
  if(input.text.includes('模拟质询修订') && !input.resume?.reviseFeedback){
    const s3Hold={id:'review',index:3,total,title:'独立审阅与工程计划',role:'审阅 · Flash',model:'deepseek-flash',effort:'off',status:'hold',elapsedMs:1400,verdict:'hold',output:'缺少边界错误码说明',refs:['需求','第 1 步标准','第 2 步方案']}
    stages.push(s3Hold)
    console.log(JSON.stringify({phase:'3 / '+total+'   Flash 审阅待裁决',stage:s3Hold}))
    console.log(JSON.stringify({done:true,model:'Neon · Flash',verdict:'hold',stageCriteria:criteria,stageProposal:revisedProposal,stages,elapsedMs:5000,text:'待主控裁决\n\nFlash 审阅\n缺少边界错误码说明'}))
    process.exit(0)
  }
  const s3={id:'review',index:3,total,title:'独立审阅与工程计划',role:'审阅 · Flash',model:'deepseek-flash',effort:'off',status:'done',elapsedMs:1500,verdict:'ready',output:'无越权风险，方案清晰可落地。',refs:['需求','第 1 步标准','第 2 步方案']}
  stages.push(s3)
  console.log(JSON.stringify({phase:'3 / '+total+'   Flash 审阅完成',stage:s3}))
  if(input.autoExecute && input.stopAfterStage===3){
    console.log(JSON.stringify({done:true,paused:true,pausedAfterStage:3,model:'Neon · Flash',verdict:'ready',packet:'保留原来的队列入口',stageCriteria:criteria,stageProposal:revisedProposal,stages,text:'计划（暂停）'}))
    process.exit(0)
  }
  if(input.autoExecute){
    const s4={id:'execute',index:4,total,title:'主控落地执行与交付',role:'执行 · '+(input.lead==='neon'?'Neon':'Astra'),model:'gemini-4-neon',effort:'high',status:'done',elapsedMs:1800,output:'已完成落地交付并验证通过。',refs:['原始需求','第 1 步标准','第 3 步工程计划']}
    stages.push(s4)
    console.log(JSON.stringify({phase:'4 / '+total+'   主控落地执行完成',stage:s4}))
    if(input.verifyDelivery){
      const failed=input.text.includes('验收失败测试')
      const vIssues=failed?['缺少单元测试覆盖','未处理空路径边界']:[]
      const vSummary=failed?'核查工作区后发现 2 处遗漏，请按清单定向修复。':'已核查工作区改动，逐条满足第 1 步验收标准。'
      const s5={id:'verify',index:5,total:5,title:'独立验收实际交付',role:'验收 · Flash',model:'deepseek-flash',effort:'off',status:failed?'hold':'done',elapsedMs:1100,verdict:failed?'fail':'pass',output:vSummary+(vIssues.length?'\n\n问题清单\n1. 缺少单元测试覆盖\n2. 未处理空路径边界':''),refs:['第 1 步标准','第 4 步交付','工作区变更摘要']}
      stages.push(s5)
      console.log(JSON.stringify({phase:'5 / 5   Flash 独立验收完成',stage:s5}))
      console.log(JSON.stringify({done:true,executed:true,verifyVerdict:failed?'fail':'pass',verifyIssues:vIssues,model:'Neon · Flash → Astra',verdict:'ready',packet:'保留原来的队列入口',stageCriteria:criteria,stageProposal:revisedProposal,stages,elapsedMs:8000,text:(failed?'第 5 步独立验收：未通过\n':'第 5 步独立验收：通过\n')+vSummary+'\n\n交付结果：已完成落地交付。'}))
      process.exit(0)
    }
    console.log(JSON.stringify({done:true,executed:true,model:'Helium · Flash → Neon',verdict:'ready',packet:'保留原来的队列入口',stageCriteria:criteria,stageProposal:revisedProposal,stages,elapsedMs:6900,text:'交付结果：已完成落地交付。'}))
    process.exit(0)
  }
  console.log(JSON.stringify({done:true,model:"Helium · Flash",verdict:"ready",packet:"保留原来的队列入口",stageCriteria:criteria,stageProposal:revisedProposal,stages,elapsedMs:5100,text:"工程计划：保留原来的队列入口。"}))
  process.exit(0)
}
if(input.text==="night-usage-cut"){
  console.log(JSON.stringify({delta:'partial'}))
  console.log(JSON.stringify({usage:{input:11,cached:0,output:2}}))
  console.log(JSON.stringify({error:'模拟中断'}))
  process.exitCode=1
  process.stdout.end(()=>process.exit(1))
  await new Promise(()=>{})
}
if(input.text==="测试报错"){console.log(JSON.stringify({error:"模拟失败"}));process.exit(1)}
if (input.action==='catalog'){
  if(input.text!=='')process.exit(1)
  console.log('broken catalog fixture')
  console.log(JSON.stringify({done:true,models:[{id:'gemini-helium',name:'Gemini Helium',levels:['low','medium']}]}))
}else{
  if(input.text==='parallel-checkpoint-492')await new Promise(r=>setTimeout(r,input.kind==='acp'?3200:800))
  const ctxCount=Array.isArray(input.context)?input.context.length:0
  const preview=(ctxCount?`[附带 ${ctxCount} 条上下文]\n`:'')+input.text
  console.log(JSON.stringify({payloadPreview:preview,inputChars:preview.length}))
  console.log(JSON.stringify({phase:'接收中',model:input.model||(input.kind==='acp'?'gemini-helium':input.kind==='codex'?'Codex · 模拟':'deepseek-flash')}))
  console.log(JSON.stringify({delta:'开始'}))
  if(input.text.includes('单元测试'))await new Promise(r=>setTimeout(r,5000))
  const text=input.text.startsWith('复核动画方案，')?'重点检查切换动画时新旧帧同时驻留的峰值，建议先释放上一组帧，再加载下一组。':ctxCount>0
    ? `已读取 ${ctxCount} 条前序上下文并回复（${input.kind}）：${input.context[0].text.slice(0,24)}`
    : input.kind==='deepseek'
      ? '我想在周末用两天读完一篇短文，每天只安排 20 分钟。'
      : '周六  ·  找一篇最想读的短文，写下一个问题。\n周日  ·  重读标记的段落，试着用自己的话回答。'
  if(input.native) {
    const id=input.priorSession?.id||'test-'+input.kind
    const nativeSession={runner:input.kind,id,turnId:'turn',model:input.model||'default',mode:input.workspaceMode,cwd:input.workspacePath||'/tmp'}
    console.log(JSON.stringify({done:true,nativeSession,text:(input.priorSession?'已接续原生会话，本轮额外引用 ':'已创建原生会话，本轮引用 ')+ctxCount+' 条材料。',usage:input.kind==='codex'?{input:400,cached:300}:undefined}))
  }else console.log(JSON.stringify({done:true,text,elapsedMs:900}))
}
