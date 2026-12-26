import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {spawn} from 'node:child_process'
import {createInterface} from 'node:readline'
import {once} from 'node:events'
const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-expiry-'))
let child
try{
  const dir=path.join(home,'Library/Application Support/NixiaPublic/runtime/catalog')
  fs.mkdirSync(dir,{recursive:true})
  const now=Date.now()
  fs.writeFileSync(path.join(dir,'codex.json'),JSON.stringify({updated:now/1000,models:['demo']}),{mode:0o600})
  const catalog=path.join(dir,'codex.json')
  const seconds=Math.floor(now/1000)
  fs.utimesSync(catalog,seconds,seconds)
  const clock=path.join(home,'clock.mjs'),stamp=path.join(home,'stamp')
  fs.writeFileSync(stamp,String(now))
  fs.writeFileSync(clock,"import fs from 'node:fs';Date.now=()=>Number(fs.readFileSync(process.env.STAMP,'utf8'))")
  child=spawn(process.execPath,['--import',clock,'monitor.mjs'],{env:{HOME:home,STAMP:stamp}})
  const rows=createInterface({input:child.stdout})[Symbol.asyncIterator]()
  const first=JSON.parse((await rows.next()).value)
  assert.equal(first.catalog.codex.stale,false)
  assert.equal(first.catalog.codex.models[0].id,'demo')
  fs.writeFileSync(catalog+'.new',JSON.stringify({updated:now/1000,models:['next']}),{mode:0o600})
  fs.utimesSync(catalog+'.new',seconds,seconds)
  fs.renameSync(catalog+'.new',catalog)
  child.stdin.write('sync\n')
  const replaced=JSON.parse((await rows.next()).value)
  assert.equal(replaced.catalog.codex.models[0].id,'next')
  fs.writeFileSync(stamp,String(now+601000))
  child.stdin.write('sync\n')
  const second=JSON.parse((await rows.next()).value)
  assert.equal(second.catalog.codex.stale,true)
  console.log('Long-lived monitor rechecks catalog expiry OK')
}finally{
  if(child && child.exitCode===null){
    const done=once(child,'close')
    child.stdin.end()
    await done
  }
  fs.rmSync(home,{recursive:true,force:true})
}
