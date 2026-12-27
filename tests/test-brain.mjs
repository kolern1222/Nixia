import assert from 'node:assert/strict'
import {plan} from '../brain.mjs'
const input={model:'helium',text:'整理文档',dsTokens:'10000'}
const events=[],calls=[]
let variant='ready'
async function ask(message,effort,h,recommend,lane,limit,model){
  assert.equal(limit,'10000')
  assert.equal(model,'deepseek-flash')
  if(message.includes('三条可验证')){
    assert.ok(!message.includes('候选设计'))
    calls.push('criteria')
    return {text:JSON.stringify({size:'helium',criteria:'严禁移除原文'})}
  }
  calls.push('review')
  assert.ok(message.includes('严禁移除原文')&&message.includes('候选设计'))
  return {text:variant==='invalid'?'not JSON':JSON.stringify({verdict:variant,review:'审阅意见',plan:'保留原件'})}
}
const design=async(p,route)=>{assert.equal(route.model,'gemini-helium');calls.push('design');return '候选设计'}
const go=()=>plan(input,e=>events.push(e),undefined,design,ask)
const ready=await go()
assert.deepEqual(calls,['criteria','design','review'])
assert.equal(ready.packet,'保留原件')
assert.ok(ready.text.includes('候选设计'))
await plan({...input,model:'neon'},()=>{},undefined,async(p,r)=>{assert.equal(r.model,'gemini-4-neon');return '候选设计'},ask)
variant='hold'
assert.equal((await go()).packet,undefined)
variant='invalid'
await assert.rejects(go(),/审阅格式/)
await assert.rejects(plan(input,()=>{},undefined,design,async()=>({error:'已达上限'})),/上限/)
const stop=new AbortController()
await assert.rejects(plan(input,()=>{},stop.signal,async()=>{stop.abort();return '候选设计'},ask),{name:'AbortError'})
console.log('Brain criteria, review, packet isolation, refusal, invalid result, budget and cancellation OK')
const used=[]
async function gemini(p,r){
  used.push(r.model)
  if(p.includes('三条可验证'))return JSON.stringify({size:'helium',criteria:'仅整理'})
  if(p.includes('你是审查员'))return JSON.stringify({verdict:'ready',review:'无异议',plan:'按原样保留'})
  return '候选设计'
}
const agyOnly={...input,model:'neon',reviewer:'helium'}
const noDS=()=>assert.fail('Unexpected call to DeepSeek')
const alt=await plan(agyOnly,()=>{},undefined,gemini,noDS)
assert.deepEqual(used,['gemini-helium','gemini-4-neon','gemini-helium'])
assert.equal(alt.model,'Neon · Helium')
await assert.rejects(plan(agyOnly,()=>{},undefined,async()=>{throw Error('quota')},noDS),/quota/)
await assert.rejects(plan({...agyOnly,reviewer:'bad'},()=>{},undefined,gemini,noDS),/手动选择/)
console.log('Pinned routes and no fallback on failure OK')
// v42 Harness tests: stage events, inner streaming, step-gate pause & resume without re-running stage 1
{
  const traceEvents=[],calledStages=[]
  const streamDesign=async(p,r,onDelta)=>{
    calledStages.push('design')
    onDelta?.('流式块A')
    onDelta?.('流式块B')
    return '流式块A流式块B'
  }
  const askSpy=async(msg)=>{
    if(msg.includes('三条可验证')){calledStages.push('criteria');return {text:JSON.stringify({criteria:'验收条件1'})}}
    calledStages.push('review')
    assert.ok((msg.includes('用户微调后的标准')||msg.includes('验收条件1'))&&msg.includes('流式块A流式块B'))
    return {text:JSON.stringify({verdict:'ready',review:'审阅通过',plan:'最终清单'})}
  }
  const paused1=await plan({...input,stopAfterStage:1},e=>traceEvents.push(e),undefined,streamDesign,askSpy)
  assert.equal(paused1.paused,true)
  assert.equal(paused1.pausedAfterStage,1)
  assert.deepEqual(calledStages,['criteria'])
  const resumed=await plan({...input,resume:{afterStage:1,criteria:'用户微调后的标准',stages:paused1.stages}},e=>traceEvents.push(e),undefined,streamDesign,askSpy)
  assert.equal(resumed.packet,'最终清单')
  assert.deepEqual(calledStages,['criteria','design','review'])
  assert.equal(traceEvents.filter(e=>e.stageId==='design'&&e.delta).map(e=>e.delta).join(''),'流式块A流式块B')
  assert.equal(resumed.stages.length,3)
  // Stage 4 Turbo auto-execution test
  const execCalls=[]
  const execFn=async(prompt,route,onDelta)=>{
    execCalls.push(route.lead)
    assert.ok(prompt.includes('最终清单'))
    onDelta?.('已创建 snake.html')
    return {text:'已创建 snake.html 并自检通过',filesRead:['写入: snake.html']}
  }
  const delivered=await plan({...input,autoExecute:true,lead:'neon'},()=>{},undefined,streamDesign,askSpy,execFn)
  assert.equal(delivered.executed,true)
  assert.equal(delivered.stages.length,4)
  assert.equal(delivered.stages[3].status,'done')
  assert.deepEqual(execCalls,['neon'])
  assert.ok(delivered.filesRead.includes('写入: snake.html'))
  // Stage 4 failure still preserves Stage 1-3 engineering plan!
  const preserved=await plan({...input,autoExecute:true,lead:'astra'},()=>{},undefined,streamDesign,askSpy,async()=>{throw new Error('Codex 额度保护中')})
  assert.equal(preserved.executed,false)
  assert.equal(preserved.verdict,'ready')
  assert.equal(preserved.packet,'最终清单')
  assert.equal(preserved.stages[3].status,'failed')
  console.log('Brain v42 structured stages, live streaming, step-gate resume, and Stage 4 Turbo execution OK')
}
// One compact record per stage. Ordinary prior turns do not reach the executor.
{
  const prompts=[]
  const context=[{isMemory:true,speaker:'工程记忆',label:'版本 7',text:'保留暖色主题'},{speaker:'测试',text:'只交给规划的细节'}]
  context.push(...Array.from({length:8},()=>({speaker:'test',text:'extra'})),context.shift())
  const trace=async(p,r)=>{prompts.push(p);return gemini(p,r)}
  const answer=await plan({...agyOnly,context,autoExecute:true},()=>{},undefined,trace,noDS,async p=>{prompts.push(p);return '交付'})
  assert.equal(answer.executed,true)
  assert.equal(prompts.length,4)
  for(const prompt of prompts)assert.equal(prompt.split('保留暖色主题').length,2)
  assert.ok(!prompts.at(-1).includes('只交给规划的细节'))
  console.log('4.3.1 shared memory reaches all four stages with no extra requests')
}
// v460: Per-provider usage accounting (zero double-count), Stage 4 error fallback & pause usage retention
{
  const askUsage=async(msg)=>{
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'验收条件1'}),usage:{input:100,cached:20,output:40}}
    return {text:JSON.stringify({verdict:'ready',review:'审阅通过',plan:'最终清单'}),usage:{input:200,cached:50,output:80}}
  }
  const designUsage=async()=>({text:'方案正文',usage:{input:500,cached:0,output:200,contextWindow:1000000}})
  const execUsage=async()=>({text:'执行完毕',usage:{input:1000,cached:300,output:400,contextWindow:200000}})
  const pausedUsage=await plan({...input,stopAfterStage:1},()=>{},undefined,designUsage,askUsage)
  assert.deepEqual(pausedUsage.usage,{input:100,cached:20,output:40,deepseekInput:100,deepseekCached:20,deepseekOutput:40})
  const fullUsage=await plan({...input,autoExecute:true,lead:'astra'},()=>{},undefined,designUsage,askUsage,execUsage)
  assert.deepEqual(fullUsage.usage,{
    input:1800,
    cached:370,
    output:720,
    contextWindow:200000,
    deepseekInput:300,
    deepseekCached:70,
    deepseekOutput:120,
    agyTokens:700,
    codexTokens:1400
  })
  assert.equal(fullUsage.usage.deepseekInput+fullUsage.usage.deepseekOutput+fullUsage.usage.agyTokens+fullUsage.usage.codexTokens,fullUsage.usage.input+fullUsage.usage.output)
  const fallbackUsage=await plan({...input,autoExecute:true,lead:'astra'},()=>{},undefined,designUsage,askUsage,async()=>{throw new Error('执行失败')})
  assert.equal(fallbackUsage.executed,false)
  assert.deepEqual(fallbackUsage.usage,{
    input:800,
    cached:70,
    output:320,
    contextWindow:1000000,
    deepseekInput:300,
    deepseekCached:70,
    deepseekOutput:120,
    agyTokens:700
  })
  console.log('v460 brain.mjs per-provider usage conservation, pause & fallback retention OK')
}
// v462: Stage 3 Flash review receives allowTools:true when workspace read enabled; Stage 4 astra effort is medium
{
  const seenOpts=[]
  const askSpy=async(msg,_eff,_h,_rec,_lane,_lim,_m,_u,opts={})=>{
    seenOpts.push(Boolean(opts.allowTools))
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'核验路径存在'})}
    return {text:JSON.stringify({verdict:'ready',review:'已只读核验源码',plan:'执行计划'})}
  }
  const out=await plan({...input,allowWorkspaceRead:true,autoExecute:true,lead:'astra'},()=>{},undefined,async()=>'方案正文',askSpy,async()=>({text:'done'}))
  assert.deepEqual(seenOpts,[false,true])
  assert.ok(out.stages.find(s=>s.id==='review')?.refs?.includes('只读核验源码'))
  assert.equal(out.stages.find(s=>s.id==='execute')?.effort,'medium')
  console.log('v462 brain.mjs Flash readonly review tools & Stage 4 astra effort OK')
}
// v464: consult uses lane 'brain' while Stage 4 retains v4.3.1 context isolation
{
  const lanes=[]
  let stage4Prompt=''
  const askLane=async(msg,_eff,_h,_rec,lane)=>{
    lanes.push(lane)
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'保留隔离'})}
    return {text:JSON.stringify({verdict:'ready',review:'通过',plan:'按要求执行'})}
  }
  const out=await plan({
    ...input,
    autoExecute:true,
    lead:'astra',
    context:[{speaker:'Codex',label:'第 1 步',text:'仅规划可见-V464'}]
  },()=>{},undefined,async()=>'方案正文',askLane,async(p)=>{stage4Prompt=p;return {text:'done'}})
  assert.deepEqual(lanes,['brain','brain'])
  assert.ok(!stage4Prompt.includes('仅规划可见-V464'))
  assert.ok(!out.stages.find(s=>s.id==='execute')?.refs?.includes('勾选上下文'))
  console.log('v464 brain.mjs lane accounting & Stage 4 v4.3.1 isolation OK')
}
// v470: relaxed caps, hold->Stage 2 revision loop & optional Stage 5 independent verification
{
  const longProposal='方'.repeat(7000)
  const longPlan='计'.repeat(3500)
  const outLong=await plan(input,()=>{},undefined,async()=>longProposal,async(msg)=>{
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'允许长方案'})}
    return {text:JSON.stringify({verdict:'ready',review:'长方案通过',plan:longPlan})}
  })
  assert.equal(outLong.packet.length,3500)

  const revCalls=[]
  const heldStages=[
    {id:'criteria',index:1,total:3,title:'独立拟定验收标准',role:'审阅 · Flash',status:'done',output:'原验收标准'},
    {id:'design',index:2,total:3,title:'制定设计方案',role:'设计 · Neon',status:'done',output:'初稿'},
    {id:'review',index:3,total:3,title:'独立审阅与工程计划',role:'审阅 · Flash',status:'hold',verdict:'hold',output:'缺少错误码'}
  ]
  const revised=await plan({
    ...input,
    resume:{afterStage:1,criteria:'原验收标准',proposal:'初稿',stages:heldStages,reviseFeedback:'补充 401/403 处理'}
  },()=>{},undefined,async(p)=>{
    revCalls.push('design')
    assert.ok(p.includes('初稿')&&p.includes('补充 401/403 处理'))
    return '修订版方案'
  },async(msg)=>{
    revCalls.push(msg.includes('三条可验证')?'criteria':'review')
    return {text:JSON.stringify({verdict:'ready',review:'修订通过',plan:'可执行修订计划'})}
  })
  assert.deepEqual(revCalls,['design','review'])
  assert.equal(revised.verdict,'ready')
  assert.ok(revised.stages.find(s=>s.id==='design')?.refs?.includes('审阅质询修订'))

  // Stage 5 pass
  let v5SawSnap=false, v5AllowTools=false
  const pass5=await plan({...input,allowWorkspaceRead:true,autoExecute:true,verifyDelivery:true},()=>{},undefined,async()=>'方案',async(msg,_e,_h,_r,_l,_lim,_m,_u,opts={})=>{
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'实现功能'})}
    if(msg.includes('你是独立验收员')){
      v5SawSnap=msg.includes('DIFF_V470_MARKER')
      v5AllowTools=opts.allowTools===true
      return {text:JSON.stringify({verdict:'pass',summary:'核对通过',issues:[]})}
    }
    return {text:JSON.stringify({verdict:'ready',review:'ok',plan:'步骤 1'})}
  },async()=>({text:'已修改文件'}),async()=>'DIFF_V470_MARKER')
  assert.equal(pass5.executed,true)
  assert.equal(pass5.stages.length,5)
  assert.equal(pass5.verifyVerdict,'pass')
  assert.ok(v5SawSnap&&v5AllowTools)

  const abortSnapshot=new AbortController(),eventsAtAbort=[]
  await assert.rejects(plan({...input,autoExecute:true,verifyDelivery:true},event=>{
    if(abortSnapshot.signal.aborted)eventsAtAbort.push(event)
  },abortSnapshot.signal,async()=>'方案',async msg=>{
    if(msg.includes('三条可验证'))return {text:'{"criteria":"实现功能"}'}
    return {text:'{"verdict":"ready","review":"ok","plan":"步骤 1"}'}
  },async()=>({text:'已修改文件'}),async()=>{
    abortSnapshot.abort()
    throw abortSnapshot.signal.reason
  }),{name:'AbortError'})
  assert.deepEqual(eventsAtAbort,[])

  // Stage 5 fail
  const fail5=await plan({...input,autoExecute:true,verifyDelivery:true},()=>{},undefined,async()=>'方案',async(msg)=>{
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'有测试'})}
    if(msg.includes('你是独立验收员'))return {text:JSON.stringify({verdict:'fail',summary:'缺少测试',issues:['未补单元测试']})}
    return {text:JSON.stringify({verdict:'ready',review:'ok',plan:'步骤 1'})}
  },async()=>({text:'自称完成'}),async()=>'')
  assert.equal(fail5.verifyVerdict,'fail')
  assert.deepEqual(fail5.verifyIssues,['未补单元测试'])
  assert.equal(fail5.stages.find(s=>s.id==='verify')?.status,'hold')

  // Stage 5 malformed output preserves Stage 4 delivery as uncertain
  const unc5=await plan({...input,autoExecute:true,verifyDelivery:true},()=>{},undefined,async()=>'方案',async(msg)=>{
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'有测试'})}
    if(msg.includes('你是独立验收员'))return {text:'NOT JSON'}
    return {text:JSON.stringify({verdict:'ready',review:'ok',plan:'步骤 1'})}
  },async()=>({text:'已落地代码'}),async()=>'')
  assert.equal(unc5.executed,true)
  assert.equal(unc5.verifyVerdict,'uncertain')
  assert.equal(unc5.stages.find(s=>s.id==='verify')?.status,'failed')
  console.log('v470 relaxed caps, hold revision loop & Stage 5 independent verification OK')
}
// v471: prose-wrapped JSON extraction, maxTokens forwarding, anti-false-pass guard & full revision
{
  const seenMax=[]
  const proseOut=await plan(input,()=>{},undefined,async()=>'方案',async(msg,_e,_h,_r,_l,_lim,_m,_u,opts={})=>{
    seenMax.push(opts.maxTokens)
    if(msg.includes('三条可验证'))return {text:'说明如下：\n{"criteria":"验收 1"}\n完毕'}
    return {text:'独立审阅完毕：\n```json\n{"verdict":"ready","review":"OK","plan":"执行步骤"}\n```\n请核对。'}
  })
  assert.equal(proseOut.packet,'执行步骤')
  assert.deepEqual(seenMax,[4096,6000])

  // Split multi-JSON with ready must STILL be rejected
  await assert.rejects(plan(input,()=>{},undefined,async()=>'方案',async(msg)=>{
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'验收 1'})}
    return {text:'{"note":"x"}\n{"verdict":"ready","review":"bad","plan":"bypass"}'}
  }),/审阅格式/)

  // Stage 5 returning pass with non-empty issues MUST downgrade to fail
  const downgraded=await plan({...input,autoExecute:true,verifyDelivery:true},()=>{},undefined,async()=>'方案',async(msg)=>{
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'有测试'})}
    if(msg.includes('你是独立验收员'))return {text:'结论如下：{"verdict":"pass","summary":"看似通过","issues":["测试失败"]}'}
    return {text:JSON.stringify({verdict:'ready',review:'ok',plan:'步骤 1'})}
  },async()=>({text:'done'}),async()=>'[git diff]')
  assert.equal(downgraded.verifyVerdict,'fail')
  assert.deepEqual(downgraded.verifyIssues,['测试失败'])
  assert.equal(downgraded.stages.find(s=>s.id==='verify')?.status,'hold')

  // Stage 2 retains the entire allowed prior proposal
  let revSawMarker=false
  await plan({
    ...input,
    resume:{afterStage:1,criteria:'原标准',proposal:'旧'.repeat(15999)+'尾',stages:[{id:'criteria',index:1,total:3,status:'done',output:'原标准'}],reviseFeedback:'补充异常分支'}
  },()=>{},undefined,async(p)=>{
    revSawMarker=p.includes('旧尾') && p.includes('补充异常分支')
    return '新方案'
  },async()=>({text:JSON.stringify({verdict:'ready',review:'ok',plan:'plan'})}))
  assert.ok(revSawMarker)
  console.log('v471 tolerant JSON, maxTokens, anti-false-pass guard & full revision OK')
}
// v480: configurable Stage 4 leadEffort (Astra xhigh / Neon low / defaults & invalid fallback)
{
  const seenRoutes=[]
  await plan({...input,lead:'astra',leadEffort:'xhigh',autoExecute:true},()=>{},undefined,async()=>'方案',async(msg)=>{
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'验收 1'})}
    return {text:JSON.stringify({verdict:'ready',review:'ok',plan:'步骤 1'})}
  },async(_p,r)=>{seenRoutes.push(r);return {text:'done'}})
  await plan({...input,lead:'neon',leadEffort:'low',autoExecute:true},()=>{},undefined,async()=>'方案',async(msg)=>{
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'验收 1'})}
    return {text:JSON.stringify({verdict:'ready',review:'ok',plan:'步骤 1'})}
  },async(_p,r)=>{seenRoutes.push(r);return {text:'done'}})
  await plan({...input,lead:'neon',leadEffort:'xhigh',autoExecute:true},()=>{},undefined,async()=>'方案',async(msg)=>{
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'验收 1'})}
    return {text:JSON.stringify({verdict:'ready',review:'ok',plan:'步骤 1'})}
  },async(_p,r)=>{seenRoutes.push(r);return {text:'done'}})
  assert.deepEqual(seenRoutes,[
    {lead:'astra',effort:'xhigh'},
    {lead:'neon',effort:'low'},
    {lead:'neon',effort:'high'}
  ])
  console.log('v480 Stage 4 leadEffort propagation & fallback OK')
}
// v481: Stage 4 backfills actual delivery.model into Stage 4 trace
{
  const res=await plan({...input,lead:'astra',autoExecute:true},()=>{},undefined,async()=>'方案',async(msg)=>{
    if(msg.includes('三条可验证'))return {text:JSON.stringify({criteria:'验收 1'})}
    return {text:JSON.stringify({verdict:'ready',review:'ok',plan:'步骤 1'})}
  },async()=>({text:'done',model:'gpt-6.3-astra'}))
  assert.equal(res.stages.find(s=>s.id==='execute')?.model,'gpt-6.3-astra')
  console.log('v481 Stage 4 actual delivery model backfill OK')
}

{
  const {codePointCount,pointPrefix,previewText}=await import('../text.mjs')
  for(const str of ['','a','中文','a🌃b','e\u0301','\ud800?','🌃夜'.repeat(20000)]){
    const points=[...str]
    assert.equal(codePointCount(str),points.length)
    for(const n of [0,1,2,100,16000])assert.equal(pointPrefix(str,n),points.slice(0,n).join(''))
  }
  assert.equal(previewText('a🌃b',2),'a\n…（预览已截断）')
}

await import('./brain-verdict.mjs')
