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
  const ledger=path.join(home,'.dsh','.dshw-usage.json')
  fs.mkdirSync(path.dirname(ledger))
  fs.writeFileSync(ledger,JSON.stringify({accounting:{active:'a',books:{a:{currency:'CNY'}}},lastBalance:12.5}))
  const start=`
    import fs from 'node:fs'
    const original=fs.readFileSync
    fs.readFileSync=function(file,...args){
      if(file===${JSON.stringify(ledger)}){
        fs.readFileSync=original
        throw Object.assign(new Error('transient ledger I/O failure'),{code:'EIO'})
      }
      return original.call(this,file,...args)
    }
    await import('./monitor.mjs')
  `
  child=spawn(process.execPath,['--input-type=module','-e',start],{env:{HOME:home},timeout:15000})
  const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]()
  const status=async()=>JSON.parse((await lines.next()).value)
  const first=await status()
  assert.equal(first.agy,'未连接')
  assert.equal(first.dsh.balance,undefined)
  db.exec('ROLLBACK')
  child.stdin.write('sync\n')
  const second=await status()
  assert.equal(second.agy,'空闲')
  assert.equal(second.dsh.balance,12.5)
  console.log('DSH ledger recovers from transient read failure without a file change')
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
