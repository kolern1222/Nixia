import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'

const brain=path.join(os.homedir(),'Library/Application Support/NixiaPublic')
const sources={codex:'codex',acp:'agy',deepseek:'dsf'}
const id=/^[A-Za-z0-9][A-Za-z0-9_.:/+-]{0,119}$/
export const flash={id:'deepseek-flash',name:'DeepSeek Flash',levels:['off','low','high','max']}
const levels=['low','medium','high','xhigh','max']

export function normalize(kind,data){
  const rows=new Map()
  for(const key of (Array.isArray(data?.models)?data.models:[]).slice(0,500)){
    if(typeof key!=='string'||(kind==='deepseek' && key!==flash.id))continue
    if(kind==='acp'){
      const parts=/^(Gemini (?:[0-9.]+ )?(Neon|Helium)) \((Low|Medium|High|XHigh|Max)\)$/i.exec(key)
      const slug=data.nativeIds?.[key]
      if(!parts||typeof slug!=='string'||!/^gemini-(?:\d+(?:\.\d+)?-)?[a-z]+$/i.test(slug)||!slug.endsWith('-'+parts[2].toLowerCase()))continue
      if(!rows.has(slug))rows.set(slug,{id:slug,name:parts[1],levels:[]})
      rows.get(slug).levels.push(parts[3].toLowerCase())
    }else if(id.test(key)){
      const ds=kind==='deepseek'
      const supported=ds?(['deepseek-flash','deepseek-v4-pro'].includes(key)?flash.levels:[]):levels
      const options=Array.isArray(data.levels?.[key])?data.levels[key]:(ds?supported:[])
      const name=ds&&key===flash.id?flash.name:ds&&key==='deepseek-v4-pro'?'DeepSeek V4 Pro':key
      rows.set(key,{id:key,name,levels:supported.filter(x=>options.includes(x))})
    }
  }
  if(kind==='acp')for(const row of rows.values())row.levels=levels.filter(x=>row.levels.includes(x))
  return [...rows.values()]
}

export function sharedModels(kind,dir=path.join(brain,'runtime/catalog')){
  try{
    const file=path.join(dir,sources[kind]+'.json'),s=fs.lstatSync(file)
    if(!s.isFile()||s.uid!==process.getuid()||s.size>512*1024||s.mode&0o022)return
    const data=JSON.parse(fs.readFileSync(file,'utf8'))
    const models=normalize(kind,data)
    if(!models.length)return
    const updated=Number(data.updated)||0
    return {models,updated,stale:!!data.stale||Date.now()/1000-updated>(kind==='codex'?600:22200)}
  }catch{}
}

export function sharedCatalog(dir=path.join(brain,'runtime/catalog')){
  return Object.fromEntries(Object.keys(sources).map(k=>[k,sharedModels(k,dir)]).filter(([,v])=>v))
}

// 直接在 Node 内读取 Codex 本地 models_cache.json 刷新 codex.json，避免为此拉起 python3 子进程。
export function refreshCodexFromLocalCache(
  cacheDir=path.join(brain,'runtime/catalog'),
  sourceFile=path.join(os.homedir(),'.codex/models_cache.json')
){
  try{
    const st=fs.lstatSync(sourceFile)
    if(!st.isFile() || st.size>2*1024*1024)return false
    const raw=JSON.parse(fs.readFileSync(sourceFile,'utf8'))
    const items=Array.isArray(raw?.models)?raw.models:[]
    const names=[]
    const levelMap={}
    for(const item of items){
      const slug=item?.slug
      if(item?.visibility!=='list' || typeof slug!=='string' || !id.test(slug))continue
      if(!names.includes(slug))names.push(slug)
      const supported=Array.isArray(item.supported_reasoning_levels)
        ? item.supported_reasoning_levels.map(x=>x?.effort).filter(x=>levels.includes(x))
        : []
      levelMap[slug]=supported
    }
    if(!names.length)return false
    const nowSec=Math.floor(Date.now()/1000)
    const out={models:names,updated:nowSec,stale:false,levels:levelMap,checked:nowSec}
    fs.mkdirSync(cacheDir,{recursive:true,mode:0o700})
    const target=path.join(cacheDir,'codex.json')
    const tmp=target+'.'+process.pid+'.'+Date.now()+'.tmp'
    fs.writeFileSync(tmp,JSON.stringify(out,null,2),{mode:0o600,flag:'wx'})
    fs.renameSync(tmp,target)
    return true
  }catch{return false}
}

export async function updateCatalog(kind='all',options={}){
  if(kind!=='all'&&!Object.hasOwn(sources,kind))return false
  const cacheDir=options.cacheDir||path.join(brain,'runtime/catalog')
  const codexCacheFile=options.codexCacheFile||path.join(os.homedir(),'.codex/models_cache.json')
  // 零进程快路径：Codex 与 AGY 快照均新鲜时直接返回；仅 Codex 过期时直读本地缓存。
  if(kind==='all'){
    const codexInfo=sharedModels('codex',cacheDir)
    const acpInfo=sharedModels('acp',cacheDir)
    if(codexInfo && !codexInfo.stale && acpInfo && !acpInfo.stale)return false
    if(!codexInfo || codexInfo.stale){
      const codexRefreshed=refreshCodexFromLocalCache(cacheDir,codexCacheFile)
      if(acpInfo && !acpInfo.stale)return codexRefreshed
    }
  }else if(kind==='codex'){
    if(refreshCodexFromLocalCache(cacheDir,codexCacheFile))return true
  }
  return false
}
