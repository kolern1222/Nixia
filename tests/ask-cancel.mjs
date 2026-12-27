import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import assert from 'node:assert/strict'
import {spawn} from 'node:child_process'
import {once} from 'node:events'
import {setTimeout as sleep} from 'node:timers/promises'
for(const signal of ['SIGTERM','SIGKILL','during-cleanup','after-answer',null]){
  const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-ask-'))
  const agent=path.join(home,'fake.cjs')
  const script=path.join(home,'ask.mjs')
  const pidFile=path.join(home,'pid')
  let proc,worker
  try{
    fs.copyFileSync('text.mjs',path.join(home,'text.mjs'))
    fs.writeFileSync(path.join(home,'connections.mjs'),fs.readFileSync('connections.mjs','utf8')
      .replace('  return proc\n}',"  proc.on('close',()=>fs.writeFileSync(path.join(process.env.HOME,'closed'),''))\n  return proc\n}"))
    fs.writeFileSync(script,fs.readFileSync('ask.mjs','utf8').replace(/^[ \t]*const exe=.*$/m,'const exe='+JSON.stringify(agent)))
    assert(fs.readFileSync(script,"utf8").includes("const exe="+JSON.stringify(agent)))
    fs.writeFileSync(agent,'#!'+process.execPath+'\n'+(signal?`
      require('node:child_process').spawn(process.execPath,['-e',
        "process.on('SIGTERM',()=>{});require('node:fs').writeFileSync('pid',String(process.pid));setInterval(()=>{},1000)"
      ],{cwd:__dirname,stdio:'ignore'})
      if(${signal==='after-answer'}){
        const fs=require('node:fs')
        fs.writeFileSync(process.argv[process.argv.indexOf('--output-last-message')+1],'late')
        setInterval(()=>{if(fs.existsSync(__dirname+'/pid'))process.exit(0)},10)
      }else setInterval(()=>{},1000)
    `:`
      const out=process.argv[process.argv.indexOf('--output-last-message')+1]
      require('node:fs').writeFileSync(out,'ok')
    `),{mode:0o700})
    proc=spawn(process.execPath,[script,'codex','low','chat'],{env:{HOME:home,TMPDIR:home}})
    const done=once(proc,'close')
    let response=''
    proc.stdout.on('data',b=>response+=b)
    proc.stdin.end('test')
    if(signal){
      for(let i=0;i<150&&!fs.existsSync(pidFile);i++)await sleep(20)
      worker=Number(fs.readFileSync(pidFile,'utf8'))
      if(signal==='after-answer'){
        for(let i=0;i<150&&!fs.existsSync(path.join(home,'closed'));i++)await sleep(10)
        assert(fs.existsSync(path.join(home,'closed')))
        assert(proc.kill('SIGTERM'))
      }else if(signal==='during-cleanup'){
        proc.kill('SIGTERM')
        // Wait until the leader exits and its worker is still ignoring TERM.
        for(let i=0;i<100&&!fs.existsSync(path.join(home,'closed'));i++)await sleep(10)
        assert(fs.existsSync(path.join(home,'closed')))
        await sleep(80)
        assert(proc.kill('SIGKILL'))
      }else proc.kill(signal)
      await done
      for(let i=0;i<60;i++){
        try{process.kill(worker,0)}catch{break}
        await sleep(25)
      }
      assert.throws(()=>process.kill(worker,0),{code:'ESRCH'})
      worker=null
      if(signal==='after-answer'){
        assert.equal(response,'')
        assert.notEqual(proc.exitCode,0)
      }
    }else{
      assert.equal((await done)[0],0)
      assert.equal(response,'ok')
    }
  }finally{
    if(worker>1)try{process.kill(worker,'SIGKILL')}catch{}
    if(proc && proc.exitCode===null && !proc.signalCode)proc.kill('SIGKILL')
    fs.rmSync(home,{recursive:true,force:true})
  }
}
console.log('Quick Codex chat normal, TERM and KILL cleanup OK')
