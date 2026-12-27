import {replaceCache} from './cache-file.mjs'
import fs from 'node:fs'
import {isCodexRateSample,listActiveSessionFiles,listArchivedSessionFiles} from './scripts/telemetry.mjs'

const pad2=n=>n<10?'0'+n:''+n
export const day=ms=>{const d=new Date(ms);return `${d.getFullYear()}-${pad2(d.getMonth()+1)}-${pad2(d.getDate())}`}
const ARCHIVED_SCAN_MS=300000

export function createSessionScanner(base,scanCacheFile){
  const states=new Map()
  const readBuf=Buffer.allocUnsafe(64*1024)
  const eventNeedle=Buffer.from('"event_msg"')
  const lineBuf=Buffer.allocUnsafe(262144)
  let archivedFilesCache=[], lastArchivedScanAt=0
  let previousActivePaths=new Map(), archivedIdentities=new Set()

  let cacheDirty=false
  const localZone=()=>Intl.DateTimeFormat().resolvedOptions().timeZone
  let scanZone=localZone()

  // 磁盘扫描缓存：仅存储统计数值与官方额度字段，绝不落盘会话正文。
  function loadScanCache(){
    if(!scanCacheFile)return
    try{
      const st=fs.lstatSync(scanCacheFile)
      if(!st.isFile() || st.uid!==process.getuid() || (st.mode&0o022) || st.size>=512*1024)return
      const parsed=JSON.parse(fs.readFileSync(scanCacheFile,'utf8'))
      if(!parsed || parsed.version!==4 || parsed.zone!==scanZone || !parsed.entries || typeof parsed.entries!=='object')return
      for(const [filePath,entry] of Object.entries(parsed.entries)){
        if(!entry || !Number.isFinite(entry.time) || (entry.stamp && !entry.quota) ||
           ![entry.size,entry.offset,entry.total,entry.input,entry.output,entry.start,entry.delta].every(n=>Number.isSafeInteger(n)&&n>=0) ||
           entry.offset>entry.size || !entry.daily || typeof entry.daily!=='object' || Array.isArray(entry.daily) ||
           !Object.entries(entry.daily).every(([key,n])=>/^\d{4}-\d{2}-\d{2}$/.test(key)&&Number.isSafeInteger(n)&&n>=0))continue
        states.set(filePath,{
          identity:entry.identity,
          offset:entry.offset,
          size:entry.offset<entry.size && !entry.tailChecked ? entry.offset:entry.size,
          time:entry.time,
          ctime:entry.ctime,
          total:entry.total,
          input:entry.input,
          output:entry.output,
          daily:entry.daily,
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

  // Ingest replaces a state on every successful update. Unchanged entries can
  // reuse their JSON until the daily cutoff changes. Retain only sizes for overflow.
  let encoded=new WeakMap(),encodedDay
  function encodeEntry(k,a,cutoffDay){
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
      ...(a.offset<a.size?{tailChecked:true}:{}),
      time:a.time,
      ctime:a.ctime,
      total:a.total||0,
      input:a.input||0,
      output:a.output||0,
      daily:prunedDaily,
      start:a.start||0,
      done:a.done||0,
      delta:a.delta||0,
      working:!!a.working,
      aborted:!!a.aborted,
      begin:a.begin||0,
      stamp:a.stamp||0,
      ...(a.quota?{quota:a.quota}:{}),
      ...(typeof a.hit==='number'?{hit:a.hit}:{}),
      ...(typeof a.ctx==='number'?{ctx:a.ctx}:{})
    }
    return JSON.stringify(k)+':'+JSON.stringify(entry)
  }

  function saveScanCache(now){
    if(!scanCacheFile || !cacheDirty)return
    cacheDirty=false
    const cutoff=new Date(now)
    cutoff.setDate(cutoff.getDate()-130)
    const cutoffDay=day(cutoff)
    if(encodedDay!==cutoffDay){
      encodedDay=cutoffDay
      encoded=new WeakMap()
    }
    let bestQuotaKey='', bestQuotaStamp=-1
    for(const [k,a] of states.entries()){
      if(a.quota && (a.stamp||0)>bestQuotaStamp){bestQuotaStamp=a.stamp||0;bestQuotaKey=k}
    }
    const prefix='{"version":4,"zone":'+JSON.stringify(scanZone)+',"entries":{',suffix='}}'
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
      const prior=encoded.get(a)
      const separator=parts.length?1:0
      if(prior && bytes+prior.size+separator>=480*1024){
        if(prior.part)encoded.set(a,{size:prior.size})
        continue
      }
      const part=prior?.part??encodeEntry(k,a,cutoffDay)
      const size=prior?.size??Buffer.byteLength(part)
      if(bytes+size+separator>=480*1024){
        encoded.set(a,{size})
        continue
      }
      if(!prior?.part)encoded.set(a,{size,part})
      parts.push(part)
      bytes+=size+separator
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
    if(p.type!=='token_count')return true
    const r=p.rate_limits
    if(t>=(a.stamp||0) && isCodexRateSample(r)){a.quota=r;a.stamp=t}
    const u=p.info?.total_token_usage
    if(u){
      a.input=Math.max(a.input||0,counter(u.input_tokens)??0)
      a.output=Math.max(a.output||0,counter(u.output_tokens)??0)
      const count=counter(u.total_tokens ?? (a.input+a.output)) ?? 0
      if(count>a.total){const key=day(t);a.daily[key]=(a.daily[key]||0)+count-a.total}
      a.total=Math.max(count,a.total)
      const input=counter(u.input_tokens),cached=counter(u.cached_input_tokens)
      a.hit=input && cached!=null?Math.min(100,Math.round(100*cached/input)):null
    }
    const window=counter(p.info?.model_context_window)
    const tokens=counter(p.info?.last_token_usage?.input_tokens)
    if(window && tokens!=null)a.ctx=Math.min(100,Math.round(1000*tokens/window)/10)
    return true
  }

  // 64 KB 流式字节状态机：命中磁盘缓存且 size/mtime 未变时 0 字节读取。
  function ingest(f){
    let a=states.get(f.path)
    if(a?.identity!==f.identity)a=undefined
    if(a && a.size===f.size && a.time===f.mtimeMs && a.ctime===f.ctimeMs)return a
    if(!a || a.size>=f.size){
      a={identity:f.identity,offset:0,total:0,daily:{},start:0,done:0,delta:0,working:false}
    }else{
      // Keep counters and the committed byte offset together across failed reads.
      a={...a,daily:{...a.daily}}
    }
    let fd
    try{
      fd=fs.openSync(f.path,'r')
      let filePos=a.offset
      let committedOffset=a.offset
      let length=0
      const consume=bytes=>{
        if(bytes.includes(eventNeedle))return processEventLine(bytes.toString('utf8'),a,f.mtimeMs)
      }
      while(filePos<f.size){
        const toRead=Math.min(readBuf.length,f.size-filePos)
        const n=fs.readSync(fd,readBuf,0,toRead,filePos)
        if(n<=0)throw new Error("Session shortened during scan")
        const chunk=readBuf.subarray(0,n)
        let pos=0
        while(pos<n){
          const nl=chunk.indexOf(10,pos)
          const end=nl<0?n:nl
          const size=length+end-pos
          if(size<=lineBuf.length){
            if(length===0 && nl>=0)consume(chunk.subarray(pos,end))
            else{
              chunk.copy(lineBuf,length,pos,end)
              if(nl>=0)consume(lineBuf.subarray(0,size))
            }
          }
          if(nl<0){length=size;break}
          length=0
          pos=nl+1
          committedOffset=filePos+pos
        }
        filePos+=n
      }
      // JSONL permits a final record without LF. A partial JSON value must
      // remain pending so an append can finish it on the next scan.
      if(length && length<=lineBuf.length && consume(lineBuf.subarray(0,length))){
        committedOffset=filePos
      }
      a.offset=committedOffset
      a.size=f.size
      a.time=f.mtimeMs
      a.ctime=f.ctimeMs
    }finally{if(fd!==undefined)fs.closeSync(fd)}
    states.set(f.path,a)
    cacheDirty=true
    return a
  }

  return function scanSessions(now=Date.now()){
    const zone=localZone()
    if(zone!==scanZone){
      states.clear()
      scanZone=zone
      cacheDirty=true
    }
    const activeFiles=listActiveSessionFiles(base)
    const activePaths=new Map(activeFiles.map(f=>[f.path,f.identity]))
    const restored=activeFiles.some(f=>previousActivePaths.get(f.path)!==f.identity && archivedIdentities.has(f.identity))
    let removed=false
    for(const [file,identity] of previousActivePaths){
      if(activePaths.get(file)!==identity){removed=true;break}
    }
    previousActivePaths=activePaths
    if(removed || restored || lastArchivedScanAt===0 || now-lastArchivedScanAt>=ARCHIVED_SCAN_MS){
      archivedFilesCache=listArchivedSessionFiles(base)
      archivedIdentities=new Set(archivedFilesCache.map(f=>f.identity))
      lastArchivedScanAt=now
    }
    const files=[...activeFiles,...archivedFilesCache].sort((a,b)=>b.mtimeMs-a.mtimeMs)
    let active={},latest={},totals={},working=0
    const keep=new Set(files.map(f=>f.path))
    for(const k of states.keys()){
      if(!keep.has(k)){states.delete(k);cacheDirty=true}
    }
    for(const f of files){
      let a
      try{a=ingest(f)}catch{
        // A failed append still has a committed prefix. Never reuse a replaced file.
        a=states.get(f.path)
        if(!a || a.identity!==f.identity || a.size>=f.size)continue
      }
      if(activePaths.has(f.path)){
        if(!active.time)active=a
        if(a.working&&now-a.time<120000)working++
      }
      if((a.stamp||0)>(latest.stamp||0)) latest=a
      for(const [k,v] of Object.entries(a.daily))totals[k]=(totals[k]||0)+v
    }
    saveScanCache(now)
    const history=Array.from({length:126},(_,i)=>{const date=new Date(now);date.setDate(date.getDate()-125+i);return totals[day(date)]||0})
    return {active,latest,working,history}
  }
}
