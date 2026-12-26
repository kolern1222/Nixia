import {textPrefix} from './text.mjs'
export function toolStatus(status, fallback){
  if(status==='completed')return 'done'
  if(['failed','declined','cancelled','canceled','interrupted'].includes(status))return 'failed'
  if(status==='in_progress'||status==='pending')return 'running'
  return fallback
}

export function mapToolKind(raw){
  const k=String(raw||'').toLowerCase()
  if(k.includes('exec')||k.includes('command')||k.includes('shell')||k.includes('bash')||k.includes('run'))return 'command'
  if(k.includes('edit')||k.includes('patch')||k.includes('replace')||k.includes('diff'))return 'edit'
  if(k.includes('write')||k.includes('create'))return 'write'
  if(k.includes('search')||k.includes('grep')||k.includes('find'))return 'search'
  if(k.includes('read')||k.includes('view')||k.includes('list')||k.includes('dir'))return 'read'
  return 'tool'
}

export function extractAcpText(content){
  if(!content)return ''
  if(typeof content==='string')return content
  if(Array.isArray(content)){
    const parts=[]
    for(const item of content){
      if(typeof item==='string')parts.push(item)
      else if(typeof item?.text==='string')parts.push(item.text)
      else if(typeof item?.content?.text==='string')parts.push(item.content.text)
    }
    return parts.join('\n')
  }
  if(typeof content?.text==='string')return content.text
  if(typeof content?.output==='string')return content.output
  return ''
}

export function summarizeRawInput(raw){
  if(!raw)return ''
  if(typeof raw==='string')return textPrefix(raw,300)
  const cmd=raw.command||raw.CommandLine||raw.commandLine||raw.cmd
  if(typeof cmd==='string')return textPrefix(cmd,300)
  const p=raw.path||raw.file_path||raw.AbsolutePath||raw.TargetFile||raw.dir
  if(typeof p==='string')return textPrefix(p,300)
  try{return textPrefix(JSON.stringify(raw),300)}catch{return ''}
}

export function createToolTracker(emit){
  const traces=[]
  const byId=new Map()
  let sequence=0
  function record(ev){
    if(!ev||typeof ev!=='object')return null
    let id=textPrefix(String(ev.id||"").toWellFormed(),120)
    if(!id){do{id=`tool-${++sequence}`}while(byId.has(id))}
    const prev=byId.get(id)
    const merged={
      id,
      kind:ev.kind||prev?.kind||'tool',
      title:textPrefix(String(ev.title??prev?.title??'工具调用').toWellFormed(),120),
      ...(ev.detail!=null||prev?.detail!=null?{detail:textPrefix(String(ev.detail??prev?.detail??'').toWellFormed(),300)}:{}),
      ...(ev.output!=null||prev?.output!=null?{output:textPrefix(String(ev.output??prev?.output??'').toWellFormed(),2000)}:{}),
      ...(typeof ev.exitCode==='number'?{exitCode:ev.exitCode}:typeof prev?.exitCode==='number'?{exitCode:prev.exitCode}:{}),
      ...(typeof ev.durationMs==='number'?{durationMs:ev.durationMs}:typeof prev?.durationMs==='number'?{durationMs:prev.durationMs}:{}),
      status:ev.status||prev?.status||'running'
    }
    if(prev){
      const idx=traces.indexOf(prev)
      if(idx>=0)traces[idx]=merged
      byId.set(id,merged)
    }else{
      if(traces.length>=160)byId.delete(traces.shift().id)
      traces.push(merged)
      byId.set(id,merged)
    }
    emit({toolEvent:merged})
    return merged
  }
  return {traces,record}
}
