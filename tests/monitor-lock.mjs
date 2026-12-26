import assert from 'node:assert/strict'
import {DatabaseSync} from 'node:sqlite'
import {spawn} from 'node:child_process'
import {once} from 'node:events'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import {createInterface} from 'node:readline'

const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-db-lock-'))
const dir=path.join(home,'.gemini/antigravity')
fs.mkdirSync(dir,{recursive:true})
const db=new DatabaseSync(path.join(dir,'conversation_summaries.db'))
let child
try {
  db.exec("CREATE TABLE conversation_summaries(status TEXT,last_modified_time TEXT); INSERT INTO conversation_summaries VALUES('TASK_IDLE','2026-01-01'); BEGIN EXCLUSIVE")
  child=spawn(process.execPath,['monitor.mjs'],{env:{HOME:home},timeout:15000})
  const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]()
  const status=async()=>JSON.parse((await lines.next()).value).agy
  assert.equal(await status(),'未连接')
  db.exec('ROLLBACK')
  child.stdin.write('sync\n')
  assert.equal(await status(),'空闲')
  console.log('AGY database recovers from transient SQLite lock')
} finally {
  db.close()
  if(child && child.exitCode===null && !child.signalCode){
    const closed=once(child,'close')
    child.stdin.end()
    await closed
  }
  fs.rmSync(home,{recursive:true,force:true})
}
