const assert = require('node:assert/strict')
global.self = global
require('../_build/site/fixtures.js')
require('../_build/site/engine.js')
const run = (mode, name, data = fixtures[name]) =>
  JSON.parse(otelprofRun(mode, data, fixtures['a.pb'], fixtures['b.pb'], name.endsWith('.json')))
const stale = run('verify','candidate-stale-resource.json')
assert.ok(stale.validation.valid && !stale.verification.valid)
assert.equal(stale.verification.diagnostics[0].expected,'service.name')
assert.equal(stale.verification.diagnostics[0].actual,'app.go')
assert.ok(run('verify','candidate-correct.json').verification.valid)
for (const name of ['cpu.pb','heap.pb']) {
  const r = run('inspect',name)
  assert.ok(r.statistics.samples > 0 && r.sample[0].sample.stack.locations.length)
}
const compact = run('compact','orphan.json')
assert.equal(compact.before - compact.after,21)
assert.ok(compact.verification.valid && run('verify','candidate-correct.json',compact.download).verification.valid)
assert.ok(run('inspect','bad.json','ew==').error)
console.log('MoonBit JS: verify, inspect, compact, download and malformed JSON passed')

// Drive the shipped worker, including mixed encodings and custom source slots.
const vm=require('node:vm'),fs=require('node:fs'),path=require('node:path')
let reply
const context=vm.createContext({
  fixtures,otelprofRun,btoa,importScripts(){},
  FileReaderSync:class { readAsArrayBuffer(file){return file.bytes} },
  postMessage({result}){reply=result}
})
vm.runInContext(fs.readFileSync(path.join(__dirname,'../_build/site/worker.js'),'utf8'),context)
const file=name=>{
  const bytes=Buffer.from(fixtures[name],'base64')
  return {bytes,name,size:bytes.length}
}
function operate(mode,name,extra={}) {
  reply=null
  context.onmessage({data:{mode,name,...extra}})
  assert.ok(reply)
  return reply
}
const correct='candidate-correct.json',wrong='candidate-stale-resource.json'
const issue=operate('verify',wrong).findings[0]
assert.equal(issue.sourceIndex,8)
assert.equal(issue.candidateIndex,4)
assert.equal(issue.resourceSamples,2)
assert.equal(issue.matchCount,1)
const pair={first:file('a.pb'),second:file('b.pb'),file:file(correct)}
assert.ok(operate('verify',wrong,pair).verification.valid)
assert.ok(!operate('verify',correct,{...pair,first:file('b.pb')}).verification.valid)
assert.ok(operate('verify',correct,{second:{name:'bad.pb',size:0}}).error)
const diff=operate('diff',wrong)
assert.ok(diff.diff.complete && !diff.diff.equal && diff.diff.changed>0)
assert.equal(diff.findings[0].diagnostic.actual,'app.go')
assert.ok(operate('diff','orphan.json').diff.equal)
assert.ok(operate('diff',wrong,{first:file('cpu.pb'),file:file('cpu.pb')}).diff.equal)
for(const name of ['cpu.pb','heap.pb',correct]) {
  const {statistics,flame}=operate('inspect',name)
  assert.equal(flame[0].count,statistics.samples)
  assert.ok(flame.length>1)
  for(const [i,n] of flame.entries()) {
    assert.ok(n.parent<i)
    assert.ok(flame.filter(c=>c.parent===i).reduce((sum,c)=>sum+c.count,0)<=n.count)
  }
}
console.log('Worker: custom verify, index traces, semantic diff and flame trees passed')
