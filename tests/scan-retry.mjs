import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import {createSessionScanner} from '../session-scan.mjs'

const base=fs.mkdtempSync(path.join(os.tmpdir(),'nx-read-retry-'))
try{
  const file=path.join(base,'sessions','a.jsonl')
  fs.mkdirSync(path.dirname(file))
  const event=(type,count)=>JSON.stringify({type:'event_msg',payload:{type,info:{total_token_usage:{total_tokens:count}}}})+'\n'
  fs.writeFileSync(file,event('token_count',10))
  const cache=path.join(base,'cache')
  const scan=createSessionScanner(base,cache)
  assert.equal(scan().active.total,10)
  fs.appendFileSync(file,event('task_started')+event('token_count',15)+' '.repeat(70000)+'\n'+event('task_complete'))
  const read=fs.readSync
  let reads=0
  try{
    fs.readSync=(...args)=>{
      if(++reads===2)throw new Error('injected read failure')
      return read(...args)
    }
    const interrupted=scan()
    assert.equal(interrupted.history.at(-1),10)
    assert.equal(interrupted.active.total,10)
    assert.equal(interrupted.working,0)
  }finally{fs.readSync=read}
  assert.equal(reads,2)
  const recovered=scan()
  assert.equal(recovered.active.delta,5)
  assert.equal(recovered.history.at(-1),15)
  assert.equal(createSessionScanner(base,cache)().active.delta,5)
  fs.renameSync(file,file+'.old')
  fs.writeFileSync(file,event('token_count',7)+' '.repeat(80000))
  try{
    fs.readSync=()=>{throw new Error('replacement unavailable')}
    assert.equal(scan().history.at(-1),0)
  }finally{fs.readSync=read}
  assert.equal(scan().history.at(-1),7)
}finally{fs.rmSync(base,{recursive:true,force:true})}

{
  const {getDailyTokens}=await import('../scripts/telemetry.mjs')
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'nx-counter-'))
  try{
    const file=path.join(root,'sessions','usage.jsonl')
    fs.mkdirSync(path.dirname(file))
    const cache=path.join(root,'cache')
    for(const [usage,total] of [
      [{input_tokens:11,output_tokens:5},16],
      [{output_tokens:'8'},19],
      [{input_tokens:2,output_tokens:1},19],
      [{input_tokens:20,total_tokens:31},31],
      [{output_tokens:13},33]
    ]){
      const payload={type:'token_count',info:{total_token_usage:usage}}
      fs.appendFileSync(file,JSON.stringify({type:'event_msg',payload})+'\n')
      const daily=getDailyTokens({codexHome:root,persistCache:false})
      assert.equal(daily.today.total,total)
      assert.equal(createSessionScanner(root,cache)().history.at(-1),total)
    }
  }finally{fs.rmSync(root,{recursive:true,force:true})}
}

// A slow scan may finish on a different day. Use the caller's snapshot throughout.
{
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'nx-day-'))
  try{
    const file=path.join(root,'sessions','date.jsonl'), cache=path.join(root,'cache.json')
    fs.mkdirSync(path.dirname(file))
    const row=(date,total)=>JSON.stringify({type:'event_msg',timestamp:date.toISOString(),
      payload:{type:'token_count',info:{total_token_usage:{total_tokens:total}}}})
    const before=new Date(2024,2,9,23,59,59), after=new Date(2024,2,10,23,30)
    fs.writeFileSync(file,row(before,9)+'\n'+row(after,15)+'\n')
    const scan=createSessionScanner(root,cache)
    assert.equal(scan(+before).history.at(-1),9)
    assert.deepEqual(scan(+after).history.slice(-2),[9,6])
    assert.deepEqual(createSessionScanner(root,cache)(+after).history.slice(-2),[9,6])
  }finally{fs.rmSync(root,{recursive:true,force:true})}
}
