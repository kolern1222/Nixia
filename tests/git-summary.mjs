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
  console.log('Verification summary preserves repository and filename boundaries')
}finally{fs.rmSync(home,{recursive:true,force:true})}
