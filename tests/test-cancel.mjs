import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {spawn,execFileSync} from 'node:child_process'
import {setTimeout as sleep} from 'node:timers/promises'
import assert from 'node:assert/strict'

async function cancelHandshake(entry,kind,hard=false){
  const dir=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'nx-cancel-')))
  const cwd=path.join(dir,'workspace'),fake=path.join(dir,'fake.cjs')
  const pid=name=>Number(fs.readFileSync(path.join(dir,name),'utf8'))
  let host,output=''
  try{
    fs.mkdirSync(cwd)
    fs.mkdirSync(path.join(dir,'scripts'))
    fs.copyFileSync('scripts/telemetry.mjs',path.join(dir,'scripts/telemetry.mjs'))
    for(const f of fs.readdirSync('.').filter(x=>x.endsWith('.mjs')))fs.copyFileSync(f,path.join(dir,f))
    const src=fs.readFileSync('connections.mjs','utf8')
    assert(src.includes('const exe=isACP?agy:cdx'))
    fs.writeFileSync(path.join(dir,'connections.mjs'),src.replace('const exe=isACP?agy:cdx','const exe='+JSON.stringify(fake)))
    // The group leader exits on TERM, its child deliberately ignores TERM.
    fs.writeFileSync(fake,'#!'+process.execPath+'\n'+`
      require('node:readline').createInterface({input:process.stdin}).once('line',line=>{
        if(JSON.parse(line).method!=='initialize')process.exit(1)
        require('node:fs').writeFileSync(__dirname+'/leader',String(process.pid))
        require('node:child_process').spawn(process.execPath,['-e',
          "process.on('SIGTERM',()=>{});require('node:fs').writeFileSync('child',String(process.pid));setInterval(()=>{},1000)"
        ],{cwd:__dirname,stdio:'ignore'})
      })
    `,{mode:0o700})
    host=spawn(process.execPath,[path.join(dir,entry)],{env:{...process.env,HOME:dir}})
    for(const pipe of [host.stdout,host.stderr])pipe.on('data',b=>output+=b)
    host.stdin.end(JSON.stringify(entry==='bridge.mjs'?{session:{runner:kind,cwd,id:'abc',anchor:'previous'},path:cwd}:{kind,action:'catalog',workspaceMode:'off',text:''}))
    for(let i=0;i<150 && host.exitCode===null && !fs.existsSync(path.join(dir,'child'));i++)await sleep(25)
    assert(fs.existsSync(path.join(dir,'child')),output)
    host.kill(hard?'SIGKILL':'SIGTERM')
    for(let i=0;i<100 && host.exitCode===null && !host.signalCode;i++)await sleep(25)
    if(hard){
      assert.equal(host.signalCode,'SIGKILL')
      for(let i=0;i<100;i++){
        const alive=['leader','child'].some(name=>{
          try{process.kill(pid(name),0);return true}catch(e){if(e.code!=='ESRCH')throw e;return false}
        })
        if(!alive)break
        if(i===99)console.error(execFileSync('ps',['-o','pid,ppid,pgid,state,etime,comm','-p',[pid('leader'),pid('child')].join(',')],{encoding:'utf8'}))
        await sleep(25)
      }
    }else assert(host.exitCode!==null,'host failed to handle cancellation '+output)
    for(const name of ['leader','child'])assert.throws(()=>process.kill(pid(name),0),{code:'ESRCH'})
    console.log(entry,kind,hard?'SIGKILL':'SIGTERM','handshake cancellation and group cleanup OK')
  }finally{
    try{const id=pid('leader');if(id>1)process.kill(-id,'SIGKILL')}catch{}
    if(host && host.exitCode===null && !host.signalCode)host.kill('SIGKILL')
    fs.rmSync(dir,{recursive:true,force:true})
  }
}
await cancelHandshake('agent-host.mjs','acp')
await cancelHandshake('agent-host.mjs','codex')
await cancelHandshake('bridge.mjs','acp')

await cancelHandshake('agent-host.mjs','acp',true)
await cancelHandshake('agent-host.mjs','codex',true)
await cancelHandshake('bridge.mjs','acp',true)
await import('./close-group.mjs')
await import('./ask-cancel.mjs')
await import('./rpc-exit.mjs')
await import('./stdin-cancel.mjs')
await import('./shell-text.mjs')
await import('./watch-start.mjs')
await import('./start-failure.mjs')
await import('./ask-parent.mjs')

// A native result can arrive before the user cancels, while the CLI is still closing.
{
  const root=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'nx-bridge-close-')))
  const cwd=path.join(root,'work'),fake=path.join(root,'fake.cjs')
  let host,output='',errors=''
  try{
    fs.mkdirSync(cwd)
    fs.copyFileSync('bridge.mjs',path.join(root,'bridge.mjs'))
    fs.writeFileSync(path.join(root,'connections.mjs'),fs.readFileSync('connections.mjs','utf8')
      .replace('const exe=isACP?agy:cdx','const exe='+JSON.stringify(fake)))
    fs.writeFileSync(fake,'#!'+process.execPath+'\n'+`
      const lines=require('node:readline').createInterface({input:process.stdin})
      lines.on('line',line=>{
        const {id,method}=JSON.parse(line)
        if(id==null)return
        const thread={cwd:process.cwd(),id:'abc',turns:[{id:'old'},
          {id:'new',status:'completed',items:[{type:'agentMessage',text:'late'}]}]}
        console.log(JSON.stringify({id,result:method==='thread/read'?{thread}:{}}))
      })
      lines.on('close',()=>{
        require('node:fs').writeFileSync(__dirname+'/closing','')
        setTimeout(()=>{},250)
      })
    `,{mode:0o700})
    host=spawn(process.execPath,[path.join(root,'bridge.mjs')],{env:{...process.env,HOME:root},timeout:8000})
    host.stdout.on('data',b=>output+=b)
    host.stderr.on('data',b=>errors+=b)
    const closed=new Promise(resolve=>host.once('close',resolve))
    host.stdin.end(JSON.stringify({session:{runner:'codex',cwd,id:'abc',turnId:'old'},path:cwd}))
    for(let i=0;i<300 && host.exitCode===null && !fs.existsSync(path.join(root,'closing'));i++)await sleep(10)
    assert(fs.existsSync(path.join(root,'closing')),errors+output)
    host.kill('SIGTERM')
    const code=await closed
    assert.equal(output,'')
    assert.equal(code,130)
    console.log('Bridge cancellation during native shutdown suppresses late history')
  }finally{
    if(host && host.exitCode===null && !host.signalCode)host.kill('SIGKILL')
    fs.rmSync(root,{recursive:true,force:true})
  }
}
