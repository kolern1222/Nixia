import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {pathToFileURL} from 'node:url'
import {setTimeout as sleep} from 'node:timers/promises'

const dir=fs.mkdtempSync(path.join(os.tmpdir(),'nx-close-'))
const fake=path.join(dir,'agent.cjs')
const pidFile=path.join(dir,'worker')
let client,worker
try{
  fs.writeFileSync(fake,'#!'+process.execPath+'\n'+`
    const child=require('node:child_process').spawn(process.execPath,['-e',
      "process.on('SIGTERM',()=>{});require('node:fs').writeFileSync('worker',String(process.pid));setInterval(()=>{},1000)"
    ],{cwd:__dirname,stdio:'ignore'})
    child.unref()
    process.stdin.resume()
  `,{mode:0o700})
  const file=path.join(dir,'connections.mjs')
  fs.writeFileSync(file,fs.readFileSync('connections.mjs','utf8').replace('const exe=isACP?agy:cdx','const exe='+JSON.stringify(fake)))
  const {connect}=await import(pathToFileURL(file))
  client=connect('acp')
  for(let i=0;i<150&&!fs.existsSync(pidFile);i++)await sleep(20)
  worker=Number(fs.readFileSync(pidFile,'utf8'))
  await Promise.all([client.close(),client.close()])
  assert.throws(()=>process.kill(worker,0),{code:'ESRCH'})
  worker=null
  console.log('Normal connection close reaps surviving helper OK')
}finally{
  await client?.close()
  if(worker>1)try{process.kill(worker,'SIGKILL')}catch{}
  fs.rmSync(dir,{recursive:true,force:true})
}
