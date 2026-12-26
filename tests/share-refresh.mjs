import {publishQuota} from '../share.mjs'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
const root=fs.mkdtempSync(path.join(os.tmpdir(),'nx-share-'))
try{
  const file=path.join(root,'shared.json'),other=file+'.other'
  const write=destination=>publishQuota({},{codex:20,agy:20,dsTokens:0},destination)
  write(file)
  const expected=fs.readFileSync(file,'utf8'),ino=fs.statSync(file).ino
  write(file)
  assert.equal(fs.statSync(file).ino,ino)
  fs.writeFileSync(other,expected.replace('"codex":20','"codex":25'))
  fs.renameSync(other,file)
  write(file)
  assert.equal(fs.readFileSync(file,'utf8'),expected)
  fs.truncateSync(file)
  write(file)
  assert.equal(fs.readFileSync(file,'utf8'),expected)
  fs.writeFileSync(other,'{}')
  write(other)
  assert.equal(fs.readFileSync(other,'utf8'),expected)
}finally{fs.rmSync(root,{recursive:true,force:true})}
