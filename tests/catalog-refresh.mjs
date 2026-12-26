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
  fs.writeFileSync(options.codexCacheFile,'broken')
  assert.equal(await updateCatalog('codex',options),false)
  assert.equal(sharedModels('codex',dir).models[0].id,'fixture')
  console.log('Codex-only catalog refresh and invalid source recovery OK')
}finally{fs.rmSync(dir,{recursive:true,force:true})}
