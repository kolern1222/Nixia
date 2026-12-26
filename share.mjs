import {replaceCache} from './cache-file.mjs'
import path from 'node:path'
import os from 'node:os'
import fs from 'node:fs'
export const destination=path.join(os.homedir(),'Library/Application Support/NixiaPublic/shared-quota.json')
const valid=(n,top)=>Number.isSafeInteger(n)&&n>=0&&n<=top
export function validLimits(o){
  return valid(o?.codex,100)&&o.codex>=20&&valid(o.agy,100)&&valid(o.dsTokens,100000000)
}
let last
function unchanged(file,prior){
  const current=fs.lstatSync(file,{throwIfNoEntry:false})
  return current && ['dev','ino','size','mtimeMs','ctimeMs'].every(k=>current[k]===prior[k])
}
export function publishQuota(accounts,limits,file=destination){
  if(!validLimits(limits))return
  const {codex,agy,dsTokens}=limits
  const state={version:1,limits:{codex,agy,dsTokens}}
  for(const key of ['codex','gemini','ds']){
    const a=accounts[key]||{}
    const row=state[key]={stamp:a.stamp||0,failed:!!a.error}
    if(key==='ds'){
      if(typeof a.available==='boolean')row.available=a.available
      continue
    }
    for(const part of ['five','week']){
      const w=a[part]
      if(Number.isFinite(w?.value)&&w.value>=0&&w.value<=100)
        row[part]={value:w.value,until:w.until||0}
    }
  }
  const body=JSON.stringify(state)
  try{
    if(last?.body===body && last.file===file && unchanged(file,last.stat))return
    replaceCache(file,body)
    last={file,body,stat:fs.lstatSync(file)}
  }catch{
    /* 共享额度缓存不可写时不影响主面板正常工作 */
  }
}

// 仅当本机面板近期写入空心跳文件时，才允许触发常规限频额度读取。
export function panelVisible(now=Date.now()){
  try{
    const s=fs.lstatSync(path.join(path.dirname(destination),'brain-active'))
    return s.isFile()&&s.uid===process.getuid()&&s.size===0&&now>=s.mtimeMs&&now-s.mtimeMs<30000
  }catch{return false}
}
