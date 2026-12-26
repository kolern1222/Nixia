import {spawn} from 'node:child_process'
import assert from 'node:assert/strict'
import {once} from 'node:events'
import {setTimeout as sleep} from 'node:timers/promises'

// Keep the writer open as a stalled parent would. No request reaches a CLI.
const ready="process.on('newListener',name=>{if(name==='SIGTERM')process.stderr.write('ready')})"
for(const entry of ['bridge.mjs','agent-host.mjs']){
  const proc=spawn(process.execPath,['--import','data:text/javascript,'+encodeURIComponent(ready),entry])
  const done=once(proc,'close')
  const watchdog=setTimeout(()=>proc.kill('SIGKILL'),4000)
  try{
    proc.stdin.on('error',()=>{})
    proc.stdin.write('{')
    await once(proc.stderr,'data')
    await sleep(80)
    proc.kill('SIGTERM')
    const [code,signal]=await done
    assert.equal(signal,null,entry)
    assert.equal(code,130,entry)
  }finally{
    clearTimeout(watchdog)
    proc.stdin.destroy()
    if(proc.exitCode===null && !proc.signalCode)proc.kill('SIGKILL')
  }
}
console.log('Interrupting incomplete host and bridge stdin OK')
