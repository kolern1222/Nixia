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
    scan()
  }finally{fs.readSync=read}
  assert.equal(reads,2)
  const recovered=scan()
  assert.equal(recovered.active.delta,5)
  assert.equal(recovered.history.at(-1),15)
  assert.equal(createSessionScanner(base,cache)().active.delta,5)
}finally{fs.rmSync(base,{recursive:true,force:true})}
