import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {pathToFileURL} from 'node:url'
const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-daily-'))
try {
  const dir=path.join(home,'sessions')
  fs.mkdirSync(dir)
  const now=new Date()
  for(const [age,total] of [[0,4],[10,6],[20,8],[35,100]]){
    const day=new Date(now)
    day.setDate(day.getDate()-age)
    day.setHours(12,0,0,0)
    const payload={type:'token_count',info:{total_token_usage:{input_tokens:total,total_tokens:total}}}
    fs.writeFileSync(path.join(dir,age+'.jsonl'),JSON.stringify({type:'event_msg',payload,timestamp:day.toISOString()})+'\n')
  }
  fs.appendFileSync(path.join(dir,'0.jsonl'),'null\n{\n[]\n{}\n')
  const {getSnapshot}=await import('../scripts/telemetry.mjs')
  const open=fs.openSync
  let reads=0
  try {
    fs.openSync=function(file,...args){
      if(path.dirname(file)===dir) reads++
      return open.call(this,file,...args)
    }
    assert.equal(getSnapshot({codexHome:home,persistCache:false}).today.total,4)
    assert.equal(reads,4)
  } finally {fs.openSync=open}
  const show=(file,days)=>{
    const stdout=execFileSync(process.execPath,[file,'daily','--codex-home',home,'--days',String(days)],{env:{HOME:home},encoding:'utf8'})
    assert.ok(stdout.trim(),'telemetry CLI returned no JSON for '+path.basename(file))
    return JSON.parse(stdout)
  }
  for(const count of [7,14,30,126]){
    const daily=show('scripts/telemetry.mjs',count)
    assert.equal(daily.series.length,count)
    assert.equal(daily.summary7d.total,4)
    assert.equal(daily.summary14d.total,10)
    assert.equal(daily.summary30d.total,18)
  }
  const cache=path.join(home,'codex-dragon-pet','daily_cache.json')
  const data=JSON.parse(fs.readFileSync(cache,'utf8'))
  const bucket=data.entries[path.join(dir,'0.jsonl')].daily
  bucket[Object.keys(bucket)[0]]=null
  fs.writeFileSync(cache,JSON.stringify(data))
  assert.equal(show('scripts/telemetry.mjs',7).summary7d.total,4)
  fs.unlinkSync(cache)
  fs.mkdirSync(cache)
  assert.equal(show('scripts/telemetry.mjs',7).summary7d.total,4)
  assert.deepEqual(fs.readdirSync(path.dirname(cache)),['daily_cache.json'])
  const copy=path.join(home,'夜间 #1.mjs')
  fs.copyFileSync('scripts/telemetry.mjs',copy)
  assert.equal(show(copy,7).summary30d.total,18)
  // macOS temp folders can be addressed through /var -> /private/var;
  // reproduce the same ESM canonical-path mismatch explicitly on any POSIX host.
  const realDir=path.join(home,'real scripts')
  const aliasDir=path.join(home,'alias scripts')
  fs.mkdirSync(realDir)
  fs.copyFileSync(copy,path.join(realDir,path.basename(copy)))
  fs.symlinkSync(realDir,aliasDir,'dir')
  const aliasedCopy=path.join(aliasDir,path.basename(copy))
  assert.equal(show(aliasedCopy,7).summary30d.total,18)
  const fileLink=path.join(home,'CLI #alias.mjs')
  fs.symlinkSync(copy,fileLink)
  assert.equal(show(fileLink,7).summary30d.total,18)
  // Importing the same module via a link must not run its CLI. Exercise both
  // ordinary import and a missing argv[1] without relaxing the output assertion.
  const moduleURL=JSON.stringify(pathToFileURL(fileLink).href)
  const wrapper=path.join(home,'import wrapper.mjs')
  fs.writeFileSync(wrapper,'await import('+moduleURL+'); process.stdout.write("import only");')
  assert.equal(execFileSync(process.execPath,[wrapper,'daily','--codex-home',home],{env:{HOME:home},encoding:'utf8'}),'import only')
  for(const argv of [undefined,path.join(home,'absent entry.mjs')]){
    const code='process.argv[1]='+JSON.stringify(argv)+'; await import('+moduleURL+'); process.stdout.write("import only");'
    assert.equal(execFileSync(process.execPath,['--input-type=module','-e',code],{env:{HOME:home},encoding:'utf8'}),'import only')
  }
  console.log('Telemetry CLI path aliases, Unicode/# and import-only behavior OK')
}finally{fs.rmSync(home,{recursive:true,force:true})}

{
  const {parseRolloutFile}=await import('../scripts/telemetry.mjs')
  const dir=fs.mkdtempSync(path.join(os.tmpdir(),'nx-rollout-'))
  const file=path.join(dir,'large.jsonl')
  const original=fs.readFileSync
  try {
    const prefix='{"type":"session_meta","payload":{"id":"'
    fs.writeFileSync(file,' '.repeat(65535-prefix.length)+prefix+'夜间"}}\r\n' +
      '{"type":"response_item"}\n'.repeat(100000)+'{"type":"response_item"}')
    fs.readFileSync=function(p,...args){
      assert.notEqual(p,file,'whole-file rollout read')
      return original.call(this,p,...args)
    }
    const result=parseRolloutFile({path:file,...fs.statSync(file)})
    assert.equal(result.id,'夜间')
    assert.equal(result.steps,100001)
  } finally {
    fs.readFileSync=original
    fs.rmSync(dir,{recursive:true,force:true})
  }
}

{
  const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'nx-replay-'))
  try {
    const sessions=path.join(tmp,'sessions')
    fs.mkdirSync(sessions)
    const rows=[{input_tokens:10,total_tokens:10},{input_tokens:12},
      {input_tokens:14,total_tokens:14},{total_tokens:14},
      {input_tokens:14,total_tokens:14},{input_tokens:-1,total_tokens:-1}]
    fs.writeFileSync(path.join(sessions,'log.jsonl'),rows.map(total_token_usage=>
      JSON.stringify({type:'event_msg',payload:{type:'token_count',info:{total_token_usage}}})).join('\n'))
    const report=cmd=>JSON.parse(execFileSync(process.execPath,['scripts/telemetry.mjs',cmd,'--codex-home',tmp]))
    const day=report('daily').today
    assert.equal(day.total,14)
    assert.equal(day.input,14)
    assert.equal(report('snapshot').session.totalTokens,14)
  } finally {fs.rmSync(tmp,{recursive:true,force:true})}
}

{
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'nx-quota-order-'))
  try{
    const {createSessionScanner}=await import('../session-scan.mjs')
    const now=Date.now(),dir=path.join(root,'sessions')
    fs.mkdirSync(dir)
    const entry=(age,used,limit_id='codex')=>JSON.stringify({
      type:'event_msg',timestamp:new Date(now-age).toISOString(),
      payload:{type:'token_count',rate_limits:{limit_id,primary:{used_percent:used},secondary:{}}}
    })+'\n'
    const a=path.join(dir,'a.jsonl')
    fs.writeFileSync(a,entry(500,23)+entry(1500,55)+entry(200,10,'other')+entry(100,null))
    fs.utimesSync(a,new Date(now-5000),new Date(now-5000))
    fs.writeFileSync(path.join(dir,'b.jsonl'),entry(3000,70))
    const current=createSessionScanner(root)().latest
    assert.equal(current.stamp,now-500)
    assert.equal(current.quota.primary.used_percent,23)
    const report=JSON.parse(execFileSync(process.execPath,['scripts/telemetry.mjs','snapshot','--codex-home',root],{env:{HOME:root}}))
    assert.equal(report.quota.fetchedAtMs,now-500)
    assert.equal(report.quota.primary.remainPct,77)
    assert.equal(report.quota.secondary,null)
  }finally{fs.rmSync(root,{recursive:true,force:true})}
}
