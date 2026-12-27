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
