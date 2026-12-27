import {DatabaseSync} from 'node:sqlite'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'

export function statisticsFile(){
  return path.join(os.homedir(),'Library','Application Support','NixiaPublic','deepseek-usage.sqlite')
}
function integer(n){return Number.isSafeInteger(n)&&n>=0?n:0}
const dateKey=when=>when.toLocaleDateString('sv-SE')
export function recordUsage(usage,lane,when=new Date()){
  return storeUsage(usage,lane,when)
}

function storeUsage(usage,lane,when,removePending){
  // 仅按本机自然日汇总 Token 计数，绝不落盘提问、回复、密钥或账户余额。
  if(!['chat','relay','recommend','brain'].includes(lane))return
  const input=integer(usage?.prompt_tokens),output=integer(usage?.completion_tokens)
  const total=integer(usage?.total_tokens)||input+output
  const file=statisticsFile()
  let db
  try {
    db=openLedger()
    if(removePending)db.exec('BEGIN IMMEDIATE')
    db.prepare(`INSERT INTO usage VALUES(?,?,1,?,?,?,?)
      ON CONFLICT(day,lane) DO UPDATE SET calls=calls+1,input=input+excluded.input,output=output+excluded.output,total=total+excluded.total,missing=missing+excluded.missing`)
      .run(dateKey(when),lane,input,output,total,total ? 0:1)
    if(removePending){
      removePending(db)
      db.exec('COMMIT')
    }
    return true
  } catch {
    try{fs.writeFileSync(file+'.incomplete',dateKey(when),{mode:0o600})}catch{}
    return false
  }
  finally{db?.close()}
}
export function usageToday(when=new Date()){
  const file=statisticsFile()
  const totals={day:dateKey(when),calls:0,input:0,output:0,total:0,missing:0,chat:0,relay:0,recommend:0,brain:0}
  try{
    if(fs.readFileSync(file+'.incomplete','utf8')===totals.day)totals.writeFailed=true
  }catch{}
  if(!fs.existsSync(file))return totals
  let db
  try{
    db=new DatabaseSync(file,{readOnly:true})
    db.exec('PRAGMA busy_timeout=1500')
    for(const row of db.prepare('SELECT * FROM usage WHERE day=?').all(totals.day)){
      for(const key of ['calls','input','output','total','missing'])totals[key]+=integer(row[key])
      if(['chat','relay','recommend','brain'].includes(row.lane))totals[row.lane]=integer(row.calls)
    }
    return totals
  }catch{return {error:true}}
  finally{db?.close()}
}

function openLedger(){
    const file=statisticsFile()
    fs.mkdirSync(path.dirname(file),{recursive:true,mode:0o700})
    const db=new DatabaseSync(file)
    try {
    fs.chmodSync(file,0o600)
    db.exec('PRAGMA busy_timeout=1500; CREATE TABLE IF NOT EXISTS usage(day TEXT, lane TEXT, calls INTEGER, input INTEGER, output INTEGER, total INTEGER, missing INTEGER, PRIMARY KEY(day,lane))')
    return db
    }catch(error){db.close();throw error}
}

// Only retry releases explicitly requested by this process. Another request
// can still own a live reservation with the same PID.
const deferredReleases=new Map()
function retryReleases(db,file){
  for(const [remove,ledger] of deferredReleases){
    if(ledger!==file)continue
    try{
      remove(db)
      deferredReleases.delete(remove)
    }catch{break}
  }
}

// Write transactions never span network I/O. Only the existing daily guard
// uses provisional amounts. They are excluded from the displayed totals.
export function reserveUsage(daily,estimate){
  const file=statisticsFile(),day=dateKey(new Date())
  let db
  try{
    db=openLedger()
    retryReleases(db,file)
    db.exec('BEGIN IMMEDIATE')
    db.exec('CREATE TABLE IF NOT EXISTS pending_usage(id INTEGER PRIMARY KEY AUTOINCREMENT,day TEXT,pid INTEGER,amount INTEGER)')
    db.prepare('DELETE FROM pending_usage WHERE day<>?').run(day)
    let pending=0
    for(const row of db.prepare('SELECT * FROM pending_usage').all()){
      try{process.kill(row.pid,0)}catch(e){
        if(e.code==='ESRCH'){
          db.prepare('DELETE FROM pending_usage WHERE id=?').run(row.id)
          continue
        }
      }
      pending+=row.amount
    }
    const spent=db.prepare('SELECT COALESCE(SUM(total),0) AS n FROM usage WHERE day=?').get(day).n
    if(spent+pending>=daily){
      db.exec('COMMIT')
      return {error:pending?'有进行中的请求占用今日 DeepSeek Token 保护线，请稍后重试，未发送请求。':'已达到妮夏今日 DeepSeek Token 保护线，未发送请求。'}
    }
    const id=db.prepare('INSERT INTO pending_usage(day,pid,amount) VALUES(?,?,?)').run(day,process.pid,estimate).lastInsertRowid
    db.exec('COMMIT')
    let settled=false
    const removePending=connection=>connection.prepare('DELETE FROM pending_usage WHERE id=? AND pid=? AND day=?').run(id,process.pid,day)
    return {
      settle(usage,lane){
        if(!settled)settled=storeUsage(usage,lane,new Date(),removePending)===true
      },
      release(){
        if(settled)return
        let connection
        try{
          connection=new DatabaseSync(file)
          connection.exec('PRAGMA busy_timeout=1500')
          removePending(connection)
          settled=true
        }catch{
          deferredReleases.set(removePending,file)
          settled=true
        }
        finally{connection?.close()}
      }
    }
  }catch{return {error:'暂时读不到本机 Token 统计，未发送请求。'}}
  finally{db?.close()}
}
