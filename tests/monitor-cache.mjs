import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-monitor-'))
try{
  const dir=path.join(home,'.codex','sessions')
  fs.mkdirSync(dir,{recursive:true})
  const file=path.join(home,'Library/Application Support/NixiaPublic/session-scan-cache.json')
  const stamp=Date.now()-60000
  for(let i=0;i<3000;i++){
    const name=path.join(dir,'示例-'+String(i).padStart(5,'0')+'.jsonl')
    const payload={type:'token_count',info:{total_token_usage:{total_tokens:1}}}
    if(!i)payload.rate_limits={primary:{used_percent:11,window_minutes:300,resets_at:Date.now()/1000+600}}
    fs.writeFileSync(name,JSON.stringify({type:'event_msg',timestamp:new Date().toISOString(),payload})+'\n')
    fs.utimesSync(name,(stamp+i)/1000,(stamp+i)/1000)
  }
  const run=()=>JSON.parse(execFileSync(process.execPath,['--max-old-space-size=24','monitor.mjs','--once'],{env:{HOME:home},timeout:30000,encoding:'utf8'}))
  const start=performance.now()
  const first=run()
  console.log('3000 synthetic sessions, monitor cold ms',Math.round(performance.now()-start))
  assert.equal(first.history.at(-1),3000)
  assert.equal(first.left,89)
  const cache=JSON.parse(fs.readFileSync(file,'utf8'))
  assert(fs.statSync(file).size<480*1024)
  assert(Object.keys(cache.entries).length<3000)
  assert(cache.entries[path.join(dir,'示例-00000.jsonl')].quota)
  assert(cache.entries[path.join(dir,'示例-02999.jsonl')])
  assert.equal(run().history.at(-1),3000)
}finally{fs.rmSync(home,{recursive:true,force:true})}
