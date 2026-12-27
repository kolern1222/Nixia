import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {listDirSafe} from '../connections.mjs'
const ws=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'nx-dir-')))
try{
  for(let i=0;i<119;i++)fs.writeFileSync(path.join(ws,'visible-'+i),'')
  fs.writeFileSync(path.join(ws,'.env'),'fixture')
  const preview=()=>listDirSafe(ws,'.',true)
  const small=preview()
  assert.equal(small.entries.length,119)
  assert.equal(small.truncated,undefined)
  fs.writeFileSync(path.join(ws,'visible-119'),'')
  assert.equal(preview().entries.length,120)
  assert.equal(preview().truncated,undefined)
  fs.writeFileSync(path.join(ws,'visible-120'),'')
  const clipped=preview()
  assert.equal(clipped.entries.length,120)
  assert.equal(clipped.totalEntries,121)
  assert.equal(clipped.truncated,true)
  assert.ok(!clipped.entries.some(e=>e.name==='.env'))
  console.log('Directory visible-count cap and existing filtering OK')
}finally{fs.rmSync(ws,{recursive:true,force:true})}
