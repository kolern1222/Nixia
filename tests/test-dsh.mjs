import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import {usageDSH,runDSH} from '../dsh.mjs'
const folder=fs.mkdtempSync(path.join(os.tmpdir(),'nixia-dsh-test-'))
try{
  const ledger=path.join(folder,'usage.json')
  const now=new Date(2026,11,21,12)
  fs.writeFileSync(ledger,JSON.stringify({
    date:'2026-12-21',lastBalance:12.5,todayUsage:0.12,accounting:{active:'test-private',books:{'test-private':{currency:'CNY'}}},events:['private']
  }))
  assert.equal(usageDSH(ledger,now).today,0.12)
  assert.equal(usageDSH(ledger,new Date(2026,11,22)).today,undefined)
  assert.ok(!JSON.stringify(usageDSH(ledger,now)).includes('private'))
  const tool=path.join(folder,'fake')
  const put=body=>fs.writeFileSync(tool,'#!/bin/sh\n'+body+'\n',{mode:0o700})
  put('test "$1 $2 $4 $5 $6 $7 $8" = "headless --patch --permission-mode read-only --approval-policy ask -" || exit 1\ngrep -q "provider: deepseek-account" "$3" || exit 2\ntest "$(grep -c "disabled: false" "$3")" = 3 || exit 3\ncat')
  const dshEvents=[]
  const result=await runDSH('测试草稿',e=>dshEvents.push(e),undefined,tool)
  assert.ok(result.text.endsWith('测试草稿'))
  assert.ok(dshEvents.some(e=>e.delta&&e.delta.includes('测试草稿')))
  await assert.rejects(runDSH('task',()=>{},undefined,tool,'invalid'),/模型/)
  await assert.rejects(runDSH('task',()=>{},undefined,tool,'','bad'),/强度/)
  put('echo "credential private" >&2; exit 1')
  await assert.rejects(runDSH('task',()=>{},undefined,tool),e=>e.message.includes('登录')&&!e.message.includes('private'))
  put("printf '%064999d' 0; printf '🌃x'")
  const chunks=[]
  const long=await runDSH('task',e=>{if(e.delta)chunks.push(e.delta)},undefined,tool)
  assert.equal(chunks.join('').isWellFormed(),true)
  assert.equal(chunks.join('').length,64999)
  assert.equal(long.text.isWellFormed(),true)
  assert.match(long.text,/已截断/)
  put('echo partial; echo private >&2; exit 2')
  const partial=await runDSH('task',()=>{},undefined,tool)
  assert.match(partial.text,/partial.*中断/s)
  assert(!partial.text.includes('private'))
  put('cat >/dev/null; printf "Approval " >&2; sleep 0.05; printf "required [y/N]" >&2; exec /bin/sleep 30')
  await assert.rejects(runDSH('task',()=>{},AbortSignal.timeout(2000),tool),/审批/)
  put('echo "approval policy: ask" >&2; echo ok')
  assert.equal((await runDSH('task',()=>{},undefined,tool)).text,'ok')
  put('sleep 5 & echo "$!"')
  const helper=await runDSH('task',()=>{},AbortSignal.timeout(2500),tool)
  assert.match(helper.text,/^[0-9]+$/)
  assert.throws(()=>process.kill(Number(helper.text),0),{code:'ESRCH'})
  put("trap 'echo late; exit 0' TERM; echo first; while :; do sleep 1; done")
  const streaming=new AbortController(),cancelChunks=[]
  await assert.rejects(runDSH('task',e=>{
    if(e.delta){cancelChunks.push(e.delta);streaming.abort()}
  },streaming.signal,tool),{name:'AbortError'})
  assert.equal(cancelChunks.join('').trim(),'first')

  put("(trap '' TERM; echo ready > ready; exec sleep 5) </dev/null >/dev/null 2>&1 & while [ ! -e ready ]; do sleep 0.01; done; echo done")
  const cleaning=new AbortController()
  await assert.rejects(runDSH('task',e=>{
    if(e.delta)setTimeout(()=>cleaning.abort(),100)
  },cleaning.signal,tool),{name:'AbortError'})
  put('exec /bin/sleep 30')
  const controller=new AbortController()
  setTimeout(()=>controller.abort(),100)
  await assert.rejects(runDSH('task',()=>{},controller.signal,tool),/中断/)
  // v42 Turbo workspace mode test (patch stays outside workspace, flags use workspace-write + never)
  const wsDir=fs.mkdtempSync(path.join(folder,'ws-'))
  put('test "$1 $2 $4 $5 $6 $7 $8" = "headless --patch --permission-mode workspace-write --approval-policy never -" || exit 1\ntest "$(pwd)" = "'+fs.realpathSync(wsDir)+'" || exit 2\ncat')
  const turboDsh=await runDSH('运行测试',()=>{},undefined,tool,'','',{workspacePath:wsDir,workspaceMode:'turbo'})
  assert.ok(turboDsh.text.includes('运行测试'))
  assert.equal(fs.readdirSync(wsDir).length,0)
  console.log('DSH launcher, stdin, redaction, cancellation, Turbo workspace and usage isolation OK')
}finally{fs.rmSync(folder,{recursive:true,force:true})}
