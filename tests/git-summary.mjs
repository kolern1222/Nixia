import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {gitVerifySummary} from '../connections.mjs'

const home=fs.mkdtempSync(path.join(os.tmpdir(),'nx-verify-'))
try{
  for(const name of ['repo ','repo\n','ordinary']){
    const cwd=path.join(home,name)
    fs.mkdirSync(cwd)
    const git=(...args)=>execFileSync('/usr/bin/git',args,{cwd,env:{HOME:home,PATH:process.env.PATH,GIT_CONFIG_NOSYSTEM:'1'}})
    const file=path.join(cwd,'[one].txt')
    git('init','-q')
    fs.writeFileSync(file,'old\n')
    git('add','.')
    git('-c','user.name=Fixture','-c','user.email=test@localhost','commit','-qm','initial')
    assert.equal(await gitVerifySummary(cwd),'[工作区相对基线无文件改动]')
    const cancel=new AbortController()
    const pending=gitVerifySummary(cwd,'',false,cancel.signal)
    cancel.abort()
    await assert.rejects(pending,{name:'AbortError'})
    await assert.rejects(gitVerifySummary(cwd,'',false,cancel.signal),{name:'AbortError'})
    for(const size of [40,64]){
      const missing=await gitVerifySummary(cwd,'f'.repeat(size))
      assert.match(missing,/摘要不完整/)
      assert.doesNotMatch(missing,/无文件改动/)
    }
    fs.writeFileSync(file,'updated\n')
    fs.writeFileSync(path.join(cwd,'HEAD'),'ordinary file\n')
    const summary=await gitVerifySummary(cwd)
    assert.ok(summary.includes('+updated'),summary)
  }
  {
    const cwd=path.join(home,'overflow')
    fs.mkdirSync(cwd)
    const git=(...args)=>execFileSync('/usr/bin/git',args,{cwd,env:{HOME:home,PATH:process.env.PATH,GIT_CONFIG_NOSYSTEM:'1'}})
    git('init','-q')
    for(let i=0;i<65;i++)fs.writeFileSync(path.join(cwd,'tracked-'+String(i).padStart(3,'0')),'old')
    git('add','.')
    git('-c','user.name=Fixture','-c','user.email=test@localhost','commit','-qm','initial')
    for(let i=0;i<81;i++)fs.writeFileSync(path.join(cwd,'new-'+String(i).padStart(3,'0')),'')
    let summary=await gitVerifySummary(cwd)
    assert.match(summary,/截断|省略/)
    assert.ok(summary.includes('80')&&summary.includes('81')&&summary.includes('new-000'))
    assert.doesNotMatch(summary,/无文件改动/)
    for(let i=0;i<81;i++)fs.unlinkSync(path.join(cwd,'new-'+String(i).padStart(3,'0')))
    for(let i=0;i<65;i++)fs.writeFileSync(path.join(cwd,'tracked-'+String(i).padStart(3,'0')),'updated')
    summary=await gitVerifySummary(cwd)
    assert.match(summary,/截断|省略/)
    assert.ok(summary.includes('65')&&summary.includes('60')&&summary.includes('tracked-000'))
    for(let i=0;i<65;i++)fs.writeFileSync(path.join(cwd,'tracked-'+String(i).padStart(3,'0')),'old')
    for(let i=0;i<6;i++)fs.writeFileSync(path.join(cwd,'body-'+i),'B'.repeat(3900))
    summary=await gitVerifySummary(cwd)
    assert.match(summary,/未跟踪.*(?:省略|截断)/)
    assert.ok(summary.includes('body-0'))
    console.log('Git visible status/name/stat and preview truncation markers OK')
  }
  console.log('Verification summary preserves repository and filename boundaries')
}finally{fs.rmSync(home,{recursive:true,force:true})}
