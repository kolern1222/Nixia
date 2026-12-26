import {execFile,execFileSync} from 'node:child_process'
import {promisify} from 'node:util'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {connect} from './connections.mjs'
import {getBalance} from './deepseek.mjs'
import {destination} from './share.mjs'
import {formatCountdown} from './scripts/telemetry.mjs'

const execute=promisify(execFile)
const home=os.homedir()
const agy=['/opt/homebrew/bin/agy',path.join(home,'.local/bin/agy'),path.join(home,'.gemini/config/plugins/gemini-brain/runtime/bin/agy')].find(p=>fs.existsSync(p))
const missing=()=>({value:-1,until:0,reset:'暂无记录'})

// 系统空闲内存比例缓存（3 秒），避免高频派生 memory_pressure 子进程。
let memCache={at:0,freePct:100}
export function readMemoryFreePct(){
  if(process.platform!=='darwin' || !fs.existsSync('/usr/bin/memory_pressure'))return 100
  const now=Date.now()
  if(now-memCache.at<3000)return memCache.freePct
  try{
    const out=execFileSync('/usr/bin/memory_pressure',['-Q'],{encoding:'utf8',timeout:1200,stdio:['ignore','pipe','ignore']})
    const m=String(out).match(/(\d+)\s*%\s*$/)
    const freePct=m?Number(m[1]):100
    memCache={at:now,freePct:Number.isFinite(freePct)?freePct:100}
  }catch{
    memCache={at:now,freePct:100}
  }
  return memCache.freePct
}

export function memoryPressureCheck(manual=false,customReader=readMemoryFreePct){
  const freePct=customReader()
  const floor=manual?22:35
  if(Number.isFinite(freePct) && freePct<floor){
    return {
      ok:false,
      freePct,
      reason:manual?'系统内存紧张，暂缓刷新以防卡顿':'系统内存紧张，已暂缓后台刷新'
    }
  }
  return {ok:true,freePct}
}

// 全局重型子进程串行队列：确保 agy usage / agy models / codex app-server / catalog.py 任意时刻最多运行 1 个。
let heavyChain=Promise.resolve()
export function runSerializedHeavy(fn,options={}){
  const {manual=false,gapMs=0,guardMemory=false,checkMemory}=options
  const task=heavyChain.then(async()=>{
    if(guardMemory){
      const check=memoryPressureCheck(manual,checkMemory)
      if(!check.ok)return {skipped:true,error:check.reason}
    }
    try{
      return await fn()
    }finally{
      if(gapMs>0)await new Promise(r=>setTimeout(r,gapMs))
    }
  })
  heavyChain=task.then(()=>undefined,()=>undefined)
  return task
}

function windowValue(percent,reset){
  if(!Number.isFinite(percent)||percent<0||percent>100)return missing()
  const until=Number.isFinite(reset)?reset:0
  return {value:Math.floor(percent*10+1e-7)/10,until,reset:''}
}
function readWindow(item,now){
  if(!item || item.value<0)return missing()
  if(!item.until)return {...item,reset:item.value===100?'未开始计时':'重置时间未知'}
  if(item.until<=now)return {value:-1,until:item.until,reset:'待刷新'}
  return {...item,reset:formatCountdown(item.until,now)+' 后重置'}
}
export function parseCodex(raw){
  const r=raw?.rateLimitsByLimitId?.codex ?? raw?.rateLimits ?? raw
  const normalized={}
  for(const [key,entry] of [['five',r?.primary],['week',r?.secondary]]){
    const duration=entry?.windowDurationMins??entry?.window_minutes
    const slot=duration===300?'five':duration===10080?'week':duration==null?key:null
    const used=entry?.usedPercent??entry?.used_percent
    const reset=entry?.resetsAt??entry?.resets_at
    if(!slot||typeof used!=='number')continue
    normalized[slot]=windowValue(100-used,reset>1e12?reset:reset*1000)
  }
  return normalized
}
export function parseAGY(raw){
  const groups=raw?.command?.data?.groups
  const group=groups?.find(g=>/gemini/i.test(g.name))
  const normalized={}
  for(const entry of group?.buckets??[]){
    const slot=entry.window==='5h'?'five':entry.window==='weekly'?'week':null
    if(!slot||typeof entry.remaining_fraction!=='number')continue
    normalized[slot]=windowValue(100*entry.remaining_fraction,Date.parse(entry.reset_time))
  }
  return normalized
}
function valid(data,now=Date.now()){
  return [data?.five,data?.week].some(w=>w?.value>=0 && (!w.until || w.until>now))
}
export function freshLocalQuota(local,now=Date.now()){
  const age=now-local?.stamp
  return age>=0 && age<900000 && valid(parseCodex(local?.quota),now)
}
export async function queryCodex(){
  const c=connect('codex')
  try{
    await c.rpc('initialize',{clientInfo:{name:'nixia',version:'4.9.9'}},9000)
    c.send({method:'initialized'})
    return parseCodex(await c.rpc('account/rateLimits/read',{},11000))
  }finally{await c.close()}
}
export async function queryAGY(){
  if(!agy)return {error:'未找到 AGY 命令行'}
  // 使用 --no-server 避免拉起或残留后台共享 CLI server 占用额外内存。
  const {stdout}=await execute(agy,['--no-server','usage','--json'],{
    cwd:os.tmpdir(),timeout:30000,maxBuffer:512*1024,
    env:{HOME:home,PATH:'/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin',LANG:'en_US.UTF-8',TMPDIR:os.tmpdir()}
  })
  return parseAGY(JSON.parse(stdout))
}

function validCachedWindow(w){
  return w && Number.isFinite(w.value) && w.value>=0 && w.value<=100
    ? {value:w.value,until:Number.isFinite(w.until)?w.until:0,reset:''}
    : undefined
}

export class Quotas {
  constructor(readers={codex:queryCodex,gemini:queryAGY,ds:getBalance},options={}){
    this.readers=readers
    this.options=options
    this.records={}
    this.attempts={}
  }
  // 从磁盘 shared-quota.json 水合已有新鲜额度，避免重启瞬间立即重跑重型 CLI。
  hydrate(file=destination,now=Date.now()){
    try{
      const st=fs.lstatSync(file)
      if(!st.isFile() || st.uid!==process.getuid() || (st.mode&0o022) || st.size>=8192)return false
      const data=JSON.parse(fs.readFileSync(file,'utf8'))
      if(!data || data.version!==1)return false
      let loaded=false
      for(const key of ['codex','gemini']){
        const entry=data[key]
        if(!entry || entry.failed || !Number.isFinite(entry.stamp) || entry.stamp<=0 || now<entry.stamp)continue
        if(now-entry.stamp>=6*3600*1000)continue
        const five=validCachedWindow(entry.five)
        const week=validCachedWindow(entry.week)
        if(!valid({five,week},now))continue
        this.records[key]={...(five?{five}:{}),...(week?{week}:{}),stamp:entry.stamp}
        if(now-entry.stamp<300000)this.attempts[key]=entry.stamp
        loaded=true
      }
      // shared-quota.json deliberately omits DeepSeek balances across processes,
      // so do not cool down `ds` on restart; let its lightweight HTTPS balance fetch run.
      return loaded
    }catch{return false}
  }
  async refresh(key,manual,changed,ctx={}){
    const prev=this.records[key]??{}
    const now=Date.now()
    if(!Object.hasOwn(this.readers,key)||prev.loading || now-(this.attempts[key]??0)<(manual?10000:300000))return
    // 本地 Codex 会话日志 15 分钟内已有有效额度时，后台自动刷新不再拉起 109 MiB 的 codex app-server。
    if(key==='codex' && !manual && ctx?.localCodexFresh)return
    this.attempts[key]=now
    this.records[key]={...prev,loading:true}
    changed()
    try{
      const isHeavy=key==='codex' || key==='gemini'
      const data=this.options.serialize && isHeavy
        ? await runSerializedHeavy(()=>this.readers[key](),{
            manual:!!manual,
            guardMemory:!!this.options.guardMemory,
            gapMs:this.options.gapMs||0,
            checkMemory:this.options.checkMemory
          })
        : await this.readers[key]()
      if(data?.skipped){
        if(!manual){
          this.records[key]={...prev}
          this.attempts[key]=now-240000
        }else{
          this.records[key]={...prev,error:data.error||'系统内存紧张，暂缓刷新以防卡顿'}
        }
        changed()
        return
      }
      if(data?.error || (key==='ds'?!data?.balances?.length:!valid(data))){
        this.records[key]={...prev,error:data?.error||'未返回额度'}
      }else this.records[key]={...data,stamp:Date.now()}
    }catch(e){
      this.records[key]={...prev,error:e.killed?'查询超时':'查询失败，请检查登录或网络'}
    }
    changed()
  }
  snapshot(local={},now=Date.now()){
    const c=this.records.codex??{}
    const log=parseCodex(local.quota)
    const useLog=valid(log,now) && (local.stamp||0)>(c.stamp||0)
    const codex=useLog?{...log,stamp:local.stamp,loading:c.loading,error:c.error,source:'会话'}:{...c,source:'账户'}
    const view=o=>({...o,five:readWindow(o.five,now),week:readWindow(o.week,now)})
    return {codex:view(codex),gemini:view(this.records.gemini??{}),ds:this.records.ds??{}}
  }
}
