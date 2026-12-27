import {textPrefix} from './text.mjs'
import {recordUsage,reserveUsage} from './ds-usage.mjs'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'

const secretFile = path.join(os.homedir(), '.config/nixia/secrets.json')
const endpoint = 'https://api.deepseek.com/v1/chat/completions'

export function keyStatus() {
  try {
    const s = fs.lstatSync(secretFile)
    if (!s.isFile() || s.uid !== process.getuid() || (s.mode & 0o077)) return '请检查密钥文件权限'
    return '已找到密钥文件'
  } catch { return '未找到密钥文件' }
}

function getKey(){
  let key
  try {
    if (keyStatus() === '已找到密钥文件') key = JSON.parse(fs.readFileSync(secretFile, 'utf8')).dsf_api_key?.trim()
  } catch {}
  if (!key || !/^[!-~]+$/.test(key)) return null
  return key
}

export async function getBalance(){
  const key=getKey()
  if(!key)return {error:'未配置有效密钥'}
  try {
    const response=await fetch('https://api.deepseek.com/user/balance',{
      method:'GET',redirect:'error',signal:AbortSignal.timeout(10000),
      headers:{Authorization:'Bearer '+key}
    })
    if(!response.ok)return {error:({401:'密钥无效',403:'无查询权限',429:'请稍后刷新'})[response.status]??'余额查询失败'}
    const data=await response.json()
    const numeric=n=>typeof n==='string' && /^-?\d{1,15}(?:\.\d{1,15})?$/.test(n)
    const balances=[]
    for(const item of data.balance_infos || []){
      if(!['CNY','USD'].includes(item.currency)||!numeric(item.total_balance))continue
      balances.push({currency:item.currency,total:item.total_balance,
        grant:numeric(item.granted_balance)?item.granted_balance:null,
        paid:numeric(item.topped_up_balance)?item.topped_up_balance:null})
    }
    if(!balances.length||typeof data.is_available!=='boolean')return {error:'余额格式未知'}
    return {available:data.is_available,balances}
  } catch(e){return {error:e.name==='TimeoutError'?'查询超时':'暂时无法连接'}}
}

export function pruneOldToolMessages(messages,keepRecentGroups=2,options={}){
  if(!Array.isArray(messages)||!messages.length)return 0
  const minTotalChars=Number.isSafeInteger(options?.minTotalChars)&&options.minTotalChars>0?options.minTotalChars:0
  const minEntryChars=Number.isSafeInteger(options?.minEntryChars)&&options.minEntryChars>0?options.minEntryChars:800
  if(minTotalChars>0){
    let totalChars=0
    for(const m of messages){
      if(typeof m?.content==='string')totalChars+=m.content.length
      if(typeof m?.reasoning_content==='string')totalChars+=m.reasoning_content.length
      if(Array.isArray(m?.tool_calls)){
        for(const tc of m.tool_calls){
          if(typeof tc?.function?.arguments==='string')totalChars+=tc.function.arguments.length
        }
      }
    }
    if(totalChars<minTotalChars)return 0
  }
  const toolTurnIndices=[]
  for(let i=0;i<messages.length;i++){
    if(messages[i]?.role==='assistant' && Array.isArray(messages[i].tool_calls) && messages[i].tool_calls.length>0){
      toolTurnIndices.push(i)
    }
  }
  if(toolTurnIndices.length<=keepRecentGroups)return 0
  const cutoffIdx=toolTurnIndices[toolTurnIndices.length-keepRecentGroups]
  let pruned=0
  for(let i=0;i<cutoffIdx;i++){
    const m=messages[i]
    if(!m||m.role!=='tool'||typeof m.content!=='string'||m.content.length<=minEntryChars)continue
    try{
      const parsed=JSON.parse(m.content)
      if(parsed && typeof parsed==='object' && !parsed.pruned){
        const summary={
          pruned:true,
          ...(typeof parsed.relPath==='string'?{relPath:parsed.relPath}:{}),
          ...(typeof parsed.path==='string'?{path:parsed.path}:{}),
          ...(Number.isInteger(parsed.startLine)?{startLine:parsed.startLine}:{}),
          ...(Number.isInteger(parsed.endLine)?{endLine:parsed.endLine}:{}),
          ...(Number.isInteger(parsed.totalLines)?{totalLines:parsed.totalLines}:{}),
          ...(Number.isInteger(parsed.count)?{count:parsed.count}:{}),
          ...(Array.isArray(parsed.matches)?{matchCount:parsed.matches.length}:{}),
          ...(Array.isArray(parsed.files)?{files:parsed.files.slice(0,6).map(f=>({
            ...(typeof f?.relPath==='string'?{relPath:f.relPath}:typeof f?.path==='string'?{path:f.path}:{}),
            ...(Number.isInteger(f?.startLine)?{startLine:f.startLine}:{}),
            ...(Number.isInteger(f?.endLine)?{endLine:f.endLine}:{}),
            ...(Number.isInteger(f?.totalLines)?{totalLines:f.totalLines}:{}),
            ...(f?.truncated?{truncated:true}:{}),
            ...(f?.error?{error:textPrefix(String(f.error),80)}:{})
          }))}:{}),
          ...(typeof parsed.exitCode==='number'?{exitCode:parsed.exitCode}:{}),
          ...(parsed.error?{error:textPrefix(String(parsed.error),160)}:{}),
          note:'前序工具输出已折叠省 Token，如需原文请重新调用'
        }
        messages[i]={...m,content:JSON.stringify(summary)}
        pruned++
        continue
      }
    }catch{}
    messages[i]={...m,content:`[已折叠前序工具输出（原 ${m.content.length} 字），如需原文请重新调用]`}
    pruned++
  }
  return pruned
}

export function serializeToolResult(toolResult,cap=24000){
  if(toolResult===undefined)return 'null'
  if(typeof toolResult==='string')return textPrefix(toolResult,cap)
  const raw=JSON.stringify(toolResult) ?? 'null'
  if(raw.length<=cap)return raw
  if(toolResult && typeof toolResult==='object' && !Array.isArray(toolResult)){
    const copy={...toolResult}
    const candidates=['content','stdout','stderr'].filter(k=>typeof copy[k]==='string')
    if(candidates.length){
      candidates.sort((a,b)=>copy[b].length-copy[a].length)
      const targetKey=candidates[0]
      copy.truncated=true
      const orig=copy[targetKey]
      copy[targetKey]=''
      if(JSON.stringify(copy).length<cap){
        let lo=0, hi=orig.length, best='…（已截断）…'
        while(lo<=hi){
          const mid=(lo+hi)>>1
          const headLen=Math.floor(mid*0.35)
          const tailLen=mid-headLen
          const candidate=tailLen>0?(textPrefix(orig,headLen)+'\n…（已截断）…\n'+orig.slice(-tailLen).replace(/^[\uDC00-\uDFFF]/,'')):textPrefix(orig,headLen)
          copy[targetKey]=candidate
          if(JSON.stringify(copy).length<=cap){best=candidate;lo=mid+1}
          else hi=mid-1
        }
        copy[targetKey]=best
        return JSON.stringify(copy)
      }
    }
    if(Array.isArray(copy.files) && copy.files.length>0){
      copy.files=copy.files.map(f=>(f&&typeof f==='object'?{...f}:f))
      const suffix='\n…（已截断）'
      let curLen=JSON.stringify(copy).length
      while(curLen>cap){
        let longestIdx=-1, longestLen=0
        for(let i=0;i<copy.files.length;i++){
          const f=copy.files[i]
          if(f&&typeof f==='object'&&typeof f.content==='string'&&f.content.length>longestLen){
            longestIdx=i
            longestLen=f.content.length
          }
        }
        if(longestIdx<0)break
        const f=copy.files[longestIdx]
        const rawOrig=f.content.endsWith(suffix)?f.content.slice(0,-suffix.length):f.content
        const origLines=rawOrig.split('\n')
        const startLine=Number.isInteger(f.startLine)?f.startLine:1
        const excess=curLen-cap
        const targetRaw=Math.max(0,rawOrig.length-Math.max(128,Math.ceil(excess*0.8)))
        let keptText=''
        let keptLineCount=0
        let singleLineClipped=false
        if(targetRaw>0){
          const lines=[]
          let used=0
          for(let li=0;li<origLines.length;li++){
            const addLen=origLines[li].length+(li>0?1:0)
            if(li>0&&used+addLen>targetRaw)break
            if(li===0&&addLen>targetRaw){
              lines.push(textPrefix(origLines[li],targetRaw))
              used=targetRaw
              keptLineCount=1
              singleLineClipped=true
              break
            }
            lines.push(origLines[li])
            used+=addLen
            keptLineCount=li+1
          }
          keptText=lines.join('\n')
        }
        f.content=keptText.length>0?(keptText+suffix):''
        const newEnd=keptLineCount>0?(startLine+keptLineCount-1):Math.max(0,startLine-1)
        if(Number.isInteger(f.startLine)){
          f.endLine=newEnd
          if(singleLineClipped){
            f.lineTruncated=true
            f.nextLine=startLine
          }else{
            f.nextLine=newEnd+1
          }
        }
        f.truncated=true
        f.batchTruncated=true
        if(f.content.length>=rawOrig.length+(f.content.endsWith(suffix)?suffix.length:0)){
          f.content=''
          if(Number.isInteger(f.startLine)){f.endLine=Math.max(0,startLine-1);f.nextLine=startLine}
        }
        curLen=JSON.stringify(copy).length
      }
      if(curLen<=cap)return JSON.stringify(copy)
    }
    const fallback={truncated:true,...(typeof copy.relPath==='string'?{relPath:copy.relPath}:{}),...(Number.isInteger(copy.totalLines)?{totalLines:copy.totalLines}:{}),...(Number.isInteger(copy.startLine)?{startLine:copy.startLine}:{}),...(Number.isInteger(copy.endLine)?{endLine:copy.endLine}:{}),preview:''}
    let lo=0, hi=raw.length, best=''
    while(lo<=hi){
      const mid=(lo+hi)>>1
      fallback.preview=textPrefix(raw,mid)
      if(JSON.stringify(fallback).length<=cap){best=fallback.preview;lo=mid+1}
      else hi=mid-1
    }
    fallback.preview=best
    return JSON.stringify(fallback)
  }
  const wrap={truncated:true,preview:''}
  let lo=0, hi=raw.length, best=''
  while(lo<=hi){
    const mid=(lo+hi)>>1
    wrap.preview=textPrefix(raw,mid)
    if(JSON.stringify(wrap).length<=cap){best=wrap.preview;lo=mid+1}
    else hi=mid-1
  }
  wrap.preview=best
  return JSON.stringify(wrap)
}

const parseToolArgs = raw => {
  if (raw == null || raw === '') return {ok:true,args:{}}
  try {
    const parsed = JSON.parse(raw)
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return {ok:false,error:'工具参数必须是合法 JSON 对象，未执行该工具，请修正后重试。'}
    }
    return {ok:true,args:parsed}
  } catch {
    return {ok:false,error:'工具参数 JSON 解析失败，未执行该工具，请修正为合法 JSON 对象后重试。'}
  }
}

const readOnlySet = new Set(['list_dir','read_file','read_files','search_files'])
async function toolReply(tc,options){
  options.signal?.throwIfAborted()
  const parsed=parseToolArgs(tc.function.arguments)
  let result
  if(!parsed.ok)result={error:parsed.error}
  else{
    try{
      result=await options.onToolCall(tc.function.name,parsed.args)
    }catch(error){
      if(options.signal?.aborted || error?.name==='AbortError')throw error
      result={error:'本地工具执行异常：'+textPrefix(String(error?.message||error||'未知错误'),160)}
    }
  }
  options.signal?.throwIfAborted()
  return {role:'tool',tool_call_id:tc.id,content:serializeToolResult(result,24000)}
}

function matchToolCalls(calls,round){
  const reserved=new Set(calls.map(call=>call?.id))
  const seen=new Set()
  return calls.map((call,index)=>{
    let id=call?.id
    if(typeof id!=='string'||!id.trim()||seen.has(id)){
      id='call_'+round+'_'+index
      while(reserved.has(id)||seen.has(id))id+='_'
    }
    seen.add(id)
    return {...call,id}
  })
}

async function singleRound(body,key,wantStream,recommend,lane,options,saveUsage){
  const idleMs=recommend ? 15000 : 120000
  const ctrl=new AbortController()
  let timedOut=false
  let idleTimer=null
  const resetIdle=()=>{
    if(idleTimer)clearTimeout(idleTimer)
    idleTimer=setTimeout(()=>{timedOut=true;ctrl.abort()},idleMs)
    idleTimer.unref?.()
  }
  resetIdle()
  try{
    const response = await fetch(endpoint, {
      method:'POST', redirect:'error', signal:AbortSignal.any([ctrl.signal,...(options.signal?[options.signal]:[])]),
      headers:{Authorization:'Bearer '+key,'Content-Type':'application/json'},
      body:JSON.stringify(body)
    })
    if (!response.ok) {
      try{await response.body?.cancel()}catch{}
      const errors = {401:'密钥无效，请在 Nixia 更新。',402:'API 余额不足。',403:'密钥没有访问权限。',429:'请求过于频繁，请稍后再试。'}
      return {error:'DeepSeek · '+(errors[response.status] ?? '请求失败（HTTP '+response.status+'）。')}
    }
    const outCap = Number.isSafeInteger(options.maxOutputChars) && options.maxOutputChars > 0 ? options.maxOutputChars : 65000
    const contentType = (response.headers?.get?.('content-type') || '').toLowerCase()
    if (wantStream && contentType.includes('text/event-stream') && response.body) {
      const decoder = new TextDecoder()
      let buf = '', full = '', reasoning = '', cut = false, sawDone = false, finishReason = null, usage = null
      const toolMap = new Map()
      const emitPart = chunk => {
        if (cut || typeof chunk !== 'string' || !chunk.length) return
        const safe = chunk.replaceAll(key, '[已隐藏]')
        const part = textPrefix(safe, outCap - full.length)
        if (part.length < safe.length) cut = true
        if (part) { full += part; options.onDelta(part) }
      }
      let fragments = [], malformed = false
      const accept = evt => {
        if (!evt || typeof evt !== 'object' || Array.isArray(evt) || evt.error) {
          malformed = true
          return
        }
        if (evt.usage) usage = evt.usage
        const choice = evt.choices?.[0]
        if (choice?.finish_reason) finishReason = choice.finish_reason
        if (typeof choice?.delta?.reasoning_content === 'string' && reasoning.length < 65000) {
          reasoning += textPrefix(choice.delta.reasoning_content, 65000 - reasoning.length)
        }
        if (typeof choice?.delta?.content === 'string') emitPart(choice.delta.content)
        if (Array.isArray(choice?.delta?.tool_calls)) {
          for (const tc of choice.delta.tool_calls) {
            const idx = tc.index ?? 0
            const cur = toolMap.get(idx) || {id:'',type:'function',function:{name:'',arguments:''}}
            if (tc.id) cur.id = tc.id
            if (tc.function?.name) cur.function.name += tc.function.name
            if (tc.function?.arguments) cur.function.arguments += tc.function.arguments
            toolMap.set(idx, cur)
          }
        }
      }
      const finishEvent = () => {
        if (!fragments.length) return
        const data = fragments.join('\n')
        fragments = []
        let event
        try { event = JSON.parse(data) } catch { malformed = true; return }
        accept(event)
      }
      const processLine = raw => {
        const line = raw.trim()
        if (!line) { finishEvent(); return }
        if (!line.startsWith('data:')) return
        const payload = line.slice(5).trim()
        if (payload === '[DONE]') { finishEvent(); sawDone = true; return }
        if (!payload) return
        // Keep one-line events immediate. Join multipart JSON once at the boundary.
        if (fragments.length) { fragments.push(payload); return }
        let event
        try { event = JSON.parse(payload) } catch { fragments.push(payload); return }
        accept(event)
      }
      let afterCR = false
      const consume = chunk => {
        let start = 0
        for (let i = 0; i < chunk.length; i++) {
          const code = chunk.charCodeAt(i)
          if (afterCR && code === 10) { afterCR = false; start = i + 1; continue }
          afterCR = code === 13
          if (!afterCR && code !== 10) continue
          processLine(buf + chunk.slice(start, i))
          buf = ''
          if (sawDone) return
          start = i + 1
        }
        buf += chunk.slice(start)
      }
      try{
        for await (const rawChunk of response.body) {
          resetIdle()
          options.onActivity?.()
          consume(typeof rawChunk === 'string' ? rawChunk : decoder.decode(rawChunk, {stream:true}))
          if (sawDone) break
        }
        if (!sawDone) {
          consume(decoder.decode())
          if (buf.trim()) processLine(buf)
          finishEvent()
        }
      }catch(error){
        if(!timedOut && !options.signal?.aborted){
          return {error:'DeepSeek 流式连接提前中断，本轮未完成。',usage}
        }
        throw error
      }finally{saveUsage(usage,lane)}
      if (malformed) return {error:'DeepSeek 流式响应不完整，本轮未完成，请重试。',usage}
      const toolCalls = [...toolMap.entries()].sort((a,b)=>a[0]-b[0]).map(([,v])=>v)
      if (!sawDone && !finishReason) {
        if (toolCalls.length > 0) {
          return {error:'DeepSeek 流式连接提前中断（工具调用不完整），未执行残缺工具，请重试。',usage}
        }
        if (!full.trim()) return {error:'DeepSeek 流式连接提前中断，请重试。',usage}
        return {error:'DeepSeek 流式响应提前中断，已保留收到的部分正文，本轮未完成。',usage}
      }
      return {full,reasoning,cut,finishReason,toolCalls,usage,streamed:true}
    }
    let data
    try {
      data = await response.json()
    } catch (error) {
      if (timedOut || options.signal?.aborted) throw error
      return {error:'DeepSeek 响应不完整，本轮未完成，请重试。'}
    } finally {
      saveUsage(data?.usage, recommend ? 'recommend' : lane)
    }
    if (!data || typeof data !== 'object' || Array.isArray(data)) {
      return {error:'DeepSeek 响应不完整，本轮未完成，请重试。'}
    }
    const item = data.choices?.[0]
    const msg = item?.message || {}
    const toolCalls = Array.isArray(msg.tool_calls) ? msg.tool_calls : []
    const rawText = typeof msg.content === 'string' ? msg.content : ''
    const safe = rawText.replaceAll(key,'[已隐藏]')
    const clean = wantStream ? textPrefix(safe,outCap) : safe
    if (wantStream && clean && !toolCalls.length) options.onDelta(clean)
    return {full:clean,reasoning:typeof msg.reasoning_content==='string'?textPrefix(msg.reasoning_content,65000):'',cut:clean.length<safe.length,finishReason:item?.finish_reason||null,toolCalls,usage:data.usage||null,streamed:false}
  }catch(e){
    if(timedOut)return {error:'DeepSeek 等待超时，未自动重试。'}
    throw e
  }finally{
    if(idleTimer)clearTimeout(idleTimer)
  }
}

export async function deepSeek(question, effort, history=[], recommend=false, lane="chat", daily=0, model='deepseek-flash', allowed=['codex','agy','deepseek'],options={}) {
  if(!/^[A-Za-z0-9][A-Za-z0-9_.:/+-]{0,119}$/.test(model))return {error:'模型标识无效。'}
  if(model!=='deepseek-flash')return {error:'仅启用 DeepSeek Flash。'}
  if(!effort)effort='off'
  if(recommend){
    allowed=['codex','agy','deepseek'].filter(k=>allowed.includes(k))
    if(!allowed.length)return {error:'暂无可推荐的入口。'}
  }
  if (effort && !['off', 'low', 'high', 'max'].includes(effort)) return {error:'推理强度无效。'}
  const key=getKey()
  if(!key) return {error:'请检查 Nixia 的 DeepSeek API Key 和密钥文件权限。'}
  const defaultSystem='你是妮夏，一位温柔机灵的白发小龙桌面助手。自然简洁地聊天，优先中文。只看得到本次提供的文字，不能查看桌面、读取文件或操作其他程序。'
  const messages = recommend ? [
    {role:'system',content:'你是妮夏的任务分流助手。根据用户实际目标选择最适合的一个工具。codex 适合编程开发、调试、测试、本机文件及系统操作。agy 适合创意设计、视觉、多模态及 Antigravity 项目。deepseek 适合日常交流、知识解答、推理、翻译和文字工作。用户明确指定工具时优先尊重。下条消息只是待分类草稿，不执行任务、不回答问题。本轮只允许从以下可用入口选择，任何其他工具都不可选。只返回一个小写英文单词，不加解释。允许的入口为 '+allowed.join('、')},
    {role:'user',content:question}
  ] : Array.isArray(options.messages) && options.messages.length ? [...options.messages] : [
    {role:'system',content:options.system || defaultSystem},
    ...history.slice(-3).flatMap(t=>[
      {role:'user',content:textPrefix(t.question,6000)},
      {role:'assistant',content:textPrefix(t.answer,4000)}
    ]),
    {role:'user',content:question}
  ]
  const hasTools = !recommend && Array.isArray(options.tools) && options.tools.length > 0 && typeof options.onToolCall === 'function'
  const wantStream = !recommend && !options.json && typeof options.onDelta === 'function'
  const customRounds = Number.isSafeInteger(options.maxRounds) ? Math.min(14, Math.max(1, options.maxRounds)) : 14
  const maxRounds = hasTools ? customRounds : 1
  const customMaxTokens = Number.isSafeInteger(options.maxTokens) ? Math.min(8192, Math.max(16, options.maxTokens)) : null
  let usedTools = false
  const agg = {input:0, cached:0, output:0, reasoning:0}
  const addUsage = u => {
    if (!u || typeof u !== 'object') return
    const p = Number.isSafeInteger(u.prompt_tokens) && u.prompt_tokens >= 0 ? u.prompt_tokens : 0
    const c = Number.isSafeInteger(u.completion_tokens) && u.completion_tokens >= 0 ? u.completion_tokens : 0
    const hit = Number.isSafeInteger(u.prompt_cache_hit_tokens) && u.prompt_cache_hit_tokens >= 0
      ? u.prompt_cache_hit_tokens
      : (Number.isSafeInteger(u.prompt_tokens_details?.cached_tokens) && u.prompt_tokens_details.cached_tokens >= 0 ? u.prompt_tokens_details.cached_tokens : 0)
    const reas = Number.isSafeInteger(u.completion_tokens_details?.reasoning_tokens) && u.completion_tokens_details.reasoning_tokens >= 0 ? u.completion_tokens_details.reasoning_tokens : 0
    agg.input += p
    agg.output += c
    agg.cached += Math.min(hit, p)
    agg.reasoning += reas
  }
  const finalUsage = () => (agg.input > 0 || agg.output > 0)
    ? {input:agg.input, cached:agg.cached, output:agg.output, ...(agg.reasoning>0?{reasoning:agg.reasoning}:{}), contextWindow:64000}
    : undefined

  let lastPrunedRound = -10
  try {
    for (let round = 0; round < maxRounds; round++) {
      options.signal?.throwIfAborted()
      if (hasTools && round >= 2) {
        const minTotal = (round - lastPrunedRound >= 3) ? 68000 : 96000
        if (pruneOldToolMessages(messages, 2, {minTotalChars:minTotal,minEntryChars:2400}) > 0) {
          lastPrunedRound = round
        }
      }
      const forceFinal = hasTools && usedTools && round === maxRounds - 1
      if (forceFinal) {
        messages.push({role:'user',content:options.json
          ? '工具调用已接近上限，请直接基于已核验的源码与材料输出符合要求的单个 JSON 对象，不要再调用工具。'
          : '工具调用已接近上限，请直接基于目前已收集到的实际资料给出完整中文结论，不要再尝试调用工具。'})
      }
      const body = {
        model: 'deepseek-flash',
        messages,
        max_tokens: customMaxTokens ?? (recommend ? 16 : (effort && effort !== 'off' ? 8192 : 4096)),
        ...(wantStream ? {stream:true,stream_options:{include_usage:true}} : {}),
        ...(options.json && (!hasTools || forceFinal) ? {response_format:{type:'json_object'}}:{}),
        ...(hasTools && !forceFinal ? {tools:options.tools} : {}),
        thinking: {type:recommend || effort === 'off' ? 'disabled' : 'enabled'},
        ...(recommend || !effort || effort === 'off' ? {} : {reasoning_effort:effort})
      }
      const reservation=Number(daily)>0
        ? reserveUsage(Number(daily),Buffer.byteLength(JSON.stringify(body))+body.max_tokens)
        : null
      if(reservation?.error)return reservation
      const settle=reservation?.settle ?? recordUsage
      const saveRound=(usage,source)=>{
        settle(usage,source)
        addUsage(usage)
        if(usage && options.onUsage)options.onUsage(finalUsage())
      }
      let r
      try{r=await singleRound(body,key,wantStream,recommend,lane,options,saveRound)}
      finally{reservation?.release()}
      options.signal?.throwIfAborted()
      if (r.error) return r
      if (recommend) {
        const pick = r.full.trim().toLowerCase()
        if (r.finishReason !== 'stop' || !allowed.includes(pick)) return {error:'未获得有效推荐。'}
        const u=finalUsage()
        return {text:pick,...(u?{usage:u}:{})}
      }
      // 184: 明确中止终态不是成功——用量已结算、取消已处理后、派发工具/返回正文前拦截。
      // 保留已发流式片段与真实用量，不拼接残稿、不重试；未知/缺省理由不在此列。
      if (r.finishReason === 'insufficient_system_resource' || r.finishReason === 'content_filter') {
        return {error: r.finishReason === 'insufficient_system_resource'
          ? 'DeepSeek 本轮生成被中止（系统资源不足），本轮未完成。'
          : 'DeepSeek 本轮生成被中止（内容过滤），本轮未完成。'}
      }
      if (hasTools && !forceFinal && r.toolCalls.length > 0 && round < maxRounds - 1) {
        const batch = matchToolCalls(r.toolCalls.slice(0,8),round)
        if(r.finishReason==='length'||batch.some(tc=>typeof tc.function?.name!=='string'||!tc.function.name.trim())){
          return {error:'工具调用信息不完整，未执行本批工具。'}
        }
        const assistantMsg = {role:'assistant',content:r.full||'',tool_calls:batch}
        if (r.reasoning) assistantMsg.reasoning_content = r.reasoning
        messages.push(assistantMsg)
        usedTools = true
        if(batch.length>1 && batch.every(tc=>readOnlySet.has(tc.function.name))){
          messages.push(...await Promise.all(batch.map(tc=>toolReply(tc,options))))
        }else{
          for(const tc of batch)messages.push(await toolReply(tc,options))
        }
        continue
      }
      const trimmed = r.full.trim()
      if (!trimmed) return {error:r.finishReason==='length' ? '未生成完整回复，请降低推理强度。':'未收到正文，请稍后再试。'}
      const suffix = r.cut ? '\n（长回复已截断）' : (r.finishReason==='length' ? '\n\n（已达回复长度上限）' : '')
      const u=finalUsage()
      return {text:trimmed + suffix,...(u?{usage:u}:{})}
    }
    return {error:'工具调用轮次已达上限，请缩小问题范围后重试。'}
  } catch(e) {
    options.signal?.throwIfAborted()
    if (e?.name==='TimeoutError') return {error:'DeepSeek 等待超时，未自动重试。'}
    const msgText=String(e?.message || e?.cause?.code || '')
    if (/fetch|network|ECONN|ENOTFOUND|ETIMEDOUT|socket|TLS|SSL/i.test(msgText)) {
      return {error:'无法连接 DeepSeek，请检查网络。'}
    }
    return {error:'DeepSeek 请求执行失败：'+textPrefix(String(e?.message || '未知错误'),120)}
  }
}
