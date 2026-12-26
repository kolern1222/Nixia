import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {searchFilesSafe,searchFilesSafeAsync} from '../connections.mjs'
const root=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'nx-search-')))
try{
  fs.writeFileSync(path.join(root,'one.txt'),'singleton\n'+'multihit\n'.repeat(5))
  for(let i=0;i<60;i++)fs.writeFileSync(path.join(root,'filenamehit'+i+'.txt'),'contenthit')
  for(const search of [searchFilesSafe,searchFilesSafeAsync]){
    for(const query of ['multihit','contenthit','filenamehit','singleton']){
      const result=await search(root,'.',query,true)
      assert.equal(result.error,undefined)
      assert.equal(!!result.truncated,query!=='singleton',query)
      const expected=query==='multihit'?(result.engine==='rg'?2:1):query==='singleton'?1:40
      assert.equal(result.matches.length,expected,query)
    }
  }
  console.log('v497 sync and async search truncation OK')
}finally{fs.rmSync(root,{recursive:true,force:true})}
