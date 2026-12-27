import assert from 'node:assert/strict'
import {spawn} from 'node:child_process'
import {once} from 'node:events'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {DatabaseSync} from 'node:sqlite'

const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-ask-parent-'))
try{
  fs.mkdirSync(path.join(home,'.config/nixia'),{recursive:true})
  fs.writeFileSync(path.join(home,'.config/nixia/secrets.json'),JSON.stringify({dsf_api_key:'fixture'}),{mode:0o600})
  const fixture=path.join(home,'offline.mjs')
  fs.writeFileSync(fixture,`
    global.fetch=async (url,{signal})=>{
      process.send('request-started')
      await new Promise((resolve,reject)=>{
        const fallback=setTimeout(resolve,3300)
        signal.addEventListener('abort',()=>{
          clearTimeout(fallback)
          process.stderr.write('aborted')
          reject(signal.reason)
        },{once:true})
      })
      return Response.json({choices:[{message:{content:'late answer'}}],usage:{total_tokens:9}})
    }
  `)
  // Inherited output pipes stay open until the orphaned helper itself exits.
  const launcher=`
    const child=require('node:child_process').spawn(process.execPath,
      ['--import',process.env.STUB,'ask.mjs','deepseek','off','chat','100000'],
      {stdio:['pipe','inherit','inherit','ipc']})
    child.stdin.end(JSON.stringify({text:'mock',history:[]}))
    child.once('message',()=>process.exit(0))
  `
  const proc=spawn(process.execPath,['-e',launcher],{env:{HOME:home,STUB:fixture},timeout:6000})
  let out='',err=''
  proc.stdout.on('data',d=>out+=d)
  proc.stderr.on('data',d=>err+=d)
  assert.equal((await once(proc,'close'))[0],0)
  assert.equal(out,'')
  assert.match(err,/aborted/)
  const db=new DatabaseSync(path.join(home,'Library/Application Support/NixiaPublic/deepseek-usage.sqlite'),{readOnly:true})
  try{
    assert.equal(db.prepare('SELECT count(*) AS n FROM pending_usage').get().n,0)
    assert.equal(db.prepare('SELECT count(*) AS n FROM usage').get().n,0)
  }finally{db.close()}
  console.log('Quick chat aborts on parent exit and releases its reservation')
}finally{fs.rmSync(home,{recursive:true,force:true})}
