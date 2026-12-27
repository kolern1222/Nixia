import {codePointCount} from './text.mjs'
import os from 'node:os'
import path from 'node:path'
import fs from 'node:fs'
let q='', history=[]
process.stdin.setEncoding('utf8')
for await (const c of process.stdin){
  q+=c
  if(q.length>500000) process.exit(2)
}
if(process.argv[2]==='deepseek' && process.argv[4]==='chat'){
  let data
  try{data=JSON.parse(q)}catch{process.exit(2)}
  if(typeof data?.text!=='string')process.exit(2)
  q=data.text
  history=data.history ?? []
  if(!Array.isArray(history) || history.slice(-3).some(turn=>
    typeof turn?.question!=='string' || typeof turn?.answer!=='string'
  ))process.exit(2)
}
if(!q.trim()||codePointCount(q)>3000)process.exit(2)
const [, , provider, effort] = process.argv
if (provider === 'deepseek') {
  const {stopOnParentExit}=await import('./connections.mjs')
  const controller=new AbortController()
  stopOnParentExit(()=>controller.abort())
  const {deepSeek}=await import('./deepseek.mjs')
  try{
    const result=await deepSeek(q,effort,history,process.argv[4]==='recommend','chat',
      process.argv[5],undefined,process.argv[6]?.split(','),{signal:controller.signal})
    controller.signal.throwIfAborted()
    process.stdout.write(result.text || result.error)
    process.exitCode=result.error ? 3 : 0
  }catch(error){
    if(!controller.signal.aborted)throw error
    process.exitCode=130
  }
} else if (provider === 'codex') {
  await runCodex()
} else {
  process.exitCode = 2
}

async function runCodex() {
  const {spawnManaged,terminateGroup,stopOnParentExit}=await import('./connections.mjs')
  const dir=fs.mkdtempSync(path.join(os.tmpdir(),'nixia-')),out=path.join(dir,'answer')
  const args=['exec','--ignore-user-config','--ephemeral','--no-subagents','--sandbox','read-only','--skip-git-repo-check','-c','approval_policy="never"','-c','web_search="disabled"','-c','model_reasoning_effort="low"','--output-last-message',out]
  for(const feature of ['shell_tool','unified_exec','apps','plugins','multi_agent_v2'])args.push('--disable',feature)
  const exe='/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex'
  let p
  try{
    p=spawnManaged(exe,[...args,'-'],{cwd:dir,env:{HOME:os.homedir(),PATH:'/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin',LANG:'en_US.UTF-8',TMPDIR:os.tmpdir()},stdio:['pipe','ignore','ignore']})
  }catch{
    fs.rmSync(dir,{recursive:true,force:true})
    process.exitCode=1
    return
  }
  p.stdin.on('error',()=>{})
  p.stdin.end('你是妮夏的单次问答助手。不要调用工具，不操作文件。仅回答本次提问，优先简洁中文。\n'+q)
  let stopping,cancelled=false
  function stop(){
    cancelled=true
    stopping??=terminateGroup(p)
  }
  process.once('SIGTERM',stop)
  process.once('SIGINT',stop)
  stopOnParentExit(stop)
  const timer=setTimeout(stop,95000)
  p.once('error',()=>{process.exitCode=1})
  p.once('close',async code=>{
    clearTimeout(timer)
    await (stopping??=terminateGroup(p))
    try{
      if(code===0 && !cancelled)process.stdout.write(fs.readFileSync(out,'utf8'))
      else process.exitCode=1
    }catch{process.exitCode=1}
    finally{fs.rmSync(dir,{recursive:true,force:true})}
  })
}
