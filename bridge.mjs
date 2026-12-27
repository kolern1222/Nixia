import {readRequest,stopOnParentExit,connect,Notice} from './connections.mjs'
import {pathToFileURL} from 'node:url'
const check=(ok,msg)=>{if(!ok)throw new Notice(msg)}
const mismatch='原生会话与工程不匹配。'
const incomplete='请先在原生端完成本轮，再重新读取。'
const missing='未找到上次交接位置，已停止同步。'
export async function pull(s,path,transport=connect,options={}){
  options.signal?.throwIfAborted()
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
    const tooMany='待同步内容过多，请在原生端整理后手动交接。'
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
      check(thread.turns.length-index-1<=20,tooMany)
      rows=thread.turns.slice(index+1).map(t=>{
        check(t.status==='completed' && t.id,incomplete)
        const messages=t.items.filter(i=>i.type==='agentMessage')
        const final=messages.filter(i=>i.phase==='final_answer')
        const seen=new Set()
        const replies=(final.length?final:messages).filter(item=>{
          if(item.id==null || item.id==='')return true
          if(seen.has(item.id))return false
          seen.add(item.id)
          return true
        })
        return {turnId:t.id,question:t.items.filter(i=>i.type==='userMessage').flatMap(i=>i.content).filter(i=>i.type==='text').map(i=>i.text).join('\n'),
          answer:replies.map(i=>i.text).join('\n\n')}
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
      const answer=s.anchor.trim()
      const question=typeof s.anchorQuestion==='string'?s.anchorQuestion.trim():''
      const endings=question?['\n\n'+question,'\n\n=== 本轮任务 ===\n'+question]:[]
      let matches=0,anchor=-1,contextMatches=0,contextIndex=-1
      for(const [i,item] of history.entries()){
        if(item.answer.trim()!==answer)continue
        matches++
        anchor=i
        if(!question)continue
        const prompt=item.question.trim()
        if(prompt===question || endings.some(end=>prompt.endsWith(end))){
          contextMatches++
          contextIndex=i
        }
      }
      check(matches===1 || contextMatches===1,missing)
      const start=(matches===1?anchor:contextIndex)+1
      check(history.length-start<=20,tooMany)
      rows=history.slice(start)
    }
    check(JSON.stringify(rows).length<=180000,tooMany)
    check(rows.every(x=>x.answer.trim()),incomplete)
    return {rows}
  }finally{
    await client.close()
    options.signal?.throwIfAborted()
  }
}
if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href){
  const controller=new AbortController()
  const stop=()=>controller.abort()
  stopOnParentExit(stop)
  process.once('SIGTERM',stop)
  process.once('SIGINT',stop)
  try{
    const req=await readRequest(controller.signal)
    console.log(JSON.stringify(await pull(req.session,req.path,connect,{vmRelaxed:req.vmRelaxed===true,signal:controller.signal})))
  }catch(e){
    if(controller.signal.aborted)process.exitCode=130
    else console.log(JSON.stringify({error:e instanceof Notice?e.message:'无法读取原生历史。'}))
  }
}
