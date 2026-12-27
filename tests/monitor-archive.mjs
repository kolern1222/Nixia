import assert from 'node:assert/strict'
import {spawn} from 'node:child_process'
import {once} from 'node:events'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import {createInterface} from 'node:readline'

const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-archive-'))
let child
try {
  const archived=path.join(home,'.codex/archived_sessions')
  const active=path.join(home,'.codex/sessions')
  for(const dir of [active,archived])fs.mkdirSync(dir,{recursive:true})
  const payload={type:'token_count',info:{total_token_usage:{total_tokens:15},last_token_usage:{input_tokens:8},model_context_window:100}}
  const file=path.join(archived,'a.jsonl')
  fs.writeFileSync(file,JSON.stringify({type:'event_msg',payload})+'\n')
  child=spawn(process.execPath,['monitor.mjs'],{env:{HOME:home},timeout:15000})
  const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]()
  const next=async()=>JSON.parse((await lines.next()).value)
  const before=await next()
  assert.equal(before.history.at(-1),15)
  assert.equal(before.ctx,-1)
  const restored=path.join(active,'a.jsonl')
  fs.renameSync(file,restored)
  child.stdin.write('sync\n')
  const middle=await next()
  assert.equal(middle.history.at(-1),15)
  assert.equal(middle.ctx,8)
  fs.renameSync(restored,file)
  child.stdin.write('sync\n')
  const after=await next()
  assert.equal(after.history.at(-1),15)
  assert.equal(after.ctx,-1)
  fs.renameSync(file,restored)
  child.stdin.write('sync\n')
  assert.equal((await next()).ctx,8)
  fs.renameSync(restored,file)
  fs.writeFileSync(restored,JSON.stringify({type:'event_msg',payload})+'\n')
  for(let i=0;i<2;i++){
    child.stdin.write('sync\n')
    assert.equal((await next()).history.at(-1),30)
  }
  console.log('Live archive movement preserves daily totals')
} finally {
  if(child && child.exitCode===null && !child.signalCode){
    const closed=once(child,'close')
    child.stdin.end()
    await closed
  }
  fs.rmSync(home,{recursive:true,force:true})
}
