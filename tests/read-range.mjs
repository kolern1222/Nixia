import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import assert from 'node:assert/strict'
import {runBatchReadFiles} from '../agent-host.mjs'
import {readJailedFile} from '../connections.mjs'

const root=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'nx-range-')))
try {
  const file=path.join(root,'lines.txt')
  for(const source of ['', 'α\r\n🌃\n', 'one\ntwo', '\n\nthree\n\n']){
    fs.writeFileSync(file,source)
    const rows=source.split('\n')
    for(let i=1;i<=rows.length+2;i++){
      for(const n of [1,2,400]){
        const got=readJailedFile(root,'lines.txt',i,n)
        assert.equal(got.content,rows.slice(i-1,i-1+n).join('\n'))
        assert.equal(got.totalLines,rows.length)
        assert.equal(got.startLine,Math.min(rows.length+1,i))
        assert.equal(got.endLine,Math.min(rows.length,i+n-1))
        assert.equal(got.truncated,got.endLine<rows.length)
      }
    }
  }
  const bytes=2*1024*1024
  fs.writeFileSync(file,Buffer.alloc(bytes,10))
  const before=process.memoryUsage().heapUsed
  const part=readJailedFile(root,'lines.txt',bytes-1,2)
  const growth=process.memoryUsage().heapUsed-before
  assert.equal(part.content,'\n')
  assert.equal(part.totalLines,bytes+1)
  console.log('Dense newline ranged read, heap delta bytes',growth)
  const first=performance.now()
  const batch=runBatchReadFiles(root,[{path:'lines.txt',start_line:5,max_lines:bytes}],true,false)
  const elapsed=performance.now()-first
  const kept=batch.files[0]
  assert.equal(kept.batchTruncated,true)
  assert.equal(kept.nextLine,kept.endLine+1)
  assert.equal(kept.content.split('\n').length-1,kept.endLine-4)
  assert(JSON.stringify(kept).length<=20000)
  console.log('Dense batch prefix, ending line',kept.endLine,'ms',Math.round(elapsed))
} finally {fs.rmSync(root,{recursive:true,force:true})}
