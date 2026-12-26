import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-zone-'))
try {
  const dir=path.join(home,'.codex/sessions')
  fs.mkdirSync(dir,{recursive:true})
  const rows=[2,18].map(hour=>{
    const date=new Date(Date.now()-2*86400000)
    date.setUTCHours(hour,0,0,0)
    return JSON.stringify({type:'event_msg',timestamp:date.toISOString(),payload:{
      type:'token_count',info:{total_token_usage:{total_tokens:hour}}
    }})
  })
  fs.writeFileSync(path.join(dir,'zone.jsonl'),rows.join('\n')+'\n')
  const run=TZ=>JSON.parse(execFileSync(process.execPath,['monitor.mjs','--once'],{env:{HOME:home,TZ}})).history
  run('UTC')
  const warm=run('Asia/Shanghai')
  fs.unlinkSync(path.join(home,'Library/Application Support/NixiaPublic/session-scan-cache.json'))
  const cold=run('Asia/Shanghai')
  assert.deepEqual(warm,cold)
  console.log('Monitor timezone cache invalidation OK')
} finally {fs.rmSync(home,{recursive:true,force:true})}
