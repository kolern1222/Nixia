import assert from 'node:assert/strict'
import {EventEmitter} from 'node:events'
import {PassThrough} from 'node:stream'
import {readFileSync} from 'node:fs'

const source=readFileSync('connections.mjs','utf8')
  .replace(/proc=spawnManaged\('\/bin\/zsh',[\s\S]*?\n      }\)/,'proc=options.fixture')
assert(source.includes('proc=options.fixture'))
const {runShellTurbo}=await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'))
for(const truncate of [true,false]){
  const fixture=Object.assign(new EventEmitter(),{stdout:new PassThrough(),stderr:new PassThrough()})
  const sample=(a,b)=>'x'.repeat(a-1)+'😀'+(truncate?'ok😀'+'a'.repeat(b-1201)+'😀'+'b'.repeat(1199):'')
  const out=sample(2048,10240),err=sample(1024,3072)
  const preview=[]
  const pending=runShellTurbo(null,'echo hello',null,{fixture,onOutput:t=>preview.push(t)})
  fixture.stdout.write(out)
  fixture.stderr.write(err)
  fixture.emit('close',0)
  const result=await pending
  assert.equal(result.exitCode,0)
  assert.ok(preview.length)
  for(const text of [result.stdout,result.stderr,...preview])assert.ok(text.isWellFormed())
  if(!truncate){assert.equal(result.stdout,out);assert.equal(result.stderr,err)}
}
