import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import {pathToFileURL} from 'node:url'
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
  const special='part:42:report\nchapter.txt'
  fs.writeFileSync(path.join(root,special),'first\nspecialmatch\n')
  for(const search of [searchFilesSafe,searchFilesSafeAsync]){
    const content=await search(root,'.','specialmatch',true)
    assert.equal(content.matches[0]?.path,special)
    assert.equal(content.matches[0]?.line,2)
    const names=await search(root,'.','chapter.txt',true)
    assert.equal(names.matches[0]?.path,special)
  }
  const fixture=path.join(root,'fallback.mjs')
  const source=fs.readFileSync('connections.mjs','utf8').replace(/^const rgBin=.*$/m,'const rgBin=undefined')
  fs.writeFileSync(fixture,source)
  const fallback=await import(pathToFileURL(fixture))
  const snippet='targetword'+'x'.repeat(109)
  fs.writeFileSync(path.join(root,'unicode.txt'),'İ'.repeat(160)+'\n'+snippet+'🌃\nwrong line')
  for(const search of [fallback.searchFilesSafe,fallback.searchFilesSafeAsync,searchFilesSafe,searchFilesSafeAsync]){
    const result=await search(root,'.','targetword',true)
    assert.deepEqual(result.matches,[{path:'unicode.txt',line:2,snippet}])
  }
  const ctrl=new AbortController()
  setImmediate(()=>ctrl.abort())
  assert.match((await fallback.searchFilesSafeAsync(root,'.','absent-target',true,ctrl.signal)).error,/中止/)
  assert.deepEqual(await fallback.searchFilesSafeAsync(root,'.','singleton',true),fallback.searchFilesSafe(root,'.','singleton',true))
  console.log('v497 sync and async search truncation OK')
}finally{fs.rmSync(root,{recursive:true,force:true})}
