import {stopOnParentExit,connect,Notice} from './connections.mjs'
import {pathToFileURL} from 'node:url'
import fs from 'node:fs'
const check=(ok,msg)=>{if(!ok)throw new Notice(msg)}
const mismatch='原生会话与工程不匹配。'
const incomplete='请先在原生端完成本轮，再重新读取。'
const missing='未找到上次交接位置，已停止同步。'
export async function pull(s,path,transport=connect,options={}){
  check(path && ['codex','acp'].includes(s.runner) && s.cwd===path && /^[\w-]{1,128}$/.test(s.id),mismatch)
  const history=[]
  let size=0,malformed=false
  const client=transport(s.runner,({method,params:p})=>{
    if(method!=='session/update'||p?.sessionId!==s.id)return
    const u=p.update,t=u?.content
    if(t?.type!=='text'||!['user_message_chunk','agent_message_chunk'].includes(u.sessionUpdate))return
    if(typeof t.text!=='string'){malformed=true;return}
    if(!t.text || (size+=t.text.length)>4000000)return
    const user=u.sessionUpdate==='user_message_chunk'
    if(!history.length || (user && history.at(-1).answer))history.push({question:'',answer:''})
    history.at(-1)[user?'question':'answer']+=t.text
  },{workspacePath:path,workspaceMode:'readonly',vmRelaxed:options?.vmRelaxed===true,signal:options.signal})
  try{
    check(client.cwd===path,mismatch)
    const clientInfo={name:'nixia',version:'4.9.9'}
    let rows
    if(s.runner==='codex'){
      await client.rpc('initialize',{clientInfo,capabilities:{experimentalApi:false}})
      client.send({method:'initialized'})
      const {thread}=await client.rpc('thread/read',{threadId:s.id,includeTurns:true},30000)
      check(thread?.id===s.id && thread.cwd===path,mismatch)
      check(thread.status?.type!=='active',incomplete)
      check(typeof s.turnId==='string' && s.turnId && Array.isArray(thread.turns),missing)
      const index=thread.turns.findIndex(t=>t?.id===s.turnId)
      check(index>=0 && thread.turns.findLastIndex(t=>t?.id===s.turnId)===index,missing)
      rows=thread.turns.slice(index+1).map(t=>{
        check(t.status==='completed' && t.id,incomplete)
        const messages=t.items.filter(i=>i.type==='agentMessage')
        const final=messages.filter(i=>i.phase==='final_answer')
        return {turnId:t.id,question:t.items.filter(i=>i.type==='userMessage').flatMap(i=>i.content).filter(i=>i.type==='text').map(i=>i.text).join('\n'),
          answer:(final.length?final:messages).map(i=>i.text).join('\n\n')}
      })
    }else{
      const init=await client.rpc('initialize',{protocolVersion:1,clientCapabilities:{},clientInfo})
      check(init.agentCapabilities?.loadSession,'本机 AGY 不支持读取历史。')
      let cursor,found=false
      const seen=new Set()
      do{
        const page=await client.rpc('session/list',{cwd:path,...(cursor?{cursor}:{})})
        check(Array.isArray(page?.sessions),'AGY 会话列表格式异常。')
        found=page.sessions.some(x=>x?.sessionId===s.id && x.cwd===path)
        cursor=page.nextCursor
        if(found || !cursor)break
        check(typeof cursor==='string'&&!seen.has(cursor)&&seen.size<49,'AGY 分页异常或列表过长，未读取历史。')
        seen.add(cursor)
      }while(cursor)
      check(found,'本工程的 AGY 列表中找不到这条会话。')
      await client.rpc('session/load',{sessionId:s.id,cwd:path,mcpServers:[]},30000)
      check(!malformed,incomplete)
      check(typeof s.anchor==='string' && s.anchor.trim(),missing)
      check(size<=4000000,'历史过长，未导入。')
      let anchors=history.map((x,i)=>x.answer.trim()===s.anchor?.trim()?i:-1).filter(i=>i>=0)
      // Only disambiguate repeated answers. Native prompts may contain extra context.
      const question=typeof s.anchorQuestion==='string'?s.anchorQuestion.trim():''
      if(anchors.length>1 && question)anchors=anchors.filter(i=>{
        const prompt=history[i].question.trim()
        return prompt===question || prompt.endsWith('\n\n'+question) || prompt.endsWith('\n\n=== 本轮任务 ===\n'+question)
      })
      check(anchors.length===1,missing)
      rows=history.slice(anchors[0]+1)
    }
    check(rows.length<=20 && JSON.stringify(rows).length<=180000,'待同步内容过多，请在原生端整理后手动交接。')
    check(rows.every(x=>x.answer.trim()),incomplete)
    return {rows}
  }finally{await client.close()}
}
if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href){
  const controller=new AbortController()
  const stop=()=>controller.abort()
  stopOnParentExit(stop)
  process.once('SIGTERM',stop)
  process.once('SIGINT',stop)
  try{
    const req=JSON.parse(fs.readFileSync(0,'utf8'))
    console.log(JSON.stringify(await pull(req.session,req.path,connect,{vmRelaxed:req.vmRelaxed===true,signal:controller.signal})))
  }catch(e){console.log(JSON.stringify({error:e instanceof Notice?e.message:'无法读取原生历史。'}))}
}
