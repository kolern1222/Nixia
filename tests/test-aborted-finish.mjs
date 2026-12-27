// 184: DeepSeek 明确中止终态不得记作成功（进程级回归，本地替身 fetch，无外连）。
import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {spawn} from 'node:child_process'
import {once} from 'node:events'
import {DatabaseSync} from 'node:sqlite'

const STUB = `
import fs from 'node:fs'
let n = 0
const S = process.env.SCENARIO || ''
const usage = {prompt_tokens:7, completion_tokens:2, total_tokens:9}
function sse(events){
  const stream = new ReadableStream({start(c){
    for(const e of events) c.enqueue(new TextEncoder().encode('data: ' + (e === '[DONE]' ? '[DONE]' : JSON.stringify(e)) + '\\n\\n'))
    c.close()
  }})
  return new Response(stream, {headers:{'content-type':'text/event-stream'}})
}
function json(choice, content, withTool=false){
  return Response.json({choices:[{finish_reason:choice, message:{content:content ?? 'partial fixture', ...(withTool ? {tool_calls:[{id:'tc1',type:'function',function:{name:'list_dir',arguments:JSON.stringify({path:'.'})}}]} : {})}}], usage})
}
const toolDelta = {choices:[{delta:{tool_calls:[{index:0,id:'tc1',type:'function',function:{name:'list_dir',arguments:JSON.stringify({path:'.'})}}]}}]}
global.fetch = async (_url,request) => {
  n++
  if(process.env.MARK) fs.appendFileSync(process.env.MARK, 'x')
  switch(S){
    case 'json-abort': return json('insufficient_system_resource')
    case 'json-filter': return json('content_filter')
    case 'json-stop': return json('stop', '正常回答')
    case 'json-length': return json('length', '长回答')
    case 'json-missing': return json(undefined,'无终态理由')
    case 'json-tool-abort': return n===1 ? json('insufficient_system_resource','',true) : json('stop','second round')
    case 'json-tool-filter': return n===1 ? json('content_filter','',true) : json('stop','second round')
    case 'json-list-truncated':
      if(n===1)return json('tool_calls','',true)
      {
        const tool=JSON.parse(request.body).messages.find(m=>m.role==='tool')
        const result=JSON.parse(tool.content)
        if(result.entries.length!==120||result.totalEntries!==121||result.truncated!==true)
          throw Error('fixture expected complete directory truncation metadata')
        return json('stop','directory metadata confirmed')
      }
    case 'json-tool-normal': return n===1 ? json('tool_calls','',true) : json('stop','second round')
    case 'sse-abort': return sse([{choices:[{delta:{content:'partial fixture'}}]}, {choices:[{delta:{},finish_reason:'insufficient_system_resource'}], usage}, '[DONE]'])
    case 'sse-filter': return sse([{choices:[{delta:{content:'partial fixture'}}]}, {choices:[{delta:{},finish_reason:'content_filter'}], usage}, '[DONE]'])
    case 'sse-stop': return sse([{choices:[{delta:{content:'正常回答'}}]}, {choices:[{delta:{},finish_reason:'stop'}], usage}, '[DONE]'])
    case 'sse-length': return sse([{choices:[{delta:{content:'长回答'}}]}, {choices:[{delta:{},finish_reason:'length'}], usage}, '[DONE]'])
    case 'sse-tool-abort': return n===1 ? sse([toolDelta, {choices:[{delta:{},finish_reason:'insufficient_system_resource'}], usage}, '[DONE]']) : sse([{choices:[{delta:{content:'second round'}}]}, {choices:[{delta:{},finish_reason:'stop'}], usage}, '[DONE]'])
    case 'sse-tool-filter': return n===1 ? sse([toolDelta, {choices:[{delta:{},finish_reason:'content_filter'}], usage}, '[DONE]']) : sse([{choices:[{delta:{content:'second round'}}]}, {choices:[{delta:{},finish_reason:'stop'}], usage}, '[DONE]'])
    case 'sse-tool-normal': return n===1 ? sse([toolDelta, {choices:[{delta:{},finish_reason:'tool_calls'}], usage}, '[DONE]']) : sse([{choices:[{delta:{content:'second round'}}]}, {choices:[{delta:{},finish_reason:'stop'}], usage}, '[DONE]'])
    default: return json('stop','正常回答')
  }
}
`

function makeHome(){
  const home = fs.mkdtempSync(path.join(os.tmpdir(),'nx-184-'))
  fs.mkdirSync(path.join(home,'.config/nixia'),{recursive:true})
  fs.writeFileSync(path.join(home,'.config/nixia/secrets.json'),JSON.stringify({dsf_api_key:'local-fixture'}),{mode:0o600})
  fs.mkdirSync(path.join(home,'ws'),{recursive:true})
  fs.writeFileSync(path.join(home,'ws','a.txt'),'hi')
  fs.writeFileSync(path.join(home,'stub.mjs'), STUB)
  return home
}
function runProc(home, scenario, entry, input){
  const mark = path.join(home,'mark')
  const p = spawn(process.execPath,['--import',path.join(home,'stub.mjs'),entry,...(entry==='ask.mjs'?['deepseek','off','chat']:[])],{
    env:{HOME:home, SCENARIO:scenario, MARK:mark}, cwd:path.resolve('.')
  })
  let out='', err=''
  p.stdout.on('data',b=>out+=b); p.stderr.on('data',b=>err+=b)
  p.stdin.end(JSON.stringify(input))
  return once(p,'close').then(([code])=>({code,out,err,fetches:fs.existsSync(mark)?fs.readFileSync(mark,'utf8').length:0}))
}
function dbTotals(home){
  const f=path.join(home,'Library/Application Support/NixiaPublic/deepseek-usage.sqlite')
  if(!fs.existsSync(f)) return null
  const db=new DatabaseSync(f,{readOnly:true})
  try{
    const tables=new Set(db.prepare("SELECT name FROM sqlite_master WHERE type='table'").all().map(r=>r.name))
    return {calls:tables.has('usage')?db.prepare('SELECT coalesce(sum(calls),0) n FROM usage').get().n:0,
            total:tables.has('usage')?db.prepare('SELECT coalesce(sum(total),0) n FROM usage').get().n:0,
            pending:tables.has('pending_usage')?db.prepare('SELECT count(*) n FROM pending_usage').get().n:0}
  }
  finally{db.close()}
}
const hostInput = home => ({action:'run',kind:'deepseek',text:'请列目录',model:'deepseek-flash',effort:'off',workspaceMode:'readonly',workspacePath:path.join(home,'ws')})
const eventsOf = out => out.split('\n').filter(Boolean).map(l=>{try{return JSON.parse(l)}catch{return {raw:l}}})

try{
  // 快速问答 JSON 资源中止：不得当答案，退出码 3
  { const home=makeHome(); try{
    const r=await runProc(home,'json-abort','ask.mjs',{text:'hi',history:[]})
    assert.equal(r.code,3,`ask json-abort code=${r.code} out=${r.out}`)
    assert.notEqual(r.out.trim(),'partial fixture')
    assert.match(r.out,/中止|未完成/)
  } finally{fs.rmSync(home,{recursive:true,force:true})} }

  // 工作台 SSE 资源中止：有 delta+usage，无 done，error 终态，退出非 0
  { const home=makeHome(); try{
    const r=await runProc(home,'sse-abort','agent-host.mjs',hostInput(home))
    const ev=eventsOf(r.out)
    assert.ok(r.code!==0,`host sse-abort code=${r.code} out=${r.out}`)
    assert.ok(!ev.some(e=>e.done),`host sse-abort must not done: ${r.out}`)
    assert.ok(ev.some(e=>e.error),`host sse-abort needs error: ${r.out}`)
    assert.equal(ev.find(e=>e.delta)?.delta,'partial fixture')
    assert.deepEqual(ev.filter(e=>e.usage).map(e=>[e.usage.input,e.usage.output]),[[7,2]])
  } finally{fs.rmSync(home,{recursive:true,force:true})} }

  // 工作台 JSON 回退内容过滤中止
  { const home=makeHome(); try{
    const r=await runProc(home,'json-filter','agent-host.mjs',hostInput(home))
    const ev=eventsOf(r.out)
    assert.ok(r.code!==0 && !ev.some(e=>e.done) && ev.some(e=>e.error),`host json-filter: code=${r.code} out=${r.out}`)
  } finally{fs.rmSync(home,{recursive:true,force:true})} }

  // 工作台工具批次在中止终态下不得派发：SSE 与 JSON 各一例
  for(const format of ['sse','json'])for(const [reason,diagnostic] of [['abort','系统资源不足'],['filter','内容过滤']]){
    const scenario=format+'-tool-'+reason, label=scenario
    const home=makeHome(); try{
      const r=await runProc(home,scenario,'agent-host.mjs',hostInput(home))
      const ev=eventsOf(r.out)
      assert.equal(r.fetches,1,`${label} tool-abort fetches=${r.fetches} out=${r.out}`)
      assert.ok(!ev.some(e=>e.fileRead||e.toolEvent),`${label} tool-abort must not fileRead: ${r.out}`)
      assert.ok(!ev.some(e=>e.done),`${label} tool-abort must not done: ${r.out}`)
      assert.ok(r.code!==0)
      assert.match(ev.find(e=>e.error)?.error || '',new RegExp(diagnostic))
      assert.deepEqual(ev.filter(e=>e.usage).map(e=>[e.usage.input,e.usage.output]),[[7,2]],`${label} tool-abort usage`)
      assert.deepEqual(dbTotals(home),{calls:1,total:9,pending:0},`${label} tool-abort db ${JSON.stringify(dbTotals(home))}`)
    } finally{fs.rmSync(home,{recursive:true,force:true})} }

  // 对照：正常 stop（问答+工作台）
  { const home=makeHome(); try{
    const r=await runProc(home,'json-stop','ask.mjs',{text:'hi',history:[]})
    assert.equal(r.code,0); assert.match(r.out,/正常回答/)
  } finally{fs.rmSync(home,{recursive:true,force:true})} }
  { const home=makeHome(); try{
    const r=await runProc(home,'sse-stop','agent-host.mjs',hostInput(home))
    const ev=eventsOf(r.out)
    assert.equal(r.code,0); assert.ok(ev.some(e=>e.done),`host sse-stop: ${r.out}`)
  } finally{fs.rmSync(home,{recursive:true,force:true})} }

  // 对照：纯正文 length 保留原提示并成功结束
  { const home=makeHome(); try{
    const r=await runProc(home,'sse-length','agent-host.mjs',hostInput(home))
    const ev=eventsOf(r.out)
    assert.equal(r.code,0)
    assert.match(ev.find(e=>e.done)?.text||'',/已达回复长度上限/)
  } finally{fs.rmSync(home,{recursive:true,force:true})} }

  { const home=makeHome(); try{
    const r=await runProc(home,'json-missing','agent-host.mjs',hostInput(home))
    assert.equal(r.code,0); assert.equal(eventsOf(r.out).find(e=>e.done)?.text,'无终态理由')
  } finally{fs.rmSync(home,{recursive:true,force:true})} }
  // 对照：正常 tool_calls 仍进次轮并实际列目录
  { const home=makeHome(); try{
    const r=await runProc(home,'sse-tool-normal','agent-host.mjs',hostInput(home))
    const ev=eventsOf(r.out)
    assert.equal(r.code,0); assert.equal(r.fetches,2)
    assert.ok(ev.some(e=>e.fileRead),`tool-normal fileRead: ${r.out}`)
    assert.equal(ev.find(e=>e.done)?.text,'second round')
  } finally{fs.rmSync(home,{recursive:true,force:true})} }
  { const home=makeHome(); try{
    const r=await runProc(home,'json-tool-normal','agent-host.mjs',hostInput(home))
    const ev=eventsOf(r.out)
    assert.equal(r.code,0); assert.equal(r.fetches,2)
    assert.ok(ev.some(e=>e.fileRead),r.out)
    assert.equal(ev.find(e=>e.done)?.text,'second round')
  } finally{fs.rmSync(home,{recursive:true,force:true})} }

  { const home=makeHome(); try {
    for(let i=1;i<=120;i++)fs.writeFileSync(path.join(home,'ws','item-'+i),'')
    const r=await runProc(home,'json-list-truncated','agent-host.mjs',hostInput(home))
    assert.equal(r.code,0,r.out)
    assert.equal(r.fetches,2)
    assert.equal(eventsOf(r.out).find(e=>e.done)?.text,'directory metadata confirmed')
  } finally{fs.rmSync(home,{recursive:true,force:true})} }

  console.log('184 aborted finish_reason (process-level) OK')
}finally{}
