import assert from 'node:assert/strict'
import {spawn} from 'node:child_process'
import {once} from 'node:events'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import {createInterface} from 'node:readline'
import {executable} from '../dsh.mjs'

const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-install-'))
let child
try {
  const stub=path.join(home,'stub.mjs'),bin=path.join(home,'dsh')
  fs.writeFileSync(stub,"import fs from 'node:fs';for(const key of ['existsSync','statSync']){const orig=fs[key];fs[key]=(p,...args)=>orig(p===process.env.BIN?process.env.STUB:p,...args)}")
  child=spawn(process.execPath,['--import',stub,'monitor.mjs'],{env:{HOME:home,BIN:executable,STUB:bin},timeout:15000})
  const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]()
  const installed=async()=>JSON.parse((await lines.next()).value).dsh.installed
  assert.equal(await installed(),false)
  fs.writeFileSync(bin,'')
  child.stdin.write('sync\n')
  assert.equal(await installed(),true)
  fs.unlinkSync(bin)
  child.stdin.write('sync\n')
  assert.equal(await installed(),false)
  console.log('DSH installation changes detected without ledger changes')
} finally {
  if(child && child.exitCode===null && !child.signalCode){
    const closed=once(child,'close')
    child.stdin.end()
    await closed
  }
  fs.rmSync(home,{recursive:true,force:true})
}
