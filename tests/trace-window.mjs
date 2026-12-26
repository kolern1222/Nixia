import assert from 'node:assert/strict'
import {createToolTracker} from '../agent-host.mjs'
const events=[]
const tracker=createToolTracker(e=>events.push(e.toolEvent))
for(let i=1;i<=201;i++)tracker.record({title:String(i)})
assert.equal(events.length,201)
assert.equal(tracker.traces.length,160)
assert.equal(tracker.traces[0].title,'42')
assert.equal(new Set(tracker.traces.map(t=>t.id)).size,160)
tracker.record({id:events.at(-1).id,status:'done'})
assert.equal(tracker.traces.at(-1).title,'201')
assert.equal(tracker.traces.at(-1).status,'done')
assert.equal(tracker.record({id:events[0].id,title:'late'}).title,'late')
assert.equal(tracker.traces.at(-1).title,'late')
assert.equal(tracker.traces.length,160)
const boundary=n=>'a'.repeat(n-1)+'🌃'
const final=tracker.record({id:boundary(120),title:boundary(120),detail:boundary(300),output:boundary(2000)})
for(const field of ['id','title','detail','output'])assert.equal(final[field].isWellFormed(),true,field)
