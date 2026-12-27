import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {spawnSync} from 'node:child_process'
import {DatabaseSync} from 'node:sqlite'
import {plan} from '../brain.mjs'
const u=(input,output,cached=0)=>({input,cached,output})
const last=events=>events.filter(e=>e.usage).at(-1)?.usage
if(process.argv[2]==='child'){
  const {run}=await import('../agent-host.mjs')
  const scenario=process.argv[3]
  const ws=path.join(os.homedir(),'ws')
  const events=[]
  let fetches=0
  global.fetch=async(_url,request)=>{
    const n=++fetches
    let message={content:'{"criteria":"test"}'}, tokens={prompt_tokens:100,completion_tokens:40,total_tokens:140}, reason='stop'
    if(n===2){
      message={content:'',tool_calls:[{id:'t1',type:'function',function:{name:'list_dir',arguments:'{"path":"."}'}}]}
      tokens={prompt_tokens:20,completion_tokens:2,total_tokens:22}
      reason='tool_calls'
    }
    if(n===3){
      // Actual Brain tool response must carry directory truncation metadata.
      const tool=JSON.parse(request.body).messages.find(x=>x.role==='tool')
      const info=JSON.parse(tool.content)
      assert.equal(info.entries.length,120);assert.equal(info.totalEntries,121);assert.equal(info.truncated,true)
      message={content:'{"verdict":"ready","review":"ok","plan":"go"}'}
      tokens={prompt_tokens:30,completion_tokens:3,total_tokens:33}
    }
    return Response.json({choices:[{finish_reason:reason,message}],usage:tokens})
  }
  function transport(kind,emit){
    if(scenario==='fail')throw Error('design failed')
    assert.equal(kind,'acp')
    const config=[
      {id:'mode',currentValue:'plan',options:[{value:'plan'}]},
      {id:'model',currentValue:'gemini-helium',options:[{value:'gemini-helium'}]},
      {id:'thought_level',currentValue:'low',options:[{value:'low'}]}
    ]
    return {cwd:ws,close:async()=>{},send:()=>{},rpc:async(method,p)=>{
      if(method==='initialize')return {protocolVersion:1}
      if(method==='session/new')return {sessionId:'fixture',configOptions:config}
      if(method==='session/set_config_option'){config.find(c=>c.id===p.configId).currentValue=p.value;return {configOptions:config}}
      if(method==='session/prompt'){
        emit({method:'session/update',params:{sessionId:'fixture',update:{sessionUpdate:'agent_message_chunk',content:{type:'text',text:'design'}}}})
        return {stopReason:'end_turn',usage:{input:50,cached:3,output:5}}
      }
      throw Error(method)
    }}
  }
  const invoke=()=>run({action:'run',kind:'brain',model:'helium',reviewer:'flash',workspaceMode:'readonly',workspacePath:ws,text:'offline fixture'},e=>events.push(e),transport)
  if(scenario==='fail'){
    await assert.rejects(invoke(),/design failed/)
    assert.equal(last(events)?.deepseekInput,100)
    assert.equal(last(events)?.deepseekOutput,40)
    assert.equal(fetches,1)
  }else{
    const result=await invoke()
    assert.equal(fetches,3)
    assert.equal(result.usage.deepseekInput,150)
    assert.equal(result.usage.deepseekOutput,45)
    assert.equal(result.usage.agyTokens,55)
    assert.deepEqual(last(events),result.usage)
    assert.deepEqual(events.filter(e=>e.usage).map(e=>e.usage.deepseekInput),[100,100,120,150])
  }
  const db=new DatabaseSync(path.join(os.homedir(),'Library/Application Support/NixiaPublic/deepseek-usage.sqlite'),{readOnly:true})
  try {
    const row=db.prepare('SELECT sum(calls) calls,sum(total) total FROM usage').get()
    assert.equal(row.calls,scenario==='fail'?1:3)
    assert.equal(row.total,scenario==='fail'?140:195)
  }finally{db.close()}
  console.log('Actual Brain host / DeepSeek replacement / SQLite:',scenario,'OK')
}else{
  for(const scenario of ['fail','multi']){
    const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-brain-usage-'))
    try{
      fs.mkdirSync(path.join(home,'.config/nixia'),{recursive:true})
      fs.writeFileSync(path.join(home,'.config/nixia/secrets.json'),'{"dsf_api_key":"local-fixture"}',{mode:0o600})
      fs.mkdirSync(path.join(home,'ws'))
      for(let i=0;i<121;i++)fs.writeFileSync(path.join(home,'ws','item-'+i),'')
      const child=spawnSync(process.execPath,[process.argv[1],'child',scenario],{env:{HOME:home,TZ:'Asia/Shanghai'},encoding:'utf8'})
      assert.equal(child.status,0,child.stdout+child.stderr)
      process.stdout.write(child.stdout)
    }finally{fs.rmSync(home,{recursive:true,force:true})}
  }
  const input={model:'helium',text:'fixture',autoExecute:true,verifyDelivery:true}
  for(const scenario of ['criteria-invalid','review-error','cancel','verify-invalid','success','execute-failure']){
    const events=[],abort=new AbortController()
    const ask=async(msg,_e,_h,_r,_l,_lim,_m,_u,opts)=>{
      if(msg.includes('三条可验证')){
        opts.onUsage?.(u(100,40))
        return {text:scenario==='criteria-invalid'?'not json':'{"criteria":"test"}',usage:u(100,40)}
      }
      if(msg.includes('你是独立验收员')){
        opts.onUsage?.(u(30,3))
        return {text:scenario==='verify-invalid'?'bad':'{"verdict":"pass","summary":"done","issues":[]}',usage:u(30,3)}
      }
      opts.onUsage?.(u(20,2));opts.onUsage?.(u(50,5))
      if(scenario==='cancel'){abort.abort();throw abort.signal.reason}
      if(scenario==='review-error')return {error:'review interrupted'} // 184 abort path has no final usage
      return {text:'{"verdict":"ready","review":"ok","plan":"go"}',usage:u(50,5)}
    }
    const design=async(_p,_r,_delta,onUsage)=>{onUsage?.(u(10,1));return {text:'design',usage:u(10,1)}}
    const execute=async(_p,_r,_delta,onUsage)=>{
      onUsage?.(u(40,4))
      if(scenario==='execute-failure')throw Error('execution failed')
      return {text:'existing output',usage:u(40,4)}
    }
    const invoke=()=>plan(input,e=>events.push(e),abort.signal,design,ask,execute)
    let expected
    if(scenario==='criteria-invalid'){await assert.rejects(invoke(),/验收标准/);expected=140}
    else if(scenario==='review-error'||scenario==='cancel'){await assert.rejects(invoke());expected=206}
    else {
      const r=await invoke()
      expected=scenario==='execute-failure'?250:283
      assert.equal(r.usage.input+r.usage.output,expected)
      assert.equal(r.executed,scenario!=='execute-failure')
      if(scenario==='verify-invalid')assert.equal(r.verifyVerdict,'uncertain')
    }
    const snapshot=last(events)
    assert.equal(snapshot.input+snapshot.output,expected,scenario)
    const totals=events.filter(e=>e.usage).map(e=>e.usage.input+e.usage.output)
    assert.deepEqual(totals,[...new Set(totals)].sort((a,b)=>a-b),scenario+' duplicated or regressed cumulative usage')
  }
  console.log('Brain partial known usage, cumulative multi-round, cancellation, execution failure and verify uncertainty OK')
}
