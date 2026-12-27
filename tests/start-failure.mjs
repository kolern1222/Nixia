import {spawnSync} from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import assert from 'node:assert/strict'
const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-start-'))
try{
  const stub=path.join(home,'fail.mjs')
  fs.writeFileSync(stub,`
    import child from 'node:child_process'
    import {syncBuiltinESMExports} from 'node:module'
    import {EventEmitter} from 'node:events'
    child.spawn=()=>{
      const err=Object.assign(new Error('fixture: no descriptors'),{code:'EMFILE'})
      if(process.env.MODE==='throw')throw err
      const proc=new EventEmitter()
      process.nextTick(()=>proc.emit('error',err))
      return proc
    }
    syncBuiltinESMExports()
  `)
  const connection=path.join(home,'connections.mjs')
  const source=fs.readFileSync('connections.mjs','utf8').replace('const exe=isACP?agy:cdx','const exe=process.execPath')
  assert(source.includes('const exe=process.execPath'))
  fs.writeFileSync(connection,source)
  const run=path.join(home,'run.mjs')
  fs.writeFileSync(run,"import {connect} from './connections.mjs';try{connect('codex');process.exitCode=2}catch{process.exitCode=1}")
  for(const mode of ['throw','event']){
    for(const args of [['ask.mjs','codex','low','chat'],[run]]){
      const r=spawnSync(process.execPath,['--import',stub,...args],{
        env:{HOME:home,TMPDIR:home,MODE:mode},input:'test',encoding:'utf8',timeout:5000
      })
      assert.equal(r.status,1)
      assert.deepEqual(fs.readdirSync(home).filter(x=>x.startsWith('nixia-')),[])
      assert.equal(r.stderr,'')
    }
  }
  console.log('Quick chat and RPC failed starts release temporary workspaces')
}finally{fs.rmSync(home,{recursive:true,force:true})}
