import assert from 'node:assert/strict'
import {plan} from '../brain.mjs'
const input={model:'helium',text:'test verdict',autoExecute:true,verifyDelivery:true}
const ready={verdict:'ready',review:'good',plan:'plan'}
const hold={verdict:'hold',review:'hold it',plan:''}
const pass={verdict:'pass',summary:'done',issues:[]}
const fail={verdict:'fail',summary:'missing',issues:['not delivered']}
const fenced=o=>'provided:\n'+String.fromCharCode(96,96,96)+'json\n'+JSON.stringify(o)+'\n'+String.fromCharCode(96,96,96)
const bare=o=>JSON.stringify(o)
async function solve(review,verify,expected,expectedCalls){
  let executions=0
  const invoke=()=>plan(input,()=>{},undefined,async()=> 'design',async msg=>{
    if(msg.includes('三条可验证'))return {text:'{"criteria":"test"}'}
    if(msg.includes('你是独立验收员'))return {text:verify}
    return {text:review}
  },async()=>{executions++;return {text:'delivery unchanged'}})
  if(expected==='reject')await assert.rejects(invoke(),/审阅格式/)
  else {
    const result=await invoke()
    if(expected==='hold')assert.equal(result.verdict,'hold')
    else{
      assert.equal(result.verifyVerdict,expected)
      assert.equal(result.executed,true)
      assert.ok(result.text.includes('delivery unchanged'))
      if(expected==='fail')assert.deepEqual(result.verifyIssues,['not delivered'])
    }
  }
  assert.equal(executions,expectedCalls)
}
if(process.argv[2]!=='issues'){
  await solve(fenced(ready)+'\nCorrection:\n'+fenced(hold),bare(pass),'reject',0)
  await solve(fenced(ready)+'\nCorrection for syntax {\n'+fenced(hold),bare(pass),'reject',0)
  await solve('Prose with non-JSON unmatched brace {\n'+fenced(ready),bare(pass),'pass',1)
  await solve(fenced(ready)+'\n'+bare(hold),bare(pass),'reject',0)
  await solve(bare(ready)+'\n'+fenced(hold),bare(pass),'reject',0)
  await solve(fenced(hold)+'\n'+fenced(ready),bare(pass),'hold',0)
  await solve(fenced(ready)+'\nOnly one result',fenced(pass),'pass',1)
  await solve(bare(ready),fenced(pass)+'\nCorrection:\n'+fenced(fail),'uncertain',1)
  await solve(bare(ready),fenced(pass)+'\nCorrection for syntax {\n'+fenced(fail),'uncertain',1)
  await solve(bare(ready),'Prose with unmatched brace {\n'+fenced(pass),'pass',1)
  await solve(bare(ready),fenced(pass)+'\n'+bare(fail),'uncertain',1)
  const ticks=String.fromCharCode(96,96,96)
  await solve('read result: '+bare({...ready,review:'example '+ticks+'json '+ticks}),bare(pass),'pass',1)
  await solve(bare(ready),bare(pass)+'\n'+fenced(fail),'uncertain',1)
  console.log('Brain multiple fenced/bare reports and hold compatibility OK')
}
if(process.argv[2]!=='reports'){
  for(const issues of [undefined,null,'tests failed',[1],[null],[{}],[' ']]){
    await solve(bare(ready),bare({...pass,issues}),'uncertain',1)
  }
  await solve(bare(ready),bare(pass),'pass',1)
  await solve(bare(ready),bare({...pass,issues:['not delivered']}),'fail',1)
  await solve(bare(ready),bare(fail),'fail',1)
  await solve(bare(ready),bare({verdict:'uncertain',summary:'not sure',issues:[]}),'uncertain',1)
  console.log('Brain issues schema, pass downgrade, failure and delivered text OK')
}
