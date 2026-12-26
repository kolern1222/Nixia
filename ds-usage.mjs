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
  // 仅按本机自然日汇总 Token 计数，绝不落盘提问、回复、密钥或账户余额。
  if(!['chat','relay','recommend','brain'].includes(lane))return
  const input=integer(usage?.prompt_tokens),output=integer(usage?.completion_tokens)
  const total=integer(usage?.total_tokens)||input+output
  const file=statisticsFile()
  let db
  try {
    fs.mkdirSync(path.dirname(file),{recursive:true,mode:0o700})
    db=new DatabaseSync(file)
    fs.chmodSync(file,0o600)
    db.exec('PRAGMA busy_timeout=1500; CREATE TABLE IF NOT EXISTS usage(day TEXT, lane TEXT, calls INTEGER, input INTEGER, output INTEGER, total INTEGER, missing INTEGER, PRIMARY KEY(day,lane))')
    db.prepare(`INSERT INTO usage VALUES(?,?,1,?,?,?,?)
      ON CONFLICT(day,lane) DO UPDATE SET calls=calls+1,input=input+excluded.input,output=output+excluded.output,total=total+excluded.total,missing=missing+excluded.missing`)
      .run(dateKey(when),lane,input,output,total,total ? 0:1)
  } catch { /* 计数写入失败绝不能丢弃已计费的模型回复 */ }
  finally{db?.close()}
}
export function usageToday(when=new Date()){
  const file=statisticsFile()
  const totals={day:dateKey(when),calls:0,input:0,output:0,total:0,missing:0,chat:0,relay:0,recommend:0,brain:0}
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
