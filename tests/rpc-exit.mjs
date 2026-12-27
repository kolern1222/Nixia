import assert from 'node:assert/strict'
import {EventEmitter} from 'node:events'
import {PassThrough} from 'node:stream'
import {readFileSync} from 'node:fs'

// Deterministically deliver the last bytes after the child exit notification.
const source=readFileSync('connections.mjs','utf8')
  .replace('const exe=isACP?agy:cdx','const exe=process.execPath')
  .replace(/proc=spawnManaged\(exe,args,.*$/m,'proc=options.fixture')
assert(source.includes('proc=options.fixture'))
const {connect}=await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'))
for(const reply of [true,false]){
  const fixture=Object.assign(new EventEmitter(),{
    stdin:new PassThrough(),stdout:new PassThrough(),stderr:new PassThrough(),exitCode:0
  })
  const events=[]
  const client=connect('codex',event=>events.push(event.method),{fixture})
  try{
    const result=client.rpc('last',{},2000)
    fixture.emit('exit',0)
    if(reply){
      fixture.stdout.end(JSON.stringify({id:1,result:'final'}))
      fixture.stdout.once('end',()=>fixture.emit('close',0))
      assert.equal(await result,'final')
    }else{
      const keepAlive=setTimeout(()=>{},2200)
      try{await assert.rejects(result,/程序已断开/)}finally{clearTimeout(keepAlive)}
    }
    assert.deepEqual(events,['disconnected'])
  }finally{
    await client.close()
    fixture.stdout.destroy()
    fixture.stderr.destroy()
  }
}
console.log('RPC delayed final bytes and inherited descriptor timeout OK')

for(const failed of [false,true]){
  const fixture=Object.assign(new EventEmitter(),{
    stdin:new PassThrough(),stdout:new PassThrough(),stderr:new PassThrough(),exitCode:null
  })
  const events=[]
  const client=connect('codex',event=>events.push(event.method),{fixture})
  const keepAlive=setTimeout(()=>{},2000)
  try {
    const result=client.rpc('closed',{},300)
    if(failed)fixture.stdout.destroy(new Error('read failed'))
    else fixture.stdout.end()
    await assert.rejects(result,/程序已断开/)
    fixture.emit('close',0)
    assert.deepEqual(events,['disconnected'])
  } finally {
    clearTimeout(keepAlive)
    await client.close()
    fixture.stdout.destroy()
    fixture.stderr.destroy()
  }
}

{
  const fixture=Object.assign(new EventEmitter(),{
    stdin:new PassThrough(),stdout:new PassThrough(),stderr:new PassThrough(),exitCode:0
  })
  const client=connect('codex',()=>{},{fixture})
  const keepAlive=setTimeout(()=>{},2000)
  try{
    await assert.rejects(client.rpc('invalid',{value:1n}),TypeError)
    const pending=client.rpc('large',{data:'a'.repeat(200000)},500)
    assert.equal(fixture.stdin.writableNeedDrain,true)
    fixture.stdout.write(JSON.stringify({id:2,result:'ok'})+'\n')
    assert.equal(await pending,'ok')
    fixture.stdin.resume()
    fixture.stdin.end()
    await assert.rejects(client.rpc('closed',{},250),/程序已断开/)
  }finally{
    clearTimeout(keepAlive)
    await client.close()
    fixture.stdout.destroy()
    fixture.stderr.destroy()
  }
}

// A disconnected shared ACP transport may be replaced without an explicit close.
{
  const {getEventListeners}=await import('node:events')
  const {existsSync}=await import('node:fs')
  const fixture=Object.assign(new EventEmitter(),{
    stdin:new PassThrough(),stdout:new PassThrough(),stderr:new PassThrough(),exitCode:0
  })
  const {signal}=new AbortController()
  const client=connect('acp',()=>{},{fixture,signal,workspaceMode:'off'})
  try{
    assert(existsSync(client.cwd))
    fixture.emit('close',0)
    await new Promise(resolve=>setImmediate(resolve))
    assert.equal(getEventListeners(signal,'abort').length,0)
    assert.equal(existsSync(client.cwd),false)
    assert.equal(client.close(),client.close())
  }finally{
    await client.close()
    fixture.stdout.destroy()
    fixture.stderr.destroy()
  }
}
