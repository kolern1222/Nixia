import assert from 'node:assert/strict'
import {EventEmitter} from 'node:events'
import {readFileSync} from 'node:fs'

for(const mode of ['error','throw']){
  const src=readFileSync('connections.mjs','utf8')
    .replace('monitor=spawn(', 'monitor=globalThis.fixtureMonitor(')
    .replace('export async function terminateGroup(proc){','export async function terminateGroup(proc){ globalThis.onCleanup(proc);return;')
    .replace('const proc=spawn(executable,args,','const proc=globalThis.fixtureChild(executable,args,')
  assert(src.includes('const proc=globalThis.fixtureChild('))
  assert(src.includes('monitor=globalThis.fixtureMonitor('))
  assert(src.includes('globalThis.onCleanup(proc);return;'))
  const child=Object.assign(new EventEmitter(),{pid:10001})
  let cleanup=0
  globalThis.fixtureChild=()=>child
  globalThis.onCleanup=p=>{assert.equal(p,child);cleanup++}
  globalThis.fixtureMonitor=()=>{
    const error=Object.assign(new Error('fixture spawn failed'),{code:'EMFILE'})
    if(mode==='throw')throw error
    const monitor=Object.assign(new EventEmitter(),{stdin:null})
    queueMicrotask(()=>{if(monitor.listenerCount('error'))monitor.emit('error',error)})
    return monitor
  }
  try{
    const {spawnManaged}=await import('data:text/javascript;base64,'+Buffer.from(src).toString('base64'))
    assert.equal(spawnManaged('fixture',[],{}),child)
    await Promise.resolve()
    child.emit('close')
    assert.equal(cleanup,1)
  } finally {
    delete globalThis.fixtureChild
    delete globalThis.fixtureMonitor
    delete globalThis.onCleanup
  }
}
console.log('Watchdog creation failure cleans the managed process group')
