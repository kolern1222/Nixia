import assert from 'node:assert/strict'
import {pull} from '../bridge.mjs'
const cwd='/project',s={runner:'codex',cwd,id:'abcd',turnId:'old'}
const turn={status:'completed',id:'new',items:[{type:'userMessage',content:[{type:'text',text:'hello'}]},{type:'agentMessage',text:'draft'},{type:'agentMessage',phase:'final_answer',text:'done'}]}
const thread={id:s.id,cwd,turns:[{id:'old'},turn]}
const mock=(kind,event)=>({cwd,send(){},async close(){},async rpc(method){
  switch(method){
    case 'initialize':return {agentCapabilities:{loadSession:true}}
    case 'thread/read':return {thread}
    case 'session/list':return {sessions:[{cwd,sessionId:s.id}]}
    case 'session/load':
      for(const [role,text] of [['user','first'],['agent','prev'],['agent_thought','hidden'],['user','second'],['agent','ok']])
        event({method:'session/update',params:{sessionId:s.id,update:{sessionUpdate:role+'_message_chunk',content:{type:'text',text}}}})
      return {}
    default:throw Error(method)
  }
}})
assert.deepEqual((await pull(s,cwd,mock)).rows,[{turnId:'new',question:'hello',answer:'done'}])
{
  const original=turn.items
  const final={type:'agentMessage',phase:'final_answer',text:'done'}
  turn.items=[original[0],{...final,id:'same'},{...final,id:'same'},{...final,id:'other'},final,final]
  assert.equal((await pull(s,cwd,mock)).rows[0].answer,Array(4).fill('done').join('\n\n'))
  turn.items=original
}
await assert.rejects(pull(s,'/other',mock))
turn.status='inProgress'
await assert.rejects(pull(s,cwd,mock))
const a={...s,runner:'acp',anchor:'prev'}
assert.deepEqual((await pull(a,cwd,mock)).rows,[{question:'second',answer:'ok'}])
await assert.rejects(pull({...a,anchor:'absent'},cwd,mock))
console.log('Read-only native bridge OK')
const paged=(kind,event)=>{
  const client=mock(kind,event),rpc=client.rpc
  client.rpc=async(method,args)=>method==='session/list' && !args.cursor
    ? {sessions:[{sessionId:a.id,cwd:'/other'}],nextCursor:'next'}:rpc(method,args)
  return client
}
assert.deepEqual((await pull(a,cwd,paged)).rows,[{question:'second',answer:'ok'}])
await assert.rejects(pull(a,cwd,(kind,event)=>{
  const client=mock(kind,event),rpc=client.rpc
  client.rpc=async method=>method==='session/list'?{sessions:[],nextCursor:'loop'}:rpc(method)
  return client
}),/分页/)
thread.turns=[{},turn]
await assert.rejects(pull({...s,turnId:undefined},cwd,mock),/交接位置/)
thread.turns=[{id:'old'},{id:'old'}]
await assert.rejects(pull(s,cwd,mock),/交接位置/)
await assert.rejects(pull({...a,anchor:' '},cwd,mock),/交接位置/)
console.log('AGY pagination, cursor cycles and ambiguous anchor handling OK')
const repeated=(kind,event)=>mock(kind,msg=>{
  const u=msg.params.update
  if(u.sessionUpdate==='agent_message_chunk')u.content.text='好的。'
  event(msg)
})
const duplicate={...a,anchor:'好的。'}
await assert.rejects(pull(duplicate,cwd,repeated),/交接位置/)
assert.deepEqual((await pull({...duplicate,anchorQuestion:'first'},cwd,repeated)).rows,[{question:'second',answer:'好的。'}])
assert.deepEqual((await pull({...duplicate,anchorQuestion:'second'},cwd,repeated)).rows,[])
await assert.rejects(pull({...duplicate,anchorQuestion:'unknown'},cwd,repeated),/交接位置/)
const contextual=(kind,event)=>repeated(kind,msg=>{
  const u=msg.params.update
  if(u.sessionUpdate==='user_message_chunk')u.content.text='system\n\ncontext\n\n=== 本轮任务 ===\n'+u.content.text
  event(msg)
})
assert.equal((await pull({...duplicate,anchorQuestion:'first'},cwd,contextual)).rows.length,1)

let inspected=0
thread.turns=[{id:'old'},...Array.from({length:21},(_,index)=>({
  id:String(index),status:'completed',get items(){inspected++;return turn.items}
}))]
await assert.rejects(pull(s,cwd,mock),/待同步内容过多/)
assert.equal(inspected,0)
const ambiguous=(kind,event)=>repeated(kind,msg=>{
  if(msg.params.update.sessionUpdate==='user_message_chunk')msg.params.update.content.text='same'
  event(msg)
})
await assert.rejects(pull({...duplicate,anchorQuestion:'same'},cwd,ambiguous),/交接位置/)
