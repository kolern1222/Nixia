import assert from 'node:assert/strict'
import {deepSeek} from '../deepseek.mjs'
const original=global.fetch
try{
  for(const name of ['read_file','run_command']){
    const calls=[null,'call_0','shared','shared','call_0_0'].map((id,i)=>({
      id,type:'function',function:{name,arguments:JSON.stringify({i})}
    }))
    let second
    global.fetch=async(_,options)=>{
      const {messages}=JSON.parse(options.body)
      if(!messages.some(m=>m.role==='tool'))return Response.json({choices:[{finish_reason:'tool_calls',message:{tool_calls:calls}}]})
      second=messages
      return Response.json({choices:[{finish_reason:'stop',message:{content:'ok'}}]})
    }
    const answer=await deepSeek('fixture','off',[],false,'relay',0,undefined,undefined,{
      tools:[{type:'function',function:{name}}],onToolCall:async(_,args)=>args
    })
    assert.equal(answer.text,'ok')
    const ids=second.find(m=>m.role==='assistant').tool_calls.map(c=>c.id)
    assert(ids.every(id=>typeof id==='string' && id.length>0))
    assert.equal(new Set(ids).size,calls.length)
    assert.equal(ids[1],'call_0')
    assert.equal(ids[2],'shared')
    assert.equal(ids[4],'call_0_0')
    const results=second.filter(m=>m.role==='tool')
    assert.deepEqual(results.map(m=>m.tool_call_id),ids)
    assert.deepEqual(results.map(m=>JSON.parse(m.content).i),[0,1,2,3,4])
  }
}finally{global.fetch=original}

try {
  let executed=0
  global.fetch=async()=>Response.json({choices:[{finish_reason:'tool_calls',message:{tool_calls:[
    {id:'one',type:'function',function:{name:'run_command',arguments:'{}'}},
    {id:'two',type:'function'}
  ]}}]})
  const result=await deepSeek('malformed','off',[],false,'relay',0,undefined,undefined,{
    tools:[{type:'function',function:{name:'run_command'}}],
    onToolCall:async()=>{executed++;return {}}
  })
  assert.equal(executed,0)
  assert.match(result.error,/工具调用信息不完整/)
} finally {global.fetch=original}

for(const stream of [true,false])for(const reason of ['length','tool_calls']){
  try{
    let executed=0,requests=0,usage
    const calls=[{index:0,id:'start',function:{name:'read_file',arguments:'{}'}}]
    if(reason==='tool_calls')calls.push({index:1,id:'broken',function:{arguments:'{}'}})
    global.fetch=async()=>{
      requests++
      const choice={finish_reason:reason,[stream?'delta':'message']:{tool_calls:calls}}
      const event={choices:[choice],usage:{prompt_tokens:7,completion_tokens:2}}
      return stream?new Response('data: '+JSON.stringify(event)+'\n\ndata: [DONE]\n\n',{headers:{'content-type':'text/event-stream'}}):Response.json(event)
    }
    const result=await deepSeek('interrupted','off',[],false,'relay',0,undefined,undefined,{
      tools:[{type:'function',function:{name:'read_file'}}],
      onDelta(){},onUsage:u=>{usage=u},onToolCall:async()=>{executed++;return {}}
    })
    assert.equal(executed,0)
    assert.equal(requests,1)
    assert.match(result.error,/工具调用信息不完整/)
    assert.equal(usage.input,7)
  }finally{global.fetch=original}
}
