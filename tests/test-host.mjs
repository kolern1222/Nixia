import assert from 'node:assert/strict'
import {run} from '../agent-host.mjs'
function fake({messages,reply='AGY 正文',used=22,forbidden=false,unsupported=false,hang=false}={}){
  const calls=[]
  let cleaned=false
  const transport=(kind,event)=>{
    const config=[
      {id:'mode',currentValue:'default',options:[{value:'plan'}]},
      {id:'model',currentValue:'gemini-4-neon',options:['gemini-4-neon','gemini-4-carbon','gemini-helium','gemini-4-hydrogen','claude','gemini-pro-orchestrator-neon'].map(value=>({value}))},
      {id:'thought_level',currentValue:'low',options:[{value:'low'},{value:'high'}]}
    ]
    return {cwd:'/empty',close:async()=>{cleaned=true},send:p=>calls.push(p.method),rpc:async(method,p)=>{
      calls.push(method)
      switch(method){
        case 'initialize':return {protocolVersion:1}
        case 'session/new':
          assert.deepEqual(p.mcpServers,[])
          return {sessionId:'native',configOptions:config}
        case 'session/set_config_option':{
          const item=config.find(x=>x.id===p.configId)
          if(!forbidden)item.currentValue=p.value
          if(p.value==='gemini-helium')config[2].options=[{value:'low'}]
          return {configOptions:config}
        }
        case 'session/prompt':
          assert.equal(config[0].currentValue,'plan')
          if(hang)return new Promise(()=>{})
          for(const [sid,key,text] of [['other','agent_message_chunk','private'],['native','agent_thought_chunk','internal'],['native','agent_message_chunk',reply]]){
            event({method:'session/update',params:{sessionId:sid,update:{sessionUpdate:key,content:{type:'text',text}}}})
          }
          return {stopReason:'end_turn'}
        case 'model/list':return {data:[{model:'cx',displayName:'CX',isDefault:true,supportedReasoningEfforts:[{reasoningEffort:'low'}]}]}
        case 'account/rateLimits/read':return {rateLimits:{primary:{usedPercent:used}}}
        case 'thread/start':
          assert.ok(p.ephemeral && p.sandbox==='read-only' && p.approvalPolicy==='never')
          return {thread:{id:'abc'},sandbox:{type:'readOnly',networkAccess:unsupported},model:p.model}
        case 'turn/start':{
          assert.equal(p.input[0].text,'示例')
          const params={threadId:'abc',turn:{id:'t',status:'completed'}}
          event({method:'turn/started',params})
          if(!hang){
            event({method:'item/agentMessage/delta',params:{threadId:'other',delta:'private'}})
            event({method:'item/agentMessage/delta',params:{threadId:'abc',delta:'正文'}})
            for(const item of messages??[{text:'正文',id:'i'}]){
              event({method:'item/completed',params:{...params,item:{type:'agentMessage',phase:'final_answer',...item}}})
            }
            event({method:'turn/completed',params})
          }
          return {turn:{id:'t'}}
        }
        case 'turn/interrupt':return {}
        default:throw new Error(method)
      }
    }}
  }
  return {calls,transport,closed:()=>cleaned}
}
for(const kind of ['codex','acp']){
  const f=fake()
  const req={kind,action:'run',text:'示例'}
  const events=[]
  const out=await run(req,e=>events.push(e),f.transport)
  assert.equal(out.text,kind==='codex'?'正文':'AGY 正文')
  assert.equal(events.filter(e=>e.delta).map(e=>e.delta).join(''),out.text)
  assert.ok(f.closed())
  const abort=new AbortController()
  const paused=fake({hang:true})
  setTimeout(()=>abort.abort(),20)
  await assert.rejects(run(req,()=>{},paused.transport,abort.signal))
  assert.ok(paused.calls.includes(kind==='acp'?'session/cancel':'turn/interrupt') && paused.closed())
  const catalog=fake()
  const list=await run({kind,action:'catalog'},()=>{},catalog.transport)
  assert.equal(list.models.length,kind==='acp'?2:1)
  if(kind==='acp')assert.deepEqual(list.models.map(x=>x.levels),[['low','high'],['low']])
  assert.ok(!catalog.calls.includes('session/prompt')&&!catalog.calls.includes('turn/start'))
  for(const options of (kind==='acp'?[{forbidden:true}]:[{used:80},{unsupported:true}])){
    const invalid=fake(options)
    await assert.rejects(run(req,()=>{},invalid.transport))
    assert.ok(!invalid.calls.includes('session/prompt')&&!invalid.calls.includes('turn/start') && invalid.closed())
  }
}
console.log('Agent host protocol tests OK')
// Check all three actual RPC envelopes without opening clients or paid connections.
{
  const trace=[]
  const replies=['{"criteria":"核对需求"}','候选设计','{"verdict":"ready","review":"可行","plan":"实施清单"}']
  function agy(kind,emit){
    assert.equal(kind,'acp')
    const c=fake().transport(kind,emit)
    let model='gemini-4-neon',effort='low'
    return {...c,rpc:async(method,p)=>{
      if(method==='session/set_config_option'){
        if(p.configId==='model')model=p.value
        if(p.configId==='thought_level')effort=p.value
      }
      if(method!=='session/prompt')return c.rpc(method,p)
      trace.push([model,effort])
      emit({method:'session/update',params:{sessionId:'native',update:{sessionUpdate:'agent_message_chunk',content:{type:'text',text:replies.shift()}}}})
      return {stopReason:'end_turn'}
    }}
  }
  const before=global.fetch
  global.fetch=async()=>assert.fail('Unexpected API call')
  try{
    const out=await run({action:'run',kind:'brain',text:'示'.repeat(2700),reviewer:'helium',model:'neon'},()=>{},agy)
    assert.equal(out.packet,'实施清单')
    assert.deepEqual(trace,[['gemini-helium','low'],['gemini-4-neon','high'],['gemini-helium','low']])
  }finally{global.fetch=before}
  console.log('Full AGY-only transport sequence OK')
}
// v42 context cross-reading & inner ACP stream forwarding
{
  const seenPrompts=[]
  const evts=[]
  const fakeCtx=(kind,emit)=>{
    const c=fake().transport(kind,emit)
    return {...c,rpc:async(method,p)=>{
      if(method==='turn/start')seenPrompts.push(p.input[0].text)
      if(method==='turn/start'){
        const params={threadId:'abc',turn:{id:'t',status:'completed'}}
        emit({method:'turn/started',params})
        emit({method:'item/agentMessage/delta',params:{threadId:'abc',delta:'结合上下文回复'}})
        emit({method:'item/completed',params:{...params,item:{type:'agentMessage',phase:'final_answer',text:'结合上下文回复',id:'i2'}}})
        emit({method:'turn/completed',params})
        return {turn:{id:'t'}}
      }
      return c.rpc(method,p)
    }}
  }
  const r=await run({kind:'codex',action:'run',text:'请复核',context:[{speaker:'Neon',label:'第 1 步',text:'使用 JWT 鉴权'}]},e=>evts.push(e),fakeCtx)
  assert.equal(r.text,'结合上下文回复')
  assert.ok(seenPrompts[0].includes('Neon')&&seenPrompts[0].includes('使用 JWT 鉴权')&&seenPrompts[0].includes('请复核'))
  assert.ok(evts.some(e=>e.payloadPreview&&e.payloadPreview.includes('使用 JWT 鉴权')))
  console.log('Cross-model context projection and payload preview OK')
}
// v42 jailed workspace file read/write + Turbo mode verification
{
  const fs=await import('node:fs')
  const os=await import('node:os')
  const path=await import('node:path')
  const {readJailedFile,writeJailedFile,editJailedFile,isSafeReadOnlyCommand}=await import('../connections.mjs')
  assert.equal(isSafeReadOnlyCommand('ls -la /Users/test'),true)
  assert.equal(isSafeReadOnlyCommand('pwd && ls -F /Users/test'),true)
  assert.equal(isSafeReadOnlyCommand('sw_vers && uname -m && sysctl -n machdep.cpu.brand_string hw.memsize && df -h / && uptime'),true)
  assert.equal(isSafeReadOnlyCommand('top -l 1 && vm_stat'),true)
  assert.equal(isSafeReadOnlyCommand('sysctl -w kern.maxfiles=100'),false)
  assert.equal(isSafeReadOnlyCommand('sysctl kern.maxfiles=100'),false)
  assert.equal(isSafeReadOnlyCommand('top'),false)
  assert.equal(isSafeReadOnlyCommand('find . -exec rm {} +'),false)
  assert.equal(isSafeReadOnlyCommand('find . -delete'),false)
  assert.equal(isSafeReadOnlyCommand('cat ~/.ssh/id_rsa'),false)
  assert.equal(isSafeReadOnlyCommand('echo hi > out.txt'),false)
  assert.equal(isSafeReadOnlyCommand('rm -rf /tmp/x'),false)
  const ws=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'nixia-ws-')))
  const outsideDir=path.join(path.dirname(ws),'nixia-escape-'+process.pid+'-'+Date.now())
  try{
    fs.writeFileSync(path.join(ws,'hello.txt'),'line1\nline2\nline3')
    fs.writeFileSync(path.join(ws,'.env'),'SECRET=123')
    const okRead=readJailedFile(ws,'hello.txt',2,1)
    assert.equal(okRead.content,'line2')
    assert.ok(readJailedFile(ws,'.env').error)
    assert.ok(readJailedFile(ws,'../etc/passwd').error)
    const okWrite=writeJailedFile(ws,'sub/out.txt','updated')
    assert.equal(okWrite.relPath,'sub/out.txt')
    assert.equal(fs.readFileSync(path.join(ws,'sub/out.txt'),'utf8'),'updated')
    assert.ok(writeJailedFile(ws,'.env','bad').error)
    assert.ok(writeJailedFile(ws,'../escape.txt','bad').error)
    // v451: 越界路径与符号链接目录逃逸均不得在工程目录外创建空目录
    const escName='escaped_dir_should_not_exist_'+process.pid
    const escPath=path.join(path.dirname(ws),escName)
    assert.ok(writeJailedFile(ws,'../'+escName+'/sub/a.txt','bad',true).error)
    assert.equal(fs.existsSync(escPath),false)
    fs.mkdirSync(outsideDir,{recursive:true})
    fs.symlinkSync(outsideDir,path.join(ws,'outlink'))
    assert.ok(writeJailedFile(ws,'outlink/newsub/a.txt','bad',true).error)
    assert.equal(fs.existsSync(path.join(outsideDir,'newsub')),false)
    // v451: editJailedFile 不得把 $& / $1 / $$ 当成正则替换符展开
    fs.writeFileSync(path.join(ws,'tpl.txt'),'prefix PLACEHOLDER suffix')
    const edRes=editJailedFile(ws,'tpl.txt','PLACEHOLDER','price=$& token=$1 literal=$$',true)
    assert.equal(edRes.error,undefined)
    assert.equal(fs.readFileSync(path.join(ws,'tpl.txt'),'utf8'),'prefix price=$& token=$1 literal=$$ suffix')
    // Verify Codex Turbo requests workspace-write sandbox
    let seenSandbox=''
    const turboTransport=(kind,emit,opts)=>{
      assert.equal(opts.workspaceMode,'turbo')
      const base=fake().transport(kind,emit)
      return {...base,cwd:ws,workspaceReal:ws,workspaceMode:'turbo',rpc:async(method,p)=>{
        if(method==='thread/start'){
          seenSandbox=p.sandbox
          return {thread:{id:'abc'},sandbox:{type:'workspaceWrite',networkAccess:false},model:p.model}
        }
        if(method==='turn/start'){
          assert.equal(p.sandboxPolicy.type,'workspaceWrite')
          const params={threadId:'abc',turn:{id:'t',status:'completed'}}
          emit({method:'turn/started',params})
          emit({method:'item/completed',params:{...params,item:{type:'fileChange',changes:[{path:'hello.txt'}]}}})
          emit({method:'item/agentMessage/delta',params:{threadId:'abc',delta:'已完成修改'}})
          emit({method:'item/completed',params:{...params,item:{type:'agentMessage',phase:'final_answer',text:'已完成修改',id:'f1'}}})
          emit({method:'turn/completed',params})
          return {turn:{id:'t'}}
        }
        return base.rpc(method,p)
      }}
    }
    const turboOut=await run({kind:'codex',action:'run',text:'修改 hello.txt',workspacePath:ws,workspaceMode:'turbo'},()=>{},turboTransport)
    assert.equal(seenSandbox,'workspace-write')
    assert.ok(turboOut.filesRead?.includes('改动: hello.txt'))
    // v441: verify searchFilesSafe skips binaries/Downloads & dedups noisy AGY read events
    const {searchFilesSafe}=await import('../connections.mjs')
    fs.mkdirSync(path.join(ws,'Downloads'),{recursive:true})
    fs.writeFileSync(path.join(ws,'Downloads','skipme.txt'),'NEEDLE_ONLY_IN_DOWNLOADS')
    fs.writeFileSync(path.join(ws,'pic.png'),'NEEDLE_IN_PNG_FAKE')
    const sRes=searchFilesSafe(ws,'.','NEEDLE',true)
    assert.equal(sRes.matches.length,0)
    // v443: rg 快路径也能精准命中普通源码并屏蔽 .env 敏感文件
    const sHit=searchFilesSafe(ws,'.','line2',true)
    assert.equal(sHit.matches.length,1)
    assert.equal(sHit.matches[0].path,'hello.txt')
    assert.equal(searchFilesSafe(ws,'.','SECRET',true).matches.length,0)
    // v451: rg 遇到单个无权限子目录（退出码 2）时仍保留已有匹配结果
    const lockedDir=path.join(ws,'locked')
    fs.mkdirSync(lockedDir,{recursive:true})
    fs.writeFileSync(path.join(lockedDir,'hidden.txt'),'line2')
    fs.chmodSync(lockedDir,0o000)
    try{
      const partial=searchFilesSafe(ws,'.','line2',true)
      assert.equal(partial.matches.some(m=>m.path==='hello.txt'),true)
      if(fs.existsSync('/opt/homebrew/bin/rg')||fs.existsSync('/usr/local/bin/rg')||fs.existsSync('/usr/bin/rg')){
        assert.equal(partial.engine,'rg')
      }
    }finally{
      fs.chmodSync(lockedDir,0o700)
    }
    const noisyAcp=(kind,emit)=>{
      const base=fake().transport(kind,emit)
      return {...base,cwd:ws,workspaceReal:ws,workspaceMode:'turbo',rpc:async(method,p)=>{
        if(method==='session/prompt'){
          emit({method:'session/update',params:{sessionId:'native',update:{sessionUpdate:'tool_call',title:'Read hello.txt'}}})
          emit({method:'nixia/file_read',params:{path:'Turbo: Read hello.txt',bytes:0}})
          emit({method:'nixia/file_read',params:{path:'读取: hello.txt',bytes:18}})
          emit({method:'session/update',params:{sessionId:'native',update:{sessionUpdate:'agent_message_chunk',content:{type:'text',text:'已读完'}}}})
          return {stopReason:'end_turn'}
        }
        return base.rpc(method,p)
      }}
    }
    const dedupOut=await run({kind:'acp',action:'run',model:'gemini-4-neon',text:'查看 hello.txt',workspacePath:ws,workspaceMode:'turbo'},()=>{},noisyAcp)
    assert.deepEqual(dedupOut.filesRead,['读取: hello.txt'])
    // v451: AGY 权限被拒导致空输出时必须透传拦截原因而非误报「未收到正文」
    const deniedAcp=(kind,emit)=>{
      const base=fake().transport(kind,emit)
      return {...base,cwd:ws,workspaceReal:ws,workspaceMode:'machine-readonly',rpc:async(method,p)=>{
        if(method==='session/prompt'){
          emit({method:'nixia/permission_denied',params:{reason:'只读模式已拦截命令或写入：sysctl -w kern.maxfiles=100',title:'sysctl -w kern.maxfiles=100'}})
          return {stopReason:'end_turn'}
        }
        return base.rpc(method,p)
      }}
    }
    await assert.rejects(
      run({kind:'acp',action:'run',model:'gemini-4-neon',text:'检查电脑',workspaceMode:'machine-readonly'},()=>{},deniedAcp),
      /只读模式已拦截命令或写入：sysctl -w kern\.maxfiles=100/
    )
    console.log('Workspace jail, Turbo sandbox mode, safe search skip, read dedup, no-mkdir escape, edit $ literal & permission denied propagation OK')
  }finally{
    fs.rmSync(outsideDir,{recursive:true,force:true})
    fs.rmSync(ws,{recursive:true,force:true})
  }
}
// Persistent threads are opt-in. No retry or prompt after a failed resume.
for(const kind of ['codex','acp']){
  const base={kind,action:'run',text:'示例',native:true,workspaceMode:'readonly',workspacePath:process.cwd()}
  const methods=[]
  let invalid=false
  function transport(kind,emit){
    const c=fake().transport(kind,emit)
    const cwd=process.cwd()
    return {...c,cwd,workspaceMode:'readonly',rpc:async(m,p)=>{
      methods.push(m)
      if(m==='initialize')return {protocolVersion:1,agentCapabilities:{sessionCapabilities:{resume:{}}}}
      if(m==='session/resume'){
        assert.equal(p.sessionId,'native')
        const session=await c.rpc('session/new',p)
        return {...session,sessionId:invalid?'other':'native'}
      }
      if(m==='thread/start'||m==='thread/resume'){
        if(m==='thread/start')assert.equal(p.ephemeral,false)
        else assert.equal(p.threadId,'abc')
        return {cwd,thread:{id:'abc',turns:[{id:invalid?'other':'t',status:'completed'}]},sandbox:{type:'readOnly',networkAccess:false},model:p.model}
      }
      if(m==='turn/start'){
        emit({method:'turn/started',params:{threadId:'abc',turn:{id:'t'}}})
        emit({method:'thread/tokenUsage/updated',params:{threadId:'abc',turnId:'t',tokenUsage:{last:{inputTokens:512,cachedInputTokens:128}}}})
      }
      return c.rpc(m,p)
    }}
  }
  const first=await run(base,()=>{},transport)
  if(kind==='codex')assert.deepEqual(first.usage,{input:512,cached:128})
  methods.length=0
  const next={...base,priorSession:first.nativeSession}
  const resumed=await run(next,()=>{},transport)
  assert.equal(resumed.nativeSession.id,first.nativeSession.id)
  assert.ok(methods.includes(kind==='codex'?'thread/resume':'session/resume'))
  assert.ok(!methods.includes('thread/start')&&!methods.includes('session/new'))
  methods.length=0
  invalid=true
  await assert.rejects(run(next,()=>{},transport),/记录不完整|未确认原会话/)
  await assert.rejects(run({...next,workspaceMode:'turbo'},()=>{},transport),/运行环境/)
  await assert.rejects(run({...next,priorSession:{...next.priorSession,model:'other'}},()=>{},transport))
  assert.ok(!methods.some(m=>['turn/start','session/prompt','thread/start','session/new'].includes(m)))
}
console.log('Native session IDs, stale history, cached token counts, scope mismatch, no implicit fallback OK')

// v458: toolEvent / toolTraces & multimodal image input forwarding
{
  const fsMod=await import('node:fs')
  const pathMod=await import('node:path')
  const osMod=await import('node:os')
  const tmpImg=pathMod.join(osMod.tmpdir(),'nixia-v458-test.png')
  // 1x1 valid PNG bytes
  fsMod.writeFileSync(tmpImg,Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==','base64'))
  try{
    // Codex: localImage + commandExecution + fileChange toolEvent
    const codexEvents=[]
    let capturedTurnInput=null
    const codexImgTransport=(kind,emit)=>{
      const base=fake().transport(kind,emit)
      return {...base,cwd:process.cwd(),workspaceReal:process.cwd(),workspaceMode:'turbo',rpc:async(m,p)=>{
        if(m==='thread/start')return {cwd:process.cwd(),thread:{id:'img-t'},sandbox:{type:'workspaceWrite',networkAccess:false},model:p.model}
        if(m==='turn/start'){
          capturedTurnInput=p.input
          emit({method:'turn/started',params:{threadId:'img-t',turn:{id:'tu-1'}}})
          emit({method:'item/started',params:{threadId:'img-t',turnId:'tu-1',item:{id:'c1',type:'commandExecution',command:'echo hi'}}})
          emit({method:'item/completed',params:{threadId:'img-t',turnId:'tu-1',item:{id:'c1',type:'commandExecution',command:'echo hi',aggregatedOutput:'hi\n',exitCode:0,durationMs:42,status:'completed'}}})
          emit({method:'item/completed',params:{threadId:'img-t',turnId:'tu-1',item:{id:'f1',type:'fileChange',changes:[{path:'a.swift',diff:'+let x=1'}],status:'completed'}}})
          emit({method:'item/completed',params:{threadId:'img-t',turnId:'tu-1',item:{id:'c2',type:'commandExecution',command:'pwd',changes:[{path:'a.swift',diff:'+let x=1'}],status:'cancelled'}}})
          emit({method:'item/completed',params:{threadId:'img-t',turnId:'tu-1',item:{id:'f2',type:'fileChange',changes:[{path:'a.swift',diff:'+let x=1'}],status:'interrupted'}}})
          emit({method:'item/completed',params:{threadId:'img-t',turnId:'tu-1',item:{id:'m1',type:'agentMessage',phase:'final_answer',text:'ok'}}})
          emit({method:'turn/completed',params:{threadId:'img-t',turn:{id:'tu-1',status:'completed'}}})
          return {turn:{id:'tu-1'}}
        }
        return base.rpc(m,p)
      }}
    }
    const cxRes=await run({kind:'codex',action:'run',text:'看图',workspacePath:process.cwd(),workspaceMode:'turbo',images:[{path:tmpImg,mimeType:'image/png',name:'test.png'}]},e=>codexEvents.push(e),codexImgTransport)
    assert.ok(capturedTurnInput.some(x=>x.type==='localImage' && x.path===fsMod.realpathSync(tmpImg)))
    assert.equal(cxRes.toolTraces.length,4)
    assert.deepEqual(cxRes.toolTraces.slice(2).map(t=>t.status),['failed','failed'])
    assert.equal(cxRes.toolTraces[0].kind,'command')
    assert.equal(cxRes.toolTraces[0].exitCode,0)
    assert.equal(cxRes.toolTraces[0].durationMs,42)
    assert.ok(cxRes.toolTraces[0].output.includes('hi'))
    assert.equal(cxRes.toolTraces[1].kind,'edit')
    assert.ok(cxRes.toolTraces[1].output.includes('+let x=1'))
    assert.ok(codexEvents.some(e=>e.toolEvent?.id==='c1' && e.toolEvent?.status==='running'))
    assert.ok(codexEvents.some(e=>e.toolEvent?.id==='c1' && e.toolEvent?.status==='done'))

    // AGY: base64 image + tool_call_update toolEvent
    let capturedAcpPrompt=null
    const agyImgTransport=(kind,emit)=>{
      const base=fake().transport(kind,emit)
      return {...base,cwd:process.cwd(),workspaceReal:process.cwd(),workspaceMode:'machine-readonly',rpc:async(m,p)=>{
        if(m==='session/prompt'){
          capturedAcpPrompt=p.prompt
          emit({method:'session/update',params:{sessionId:p.sessionId,update:{sessionUpdate:'tool_call',toolCallId:'tc1',kind:'execute',title:'ls',rawInput:{command:'ls -la'}}}})
          emit({method:'session/update',params:{sessionId:p.sessionId,update:{sessionUpdate:'tool_call_update',toolCallId:'tc1',status:'completed',content:[{type:'text',text:'README.md'}]}}})
          emit({method:'session/update',params:{sessionId:p.sessionId,update:{sessionUpdate:'tool_call_update',toolCallId:'tc1',title:'Details'}}})
          emit({method:'session/update',params:{sessionId:p.sessionId,update:{sessionUpdate:'agent_message_chunk',content:{type:'text',text:'done'}}}})
          return {stopReason:'end_turn'}
        }
        return base.rpc(m,p)
      }}
    }
    const agyRes=await run({kind:'acp',action:'run',model:'gemini-4-neon',text:'看图',workspaceMode:'machine-readonly',images:[{path:tmpImg,mimeType:'image/png',name:'test.png'}]},()=>{},agyImgTransport)
    assert.ok(capturedAcpPrompt.some(x=>x.type==='image' && x.mimeType==='image/png' && x.data.length>20))
    assert.equal(agyRes.toolTraces.length,1)
    assert.equal(agyRes.toolTraces[0].title,'Details')
    assert.equal(agyRes.toolTraces[0].status,'done')
    assert.ok(agyRes.toolTraces[0].output.includes('README.md'))
    console.log('v458 toolEvent / toolTraces & multimodal image forwarding OK')

    // v459: Codex extended token usage (output, reasoning, modelContextWindow) & title/compact validation
    let capturedWinRes=null
    const codexWinTransport=(kind,emit)=>{
      const base=fake().transport(kind,emit)
      return {...base,cwd:process.cwd(),workspaceReal:process.cwd(),workspaceMode:'turbo',rpc:async(m,p)=>{
        if(m==='thread/start')return {cwd:process.cwd(),thread:{id:'u-t'},sandbox:{type:'workspaceWrite',networkAccess:false},model:p.model}
        if(m==='turn/start'){
          emit({method:'turn/started',params:{threadId:'u-t',turn:{id:'tu-u'}}})
          emit({method:'thread/tokenUsage/updated',params:{threadId:'u-t',turnId:'tu-u',tokenUsage:{modelContextWindow:200000,last:{inputTokens:4000,cachedInputTokens:1000,outputTokens:600,reasoningOutputTokens:150}}}})
          emit({method:'item/completed',params:{threadId:'u-t',turnId:'tu-u',item:{id:'m1',type:'agentMessage',phase:'final_answer',text:'ok'}}})
          emit({method:'turn/completed',params:{threadId:'u-t',turn:{id:'tu-u',status:'completed'}}})
          return {turn:{id:'tu-u'}}
        }
        return base.rpc(m,p)
      }}
    }
    capturedWinRes=await run({kind:'codex',action:'run',text:'查用量',workspacePath:process.cwd(),workspaceMode:'turbo'},()=>{},codexWinTransport)
    assert.deepEqual(capturedWinRes.usage,{input:4000,cached:1000,output:600,reasoning:150,contextWindow:200000})
    await assert.rejects(run({kind:'deepseek',action:'title',text:''},()=>{}),/标题材料长度无效/)
    await assert.rejects(run({kind:'deepseek',action:'compact',text:''},()=>{}),/压缩材料长度无效/)
    console.log('v459 extended Codex usage & title/compact validation OK')

    // v461: dangling symlink write block, hardened read-only command filter, extended sensitive paths, 10k char input
    const conn=await import('../connections.mjs')
    const symDir=fsMod.realpathSync(fsMod.mkdtempSync(pathMod.join(osMod.tmpdir(),'nixia-sym-')))
    try{
      const dangLink=pathMod.join(symDir,'escape.txt')
      fsMod.symlinkSync(pathMod.join(fsMod.realpathSync(osMod.tmpdir()),'nonexistent-outside-target-v461.txt'),dangLink)
      const wr=conn.writeJailedFile(symDir,'escape.txt','blocked',true)
      assert.match(wr.error||'',/符号链接/)
    }finally{
      try{fsMod.rmSync(symDir,{recursive:true,force:true})}catch{}
    }
    assert.equal(conn.isSafeReadOnlyCommand('rg --pre=/bin/sh foo .'),false)
    assert.equal(conn.isSafeReadOnlyCommand('git diff --output=/tmp/out.txt'),false)
    assert.equal(conn.isSafeReadOnlyCommand('git -c core.pager=sh status'),false)
    assert.equal(conn.isSafeReadOnlyCommand('cat ~/.s*/id_rsa'),false)
    assert.equal(conn.isSensitivePath('/Users/test/.codex/auth.json'),true)
    assert.equal(conn.isSensitivePath('/Users/test/.npmrc'),true)
    assert.equal(conn.isSensitivePath('/Users/test/Library/Application Support/NixiaPublic/tasks.sqlite'),true)
    assert.equal(conn.isSensitivePath('/Users/test/Library/Application Support/NixiaPublic/tasks.sqlite-wal'),true)
    const longRes=await run({kind:'codex',action:'run',text:'长'.repeat(10000),workspacePath:process.cwd(),workspaceMode:'turbo'},()=>{},codexWinTransport)
    assert.equal(longRes.text,'ok')
    console.log('v461 dangling symlink, readonly cmd filter, sensitive paths & 10k input OK')

    // v463: bypassQuota overrides Codex floor (including 0% left & Brain Stage 4 turbo execution)
    const low85=fake({used:85})
    await assert.rejects(run({kind:'codex',action:'run',text:'示例',codexFloor:'20'},()=>{},low85.transport),/剩余额度不超过/)
    assert.ok(low85.closed())
    const bypass85=fake({used:85})
    const b85Res=await run({kind:'codex',action:'run',text:'示例',codexFloor:'20',bypassQuota:true},()=>{},bypass85.transport)
    assert.equal(b85Res.text,'正文')
    assert.ok(!bypass85.calls.includes('account/rateLimits/read') && bypass85.closed())
    const bypass100=fake({used:100})
    const b100Res=await run({kind:'codex',action:'run',text:'示例',codexFloor:'20',bypassQuota:true},()=>{},bypass100.transport)
    assert.equal(b100Res.text,'正文')
    assert.ok(!bypass100.calls.includes('account/rateLimits/read') && bypass100.closed())
    const brainStage4=(used,expectRateRead)=>{
      const replies=['{"criteria":"核对需求"}','候选设计','{"verdict":"ready","review":"可行","plan":"实施清单"}']
      const seenRate=[]
      const t=(kind,emit)=>{
        if(kind==='acp'){
          const c=fake().transport('acp',emit)
          return {...c,cwd:process.cwd(),workspaceReal:process.cwd(),workspaceMode:'readonly',rpc:async(m,p)=>{
            if(m==='session/prompt'){
              for(const update of [
                {sessionUpdate:'tool_call',toolCallId:'reused',title:'阶段'+replies.length},
                {sessionUpdate:'tool_call_update',toolCallId:'reused',status:'completed'}
              ])emit({method:'session/update',params:{sessionId:'native',update}})
              emit({method:'session/update',params:{sessionId:'native',update:{sessionUpdate:'agent_message_chunk',content:{type:'text',text:replies.shift()}}}})
              return {stopReason:'end_turn'}
            }
            return c.rpc(m,p)
          }}
        }
        const c=fake({used}).transport('codex',emit)
        return {...c,cwd:process.cwd(),workspaceReal:process.cwd(),workspaceMode:'turbo',rpc:async(m,p)=>{
          if(m==='model/list')return {data:[{model:'cx',displayName:'CX',isDefault:true,supportedReasoningEfforts:[{reasoningEffort:'low'},{reasoningEffort:'medium'}]}]}
          if(m==='account/rateLimits/read'){seenRate.push(true);return {rateLimits:{primary:{usedPercent:used}}}}
          if(m==='thread/start')return {cwd:process.cwd(),thread:{id:'s4'},sandbox:{type:'workspaceWrite',networkAccess:false},model:p.model}
          if(m==='turn/start'){
            const params={threadId:'s4',turn:{id:'ts4',status:'completed'}}
            emit({method:'turn/started',params})
            emit({method:'item/completed',params:{...params,item:{type:'agentMessage',phase:'final_answer',text:'阶段4已完成',id:'m4'}}})
            emit({method:'item/completed',params:{...params,item:{type:'commandExecution',id:'reused',command:'echo ok',exitCode:0}}})
            emit({method:'turn/completed',params})
            return {turn:{id:'ts4'}}
          }
          return c.rpc(m,p)
        }}
      }
      return {t,seenRate}
    }
    const b4Blocked=brainStage4(95,true)
    const b4BlockedOut=await run({kind:'brain',action:'run',text:'执行测试',reviewer:'helium',model:'neon',lead:'astra',autoExecute:true,workspacePath:process.cwd(),workspaceMode:'turbo',codexFloor:'20'},()=>{},b4Blocked.t)
    assert.equal(b4BlockedOut.executed,false)
    assert.match(b4BlockedOut.stages.find(s=>s.id==='execute')?.error||'',/剩余额度不超过/)
    assert.ok(b4Blocked.seenRate.length===1)
    const b4Bypass=brainStage4(95,false)
    const liveTools=[]
    const b4Out=await run({kind:'brain',action:'run',text:'执行测试',reviewer:'helium',model:'neon',lead:'astra',autoExecute:true,workspacePath:process.cwd(),workspaceMode:'turbo',codexFloor:'20',bypassQuota:true},e=>{if(e.toolEvent)liveTools.push(e.toolEvent)},b4Bypass.t)
    assert.equal(b4Out.executed,true)
    assert.deepEqual(b4Out.toolTraces.map(t=>t.title),['阶段3','阶段2','阶段1','执行命令'])
    assert.equal(new Set(liveTools.map(t=>t.id)).size,4)
    assert.deepEqual([...new Map(liveTools.map(t=>[t.id,t])).values()],b4Out.toolTraces)
    assert.ok(b4Bypass.seenRate.length===0)
    console.log('v463 bypassQuota override (Codex 85%/100% & Brain Stage 4) OK')

    // v464: quote-aware readonly filter, extended sensitive paths, runShellTurbo abort/timeout/jail/truncate & async search
    const {isSafeReadOnlyCommand:isRO,isSensitivePath:isSens,runShellTurbo:runSh,searchFilesSafeAsync}=await import('../connections.mjs')
    assert.equal(isRO('rg "foo|bar" .'),true)
    assert.equal(isRO('grep "a->b" file.swift'),true)
    assert.equal(isRO("rg 'x < y' src"),true)
    assert.equal(isRO('rg "foo" . > out.txt'),false)
    assert.equal(isRO('echo "$(whoami)"'),false)
    assert.equal(isRO('rg "unclosed'),false)
    assert.equal(isRO('cat ~/.zsh_history'),false)
    assert.equal(isRO('cat ~/.docker/config.json'),false)
    assert.equal(isSens('/Users/test/.zsh_history'),true)
    assert.equal(isSens('/Users/test/.bash_history'),true)
    assert.equal(isSens('/Users/test/.docker/config.json'),true)
    assert.equal(isSens('/Users/test/.pypirc'),true)
    const shWs=fsMod.realpathSync(fsMod.mkdtempSync(pathMod.join(osMod.tmpdir(),'nixia-sh-')))
    try{
      fsMod.writeFileSync(pathMod.join(shWs,'findme.txt'),'HELLO_V464\n')
      fsMod.writeFileSync(pathMod.join(shWs,'.env'),'SECRET_V464=1\n')
      const escCwd=await runSh(shWs,'pwd','../',{jailed:true})
      assert.match(escCwd.error||'',/超出已授权/)
      const trunc=await runSh(shWs,'head -c 15000 /dev/zero | tr "\\0" "a"',undefined,{jailed:true})
      assert.equal(trunc.stdoutTruncated,true)
      assert.ok(trunc.stdout.includes('已截断'))
      const abortCtrl=new AbortController()
      const t0=Date.now()
      setTimeout(()=>abortCtrl.abort(),80)
      const abRes=await runSh(shWs,'sleep 10',undefined,{jailed:true,signal:abortCtrl.signal})
      assert.equal(abRes.aborted,true)
      assert.equal(abRes.exitCode,130)
      assert.ok(Date.now()-t0<2500)
      const toRes=await runSh(shWs,'sleep 10',undefined,{jailed:true,timeoutMs:180})
      assert.equal(toRes.timedOut,true)
      assert.equal(toRes.exitCode,124)
      const sr=await searchFilesSafeAsync(shWs,'.','HELLO_V464',true)
      assert.ok(sr.matches.some(m=>m.path==='findme.txt'))
      assert.equal((await searchFilesSafeAsync(shWs,'.','SECRET_V464',true)).matches.length,0)
      const {gitVerifySummary}=await import('../connections.mjs')
      assert.equal(await gitVerifySummary(shWs),'')
      const {execFileSync}=await import('node:child_process')
      execFileSync('/usr/bin/git',['-C',shWs,'init','-q'])
      execFileSync('/usr/bin/git',['-C',shWs,'config','user.email','t@e.com'])
      execFileSync('/usr/bin/git',['-C',shWs,'config','user.name','T'])
      execFileSync('/usr/bin/git',['-C',shWs,'add','-f','findme.txt','.env'])
      execFileSync('/usr/bin/git',['-C',shWs,'commit','-qm','init'])
      assert.equal(await gitVerifySummary(shWs),'[工作区相对基线无文件改动]')
      const baseRef=execFileSync('/usr/bin/git',['-C',shWs,'rev-parse','HEAD'],{encoding:'utf8'}).trim()
      fsMod.writeFileSync(pathMod.join(shWs,'findme.txt'),'HELLO_V471_HUNK\n')
      fsMod.writeFileSync(pathMod.join(shWs,'.env'),'SECRET_V470=2\n')
      const vs=await gitVerifySummary(shWs,baseRef)
      assert.ok(vs.includes('findme.txt')&&vs.includes('+HELLO_V471_HUNK'))
      assert.ok(!vs.includes('.env'))
    }finally{
      try{fsMod.rmSync(shWs,{recursive:true,force:true})}catch{}
    }
    console.log('v464 quote-aware readonly filter, shell abort/timeout/jail/truncate & async search OK')
  }finally{
    try{fsMod.rmSync(tmpImg,{force:true})}catch{}
  }
}

// v480: readJailedFile line metadata, editJailedFile ambiguity guard + replaceAll, runShellTurbo onOutput/timeoutMs & Codex fullNative
{
  const fs=await import('node:fs')
  const path=await import('node:path')
  const os=await import('node:os')
  const {readJailedFile,editJailedFile,runShellTurbo}=await import('../connections.mjs')
  const ws8=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'nixia-v480-')))
  try{
    fs.writeFileSync(path.join(ws8,'lines.txt'),'a\nb\nc\nd\ne')
    const full=readJailedFile(ws8,'lines.txt')
    assert.equal(full.content,'a\nb\nc\nd\ne')
    assert.equal(full.totalLines,5)
    assert.equal(full.startLine,1)
    assert.equal(full.endLine,5)
    assert.equal(full.truncated,false)
    const slice=readJailedFile(ws8,'lines.txt',2,2)
    assert.equal(slice.content,'b\nc')
    assert.equal(slice.totalLines,5)
    assert.equal(slice.startLine,2)
    assert.equal(slice.endLine,3)
    assert.equal(slice.truncated,true)

    fs.writeFileSync(path.join(ws8,'dup.txt'),'FOO=1\nBAR=2\nFOO=3\n')
    const ambig=editJailedFile(ws8,'dup.txt','FOO','BAZ',true)
    assert.match(ambig.error||'',/匹配到 2 处/)
    assert.equal(fs.readFileSync(path.join(ws8,'dup.txt'),'utf8'),'FOO=1\nBAR=2\nFOO=3\n')
    const repAll=editJailedFile(ws8,'dup.txt','FOO','$$$&',true,{replaceAll:true})
    assert.equal(repAll.error,undefined)
    assert.equal(repAll.replacements,2)
    assert.equal(fs.readFileSync(path.join(ws8,'dup.txt'),'utf8'),'$$$&=1\nBAR=2\n$$$&=3\n')

    const tails=[]
    const shOut=await runShellTurbo(ws8,'echo FIRST_CHUNK; sleep 0.6; echo SECOND_CHUNK',undefined,{
      jailed:true,
      timeoutMs:10000,
      onOutput:t=>tails.push(t)
    })
    assert.equal(shOut.exitCode,0)
    assert.ok(shOut.stdout.includes('FIRST_CHUNK')&&shOut.stdout.includes('SECOND_CHUNK'))
    assert.ok(tails.length>=1 && tails.some(t=>t.includes('FIRST_CHUNK')))

    // Codex fullNative: true omits config.web_search and enables networkAccess inside workspaceWrite
    let seenOpts=null, seenStartParams=null, seenTurnSandbox=null
    const fnTransport=(kind,emit,opts)=>{
      seenOpts=opts
      const base=fake().transport(kind,emit)
      return {...base,cwd:ws8,workspaceReal:ws8,workspaceMode:'turbo',fullNative:true,rpc:async(method,p)=>{
        if(method==='thread/start'){
          seenStartParams=p
          return {thread:{id:'fn1'},sandbox:{type:'workspaceWrite',networkAccess:true},model:p.model}
        }
        if(method==='turn/start'){
          seenTurnSandbox=p.sandboxPolicy
          const params={threadId:'fn1',turn:{id:'t1',status:'completed'}}
          emit({method:'turn/started',params})
          emit({method:'item/completed',params:{...params,item:{type:'agentMessage',phase:'final_answer',text:'fullNative ok',id:'m1'}}})
          emit({method:'turn/completed',params})
          return {turn:{id:'t1'}}
        }
        return base.rpc(method,p)
      }}
    }
    const fnRes=await run({kind:'codex',action:'run',text:'check fullNative',workspacePath:ws8,workspaceMode:'turbo',fullNative:true,codexFloor:'20'},()=>{},fnTransport)
    assert.equal(fnRes.text,'fullNative ok')
    assert.equal(seenOpts?.fullNative,true)
    assert.equal(seenStartParams?.config,undefined)
    assert.equal(seenTurnSandbox?.networkAccess,true)

    // Default fullNative=false preserves conservative config.web_search='disabled' and networkAccess=false
    let defOpts=null, defStartParams=null, defTurnSandbox=null
    const defTransport=(kind,emit,opts)=>{
      defOpts=opts
      const base=fake().transport(kind,emit)
      return {...base,cwd:ws8,workspaceReal:ws8,workspaceMode:'turbo',rpc:async(method,p)=>{
        if(method==='thread/start'){
          defStartParams=p
          return {thread:{id:'df1'},sandbox:{type:'workspaceWrite',networkAccess:false},model:p.model}
        }
        if(method==='turn/start'){
          defTurnSandbox=p.sandboxPolicy
          const params={threadId:'df1',turn:{id:'t2',status:'completed'}}
          emit({method:'turn/started',params})
          emit({method:'item/completed',params:{...params,item:{type:'agentMessage',phase:'final_answer',text:'default ok',id:'m2'}}})
          emit({method:'turn/completed',params})
          return {turn:{id:'t2'}}
        }
        return base.rpc(method,p)
      }}
    }
    await run({kind:'codex',action:'run',text:'check default',workspacePath:ws8,workspaceMode:'turbo',codexFloor:'20'},()=>{},defTransport)
    assert.equal(defOpts?.fullNative,false)
    assert.equal(defStartParams?.config?.web_search,'disabled')
    assert.equal(defTurnSandbox?.networkAccess,false)
    console.log('v480 read metadata, edit ambiguity/replaceAll, shell onOutput & Codex fullNative OK')
  }finally{
    try{fs.rmSync(ws8,{recursive:true,force:true})}catch{}
  }
}

// v481: sensitivePath precision, readJailedFile >256KB paging, search >64KB, shell head+tail+liveTail+bad cwd, gitVerifySummary untracked preview, serializeToolResult & rpc idleReset
{
  const fs=await import('node:fs')
  const path=await import('node:path')
  const os=await import('node:os')
  const {execFileSync}=await import('node:child_process')
  const {isSensitivePath,readJailedFile,searchFilesSafeAsync,runShellTurbo,gitVerifySummary,connect}=await import('../connections.mjs')
  const {serializeToolResult}=await import('../deepseek.mjs')
  // sensitivePath precision
  assert.equal(isSensitivePath('.env.example'),false)
  assert.equal(isSensitivePath('app/.env.sample'),false)
  assert.equal(isSensitivePath('src/credentials.ts'),false)
  assert.equal(isSensitivePath('grep -rn credentials.ts src/'),false)
  assert.equal(isSensitivePath('.env'),true)
  assert.equal(isSensitivePath('.env.local'),true)
  assert.equal(isSensitivePath('.env.example.local'),true)
  assert.equal(isSensitivePath('credentials.json'),true)
  assert.equal(isSensitivePath('~/.ssh/id_rsa'),true)

  const ws81=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'nixia-v481-')))
  try{
    // >256KB file: full read rejected with paging hint, slice succeeds, limit-only starts at line 1
    const bigLines=Array.from({length:6000},(_,i)=>`line_${i+1}_`+'x'.repeat(45))
    fs.writeFileSync(path.join(ws81,'big.txt'),bigLines.join('\n'))
    const bigFull=readJailedFile(ws81,'big.txt')
    assert.match(bigFull.error||'',/分段读取/)
    const bigSlice=readJailedFile(ws81,'big.txt',5998,3)
    assert.equal(bigSlice.error,undefined)
    assert.equal(bigSlice.startLine,5998)
    assert.equal(bigSlice.endLine,6000)
    assert.ok(bigSlice.content.startsWith('line_5998_'))
    const bigHead=readJailedFile(ws81,'big.txt',undefined,2)
    assert.equal(bigHead.startLine,1)
    assert.equal(bigHead.endLine,2)
    assert.equal(bigHead.truncated,true)

    // The optional rg engine searches up to 512 KiB; the bounded JS fallback
    // intentionally reads only files <=64 KiB. Both must find the small file.
    fs.writeFileSync(path.join(ws81,'large.swift'),'// pad\n'.repeat(11000)+'NEEDLE_V481_LARGE\n')
    fs.writeFileSync(path.join(ws81,'small.swift'),'// pad\nNEEDLE_V481_LARGE\n')
    assert.ok(fs.statSync(path.join(ws81,'large.swift')).size>65536)
    const rgPath=['/opt/homebrew/bin/rg','/usr/local/bin/rg','/usr/bin/rg'].find(p=>fs.existsSync(p))
    let rgAvailable=false
    if(rgPath){
      try{execFileSync(rgPath,['--version'],{stdio:'ignore',timeout:2000});rgAvailable=true}catch{}
    }
    const srBig=await searchFilesSafeAsync(ws81,'.','NEEDLE_V481_LARGE',true)
    assert.equal(srBig.error,undefined)
    assert.equal(srBig.engine,rgAvailable?'rg':undefined,'unexpected search engine')
    const expectedHits=[{path:'small.swift',line:2,snippet:'NEEDLE_V481_LARGE'}]
    if(rgAvailable)expectedHits.unshift({path:'large.swift',line:11001,snippet:'NEEDLE_V481_LARGE'})
    assert.deepEqual(srBig.matches.slice().sort((a,b)=>a.path.localeCompare(b.path)),expectedHits,rgAvailable?'rg large file coverage':'JS fallback coverage')
    assert.equal(Boolean(srBig.truncated),false)
    console.log('v481 search engine:',rgAvailable?'rg (>64 KiB hit)':'JS fallback (64 KiB read budget)')

    // runShellTurbo head+tail retention + non-frozen liveTail past 12KB + non-existent cwd error
    const badCwd=await runShellTurbo(ws81,'pwd',path.join(ws81,'does-not-exist'),{jailed:false})
    assert.match(badCwd.error||'',/不存在/)
    const tails=[]
    const htRes=await runShellTurbo(
      ws81,
      'echo HEAD_MARK; head -c 16000 /dev/zero | tr "\\0" "m"; sleep 0.6; echo TAIL_MARK_V481; sleep 0.6',
      undefined,
      {jailed:false,timeoutMs:10000,onOutput:t=>tails.push(t)}
    )
    assert.equal(htRes.exitCode,0)
    assert.equal(htRes.stdoutTruncated,true)
    assert.ok(htRes.stdout.includes('HEAD_MARK'))
    assert.ok(htRes.stdout.includes('已截断'))
    assert.ok(htRes.stdout.includes('TAIL_MARK_V481'))
    assert.ok(tails.some(t=>t.includes('TAIL_MARK_V481')))

    // gitVerifySummary previews small untracked file while excluding .env
    execFileSync('/usr/bin/git',['-C',ws81,'init','-q'])
    execFileSync('/usr/bin/git',['-C',ws81,'config','user.email','t@e.com'])
    execFileSync('/usr/bin/git',['-C',ws81,'config','user.name','T'])
    fs.writeFileSync(path.join(ws81,'base.txt'),'v0\n')
    execFileSync('/usr/bin/git',['-C',ws81,'add','base.txt'])
    execFileSync('/usr/bin/git',['-C',ws81,'commit','-qm','init'])
    fs.writeFileSync(path.join(ws81,'new_small.txt'),'UNTRACKED_BODY_V481\n')
    fs.writeFileSync(path.join(ws81,'.env'),'TOP_SECRET=1\n')
    const vs81=await gitVerifySummary(ws81)
    assert.ok(vs81.includes('新增未跟踪文件预览')&&vs81.includes('UNTRACKED_BODY_V481'))
    assert.ok(!vs81.includes('TOP_SECRET'))

    // serializeToolResult keeps valid JSON and preserves line metadata on huge read_file result
    const hugeObj={content:'z'.repeat(40000),relPath:'huge.swift',totalLines:1200,startLine:1,endLine:1200,truncated:false}
    const serialized=serializeToolResult(hugeObj,24000)
    assert.ok(serialized.length<=24000)
    const parsed=JSON.parse(serialized)
    assert.equal(parsed.relPath,'huge.swift')
    assert.equal(parsed.totalLines,1200)
    assert.equal(parsed.truncated,true)
    assert.ok(parsed.content.includes('已截断'))
    console.log('v481 sensitivePath, >256KB paging, >64KB search, shell head+tail+liveTail, untracked verify & JSON-safe tool truncation OK')

    // v482: serializeToolResult escaped-JS binary-search cap (no fake error), undefined safety, edit 300KB file, search .env.example
    const {editJailedFile}=await import('../connections.mjs')
    assert.equal(serializeToolResult(undefined),'null')
    const realJs='const a = "hello";\n'.repeat(1500)
    const serJs=serializeToolResult({content:realJs,relPath:'a.js',totalLines:1500,startLine:1,endLine:1500},24000)
    assert.ok(serJs.length<=24000,`expected <=24000, got ${serJs.length}`)
    const parsedJs=JSON.parse(serJs)
    assert.equal(parsedJs.error,undefined)
    assert.equal(parsedJs.relPath,'a.js')
    assert.equal(parsedJs.totalLines,1500)
    assert.equal(parsedJs.truncated,true)
    const file300k='var x = 1;\n'.repeat(28000)+'UNIQUE_TAIL_V482\n'
    fs.writeFileSync(path.join(ws81,'mid300k.js'),file300k)
    const ed300=editJailedFile(ws81,'mid300k.js','UNIQUE_TAIL_V482','EDITED_V482',true)
    assert.equal(ed300.error,undefined)
    assert.ok(fs.readFileSync(path.join(ws81,'mid300k.js'),'utf8').includes('EDITED_V482'))
    fs.writeFileSync(path.join(ws81,'.env.example'),'PUBLIC_SAMPLE_V482=1\n')
    const srEnvEx=await searchFilesSafeAsync(ws81,'.','PUBLIC_SAMPLE_V482',true)
    assert.ok(srEnvEx.matches.some(m=>m.path==='.env.example'))
    const srEnvReal=await searchFilesSafeAsync(ws81,'.','TOP_SECRET',true)
    assert.equal(srEnvReal.matches.length,0)
    console.log('v482 escaped JSON tool cap, undefined safety, 300KB edit & .env.example search OK')

    // v490: pruneOldToolMessages, read_files batch via mock DeepSeek, vmRelaxed mode vs tasks.sqlite protection
    const {pruneOldToolMessages}=await import('../deepseek.mjs')
    const msgs=[
      {role:'user',content:'hi'},
      {role:'assistant',content:'',tool_calls:[{id:'c1',type:'function',function:{name:'read_file',arguments:'{}'}}]},
      {role:'tool',tool_call_id:'c1',content:JSON.stringify({relPath:'old.swift',startLine:1,endLine:200,totalLines:200,content:'a'.repeat(1200)})},
      {role:'assistant',content:'',tool_calls:[{id:'c2',type:'function',function:{name:'read_file',arguments:'{}'}}]},
      {role:'tool',tool_call_id:'c2',content:JSON.stringify({relPath:'r2.swift',content:'b'.repeat(1200)})},
      {role:'assistant',content:'',tool_calls:[{id:'c3',type:'function',function:{name:'read_file',arguments:'{}'}}]},
      {role:'tool',tool_call_id:'c3',content:JSON.stringify({relPath:'r3.swift',content:'c'.repeat(1200)})},
    ]
    assert.equal(pruneOldToolMessages(msgs,2),1)
    const prunedObj=JSON.parse(msgs[2].content)
    assert.equal(prunedObj.pruned,true)
    assert.equal(prunedObj.relPath,'old.swift')
    assert.equal(prunedObj.totalLines,200)
    assert.equal(JSON.parse(msgs[4].content).pruned,undefined)
    assert.equal(JSON.parse(msgs[6].content).pruned,undefined)

    const {writeJailedFile,isCoreProtectedPath}=await import('../connections.mjs')
    assert.equal(isCoreProtectedPath('/Users/x/Library/Application Support/NixiaPublic/tasks.sqlite'),true)
    assert.equal(isCoreProtectedPath('/Users/x/.env'),false)
    // Default vmRelaxed=false still blocks .env and >512KB writes
    assert.ok(writeJailedFile(ws81,'.env','blocked',true,false).error)
    assert.ok(writeJailedFile(ws81,'big600k.txt','x'.repeat(600000),true,false).error)
    // vmRelaxed=true allows .env and 600KB writes, while still blocking tasks.sqlite
    assert.equal(writeJailedFile(ws81,'.env','VM_OK=1',true,true).error,undefined)
    assert.equal(readJailedFile(ws81,'.env',undefined,undefined,true,262144,true).content,'VM_OK=1')
    assert.equal(writeJailedFile(ws81,'big600k.txt','x'.repeat(600000),true,true).error,undefined)
    assert.ok(writeJailedFile(ws81,'Library/Application Support/NixiaPublic/tasks.sqlite','nope',false,true).error)
    console.log('v490 pruneOldToolMessages, vmRelaxed 2MB/.env & tasks.sqlite protection OK')

    // v491: validateWorkspace ~, composeWithContext recency, runBatchReadFiles full-line endLine/nextLine,
    // KV-cache-safe pruneOldToolMessages, searchFilesSafe/Async vmRelaxed, gitVerifySummary vmRelaxed,
    // usageToday busy_timeout, ACP/Codex abort -> AbortError
    const {validateWorkspace: vw91, searchFilesSafe: sfSync91}=await import('../connections.mjs')
    const {composeWithContext: cw91, runBatchReadFiles: rb91}=await import('../agent-host.mjs')
    const {usageToday: ut91}=await import('../ds-usage.mjs')
    assert.throws(()=>vw91(os.homedir(),false),/工程目录不可用/)
    assert.equal(vw91(os.homedir(),true),fs.realpathSync(os.homedir()))

    const ctx8=Array.from({length:8},(_,i)=>({speaker:`M${i+1}`,label:`第 ${i+1} 步`,text:`TURN_${i+1}_`+'x'.repeat(5990)}))
    const composed8=cw91('最新提问',ctx8)
    assert.ok(composed8.includes('TURN_8_')&&composed8.includes('TURN_7_'))
    assert.ok(!composed8.includes('TURN_1_'))
    assert.ok(composed8.indexOf('TURN_7_')<composed8.indexOf('TURN_8_'))

    const lines600=Array.from({length:600},(_,i)=>`const line_${String(i+1).padStart(4,'0')} = "${'a'.repeat(32)}";`).join('\n')
    fs.writeFileSync(path.join(ws81,'lines600.js'),lines600)
    fs.writeFileSync(path.join(ws81,'second.js'),'const second = 1;\n')
    const batchRes=rb91(ws81,[{path:'lines600.js',start_line:1,max_lines:600},{path:'second.js',start_line:1,max_lines:10}],true,false)
    assert.equal(batchRes.count,2)
    const f0=batchRes.files[0]
    assert.equal(f0.truncated,true)
    const actualBodyLines=f0.content.replace(/\n…（批量读取已截断）$/,'').split('\n').length
    assert.equal(f0.endLine,actualBodyLines)
    assert.equal(f0.nextLine,f0.endLine+1)
    const serBatch=serializeToolResult(batchRes,24000)
    assert.ok(serBatch.length<=24000)
    const parsedBatch=JSON.parse(serBatch)
    assert.ok(Array.isArray(parsedBatch.files)&&parsedBatch.files.length===2)
    assert.equal(parsedBatch.preview,undefined)

    const origBatchMsg={role:'tool',tool_call_id:'cb',content:JSON.stringify(batchRes)}
    const msgsSmall=[
      {role:'assistant',content:'',tool_calls:[{id:'cb',type:'function',function:{name:'read_files',arguments:'{}'}}]},
      origBatchMsg,
      {role:'assistant',content:'',tool_calls:[{id:'c2',type:'function',function:{name:'read_file',arguments:'{}'}}]},
      {role:'tool',tool_call_id:'c2',content:'small2'},
      {role:'assistant',content:'',tool_calls:[{id:'c3',type:'function',function:{name:'read_file',arguments:'{}'}}]},
      {role:'tool',tool_call_id:'c3',content:'small3'},
    ]
    assert.equal(pruneOldToolMessages(msgsSmall,2,{minTotalChars:48000,minEntryChars:2400}),0)
    assert.equal(msgsSmall[1],origBatchMsg)
    const msgsBig=[
      {role:'assistant',content:'',tool_calls:[{id:'cb',type:'function',function:{name:'read_files',arguments:'{}'}}]},
      origBatchMsg,
      {role:'assistant',content:'',tool_calls:[{id:'c2',type:'function',function:{name:'read_file',arguments:'{}'}}]},
      {role:'tool',tool_call_id:'c2',content:'b'.repeat(26000)},
      {role:'assistant',content:'',tool_calls:[{id:'c3',type:'function',function:{name:'read_file',arguments:'{}'}}]},
      {role:'tool',tool_call_id:'c3',content:'c'.repeat(26000)},
    ]
    assert.equal(pruneOldToolMessages(msgsBig,2,{minTotalChars:48000,minEntryChars:2400}),1)
    assert.notEqual(msgsBig[1],origBatchMsg)
    const prunedBatch=JSON.parse(msgsBig[1].content)
    assert.equal(prunedBatch.pruned,true)
    assert.ok(Array.isArray(prunedBatch.files)&&prunedBatch.files[0].relPath==='lines600.js'&&prunedBatch.files[0].endLine===f0.endLine)

    fs.writeFileSync(path.join(ws81,'secret.key'),'PRIVATE_KEY_MARK_V491\n')
    const srKeyOff=await searchFilesSafeAsync(ws81,'.','PRIVATE_KEY_MARK_V491',true,null,false)
    assert.equal(srKeyOff.matches.length,0)
    const srKeyOn=await searchFilesSafeAsync(ws81,'.','PRIVATE_KEY_MARK_V491',true,null,true)
    assert.ok(srKeyOn.matches.some(m=>m.path==='secret.key'))
    const srSyncOn=sfSync91(ws81,'.','PRIVATE_KEY_MARK_V491',true,true)
    assert.ok(srSyncOn.matches.some(m=>m.path==='secret.key'))

    fs.writeFileSync(path.join(ws81,'.env'),'TOP_SECRET_V491=1\n')
    const vs91Off=await gitVerifySummary(ws81,'',false)
    const vs91On=await gitVerifySummary(ws81,'',true)
    assert.ok(!vs91Off.includes('TOP_SECRET_V491'))
    assert.ok(vs91On.includes('TOP_SECRET_V491'))

    assert.equal(ut91().error,undefined)

    // ACP abort rejects with AbortError instead of Notice
    const ac91=new AbortController(),afterAbort=[]
    const abortTransport=(_kind,onEvent)=>{
      const client={
        cwd:ws81,
        send(m){
          if(m.method==='session/cancel')ac91.abort()
        },
        rpc(method){
          if(method==='initialize')return Promise.resolve({protocolVersion:1,agentCapabilities:{}})
          if(method==='session/new')return Promise.resolve({sessionId:'s91',configOptions:[{id:'mode',currentValue:'plan',options:[{value:'plan',name:'Plan'}]},{id:'model',currentValue:'gemini-4-helium',options:[{value:'gemini-4-helium',name:'Helium'}]},{id:'thought_level',currentValue:'high',options:[{value:'high',name:'High'}]}]})
          if(method==='session/set_config_option')return Promise.resolve({configOptions:[{id:'mode',currentValue:'plan',options:[{value:'plan',name:'Plan'}]},{id:'model',currentValue:'gemini-4-helium',options:[{value:'gemini-4-helium',name:'Helium'}]},{id:'thought_level',currentValue:'high',options:[{value:'high',name:'High'}]}]})
          if(method==='session/prompt'){
            return new Promise(resolve=>setTimeout(()=>{
              ac91.abort()
              onEvent({method:'session/update',params:{sessionId:'s91',update:{
                sessionUpdate:'agent_message_chunk',content:{type:'text',text:'late'}
              }}})
              resolve({stopReason:'cancelled'})
            },15))
          }
          return Promise.resolve({})
        },
        close:async()=>{}
      }
      return client
    }
    await assert.rejects(
      run({kind:'acp',action:'run',model:'gemini-4-helium',effort:'high',text:'cancel test',workspaceMode:'off'},e=>{if(ac91.signal.aborted)afterAbort.push(e)},abortTransport,ac91.signal),
      err=>err?.name==='AbortError'
    )
    assert.deepEqual(afterAbort,[])
    console.log('v491 validateWorkspace ~, recency compose, batch line math, KV-safe prune, vmRelaxed search/verify & AbortError OK')

    // v495: composeWithContext slice(-0) fix, readJailedFile past EOF non-inverted, runBatchReadFiles single-line nextLine
    const pinned13=Array.from({length:13},(_,i)=>({speaker:'摘要',label:`摘要 ${i+1}`,text:`PIN_${i+1}`}))
    const reg3=Array.from({length:3},(_,i)=>({speaker:'M',label:`第 ${i+1} 步`,text:`REG_${i+1}`}))
    const cw95=cw91('q',[...pinned13,...reg3])
    assert.ok(cw95.includes('PIN_13')&&cw95.includes('PIN_2')&&!cw95.includes('REG_1'))

    fs.writeFileSync(path.join(ws81,'short.txt'),'a\nb\nc')
    const eofRead=readJailedFile(ws81,'short.txt',50,10,true,262144,false)
    assert.equal(eofRead.content,'')
    assert.equal(eofRead.totalLines,3)
    assert.equal(eofRead.startLine,4)
    assert.equal(eofRead.endLine,3)
    assert.equal(eofRead.truncated,false)

    fs.writeFileSync(path.join(ws81,'oneline.js'),'const x="'+('z'.repeat(26000))+'";')
    const oneLineBatch=rb91(ws81,[{path:'oneline.js',start_line:1,max_lines:10}],true,false)
    assert.equal(oneLineBatch.files[0].lineTruncated,true)
    assert.equal(oneLineBatch.files[0].nextLine,1)
    console.log('v495 slice(-0), past-EOF range & single-line truncation nextLine OK')
  }finally{
    try{fs.rmSync(ws81,{recursive:true,force:true})}catch{}
  }
}
{
  const {permissionOption,validateWorkspace}=await import('../connections.mjs')
  for (const decision of ['allow','reject']){
    const options=['always','once'].map(optionId=>({kind:decision+'_'+optionId,optionId}))
    assert.equal(permissionOption(options,decision).optionId,'once')
    assert.equal(permissionOption([{kind:'unknown',optionId:'other'}],decision),undefined)
  }
  assert.equal(validateWorkspace(''),null)
  for(const workspacePath of ['/','/not-a-real-nixia-project/removed', 'relative', '   ']){
    await assert.rejects(run({kind:'codex',action:'run',text:'test',workspacePath,workspaceMode:'turbo'},()=>{},()=>assert.fail('unexpected transport')),/工程目录不可用/)
  }
  console.log('Missing workspace stops before transport, one-time ACP options preferred OK')
}
{
  const fs=await import('node:fs')
  const os=await import('node:os')
  const path=await import('node:path')
  const {listActiveSessionFiles,listArchivedSessionFiles,listSessionFiles}=await import('../scripts/telemetry.mjs')
  const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'nixia-v496-tel-'))
  try{
    const sDir=path.join(tmp,'sessions','2026','12')
    const aDir=path.join(tmp,'archived_sessions')
    fs.mkdirSync(sDir,{recursive:true})
    fs.mkdirSync(aDir,{recursive:true})
    const f1=path.join(sDir,'active.jsonl')
    const f2=path.join(aDir,'old.jsonl')
    fs.writeFileSync(f1,'{}\n')
    fs.writeFileSync(f2,'{}\n')
    const nowSec=Date.now()/1000
    fs.utimesSync(f2,nowSec-60,nowSec-60)
    fs.utimesSync(f1,nowSec,nowSec)
    const active=listActiveSessionFiles(tmp)
    const archived=listArchivedSessionFiles(tmp)
    const merged=listSessionFiles(tmp)
    assert.deepEqual(active.map(x=>x.path),[f1])
    assert.deepEqual(archived.map(x=>x.path),[f2])
    assert.deepEqual(merged.map(x=>x.path),[f1,f2])
    console.log('v496 split active/archived session listing OK')
  }finally{
    fs.rmSync(tmp,{recursive:true,force:true})
  }
}

{
  const quota='⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 17h10m43s.'
  const req={kind:'acp',action:'run',text:'check'}
  await assert.rejects(run(req,()=>{},fake({reply:'partial '+quota}).transport),/额度已耗尽/)
  const quoted='Example: '+quota+' End of example.'
  assert.equal((await run(req,()=>{},fake({reply:quoted}).transport)).text,quoted)
  console.log('v497 ACP quota failure with end_turn OK')
}
await import('./trace-window.mjs')
await import('./catalog-refresh.mjs')

{
  const answer=async messages=>(await run({kind:'codex',action:'run',text:'示例'},()=>{},fake({messages}).transport)).text
  assert.equal(await answer([{text:'one'},{text:'two'}]),'one\n\ntwo')
  assert.equal(await answer([{text:'one',id:'a'},{text:'one',id:'a'}]),'one')
  assert.equal(await answer([{text:'a'.repeat(75000),phase:'commentary',id:'b'},{text:'done',id:'c'}]),'done')
  assert.equal(await answer([{text:'a'.repeat(64999)+'🌃'},{text:'x'}])==='a'.repeat(64999)+'\n（长回复已截断）',true)
  assert.equal(await answer([{text:'x'.repeat(65001)}]),'x'.repeat(65000)+'\n（长回复已截断）')
}
await import('./read-range.mjs')
await import('./git-summary.mjs')

{
  const fixture=fake()
  const transport=(kind,emit,options)=>fixture.transport(kind,msg=>{
    emit(msg)
    if(msg.method==='turn/started'){
      const turn={id:'previous',status:'cancelled'}
      const params={threadId:'abc',turn}
      emit({method:'turn/started',params})
      emit({method:'item/agentMessage/delta',params:{...params,turnId:'previous',delta:'stale'}})
      emit({method:'item/completed',params:{...params,item:{id:'prev',type:'agentMessage',phase:'final_answer',text:'stale'}}})
      emit({method:'turn/completed',params})
      emit({method:'notice'})
    }
  },options)
  const deltas=[]
  const result=await run({kind:'codex',action:'run',text:'示例'},e=>{if(e.delta)deltas.push(e.delta)},transport)
  assert.equal(result.text,'正文')
  assert.deepEqual(deltas,['正文'])
  assert.ok(fixture.closed())
  console.log('Late same-thread events do not displace the active turn')
}

for(const mode of ['loop','normal','cancel']){
  const abort=new AbortController()
  const cursors=[]
  const fixture=fake()
  const transport=(kind,emit,opts)=>{
    const client=fixture.transport(kind,emit,opts)
    const rpc=client.rpc
    client.rpc=async(method,params)=>{
      if(method!=='model/list')return rpc(method,params)
      cursors.push(params.cursor)
      if(cursors.length>3)throw Error('cursor repeated')
      if(!params.cursor)return {data:[{model:'one'}],nextCursor:'A'}
      if(mode==='cancel')abort.abort()
      if(params.cursor==='A')return {data:[],nextCursor:'B'}
      return mode==='loop'?{data:[],nextCursor:'A'}:{data:[{model:'two'}]}
    }
    return client
  }
  const pending=run({kind:'codex',action:'catalog'},()=>{},transport,abort.signal)
  if(mode==='cancel')await assert.rejects(pending,{name:'AbortError'})
  else assert.deepEqual((await pending).models.map(m=>m.id),mode==='loop'?['one']:['one','two'])
  assert.deepEqual(cursors,mode==='cancel'?[undefined,'A']:[undefined,'A','B'])
  assert.ok(fixture.closed())
}

for(const slot of ['primary','secondary']){
  for(const ms of [true,false]){
    for(const expired of [true,false]){
      const fixture=fake()
      const resetsAt=Math.floor((Date.now()+(expired?-60000:60000))/(ms?1:1000))
      const transport=(kind,emit,opts)=>{
        const client=fixture.transport(kind,emit,opts)
        const rpc=client.rpc
        client.rpc=(method,params)=>method==='account/rateLimits/read'
          ?Promise.resolve({rateLimits:{[slot]:{usedPercent:100,resetsAt}}})
          :rpc(method,params)
        return client
      }
      const result=run({kind:'codex',action:'run',text:'示例'},()=>{},transport)
      if(expired)assert.equal((await result).text,'正文')
      else await assert.rejects(result,/未提交/)
      assert.equal(fixture.calls.includes('turn/start'),expired)
      assert.ok(fixture.closed())
    }
  }
}
console.log('Host quota windows honor elapsed seconds and milliseconds')

{
  const fixture=fake()
  const transport=(kind,emit,options)=>fixture.transport(kind,msg=>{
    if(msg.method==='turn/started'){
      const params={threadId:'abc',turn:{id:'previous',status:'completed'}}
      emit({method:'turn/started',params})
      emit({method:'item/agentMessage/delta',params:{...params,delta:'old'}})
      emit({method:'item/completed',params:{...params,item:{type:'agentMessage',phase:'final_answer',text:'old',id:'old'}}})
      emit({method:'turn/completed',params})
    }
    emit(msg)
  },options)
  const deltas=[]
  const result=await run({kind:'codex',action:'run',text:'示例'},e=>{if(e.delta)deltas.push(e.delta)},transport)
  assert.equal(result.text,'正文')
  assert.deepEqual(deltas,['正文'])
  assert.ok(fixture.closed())
  console.log('Codex start response identifies the active turn before replaying early events')
}

{
  const fixture=fake(),ctrl=new AbortController(),interrupted=[],deltas=[]
  let ready,release
  const started=new Promise(resolve=>{ready=resolve})
  const pending=new Promise(resolve=>{release=resolve})
  const transport=(kind,emit,options)=>{
    const base=fixture.transport(kind,emit,options)
    return {...base,rpc:async(method,p)=>{
      if(method==='turn/start'){
        const notify=(method,id)=>emit({method,params:{threadId:'abc',turn:{id}}})
        notify('turn/started','old')
        notify('turn/completed','old')
        notify('turn/started','current')
        emit({method:'item/agentMessage/delta',params:{threadId:'abc',turnId:'current',delta:'late'}})
        ready()
        return pending
      }
      if(method==='turn/interrupt')interrupted.push(p.turnId)
      return base.rpc(method,p)
    }}
  }
  const result=run({kind:'codex',action:'run',text:'示例'},e=>{if(e.delta)deltas.push(e.delta)},transport,ctrl.signal)
  await started
  ctrl.abort()
  const cancelled=assert.rejects(result,{name:'AbortError'})
  await new Promise(resolve=>setImmediate(resolve))
  const closed=fixture.closed()
  release({turn:{id:'current'}})
  await cancelled
  assert.deepEqual(interrupted,['current'])
  assert.equal(closed,true)
  assert.deepEqual(deltas,[])
  console.log('Codex pending start cancellation closes before the RPC reply')
}

{
  const fixture=fake(), reads=[]
  const command='x'.repeat(79)+'🌃', path='y'.repeat(78)+'🌃z'
  const transport=(kind,emit,options)=>fixture.transport(kind,msg=>{
    emit(msg)
    if(msg.method==='turn/started'){
      for(const item of [
        {type:'commandExecution',id:'cmd',command,exitCode:0},
        {type:'fileChange',id:'edit',changes:[{path}]}
      ])emit({method:'item/completed',params:{...msg.params,item}})
    }
  },options)
  const result=await run({kind:'codex',action:'run',text:'示例'},e=>{if(e.fileRead)reads.push(e.fileRead.path)},transport)
  assert.deepEqual(reads,['只读命令: '+'x'.repeat(79),'改动: '+'y'.repeat(78)+'🌃'])
  assert.deepEqual(result.filesRead,reads)
  console.log('Tool labels preserve whole Unicode characters in streamed and final reads')
}

{
  const fixture=fake(),controller=new AbortController(),afterCancel=[]
  const transport=(kind,emit,options)=>{
    const base=fixture.transport(kind,emit,options)
    return {...base,rpc:async(method,p)=>{
      if(method==='session/prompt'){
        controller.abort()
        throw controller.signal.reason
      }
      return base.rpc(method,p)
    }}
  }
  await assert.rejects(run({kind:'brain',action:'run',text:'示例',reviewer:'helium',model:'neon'},
    e=>{if(controller.signal.aborted)afterCancel.push(e)},transport,controller.signal),{name:'AbortError'})
  assert.deepEqual(afterCancel,[])
  assert.ok(fixture.closed())
  console.log('Cancelled collaborative tasks do not emit failed-stage events')
}

{
  const fixture=fake({hang:true}),original=global.setTimeout
  let receive,deadline
  const transport=(kind,emit,opts)=>{
    receive=emit
    return fixture.transport(kind,emit,opts)
  }
  try{
    global.setTimeout=(fn,ms,...args)=>{
      if(ms!==360000)return original(fn,ms,...args)
      deadline=fn
      return {unref(){}}
    }
    const result=run({kind:'codex',action:'run',text:'示例'},()=>{},transport)
    await new Promise(resolve=>setImmediate(resolve))
    const initial=deadline
    assert.equal(typeof initial,'function')
    const delta=(threadId,turnId)=>receive({method:'item/agentMessage/delta',params:{threadId,turnId,delta:'test'}})
    delta('abc','t')
    const active=deadline
    delta('other','t')
    delta('abc','stale')
    const final=deadline
    final()
    await assert.rejects(result,/空闲等待超时/)
    assert.notEqual(active,initial)
    assert.equal(final,active)
    assert(fixture.calls.includes('turn/interrupt')&&fixture.closed())
  }finally{global.setTimeout=original}
  console.log('Codex idle deadline ignores stale turns and unrelated threads')
}

await import('./write-integrity.mjs')

await import('./directory-truncation.mjs')
