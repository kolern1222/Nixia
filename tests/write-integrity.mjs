import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {execFileSync} from 'node:child_process'
import {editJailedFile,readJailedFile,writeJailedFile} from '../connections.mjs'
const ws=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'nx-write-')))
try{
  const bad=Buffer.from('636166e90a5245504c4143453d6f6c640a','hex')
  const f=path.join(ws,'encoded.txt')
  fs.writeFileSync(f,bad)
  assert.match(readJailedFile(ws,'encoded.txt').content,/REPLACE=old/)
  assert.match(editJailedFile(ws,'encoded.txt','old','new').error||'',/UTF-8/)
  assert.deepEqual(fs.readFileSync(f),bad,'non-UTF8 unrelated bytes changed')
  const original='\uFEFF汉字 café \uFFFD\r\nREPLACE=old\r\n'
  fs.writeFileSync(f,original)
  fs.chmodSync(f,0o751)
  let aclBefore
  const readAcl=()=>execFileSync('/bin/ls',['-le',f],{encoding:'utf8'}).split('\n').slice(1).filter(l=>/^\s*\d+:/.test(l))
  if(process.platform==='darwin'){
    execFileSync('/usr/bin/xattr',['-w','com.nixia.fixture','metadata retained',f])
    execFileSync('/bin/chmod',['+a','everyone allow read',f])
    aclBefore=readAcl()
    assert.ok(aclBefore.length>0)
  }
  assert.equal(editJailedFile(ws,'encoded.txt','old','$&').error,undefined)
  assert.equal(fs.readFileSync(f,'utf8'),original.replace('old',()=>'$&'))
  assert.equal(fs.statSync(f).mode&0o777,0o751)
  if(process.platform==='darwin'){
    assert.equal(execFileSync('/usr/bin/xattr',['-p','com.nixia.fixture',f],{encoding:'utf8'}).trim(),'metadata retained')
    assert.deepEqual(readAcl(),aclBefore)
  }
  const priorMask=process.umask(0o222)
  try{
    assert.equal(writeJailedFile(ws,'readonly-new.txt','first content').error,undefined)
    assert.equal(fs.readFileSync(path.join(ws,'readonly-new.txt'),'utf8'),'first content')
    assert.equal(fs.statSync(path.join(ws,'readonly-new.txt')).mode&0o777,0o444)
  }finally{process.umask(priorMask)}

  const known=Buffer.from('ORIGINAL-CONTENT-PRESERVE')
  for(const failure of ['write','close','rename']){
    for(const existing of [true,false]){
      const target=path.join(ws,'transaction.txt')
      if(existing)fs.writeFileSync(target,known)
      else if(fs.existsSync(target))fs.unlinkSync(target)
      const names=fs.readdirSync(ws).sort()
      const method=failure==='write'?'writeFileSync':failure==='close'?'closeSync':'renameSync'
      const orig=fs[method]
      const isStage=file=>typeof file==='string'&&file.includes('.nixia-write-')
      const error=Object.assign(new Error('fixture I/O failure'),{code:'EIO'})
      let injected=false,stageFd
      const originalOpen=fs.openSync
      fs.openSync=function(file,flag,...rest){
        const fd=originalOpen.call(fs,file,flag,...rest)
        if(isStage(file)&&(flag==='w'||(!existing&&flag==='wx')))stageFd=fd
        return fd
      }
      fs[method]=function(...args){
        if(failure==='write'&&(args[0]===stageFd||args[0]===target)){
          injected=true;orig.call(fs,args[0],Buffer.from('partial'));throw error
        }
        if(failure==='close'&&!injected&&args[0]===stageFd){
          injected=true;orig.apply(fs,args);throw error
        }
        if(failure==='rename'&&args[1]===target){injected=true;throw error}
        return orig.apply(fs,args)
      }
      let r
      try{r=writeJailedFile(ws,'transaction.txt','new content')}
      finally{fs[method]=orig;fs.openSync=originalOpen}
      assert.equal(injected,true,failure+' fixture was not reached')
      assert.match(r.error||'',/EIO/)
      assert.deepEqual(fs.readdirSync(ws).sort(),names,'orphan temporary files')
      if(existing)assert.deepEqual(fs.readFileSync(target),known,failure+' changed original')
      else assert.equal(fs.existsSync(target),false,failure+' exposed partial file')
    }
  }
  const link=path.join(ws,'alias.txt')
  fs.writeFileSync(f,'before')
  fs.linkSync(f,link)
  assert.equal(writeJailedFile(ws,'encoded.txt','after').error,undefined)
  assert.equal(fs.readFileSync(link,'utf8'),'after','hardlink semantics changed')
  assert.equal(fs.statSync(f).ino,fs.statSync(link).ino)
  console.log('Encoding preservation, failed write/close/rename, mode and hardlink semantics OK')
}finally{fs.rmSync(ws,{recursive:true,force:true})}
