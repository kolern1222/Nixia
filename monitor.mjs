import {createSessionScanner,day} from './session-scan.mjs'
import {sharedCatalog,updateCatalog,catalogExpired} from './catalog.mjs'
import {publishQuota,validLimits,panelVisible,destination} from './share.mjs'
let preferences
import {usageDSH,executable as dshExecutable} from './dsh.mjs'
import {createInterface} from 'node:readline'
import {Quotas,freshLocalQuota} from './quota.mjs'
import {usageToday} from './ds-usage.mjs'
import {keyStatus} from './deepseek.mjs'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import {DatabaseSync} from 'node:sqlite'
import {formatTokens} from './scripts/telemetry.mjs'

const home=os.homedir()
const defaultCodexHome=path.join(home,'.codex')
const base=process.env.CODEX_HOME||defaultCodexHome
const isDefaultCodexHome=path.resolve(base)===path.resolve(defaultCodexHome)
const scanCacheFile=path.join(path.dirname(destination),'session-scan-cache.json')
const catalogDir=path.join(home,'Library/Application Support/NixiaPublic/runtime/catalog')
const dshLedger=path.join(home,'.dsh','.dshw-usage.json')
const agySummaryDb=path.join(home,'.gemini/antigravity/conversation_summaries.db')
const dsUsageDb=path.join(path.dirname(destination),'deepseek-usage.sqlite')

const scanSessions=createSessionScanner(base,isDefaultCodexHome?scanCacheFile:null)
const limits=new Quotas(undefined,{serialize:true,guardMemory:true,gapMs:1500})
limits.hydrate()

// 冷启动保护：前 12 秒推迟后台重型 CLI 探测，避免与宿主启动叠加顶爆 8 GB 零 Swap 虚拟机。
const bootAt=Date.now()
const BOOT_GRACE_MS=12000
let deferredAutoTimer=null
let localQuota={}

function statSig(file){
  try{
    const st=fs.statSync(file)
    return [st.dev,st.ino,st.size,st.mtimeMs,st.ctimeMs].join(":")
  }catch{return 'missing'}
}

// 各外部数据源 mtime+size 记忆化，避免每轮无意义打开 SQLite 或重复 JSON.parse。
let agyCacheKey='', agyCacheRow=null
function agy(){
  const key=`${statSig(agySummaryDb)}|${statSig(agySummaryDb+'-wal')}`
  if(key!==agyCacheKey){
    let db
    try{
      db=new DatabaseSync(agySummaryDb,{readOnly:true})
      const row=db.prepare('SELECT status,last_modified_time FROM conversation_summaries ORDER BY last_modified_time DESC LIMIT 1').get()
      agyCacheRow=row?{status:String(row.status||''),lastModMs:Date.parse(row.last_modified_time)}:{missing:true}
      agyCacheKey=key
    }catch{
      agyCacheRow=null
      agyCacheKey=key==='missing|missing'?key:''
    }finally{db?.close()}
  }
  if(!agyCacheRow)return '未连接'
  if(agyCacheRow.missing)return '尚无记录'
  const st=agyCacheRow.status||''
  if(st.endsWith('_IDLE'))return '空闲'
  if(/WAIT/.test(st))return '等待操作'
  return /RUNNING|EXECUTING/.test(st)&&Number.isFinite(agyCacheRow.lastModMs)&&Date.now()-agyCacheRow.lastModMs<900000?'工作中':'状态待确认'
}

let dsCacheKey='', dsCacheVal=null
function cachedUsageToday(todayKey,now){
  const key=`${todayKey}|${statSig(dsUsageDb)}|${statSig(dsUsageDb+'-wal')}|${statSig(dsUsageDb+'.incomplete')}`
  if(dsCacheVal && !dsCacheVal.error && key===dsCacheKey)return dsCacheVal
  dsCacheVal=usageToday(new Date(now))
  dsCacheKey=key
  return dsCacheVal
}

let dshCacheKey='', dshCacheVal=null
function cachedUsageDSH(todayKey,now){
  const key=`${todayKey}|${statSig(dshLedger)}|${statSig(dshExecutable)}`
  if(dshCacheVal && key===dshCacheKey)return dshCacheVal
  let failed=false
  dshCacheVal=usageDSH(dshLedger,new Date(now),()=>{failed=true})
  dshCacheKey=failed?'':key
  return dshCacheVal
}

let catalogCacheKey='', catalogCacheVal={}
function cachedCatalog(){
  const key=`${statSig(path.join(catalogDir,'agy.json'))}|${statSig(path.join(catalogDir,'codex.json'))}|${statSig(path.join(catalogDir,'dsf.json'))}`
  const now=Date.now()
  if(key===catalogCacheKey && !Object.entries(catalogCacheVal).some(([kind,row])=>
    !row.stale && catalogExpired(kind,row.updated,now)))return catalogCacheVal
  catalogCacheVal=sharedCatalog()
  catalogCacheKey=key
  return catalogCacheVal
}

function snap(){
  const now=Date.now(), todayKey=day(now)
  const {active,latest,working,history}=scanSessions(now)
  localQuota={stamp:latest.stamp,quota:latest.quota}
  const accounts=limits.snapshot(latest,now)
  const {five,week}=accounts.codex
  const left=five.value,reset=five.reset,weekly=week.value,next=week.reset
  const sum=n=>formatTokens(history.slice(-n).reduce((x,y)=>x+y,0))
  publishQuota(accounts,preferences)
  return {accounts,catalog:cachedCatalog(),dsh:cachedUsageDSH(todayKey,now),dsToday:cachedUsageToday(todayKey,now),left,weekly,reset,next,working,stamp:accounts.codex.stamp||0,at:now,ctx:active.ctx??-1,hit:active.hit??-1,
    idle:now-(active.time||0)>480000,done:active.done||0,aborted:!!active.aborted,delta:formatTokens(active.delta||0),
    today:sum(1),week:sum(7),month:sum(30),history,agy:agy(),ds:keyStatus()}
}

function publish(){try{console.log(JSON.stringify(snap()))}catch{console.log('{}')}}

function refreshAuto(target='all'){
  const remain=BOOT_GRACE_MS-(Date.now()-bootAt)
  if(remain>0){
    if(!deferredAutoTimer){
      deferredAutoTimer=setTimeout(()=>{
        deferredAutoTimer=null
        refreshAuto(target)
      },remain+100)
      deferredAutoTimer.unref?.()
    }
    return
  }
  const localCodexFresh=freshLocalQuota(localQuota)
  for(const key of ['codex','ds','gemini']){
    if(key===target || target==='all'){
      void limits.refresh(key,false,publish,{localCodexFresh})
    }
  }
}

publish()
if(!process.argv.includes('--once')){
  const timer=setInterval(()=>{
    publish()
    if(preferences && panelVisible()){
      refreshAuto('all')
    }
  },8000)
  const commands=createInterface({input:process.stdin})
  commands.on('line',line=>{
    if(line.startsWith('limits ')){
      try{const o=JSON.parse(line.slice(7));if(validLimits(o)){preferences=o;publish()}}catch{}
      return
    }
    if(line==='models'){
      void updateCatalog('all',{guardMemory:true,gapMs:1500}).then(changed=>{
        if(changed){catalogCacheKey='';publish()}
      })
      return
    }
    if(line==='sync'){
      dsCacheKey=''
      publish()
      return
    }
    const [cmd,target]=line.split(' ')
    if(cmd==='auto'){refreshAuto(target||'all');return}
    if(cmd!=='refresh')return
    for(const key of ['codex','ds','gemini'])if(key===target||target==='all')void limits.refresh(key,true,publish)
  })
  commands.on('close',()=>{
    clearInterval(timer)
    if(deferredAutoTimer)clearTimeout(deferredAutoTimer)
    process.exit()
  })
  process.stdout.on('error',()=>process.exit())
}
