import os from 'node:os'
import path from 'node:path'
import fs from 'node:fs'
import {spawn} from 'node:child_process'
let q='', history=[]
process.stdin.setEncoding('utf8')
for await (const c of process.stdin){
  q+=c
  if(q.length>500000) process.exit(2)
}
if(process.argv[2]==='deepseek' && process.argv[4]==='chat'){
  const data=JSON.parse(q)
  q=data.text
  history=data.history
}
if(!q.trim()||[...q].length>3000)process.exit(2)
const [, , provider, effort] = process.argv
if (provider === 'deepseek') {
  const {deepSeek} = await import('./deepseek.mjs')
  const result = await deepSeek(q, effort, history, process.argv[4]==='recommend','chat',process.argv[5],undefined,process.argv[6]?.split(','))
  process.stdout.write(result.text || result.error)
  process.exitCode = result.error ? 3 : 0
} else if (provider === 'codex') {
  runCodex()
} else {
  process.exitCode = 2
}

function runCodex() {
const dir=fs.mkdtempSync(path.join(os.tmpdir(),'nixia-')),out=path.join(dir,'answer')
const args=['exec','--ignore-user-config','--ephemeral','--no-subagents','--sandbox','read-only','--skip-git-repo-check','-c','approval_policy="never"','-c','web_search="disabled"','-c','model_reasoning_effort="low"','--output-last-message',out]
for(const feature of ['shell_tool','unified_exec','apps','plugins','multi_agent_v2'])args.push('--disable',feature)
const exe='/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex'
const p=spawn(exe,[...args,'-'],{cwd:dir,env:{HOME:os.homedir(),PATH:'/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin',LANG:'en_US.UTF-8',TMPDIR:os.tmpdir()},stdio:['pipe','ignore','ignore']})
p.stdin.on('error',()=>{})
p.stdin.end('你是妮夏的单次问答助手。不要调用工具，不操作文件。仅回答本次提问，优先简洁中文。\n'+q)
function stop(){p.kill('SIGTERM');setTimeout(()=>p.kill('SIGKILL'),1800).unref()}
process.on('SIGTERM',stop)
const timer=setTimeout(stop,95000)
p.on('error',()=>{process.exitCode=1})
p.on('close',code=>{
 clearTimeout(timer)
 try{if(code===0)process.stdout.write(fs.readFileSync(out,'utf8'));else process.exitCode=1}
 finally{fs.rmSync(dir,{recursive:true,force:true})}
})
}
