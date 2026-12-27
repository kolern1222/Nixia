import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import assert from 'node:assert/strict'
import {sharedModels,updateCatalog} from '../catalog.mjs'

const dir=fs.mkdtempSync(path.join(os.tmpdir(),'nx-catalog-'))
try{
  const options={cacheDir:dir,codexCacheFile:path.join(dir,'source.json')}
  fs.writeFileSync(options.codexCacheFile,JSON.stringify({models:[
    {slug:'fixture',visibility:'list',supported_reasoning_levels:[{effort:'low'}]}
  ]}))
  assert.equal(await updateCatalog('all',options),true)
  assert.deepEqual(sharedModels('codex',dir).models,[{id:'fixture',name:'fixture',levels:['low']}])
  assert.equal(await updateCatalog('all',options),false)
  const blocked=path.join(dir,'blocked')
  fs.mkdirSync(path.join(blocked,'codex.json'),{recursive:true})
  assert.equal(await updateCatalog('codex',{...options,cacheDir:blocked}),false)
  assert.deepEqual(fs.readdirSync(blocked),['codex.json'])
  fs.writeFileSync(options.codexCacheFile,'broken')
  assert.equal(await updateCatalog('codex',options),false)
  assert.equal(sharedModels('codex',dir).models[0].id,'fixture')
  const models=Array.from({length:3000},(_,i)=>({slug:'x'.repeat(100)+i,visibility:'list'}))
  models.push({...models[0],supported_reasoning_levels:[{effort:'high'},{effort:'high'}]})
  fs.writeFileSync(options.codexCacheFile,JSON.stringify({models}))
  assert.equal(await updateCatalog('codex',options),true)
  const loaded=sharedModels('codex',dir)
  assert.equal(loaded?.models.length,500)
  assert.deepEqual(loaded.models[0].levels,['high'])
  assert.equal(loaded.models.at(-1).id,models[499].slug)
  assert.ok(fs.statSync(path.join(dir,'codex.json')).size<512*1024)
  console.log('Codex-only catalog refresh and invalid source recovery OK')
}finally{fs.rmSync(dir,{recursive:true,force:true})}
