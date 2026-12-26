import {replaceCache} from './cache-file.mjs'
import {sharedCatalog,updateCatalog,catalogExpired} from './catalog.mjs'
import {publishQuota,validLimits,panelVisible,destination} from './share.mjs'
let preferences
import {usageDSH} from './dsh.mjs'
import {createInterface} from 'node:readline'
import {Quotas} from './quota.mjs'
import {usageToday} from './ds-usage.mjs'
import {keyStatus} from './deepseek.mjs'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import {DatabaseSync} from 'node:sqlite'
import {formatTokens,listActiveSessionFiles,listArchivedSessionFiles} from './scripts/telemetry.mjs'

const home=os.homedir()
const defaultCodexHome=path.join(home,'.codex')
const base=process.env.CODEX_HOME||defaultCodexHome
const isDefaultCodexHome=path.resolve(base)===path.resolve(defaultCodexHome)
const scanCacheFile=path.join(path.dirname(destination),'session-scan-cache.json')
const catalogDir=path.join(home,'Library/Application Support/NixiaPublic/runtime/catalog')
const dshLedger=path.join(home,'.dsh','.dshw-usage.json')
const agySummaryDb=path.join(home,'.gemini/antigravity/conversation_summaries.db')
const dsUsageDb=path.join(path.dirname(destination),'deepseek-usage.sqlite')

const states=new Map()
const limits=new Quotas(undefined,{serialize:true,guardMemory:true,gapMs:1500})
limits.hydrate()

const readBuf=Buffer.allocUnsafe(64*1024)
const eventNeedle=Buffer.from('"event_msg"')
const headBuf=Buffer.allocUnsafe(200)
const pad2=n=>n<10?'0'+n:''+n
const day=ms=>{const d=new Date(ms);return `${d.getFullYear()}-${pad2(d.getMonth()+1)}-${pad2(d.getDate())}`}
const ARCHIVED_SCAN_MS=300000
let archivedFilesCache=[], lastArchivedScanAt=0

// 冷启动保护：前 12 秒推迟后台重型 CLI 探测，避免与宿主启动叠加顶爆 8 GB 零 Swap 虚拟机。
const bootAt=Date.now()
const BOOT_GRACE_MS=12000
let deferredAutoTimer=null
let lastLocalCodexStamp=0
let lastHasLocalCodexQuota=false
let cacheDirty=false

function statSig(file){
  try{
    const st=fs.statSync(file)
    return [st.dev,st.ino,st.size,st.mtimeMs,st.ctimeMs].join(":")
  }catch{return 'missing'}
}

// 磁盘扫描缓存：仅存储统计数值与官方额度字段，绝不落盘会话正文。
function loadScanCache(){
  if(!isDefaultCodexHome)return
  try{
    const st=fs.lstatSync(scanCacheFile)
    if(!st.isFile() || st.uid!==process.getuid() || (st.mode&0o022) || st.size>=512*1024)return
    const parsed=JSON.parse(fs.readFileSync(scanCacheFile,'utf8'))
    if(!parsed || parsed.version!==1 || !parsed.entries || typeof parsed.entries!=='object')return
    for(const [filePath,entry] of Object.entries(parsed.entries)){
      if(!entry || typeof entry!=='object' || !Number.isFinite(entry.size) || !Number.isFinite(entry.time))continue
      states.set(filePath,{
        identity:entry.identity,
        offset:Number(entry.offset)||0,
        size:entry.size,
        time:entry.time,
        total:Number(entry.total)||0,
        daily:entry.daily && typeof entry.daily==='object'?entry.daily:{},
        start:Number(entry.start)||0,
        done:Number(entry.done)||0,
        delta:Number(entry.delta)||0,
        working:!!entry.working,
        aborted:!!entry.aborted,
        begin:Number(entry.begin)||0,
        stamp:Number(entry.stamp)||0,
        quota:entry.quota && typeof entry.quota==='object'?entry.quota:undefined,
        hit:typeof entry.hit==='number'?entry.hit:null,
        ctx:typeof entry.ctx==='number'?entry.ctx:undefined
      })
    }
  }catch{}
}

function saveScanCache(){
  if(!isDefaultCodexHome || !cacheDirty)return
  cacheDirty=false
  const cutoffDay=day(Date.now()-130*86400000)
  let bestQuotaKey='', bestQuotaStamp=-1
  for(const [k,a] of states.entries()){
    if(a.quota && (a.stamp||0)>bestQuotaStamp){bestQuotaStamp=a.stamp||0;bestQuotaKey=k}
  }
  const prefix='{"version":1,"entries":{',suffix='}}'
  let bytes=Buffer.byteLength(prefix+suffix)
  const parts=[]
  const keys=[...states.keys()].sort((a,b)=>states.get(b).time-states.get(a).time)
  if(bestQuotaKey){
    keys.splice(keys.indexOf(bestQuotaKey),1)
    keys.unshift(bestQuotaKey)
  }
  for(const k of keys){
    const a=states.get(k)
    if(!Number.isFinite(a.size) || !Number.isFinite(a.time))continue
    const prunedDaily={}
    if(a.daily && typeof a.daily==='object'){
      for(const [dk,dv] of Object.entries(a.daily)){
        if(dk>=cutoffDay)prunedDaily[dk]=dv
      }
    }
    const entry={
      identity:a.identity,
      offset:a.offset||0,
      size:a.size,
      time:a.time,
      total:a.total||0,
      daily:prunedDaily,
      start:a.start||0,
      done:a.done||0,
      delta:a.delta||0,
      working:!!a.working,
      aborted:!!a.aborted,
      begin:a.begin||0,
      stamp:a.stamp||0,
      ...(k===bestQuotaKey && a.quota?{quota:a.quota}:{}),
      ...(typeof a.hit==='number'?{hit:a.hit}:{}),
      ...(typeof a.ctx==='number'?{ctx:a.ctx}:{})
    }
    const part=JSON.stringify(k)+':'+JSON.stringify(entry)
    const cost=Buffer.byteLength(part)+(parts.length?1:0)
    if(bytes+cost>=480*1024){
      if(k===bestQuotaKey)continue
      break
    }
    parts.push(part)
    bytes+=cost
  }
  const body=prefix+parts.join(',')+suffix
  try{replaceCache(scanCacheFile,body)}catch{cacheDirty=true}

}

loadScanCache()

function counter(value){
  if(typeof value==='string' && value.trim())value=Number(value)
  return Number.isSafeInteger(value) && value>=0?value:null
}

function processEventLine(raw,a,mtimeMs){
  let row;try{row=JSON.parse(raw)}catch{return}
  if(row.type!=='event_msg')return
  const p=row.payload||{}, t=Date.parse(row.timestamp)||mtimeMs
  if(p.type==='task_started'){a.start=a.total;a.working=true;a.begin=t}
  if(p.type==='task_complete'||p.type==='turn_aborted'){
    a.working=false;a.done=t;a.delta=Math.max(0,a.total-a.start);a.aborted=p.type==='turn_aborted'
  }
  if(p.type!=='token_count')return
  const r=p.rate_limits
  if((!r?.limit_id || r.limit_id==='codex') && (r?.primary||r?.secondary)){a.quota=r;a.stamp=t}
  const u=p.info?.total_token_usage
  if(u){
    const count=counter(u.total_tokens) ?? 0
    if(count>a.total){const key=day(t);a.daily[key]=(a.daily[key]||0)+count-a.total}
    a.total=Math.max(count,a.total)
    const input=counter(u.input_tokens),cached=counter(u.cached_input_tokens)
    a.hit=input && cached!=null?Math.min(100,Math.round(100*cached/input)):null
  }
  const window=counter(p.info?.model_context_window)
  const tokens=counter(p.info?.last_token_usage?.input_tokens)
  if(window && tokens!=null)a.ctx=Math.min(100,Math.round(1000*tokens/window)/10)
}

// 64 KB 流式字节状态机：命中磁盘缓存且 size/mtime 未变时 0 字节读取。
function ingest(f){
  let a=states.get(f.path)
  if(a?.identity!==f.identity)a=undefined
  if(a && a.size===f.size && a.time===f.mtimeMs)return a
  if(!a||a.size>f.size||(a.size===f.size&&a.time!==f.mtimeMs)){
    a={identity:f.identity,offset:0,total:0,daily:{},start:0,done:0,delta:0,working:false}
    states.set(f.path,a)
    cacheDirty=true
  }
  if(a.size===f.size)return a
  let fd
  try{
    fd=fs.openSync(f.path,'r')
    let filePos=a.offset
    let committedOffset=a.offset
    let state='head', headLen=0, kept=[], keptLen=0
    const finishLine=nextOffset=>{
      if(state==='keep' && keptLen>0){
        const raw=kept.length===1?kept[0].toString('utf8'):Buffer.concat(kept,keptLen).toString('utf8')
        processEventLine(raw,a,f.mtimeMs)
      }
      state='head'; headLen=0; kept=[]; keptLen=0
      committedOffset=nextOffset
    }
    while(filePos<f.size){
      const toRead=Math.min(readBuf.length,f.size-filePos)
      const n=fs.readSync(fd,readBuf,0,toRead,filePos)
      if(n<=0)break
      let pos=0
      while(pos<n){
        const nl=readBuf.indexOf(10,pos)
        const hasNl=nl>=0 && nl<n
        const end=hasNl?nl:n
        if(state==='skip'){
          if(hasNl)finishLine(filePos+nl+1)
          pos=hasNl?nl+1:n
          continue
        }
        if(state==='head'){
          const take=Math.min(end-pos,headBuf.length-headLen)
          readBuf.copy(headBuf,headLen,pos,pos+take)
          headLen+=take
          if(headBuf.subarray(0,headLen).indexOf(eventNeedle)>=0){
            state='keep'
            kept=[Buffer.from(headBuf.subarray(0,headLen))]
            keptLen=headLen
            const restStart=pos+take
            if(end>restStart){
              const more=Buffer.from(readBuf.subarray(restStart,end))
              kept.push(more); keptLen+=more.length
            }
          }else if(headLen>=headBuf.length || hasNl){
            state='skip'
          }
        }else if(state==='keep'){
          if(keptLen+(end-pos)>262144){state='skip';kept=[];keptLen=0}
          else if(end>pos){
            const part=Buffer.from(readBuf.subarray(pos,end))
            kept.push(part); keptLen+=part.length
          }
        }
        if(hasNl){finishLine(filePos+nl+1);pos=nl+1}
        else{pos=n}
      }
      filePos+=n
    }
    a.offset=committedOffset
    if(filePos>=f.size){a.size=f.size;a.time=f.mtimeMs}
    cacheDirty=true
  }finally{if(fd!==undefined)fs.closeSync(fd)}
  return a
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
      agyCacheKey=key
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
function cachedUsageToday(todayKey){
  const key=`${todayKey}|${statSig(dsUsageDb)}|${statSig(dsUsageDb+'-wal')}|${statSig(dsUsageDb+'.incomplete')}`
  if(dsCacheVal && !dsCacheVal.error && key===dsCacheKey)return dsCacheVal
  dsCacheVal=usageToday()
  dsCacheKey=key
  return dsCacheVal
}

let dshCacheKey='', dshCacheVal=null
function cachedUsageDSH(todayKey){
  const key=`${todayKey}|${statSig(dshLedger)}`
  if(dshCacheVal && key===dshCacheKey)return dshCacheVal
  dshCacheVal=usageDSH()
  dshCacheKey=key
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
  const activeFiles=listActiveSessionFiles(base)
  if(lastArchivedScanAt===0 || now-lastArchivedScanAt>=ARCHIVED_SCAN_MS){
    archivedFilesCache=listArchivedSessionFiles(base)
    lastArchivedScanAt=now
  }
  const files=[...activeFiles,...archivedFilesCache].sort((a,b)=>b.mtimeMs-a.mtimeMs)
  let active={},latest={},totals={},working=0
  const keep=new Set(files.map(f=>f.path))
  for(const k of states.keys()){
    if(!keep.has(k)){states.delete(k);cacheDirty=true}
  }
  for(const f of files){
    let a;try{a=ingest(f)}catch{continue}
    if(!f.path.includes('/archived_sessions/')){
      if(!active.time)active=a
      if(a.working&&now-f.mtimeMs<120000)working++
    }
    if((a.stamp||0)>(latest.stamp||0)) latest=a
    for(const [k,v] of Object.entries(a.daily))totals[k]=(totals[k]||0)+v
  }
  saveScanCache()
  lastLocalCodexStamp=latest.stamp||0
  lastHasLocalCodexQuota=!!latest.quota
  const history=Array.from({length:126},(_,i)=>{const date=new Date();date.setDate(date.getDate()-125+i);return totals[day(date)]||0})
  const accounts=limits.snapshot(latest,now)
  const {five,week}=accounts.codex
  const left=five.value,reset=five.reset,weekly=week.value,next=week.reset
  const sum=n=>formatTokens(history.slice(-n).reduce((x,y)=>x+y,0))
  publishQuota(accounts,preferences)
  return {accounts,catalog:cachedCatalog(),dsh:cachedUsageDSH(todayKey),dsToday:cachedUsageToday(todayKey),left,weekly,reset,next,working,stamp:accounts.codex.stamp||0,at:now,ctx:active.ctx??-1,hit:active.hit??-1,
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
  const localCodexFresh=lastHasLocalCodexQuota && (Date.now()-lastLocalCodexStamp<900000)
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
