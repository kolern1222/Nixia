import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {spawn} from 'node:child_process'
import {once} from 'node:events'
import {setTimeout as sleep} from 'node:timers/promises'
import {DatabaseSync} from 'node:sqlite'

const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-reserve-'))
const stub=path.join(home,'local.mjs')
const mark=path.join(home,'requests')
const children=new Set()
function chat(hold=false){
  const p=spawn(process.execPath,['--import',stub,'ask.mjs','deepseek','off','chat','1'],{
    env:{HOME:home,HOLD:hold?'1':'0',MARK:mark}
  })
  children.add(p)
  let stdout=''
  p.stdout.on('data',b=>stdout+=b)
  p.stdin.end(JSON.stringify({text:'mock',history:[]}))
  return {p,result:once(p,'close').then(([code,signal])=>{
    children.delete(p)
    return {code,signal,stdout}
  })}
}
try{
  fs.mkdirSync(path.join(home,'.config/nixia'),{recursive:true})
  fs.writeFileSync(path.join(home,'.config/nixia/secrets.json'),JSON.stringify({dsf_api_key:'local-fixture'}),{mode:0o600})
  fs.writeFileSync(stub,`
    import fs from 'node:fs'
    global.fetch=async()=>{
      fs.appendFileSync(process.env.MARK,'x')
      if(process.env.HOLD==='1')await new Promise(r=>setTimeout(r,10000))
      return Response.json({choices:[{message:{content:'local'}}],usage:{total_tokens:3}})
    }
  `)
  const first=chat(true)
  for(let n=0;n<200&&!fs.existsSync(mark);n++)await sleep(15)
  assert(fs.existsSync(mark))
  const blocked=await chat().result
  assert.equal(blocked.code,3)
  assert.match(blocked.stdout,/未发送/)
  assert.equal(fs.readFileSync(mark,'utf8'),'x')
  first.p.kill('SIGKILL')
  assert.equal((await first.result).signal,'SIGKILL')
  assert.equal((await chat().result).stdout,'local')
  const db=new DatabaseSync(path.join(home,'Library/Application Support/NixiaPublic/deepseek-usage.sqlite'),{readOnly:true})
  try{
    assert.equal(db.prepare('SELECT sum(total) AS n FROM usage').get().n,3)
    assert.equal(db.prepare('SELECT count(*) AS n FROM pending_usage').get().n,0)
  }finally{db.close()}
  console.log('ask.mjs cross-process reservation, crash recovery and settlement OK')
}finally{
  for(const p of children)p.kill('SIGKILL')
  fs.rmSync(home,{recursive:true,force:true})
}
