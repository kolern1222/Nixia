import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'nixia-check-'))
const secret=tmp+'/.config/nixia/secrets.json'
const original=process.env.HOME
try {
  process.env.HOME=tmp
  const {deepSeek,keyStatus}=await import('../deepseek.mjs')
  let calls=0
  const question='提问👋'
  global.fetch=async (url,o)=>{
    calls++
    assert.equal(url,'https://api.deepseek.com/v1/chat/completions')
    assert.equal(o.redirect,'error')
    assert.equal(o.headers.Authorization,'Bearer fake-token')
    const b=JSON.parse(o.body)
    assert.equal(b.messages[0].role,'system')
    assert.deepEqual(b.messages.at(-1),{role:'user',content:question})
    assert.equal(b.messages.length, calls===5 ? 8 : 2)
    if(calls===5)assert.equal(b.messages[1].content,'1')
    assert.equal(b.model,'deepseek-flash')
    assert.equal(b.thinking.type, b.reasoning_effort?'enabled':'disabled')
    return Response.json({choices:[{message:{content:'回复 '+(b.reasoning_effort||'off'),reasoning_content:'private'}}]})
  }
  assert.ok((await deepSeek(question,'low')).error)
  fs.mkdirSync(path.dirname(secret),{recursive:true})
  fs.writeFileSync(secret,JSON.stringify({dsf_api_key:'fake-token'}),{mode:0o600})
  fs.chmodSync(secret,0o644)
  assert.match(keyStatus(),/权限/)
  assert.ok((await deepSeek(question,'high')).error)
  fs.chmodSync(secret,0o600)
  assert.equal(calls,0)
  for(const e of ['off','low','high','max'])assert.deepEqual(await deepSeek(question,e),{text:'回复 '+e})
  const history=[0,1,2,3].map(i=>({question:String(i),answer:'answer'}))
  assert.deepEqual(await deepSeek(question,'off',history),{text:'回复 off'})
  for(const status of [401,402,403,429,500]){
    global.fetch=async()=>new Response('fake-token',{status})
    const r=await deepSeek(question,'low')
    assert.ok(r.error && !r.error.includes('fake-token'))
  }
  for (const [reply,expected] of [['codex','codex'],['AGY','agy'],['deepseek','deepseek'],['codex; open file',null],['',null]]) {
    let request
    global.fetch=async (url,opts)=>{
      request=JSON.parse(opts.body)
      return Response.json({choices:[{finish_reason:'stop',message:{content:reply}}]})
    }
    const answer=await deepSeek(question,'max',history,true)
    assert.equal(request.messages.length,2)
    assert.equal(request.messages[1].content,question)
    assert.equal(request.thinking.type,'disabled')
    assert.equal(request.max_tokens,16)
    if(expected)assert.equal(answer.text,expected)
    else assert.ok(answer.error)
  }
  {
    const {usageToday,statisticsFile}=await import('../ds-usage.mjs')
    const {DatabaseSync}=await import('node:sqlite')
    const before=usageToday()
    for(const payload of ['{"choices":','null']){
      global.fetch=async()=>new Response(payload,{status:200})
      const answer=await deepSeek('incomplete','off',[],false,'chat',1000000)
      assert.ok(answer.error)
    }
    global.fetch=async()=>Response.json({usage:{total_tokens:7},choices:[{message:{content:'ok'}}]})
    assert.equal((await deepSeek('ok','off',[],false,'chat',1000000)).text,'ok')
    const after=usageToday()
    assert.equal(after.missing,before.missing+2)
    assert.equal(after.calls,before.calls+3)
    assert.equal(after.total,before.total+7)
    const db=new DatabaseSync(statisticsFile(),{readOnly:true})
    try{assert.equal(db.prepare('SELECT count(*) AS n FROM pending_usage').get().n,0)}
    finally{db.close()}
  }
  const fixture=tmp+'/stub.mjs'
  fs.writeFileSync(fixture,"global.fetch=async()=>Response.json({choices:[{message:{content:'ok'}}]})")
  const run=(...args)=>spawn(process.execPath,['--import',fixture,'ask.mjs','deepseek','off',...args],{env:{HOME:tmp}})
  for(const bad of ['{','null','{"text":2}','{"text":"hello","history":[null]}']){
    const child=run('chat')
    let output=''
    child.stdout.on('data',b=>output+=b)
    child.stderr.on('data',b=>output+=b)
    child.stdin.end(bad)
    assert.equal((await once(child,'close'))[0],2)
    assert.equal(output,'')
  }
  let p=run(),result=''
  p.stdout.on('data',b=>result+=b)
  p.stdin.end(question)
  assert.equal((await once(p,'close'))[0],0)
  assert.equal(result,'ok')
  fs.writeFileSync(fixture,`global.fetch=async (url,opts)=>{
    const m=JSON.parse(opts.body).messages
    return Response.json({choices:[{message:{content:JSON.stringify(m.slice(1))}}]})
  }`)
  p=run('chat')
  result=''
  p.stdout.on('data',b=>result+=b)
  p.stdin.end(JSON.stringify({text:question,history}))
  assert.equal((await once(p,'close'))[0],0)
  assert.deepEqual(JSON.parse(result),[...history.slice(-3).flatMap(t=>[{role:'user',content:t.question},{role:'assistant',content:t.answer}]),{role:'user',content:question}])
  fs.writeFileSync(fixture,`global.fetch=async(url,opts)=>Response.json({choices:[{finish_reason:'stop',message:{content:JSON.parse(opts.body).max_tokens===16?'agy':'bad'}}]})`)
  p=run('recommend')
  result=''
  p.stdout.on('data',b=>result+=b)
  p.stdin.end(question)
  assert.equal((await once(p,'close'))[0],0)
  assert.equal(result,'agy')
  fs.writeFileSync(fixture,"global.fetch=async()=>{console.error('ready');await new Promise(r=>setTimeout(r,5000))}")
  p=run()
  p.stdin.end(question)
  await once(p.stderr,'data')
  p.kill('SIGTERM')
  assert.equal((await once(p,'close'))[1],'SIGTERM')
  // v42 SSE streaming test (verifies incremental chunks, redaction, reasoning suppression)
  {
    const chunks=[]
    global.fetch=async(url,opts)=>{
      const b=JSON.parse(opts.body)
      assert.equal(b.stream,true)
      const sse=[
        'data: {"choices":[{"delta":{"reasoning_content":"secret-thought"}}]}\n\n',
        'data: {"choices":[{"delta":{"content":"你好 "}}]}\n\n',
        'data: {"choices":[{"delta":{"content":"fake-token 世界"},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":4,"total_tokens":9}}\n\n',
        'data: [DONE]\n\n'
      ]
      const stream=new ReadableStream({start(ctrl){for(const s of sse)ctrl.enqueue(new TextEncoder().encode(s));ctrl.close()}})
      return new Response(stream,{status:200,headers:{'content-type':'text/event-stream'}})
    }
    let reported
    const streamed=await deepSeek(question,'low',[],false,'relay',0,'deepseek-flash',undefined,{onDelta:c=>chunks.push(c),onUsage:u=>{reported=u}})
    assert.equal(reported.input,5)
    assert.equal(reported.output,4)
    assert.equal(streamed.text,'你好 [已隐藏] 世界')
    assert.deepEqual(chunks,['你好 ','[已隐藏] 世界'])
  }
  {
    let cancelled=false,timer
    global.fetch=async()=>new Response(new ReadableStream({
      start(ctrl){
        ctrl.enqueue(new TextEncoder().encode('data: {"choices":[{"delta":{"content":"ok"}}]}\n\ndata: [DONE]\n\ndata: {"choices":[{"delta":{"content":"late"}}]}\n\n'))
        timer=setTimeout(()=>ctrl.close(),250)
      },
      cancel(){clearTimeout(timer);cancelled=true}
    }),{headers:{'content-type':'text/event-stream'}})
    const reply=await deepSeek('done','off',[],false,'relay',0,'deepseek-flash',undefined,{onDelta(){}})
    assert.equal(reply.text,'ok')
    assert(cancelled)
  }
  {
    const {usageToday}=await import('../ds-usage.mjs')
    const before=usageToday()
    let latest
    global.fetch=async()=>({ok:true,headers:new Headers({'content-type':'text/event-stream'}),body:(async function*(){
      yield 'data: {"choices":[{"delta":{"content":"part"}}],"usage":{"prompt_tokens":11,"completion_tokens":2}}\n\n'
      throw Error('socket closed')
    })()})
    const r=await deepSeek('lost','off',[],false,'relay',0,'deepseek-flash',undefined,{onDelta(){},onUsage:u=>latest=u})
    assert(r.error)
    assert.equal(usageToday().total,before.total+13)
    assert.equal(usageToday().calls,before.calls+1)
    assert.equal(latest.input,11)
    const {run}=await import('../agent-host.mjs')
    const events=[]
    await assert.rejects(run({action:'run',kind:'deepseek',text:'cut',model:'deepseek-flash',effort:'off',workspaceMode:'off'},e=>events.push(e)),/中断/)
    assert.equal(events.find(e=>e.delta)?.delta,'part')
    assert.equal(events.find(e=>e.usage)?.usage.input,11)
  }
  for(const dsTokens of [0,1000000]){
    const {run}=await import('../agent-host.mjs')
    const {usageToday}=await import('../ds-usage.mjs')
    const before=usageToday(),events=[],ctrl=new AbortController()
    global.fetch=async()=>({ok:true,headers:new Headers({'content-type':'text/event-stream'}),body:(async function*(){
      yield 'data: {"choices":[{"delta":{"content":"part"}}],"usage":{"prompt_tokens":7,"completion_tokens":3}}\n\n'
      ctrl.abort()
      ctrl.signal.throwIfAborted()
    })()})
    await assert.rejects(run({action:'run',kind:'deepseek',text:'cancel',model:'deepseek-flash',effort:'off',workspaceMode:'off',dsTokens},e=>events.push(e),undefined,ctrl.signal),{name:'AbortError'})
    assert.equal(usageToday().total,before.total+10)
    assert.equal(usageToday().calls,before.calls+1)
    assert.deepEqual(events.filter(e=>e.usage).map(e=>[e.usage.input,e.usage.output]),[[7,3]])
  }
  // v42 DeepSeek local read-only tool loop test
  {
    let step=0
    const called=[]
    global.fetch=async(url,opts)=>{
      step++
      const b=JSON.parse(opts.body)
      assert.ok(Array.isArray(b.tools)&&b.tools.length===1)
      if(step===1){
        return Response.json({choices:[{finish_reason:'tool_calls',message:{content:'',tool_calls:[{id:'tc1',type:'function',function:{name:'read_file',arguments:JSON.stringify({path:'demo.txt'})}}]}}]})
      }
      assert.equal(b.messages.at(-1).role,'tool')
      assert.ok(b.messages.at(-1).content.includes('hello-local'))
      return Response.json({choices:[{finish_reason:'stop',message:{content:'已读取文件：hello-local'}}]})
    }
    const toolRes=await deepSeek('读一下 demo.txt','off',[],false,'relay',0,'deepseek-flash',undefined,{
      tools:[{type:'function',function:{name:'read_file',parameters:{type:'object'}}}],
      onToolCall:async(name,args)=>{called.push([name,args.path]);return {content:'hello-local'}}
    })
    assert.equal(toolRes.text,'已读取文件：hello-local')
    assert.deepEqual(called,[['read_file','demo.txt']])
  }
  {
    const ctrl=new AbortController(),seen=[]
    const tools=['run_command','write_file'].map(name=>({type:'function',function:{name,parameters:{type:'object'}}}))
    global.fetch=async()=>Response.json({choices:[{finish_reason:'tool_calls',message:{content:'',tool_calls:tools.map((t,i)=>({id:'t'+i,type:'function',function:{name:t.function.name,arguments:'{}'}}))}}]})
    await assert.rejects(deepSeek('cancel','off',[],false,'relay',0,'deepseek-flash',undefined,{tools,signal:ctrl.signal,onToolCall:async name=>{seen.push(name);ctrl.abort();return {}}}),{name:'AbortError'})
    assert.deepEqual(seen,['run_command'])
  }
  await import("./tool-ids.mjs")
  // v461: >8 tool_calls trims assistantMsg.tool_calls to match returned tool messages
  {
    let step=0
    global.fetch=async(url,opts)=>{
      step++
      const b=JSON.parse(opts.body)
      if(step===1){
        const many=Array.from({length:10},(_,i)=>({id:`tc${i}`,type:'function',function:{name:'read_file',arguments:JSON.stringify({path:`f${i}.txt`})}}))
        return Response.json({choices:[{finish_reason:'tool_calls',message:{content:'',tool_calls:many}}]})
      }
      const asst=b.messages.find(m=>m.role==='assistant')
      const tools=b.messages.filter(m=>m.role==='tool')
      assert.equal(asst.tool_calls.length,8)
      assert.equal(tools.length,8)
      assert.deepEqual(asst.tool_calls.map(x=>x.id),tools.map(x=>x.tool_call_id))
      return Response.json({choices:[{finish_reason:'stop',message:{content:'已对齐 8 条工具结果'}}]})
    }
    const res=await deepSeek('多工具测试','off',[],false,'relay',0,'deepseek-flash',undefined,{
      tools:[{type:'function',function:{name:'read_file',parameters:{type:'object'}}}],
      onToolCall:async()=>({ok:true})
    })
    assert.equal(res.text,'已对齐 8 条工具结果')
  }
  // v461: 14-round limit forces final summary without tools instead of failing
  {
    let round=0
    global.fetch=async(url,opts)=>{
      round++
      const b=JSON.parse(opts.body)
      if(round<14){
        assert.ok(Array.isArray(b.tools)&&b.tools.length===1)
        return Response.json({choices:[{finish_reason:'tool_calls',message:{content:'',tool_calls:[{id:`r${round}`,type:'function',function:{name:'read_file',arguments:JSON.stringify({path:'x.txt'})}}]}}]})
      }
      assert.equal(b.tools,undefined)
      assert.ok(b.messages.at(-1).content.includes('工具调用已接近上限'))
      return Response.json({choices:[{finish_reason:'stop',message:{content:'基于已读资料总结完成'}}]})
    }
    const res=await deepSeek('长链路测试','off',[],false,'relay',0,'deepseek-flash',undefined,{
      tools:[{type:'function',function:{name:'read_file',parameters:{type:'object'}}}],
      onToolCall:async()=>({ok:true})
    })
    assert.equal(round,14)
    assert.equal(res.text,'基于已读资料总结完成')
  }
  // v462: json:true + tools + custom maxRounds defers response_format until final round
  {
    let round=0
    global.fetch=async(url,opts)=>{
      round++
      const b=JSON.parse(opts.body)
      if(round<3){
        assert.ok(Array.isArray(b.tools)&&b.tools.length===1)
        assert.equal(b.response_format,undefined)
        return Response.json({choices:[{finish_reason:'tool_calls',message:{content:'',tool_calls:[{id:`j${round}`,type:'function',function:{name:'read_file',arguments:JSON.stringify({path:'a.swift'})}}]}}]})
      }
      assert.equal(b.tools,undefined)
      assert.deepEqual(b.response_format,{type:'json_object'})
      return Response.json({choices:[{finish_reason:'stop',message:{content:JSON.stringify({verdict:'ready',review:'ok',plan:'done'})}}]})
    }
    const res=await deepSeek('审阅','off',[],false,'relay',0,'deepseek-flash',undefined,{
      json:true,
      maxRounds:3,
      tools:[{type:'function',function:{name:'read_file',parameters:{type:'object'}}}],
      onToolCall:async()=>({content:'let x = 1'})
    })
    assert.equal(round,3)
    assert.equal(JSON.parse(res.text).verdict,'ready')
  }
  // v464: malformed JSON tool arguments return error to model without executing tool
  {
    let round=0, executed=0
    global.fetch=async(url,opts)=>{
      round++
      const b=JSON.parse(opts.body)
      if(round===1){
        return Response.json({choices:[{finish_reason:'tool_calls',message:{content:'',tool_calls:[{id:'bad1',type:'function',function:{name:'read_file',arguments:'{bad json'}}]}}]})
      }
      if(round===2){
        const toolMsg=b.messages.find(m=>m.role==='tool'&&m.tool_call_id==='bad1')
        assert.ok(toolMsg&&toolMsg.content.includes('JSON 解析失败'))
        return Response.json({choices:[{finish_reason:'stop',message:{content:'已修正并完成'}}]})
      }
      assert.fail('unexpected extra round')
    }
    const res=await deepSeek('容错测试','off',[],false,'relay',0,'deepseek-flash',undefined,{
      tools:[{type:'function',function:{name:'read_file',parameters:{type:'object'}}}],
      onToolCall:async()=>{executed++;return {ok:true}}
    })
    assert.equal(executed,0)
    assert.equal(res.text,'已修正并完成')
  }
  // v471: json:true defaults to max_tokens:4096 and respects maxTokens up to 8192
  {
    const seenMax=[]
    global.fetch=async(url,opts)=>{
      seenMax.push(JSON.parse(opts.body).max_tokens)
      return Response.json({choices:[{finish_reason:'stop',message:{content:'{"ok":true}'}}]})
    }
    await deepSeek('默认上限','off',[],false,'brain',0,'deepseek-flash',undefined,{json:true})
    await deepSeek('指定6000','off',[],false,'brain',0,'deepseek-flash',undefined,{json:true,maxTokens:6000})
    await deepSeek('超限钳制','off',[],false,'brain',0,'deepseek-flash',undefined,{json:true,maxTokens:99999})
    assert.deepEqual(seenMax,[4096,6000,8192])
  }
  {
    const received=[]
    global.fetch=async()=>new Response('data: {"choices":[{"delta":{"content":"partial"}}]}\n\n',{headers:{'content-type':'text/event-stream'}})
    const result=await deepSeek('cut','low',[],false,'relay',0,'deepseek-flash',undefined,{onDelta:c=>received.push(c)})
    assert.deepEqual(received,['partial'])
    assert.match(result.error,/提前中断/)
    assert.equal(result.text,undefined)
  }
  for(const stream of [true,false]){
    const received=[]
    global.fetch=async()=>stream
      ?new Response('data: {"choices":[{"delta":{"content":"ab🌃"}}]}\n\ndata: {"choices":[{"delta":{"content":"x"}}]}\n\ndata: [DONE]\n\n',{headers:{'content-type':'text/event-stream'}})
      :Response.json({choices:[{finish_reason:'stop',message:{content:'ab🌃x'}}]})
    const result=await deepSeek('cap','low',[],false,'relay',0,'deepseek-flash',undefined,{maxOutputChars:3,onDelta:c=>received.push(c)})
    assert.deepEqual(received,['ab'])
    assert.equal(result.text,'ab\n（长回复已截断）')
  }
  {
    let executed=0
    const respond=body=>new Response(body,{headers:{'content-type':'text/event-stream'}})
    const tool={index:0,id:'t',function:{name:'read_file',arguments:'{}'}}
    const event=JSON.stringify({choices:[{delta:{tool_calls:[tool]},finish_reason:'tool_calls'}]})
    global.fetch=async()=>respond(executed?'data: [DONE]\n\n':'data: {"choices":\n\ndata: '+event+'\n\ndata: [DONE]\n\n')
    const result=await deepSeek('broken','off',[],false,'relay',0,'deepseek-flash',undefined,{
      tools:[{type:'function',function:{name:'read_file',parameters:{type:'object'}}}],
      onDelta:()=>{},onToolCall:async()=>{executed++;return {ok:true}}
    })
    assert.equal(executed,0)
    assert.match(result.error,/不完整/)
    global.fetch=async()=>respond('data: {"choices":\r\ndata: [{"delta":{"content":"joined"}}]}\r\n\r\ndata: [DONE]\r\n\r\n')
    const ok=await deepSeek('joined','off',[],false,'relay',0,'deepseek-flash',undefined,{onDelta:()=>{}})
    assert.equal(ok.text,'joined')
  }
  {
    const content='边界🌃'
    for(const sep of ['\r','\r\n','\n']){
      const event=JSON.stringify({choices:[{delta:{content}}],padding:Array(99).fill(1)},null,2)
      const bytes=new TextEncoder().encode(event.split('\n').map(line=>'data: '+line).join(sep)+sep+sep+'data: [DONE]'+sep+sep)
      global.fetch=async()=>new Response(new ReadableStream({start(ctrl){
        for(const b of bytes)ctrl.enqueue(Uint8Array.of(b))
        ctrl.close()
      }}),{headers:{'content-type':'text/event-stream'}})
      const received=[]
      const parse=JSON.parse
      let attempts=0
      try{
        JSON.parse=(text,...args)=>{
          if(typeof text==='string' && text.startsWith('{\n"choices"'))attempts++
          return parse(text,...args)
        }
        const result=await deepSeek('split','off',[],false,'relay',0,'deepseek-flash',undefined,{onDelta:t=>received.push(t)})
        assert.equal(result.text,content)
        assert.deepEqual(received,[content])
        assert.ok(attempts===1,'reparsed incomplete JSON '+attempts)
      }finally{JSON.parse=parse}
    }
  }
  // v495: premature SSE disconnect with partial tool_calls blocks execution
  {
    let executed=0
    global.fetch=async()=>{
      const sse=[
        'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"p1","function":{"name":"read_file","arguments":"{\\"path\\":\\"a.txt\\""}}]}}]}\n\n'
      ]
      const stream=new ReadableStream({start(ctrl){for(const s of sse)ctrl.enqueue(new TextEncoder().encode(s));ctrl.close()}})
      return new Response(stream,{status:200,headers:{'content-type':'text/event-stream'}})
    }
    const r=await deepSeek('断流工具测试','low',[],false,'relay',0,'deepseek-flash',undefined,{
      tools:[{type:'function',function:{name:'read_file',parameters:{type:'object'}}}],
      onDelta:()=>{},
      onToolCall:async()=>{executed++;return {ok:true}}
    })
    assert.equal(executed,0)
    assert.match(r.error,/不完整/)
  }
  // v495: local tool exception returned to model instead of disguised network error
  {
    let round=0
    global.fetch=async(_url,opts)=>{
      round++
      const b=JSON.parse(opts.body)
      if(round===1){
        return Response.json({choices:[{finish_reason:'tool_calls',message:{content:'',tool_calls:[{id:'err1',type:'function',function:{name:'read_file',arguments:'{"path":"boom"}'}}]}}]})
      }
      const tm=b.messages.find(m=>m.role==='tool'&&m.tool_call_id==='err1')
      assert.ok(tm&&tm.content.includes('本地工具执行异常')&&tm.content.includes('EACCES boom'))
      return Response.json({choices:[{finish_reason:'stop',message:{content:'已收到工具错误并继续'}}]})
    }
    const r=await deepSeek('工具异常隔离','off',[],false,'relay',0,'deepseek-flash',undefined,{
      tools:[{type:'function',function:{name:'read_file',parameters:{type:'object'}}}],
      onToolCall:async()=>{throw new Error('EACCES boom')}
    })
    assert.equal(r.text,'已收到工具错误并继续')
  }
  // v495: hysteresis dual-watermark pruning skips re-pruning during 3-round cooldown under 96K
  {
    let round=0
    const seenSizes=[]
    global.fetch=async(_url,opts)=>{
      round++
      const b=JSON.parse(opts.body)
      const t1=b.messages.find(m=>m.role==='tool'&&m.tool_call_id==='h1')
      const t2=b.messages.find(m=>m.role==='tool'&&m.tool_call_id==='h2')
      if(t1||t2)seenSizes.push({round,t1:t1?.content.length||0,t2:t2?.content.length||0})
      if(round<=5){
        return Response.json({choices:[{finish_reason:'tool_calls',message:{content:'',tool_calls:[{id:`h${round}`,type:'function',function:{name:'read_file',arguments:'{}'}}]}}]})
      }
      return Response.json({choices:[{finish_reason:'stop',message:{content:'hysteresis ok'}}]})
    }
    await deepSeek('迟滞测试','off',[],false,'relay',0,'deepseek-flash',undefined,{
      tools:[{type:'function',function:{name:'read_file',parameters:{type:'object'}}}],
      onToolCall:async()=>({relPath:'big.txt',content:'x'.repeat(23500)})
    })
    const atR4=seenSizes.find(s=>s.round===4)
    const atR5=seenSizes.find(s=>s.round===5)
    assert.ok(atR4&&atR4.t1<2000,'round 4 should have pruned h1 once total crossed 68K')
    assert.ok(atR5&&atR5.t2>20000,'round 5 should skip re-pruning h2 during cooldown below 96K')
  }
  {
    const {serializeToolResult}=await import('../deepseek.mjs')
    const emoji='🌃',edge=n=>'a'.repeat(n-1)+emoji
    let sent
    global.fetch=async(url,opts)=>{
      sent=JSON.parse(opts.body).messages
      return Response.json({choices:[{finish_reason:'stop',message:{content:'ok'}}]})
    }
    const response=await deepSeek('test','off',[{question:edge(6000),answer:edge(4000)}])
    assert.equal(response.text,'ok')
    assert.deepEqual(sent.slice(1,3).map(m=>[m.content.length,m.content.isWellFormed()]),[[5999,true],[3999,true]])
    assert.equal(serializeToolResult(edge(24000)),'a'.repeat(23999))
    const content=emoji.repeat(17000)
    for(const sample of [{content},{stdout:content},{files:[{content,startLine:1}]}]){
      const raw=serializeToolResult(sample)
      const data=JSON.parse(raw)
      const clipped=data.content??data.stdout??data.files[0].content
      assert(raw.length<=24000 && clipped.length>10000 && clipped.isWellFormed())
    }
  }
  console.log('DeepSeek mocked requests, SSE streaming, tool loop, permissions, errors, stdin, cancellation and v495 hysteresis OK')
} finally {
  process.env.HOME=original
  fs.rmSync(tmp,{recursive:true,force:true})
}
