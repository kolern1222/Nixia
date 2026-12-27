import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-partial-'))
try{
  const folder=path.join(home,'.codex','sessions')
  fs.mkdirSync(folder,{recursive:true})
  const old=path.join(folder,'old.jsonl'),recent=path.join(folder,'new.jsonl')
  const line=(total,tokens)=>JSON.stringify({type:'event_msg',timestamp:new Date().toISOString(),payload:{
    type:'token_count',info:{model_context_window:100,total_token_usage:{total_tokens:total},last_token_usage:{input_tokens:tokens}}
  }})+'\n'
  const snap=()=>JSON.parse(execFileSync(process.execPath,['monitor.mjs','--once'],{env:{HOME:home},encoding:'utf8'}))
  fs.writeFileSync(old,line(10,20))
  const past=(Date.now()-600000)/1000
  fs.utimesSync(old,past,past)
  const last=line(80,70)
  fs.writeFileSync(recent,line(50,40)+last.slice(0,60))
  const first=snap()
  assert.equal(first.ctx,40)
  assert.equal(first.history.at(-1),60)
  assert(!first.idle)
  fs.appendFileSync(recent,last.slice(60))
  const next=snap()
  assert.equal(next.ctx,70)
  assert.equal(next.history.at(-1),90)
  fs.writeFileSync(recent,line(15,9))
  const stamp=Math.floor(Date.now()/1000)
  fs.utimesSync(recent,stamp,stamp)
  assert.equal(snap().history.at(-1),25)
  const daily=()=>JSON.parse(execFileSync(process.execPath,['scripts/telemetry.mjs','daily','--codex-home',path.join(home,'.codex')],{env:{HOME:home}})).today.total
  assert.equal(daily(),25)
  // Same inode, byte count and restored modification timestamp.
  fs.writeFileSync(recent,line(27,5))
  fs.utimesSync(recent,stamp,stamp)
  assert.equal(snap().history.at(-1),37)
  assert.equal(daily(),37)
  assert.equal(snap().ctx,5)
  const replacement=recent+'.new'
  fs.writeFileSync(replacement,line(65,8))
  fs.utimesSync(replacement,stamp,stamp)
  fs.renameSync(replacement,recent)
  assert.equal(snap().history.at(-1),75)
  fs.writeFileSync(replacement,line(12,7)+line(30,6))
  fs.renameSync(replacement,recent)
  assert.equal(snap().history.at(-1),40)
  fs.appendFileSync(recent,line('Infinity',-1)+line(33,0))
  const recovered=snap()
  assert.equal(recovered.history.at(-1),43)
  assert.equal(recovered.ctx,0)
  assert.equal(recovered.hit,-1)
  assert.equal(snap().history.at(-1),43)
  fs.appendFileSync(recent,line('35','3'))
  assert.equal(snap().ctx,3)
  assert.equal(snap().history.at(-1),45)
  const delayed={padding:'x'.repeat(70000),...JSON.parse(line(55,14))}
  fs.appendFileSync(recent,JSON.stringify(delayed)+'\n')
  assert.equal(snap().history.at(-1),65)
  assert.equal(snap().ctx,14)
  const cacheFile=path.join(home,'Library/Application Support/NixiaPublic/session-scan-cache.json')
  const cache=JSON.parse(fs.readFileSync(cacheFile,'utf8'))
  const record=cache.entries[recent]
  record.offset=record.size+1
  record.daily[Object.keys(record.daily)[0]]='broken'
  fs.writeFileSync(cacheFile,JSON.stringify(cache))
  assert.equal(snap().history.at(-1),65)
  fs.appendFileSync(recent,line(66,30))
  assert.equal(snap().history.at(-1),76)
  const tail=line(78,35).trimEnd()
  fs.appendFileSync(recent,tail.slice(0,-1))
  assert.equal(snap().history.at(-1),76)
  fs.appendFileSync(recent,tail.slice(-1))
  assert.equal(daily(),88)
  assert.equal(snap().history.at(-1),88)
  assert.equal(snap().ctx,35)
  assert.equal(JSON.parse(fs.readFileSync(cacheFile,'utf8')).entries[recent].offset,fs.statSync(recent).size)
  fs.appendFileSync(recent,'\n'+line(82,40))
  assert.equal(snap().history.at(-1),92)
  assert.equal(daily(),92)
  console.log('Monitor partial JSONL, append, restart and shrink OK')
}finally{fs.rmSync(home,{recursive:true,force:true})}

{
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'nx-fallback-'))
  try {
    const dir=path.join(root,'.codex','sessions')
    fs.mkdirSync(dir,{recursive:true})
    const now=Date.now()
    for(const used of [10,40]){
      const rate_limits={primary:{used_percent:used,window_minutes:300,resets_at:now/1000+600}}
      const payload={type:'token_count',rate_limits}
      const timestamp=new Date(now-5000+used*100).toISOString()
      fs.writeFileSync(path.join(dir,used+'.jsonl'),JSON.stringify({type:'event_msg',payload,timestamp})+'\n')
    }
    const once=()=>JSON.parse(execFileSync(process.execPath,['monitor.mjs','--once'],{env:{HOME:root}}))
    assert.equal(once().left,60)
    fs.unlinkSync(path.join(dir,'40.jsonl'))
    assert.equal(once().left,90)
  } finally {fs.rmSync(root,{recursive:true,force:true})}
}
