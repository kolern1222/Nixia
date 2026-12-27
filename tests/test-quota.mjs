import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
const root=fs.mkdtempSync(path.join(os.tmpdir(),'nixia-usage-'))
const oldHome=process.env.HOME
process.env.HOME=root
try {
  const {Quotas,parseAGY,parseCodex,runSerializedHeavy,memoryPressureCheck}=await import('../quota.mjs')
  const {recordUsage,usageToday,statisticsFile,reserveUsage}=await import('../ds-usage.mjs')
  const {getBalance,deepSeek}=await import('../deepseek.mjs')
  const now=Date.now(),reset=now+500000
  const item=(used,windowDurationMins)=>({usedPercent:used,windowDurationMins,resetsAt:reset/1000})
  const codex=parseCodex({rateLimitsByLimitId:{codex:{primary:item(38,300),secondary:item(45,10080)}}})
  assert.equal(codex.five.value,62)
  assert.equal(codex.week.value,55)
  assert.equal(parseCodex({primary:{used_percent:0,resets_at:reset}}).five.until,reset)
  assert.equal(parseCodex({primary:{usedPercent:55,windowDurationMins:12}}).five,undefined)
  const gemini=parseAGY({command:{data:{groups:[{name:'other',buckets:[]},{name:'Gemini Models',buckets:[
     {window:'weekly',remaining_fraction:0.8976,reset_time:new Date(reset).toISOString()},
     {window:'5h',remaining_fraction:0,reset_time:new Date(reset).toISOString()}
  ]}]}}})
  assert.equal(gemini.week.value,89.7)
  assert.equal(gemini.five.value,0)
  let calls=0
  const q=new Quotas({codex:async()=>{calls++;return codex},gemini:async()=>gemini,ds:async()=>({error:'不可用'})})
  const doRead=key=>q.refresh(key,true,()=>{})
  await Promise.all(['codex','codex','gemini','ds'].map(doRead))
  assert.equal(calls,1)
  assert.equal(q.snapshot().gemini.five.value,0)
  assert.equal(q.snapshot().ds.error,'不可用')
  assert.equal(q.snapshot({},reset+1).codex.five.value,-1)
  const local={stamp:now+10000,quota:{primary:{used_percent:50,resets_at:reset},secondary:{used_percent:93,resets_at:reset}}}
  assert.equal(q.snapshot(local).codex.five.value,50)
  const expired={stamp:now+100,quota:{primary:{used_percent:99,resets_at:now-1}}}
  assert.equal(q.snapshot(expired,now+101).codex.five.value,62)
  const {freshLocalQuota}=await import('../quota.mjs')
  assert.equal(freshLocalQuota(expired,now+101),false)
  assert.equal(freshLocalQuota(local,now),false)
  assert.equal(freshLocalQuota(local,now+10001),true)
  assert.equal(freshLocalQuota({...expired,quota:{primary:{used_percent:25,window_minutes:12}}},now+101),false)
  local.stamp=now-10000
  assert.equal(q.snapshot(local).codex.five.value,62)
  q.readers.codex=async()=>{throw new Error('redacted')}
  q.attempts.codex=0
  await doRead('codex')
  assert.equal(q.snapshot().codex.five.value,62)
  assert.ok(!JSON.stringify(q.snapshot()).includes('redacted'))
  const secret=path.join(root,'.config/nixia/secrets.json')
  assert.ok((await getBalance()).error)
  fs.mkdirSync(path.dirname(secret),{recursive:true})
  fs.writeFileSync(secret,'{"dsf_api_key":"fake-local-secret"}',{mode:0o600})
  global.fetch=async(url,opts)=>{
    assert.equal(url,'https://api.deepseek.com/user/balance')
    assert.equal(opts.redirect,'error')
    assert.equal(opts.method,'GET')
    assert.equal(opts.headers.Authorization,'Bearer fake-local-secret')
    return Response.json({is_available:true,balance_infos:[{currency:'CNY',total_balance:'0.0004',granted_balance:'0',topped_up_balance:'0.0004',private:'secret'}]})
  }
  const ds=await getBalance()
  assert.equal(ds.balances[0].total,'0.0004')
  assert.ok(!JSON.stringify(ds).includes('secret'))
  global.fetch=async()=>new Response('never display this',{status:401})
  assert.deepEqual(await getBalance(),{error:'密钥无效'})
  const dt=new Date(2026,10,1,12)
  recordUsage({prompt_tokens:22,completion_tokens:2,total_tokens:24,private:'private-content'},'recommend',dt)
  recordUsage({prompt_tokens:5,completion_tokens:5},'relay',dt)
  recordUsage(undefined,'chat',dt)
  const totals=usageToday(dt)
  assert.equal(totals.total,34)
  assert.equal(totals.input,27)
  assert.equal(totals.output,7)
  assert.equal(totals.calls,3)
  assert.equal(totals.missing,1)
  assert.equal(totals.recommend,1)
  assert.equal(totals.relay,1)
  assert.equal(usageToday(new Date(2026,10,2,0,1)).total,0)
  assert.equal(fs.statSync(statisticsFile()).mode&0o777,0o600)
  assert.ok(!fs.readFileSync(statisticsFile()).includes('private-content'))
  recordUsage({total_tokens:12000},'chat')
  let sent=false
  global.fetch=()=>{sent=true;throw new Error('unexpected API call')}
  for(const lane of ['recommend','chat','relay']){
    const result=await deepSeek('task','off',[],lane==='recommend',lane,10000)
    assert.match(result.error,/未发送/)
  }
  assert.equal(sent,false)
  let inFlight=0
  global.fetch=async()=>{
    inFlight++
    await new Promise(resolve=>setTimeout(resolve,30))
    return Response.json({usage:{total_tokens:9},choices:[{message:{content:'ok'}}]})
  }
  const before=usageToday().total
  const pair=await Promise.all([1,2].map(()=>deepSeek('test','off',[],false,'chat',before+1)))
  assert.equal(inFlight,1)
  assert.equal(pair.filter(x=>x.text==='ok').length,1)
  assert.equal(usageToday().total,before+9)
  assert.equal((await deepSeek('test','off',[],false,'chat',before+10)).text,'ok')
  let duringCallback
  const dailyLimit=usageToday().total+10
  const settled=await deepSeek('settle','off',[],false,'chat',dailyLimit,undefined,undefined,{
    onDelta(){
      duringCallback=reserveUsage(dailyLimit,1)
      duringCallback.release?.()
    }
  })
  assert.equal(settled.text,'ok')
  assert.equal(duringCallback.error,undefined)
  assert.equal(usageToday().total,dailyLimit-1)
  global.fetch=()=>{throw Error('unexpected request')}
  {
    const {DatabaseSync}=await import('node:sqlite')
    const spent=usageToday().total
    const sibling=reserveUsage(spent+100,3)
    const transient=reserveUsage(spent+100,7)
    const db=new DatabaseSync(statisticsFile())
    try{
      db.exec("CREATE TRIGGER busy_release BEFORE DELETE ON pending_usage BEGIN SELECT RAISE(ABORT,'busy'); END")
      transient.release()
      db.exec('DROP TRIGGER busy_release')
      const retry=reserveUsage(spent+5,1)
      assert.equal(retry.error,undefined)
      retry.release()
      const rows=db.prepare('SELECT amount FROM pending_usage').all()
      assert.deepEqual(rows.map(row=>row.amount),[3])
      assert(reserveUsage(spent+3,1).error)
      assert.equal(usageToday().total,spent)
    }finally{sibling.release();db.close()}
  }
  // v456 回归：磁盘水合、串行重型队列、内存压力守卫、本地 Codex 额度跳过冗余探测
  const hydrateFile=path.join(root,'shared-quota-test.json')
  const hNow=Date.now()
  fs.writeFileSync(hydrateFile,JSON.stringify({
    version:1,
    limits:{codex:20,agy:20,dsTokens:0},
    codex:{stamp:hNow-60000,failed:false,five:{value:71,until:hNow+3600000},week:{value:52,until:hNow+86400000}},
    gemini:{stamp:hNow-60000,failed:false,five:{value:64,until:hNow+3600000},week:{value:88,until:hNow+86400000}},
    ds:{stamp:hNow-60000,failed:false,available:true}
  }),{mode:0o600})
  let hCalls=0
  const qh=new Quotas({codex:async()=>{hCalls++;return codex},gemini:async()=>{hCalls++;return gemini},ds:async()=>{hCalls++;return {balances:[]}}})
  assert.equal(qh.hydrate(hydrateFile,hNow),true)
  assert.equal(qh.snapshot({},hNow).codex.five.value,71)
  assert.equal(qh.snapshot({},hNow).gemini.five.value,64)
  await qh.refresh('codex',false,()=>{})
  await qh.refresh('gemini',false,()=>{})
  assert.equal(hCalls,0)
  await qh.refresh('ds',false,()=>{})
  assert.equal(hCalls,1)
  const staleFile=path.join(root,'expired.json')
  fs.writeFileSync(staleFile,JSON.stringify({version:1,
    codex:{stamp:hNow-2000,five:{value:5,until:hNow-1000}},
    gemini:{stamp:hNow-2000,five:{value:8,until:hNow-1000},week:{value:60,until:0}}
  }),{mode:0o600})
  let expiredCalls=0
  const restart=new Quotas({codex:async()=>{expiredCalls++;return codex}})
  assert.equal(restart.hydrate(staleFile,hNow),true)
  assert.equal(restart.snapshot({},hNow).gemini.week.value,60)
  await restart.refresh('codex',false,()=>{})
  assert.equal(expiredCalls,1)
  // 串行重型队列：并发上限严格为 1
  let activeHeavy=0,maxHeavy=0
  await Promise.all([0,1,2].map(()=>runSerializedHeavy(async()=>{
    activeHeavy++
    maxHeavy=Math.max(maxHeavy,activeHeavy)
    await new Promise(r=>setTimeout(r,20))
    activeHeavy--
    return true
  },{gapMs:0})))
  assert.equal(maxHeavy,1)
  // 内存压力守卫：自动刷新 <35% 静默跳过保留旧值；手动刷新 <22% 提示并保留旧值
  assert.equal(memoryPressureCheck(false,()=>34).ok,false)
  assert.equal(memoryPressureCheck(false,()=>35).ok,true)
  assert.equal(memoryPressureCheck(true,()=>21).ok,false)
  assert.equal(memoryPressureCheck(true,()=>22).ok,true)
  let guardCalls=0
  let fakeFree=30
  const qg=new Quotas({codex:async()=>{guardCalls++;return codex},gemini:async()=>{guardCalls++;return gemini},ds:async()=>({balances:[]})},{serialize:true,guardMemory:true,gapMs:0,checkMemory:()=>fakeFree})
  qg.hydrate(hydrateFile,hNow)
  qg.attempts={}
  await qg.refresh('gemini',false,()=>{})
  assert.equal(guardCalls,0)
  assert.equal(qg.snapshot({},hNow).gemini.five.value,64)
  assert.equal(qg.records.gemini.error,undefined)
  fakeFree=18
  await qg.refresh('gemini',true,()=>{})
  assert.equal(guardCalls,0)
  assert.match(qg.records.gemini.error,/内存紧张/)
  assert.equal(qg.snapshot({},hNow).gemini.five.value,64)
  // 本地 Codex 额度新鲜时，自动刷新跳过 codex app-server，手动刷新仍执行
  fakeFree=80
  let codexCalls=0
  const ql=new Quotas({codex:async()=>{codexCalls++;return codex},gemini:async()=>gemini,ds:async()=>({balances:[]})},{serialize:true,guardMemory:true,gapMs:0,checkMemory:()=>fakeFree})
  await ql.refresh('codex',false,()=>{},{localCodexFresh:true})
  assert.equal(codexCalls,0)
  await ql.refresh('codex',true,()=>{},{localCodexFresh:true})
  assert.equal(codexCalls,1)
  // v464: brain 通道写入与汇总统计
  const bDate=new Date(2026,10,3,12)
  recordUsage({prompt_tokens:10,completion_tokens:5},'brain',bDate)
  const bTotals=usageToday(bDate)
  assert.equal(bTotals.brain,1)
  assert.equal(bTotals.total,15)
  // v491: publishQuota omits balances from disk; hydrate keeps codex/gemini warm while leaving ds unblocked
  const {publishQuota}=await import('../share.mjs')
  const dsFile=path.join(root,'shared-ds-v491.json')
  publishQuota({codex:{...codex,stamp:hNow-60000},gemini:{...gemini,stamp:hNow-60000},ds:{available:true,balances:[{currency:'CNY',total:'12.34',grant:'0',paid:'12.34'}],stamp:hNow-60000}},{codex:20,agy:20,dsTokens:0},dsFile)
  assert.ok(!/balance/.test(fs.readFileSync(dsFile,'utf8')))
  let dsCalls=0
  const qd=new Quotas({codex:async()=>{dsCalls++;return codex},gemini:async()=>{dsCalls++;return gemini},ds:async()=>{dsCalls++;return {available:true,balances:[{currency:'CNY',total:'12.34'}]}}})
  assert.equal(qd.hydrate(dsFile,hNow),true)
  await qd.refresh('codex',false,()=>{})
  await qd.refresh('gemini',false,()=>{})
  assert.equal(dsCalls,0)
  await qd.refresh('ds',false,()=>{})
  assert.equal(dsCalls,1)
  const fileForFailure=statisticsFile()
  fs.renameSync(fileForFailure,fileForFailure+'.saved')
  fs.mkdirSync(fileForFailure)
  try{
    assert.equal(recordUsage({total_tokens:9},'chat'),false)
    global.fetch=async()=>Response.json({usage:{total_tokens:9},choices:[{message:{content:'survived'}}]})
    assert.equal((await deepSeek('test','off')).text,'survived')
  }finally{
    fs.rmdirSync(fileForFailure)
    fs.renameSync(fileForFailure+'.saved',fileForFailure)
  }
  assert.equal(usageToday().writeFailed,true)
  assert(!usageToday(new Date(2000,1,1)).writeFailed)
  console.log('Quota normalization, ownership, expiry, errors, balance, daily counters, v456 guards and v491 ds hydrate OK')
} finally {process.env.HOME=oldHome;fs.rmSync(root,{recursive:true,force:true})}
await import('./usage-process.mjs')
await import('./monitor-cache.mjs')
await import('./monitor-partial.mjs')
await import('./catalog-expiry.mjs')
await import('./share-refresh.mjs')
await import('./telemetry-windows.mjs')
await import('./monitor-lock.mjs')
await import('./monitor-install.mjs')
await import('./monitor-archive.mjs')
await import('./monitor-zone.mjs')
await import('./scan-retry.mjs')
