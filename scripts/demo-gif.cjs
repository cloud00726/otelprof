// Run from the repository root with Node 22 and sharp 0.35.6.
const sharp = require('sharp')
const {spawnSync} = require('node:child_process')
const fs = require('node:fs')
const width=1120, height=520
const cli=process.argv[2] || '_build/bin/otelprof'
function run(args,exit=0) {
  const p=spawnSync(cli,args.split(' '),{encoding:'utf8'})
  if(p.status!==exit) throw Error(p.stderr || args)
  return JSON.parse(p.stdout)
}
const bad='fixtures/candidate-stale-resource.json'
const verify='verify fixtures/a.pb fixtures/b.pb --candidate '
const valid=run('validate '+bad+' --json')
const fail=run(verify+bad+' --json',1)
const ok=run(verify+'fixtures/candidate-correct.json --json')
const d=fail.diagnostics.find(e=>e.code==='semantic_mismatch')
const cpu=run('inspect fixtures/cpu.pb --json').statistics.inputs[0].counts
const good='#78e7c1',warn='#ffad80',muted='#a0b6c6'
const scenes=[
 ['Inspect a Go CPU capture','inspect fixtures/cpu.pb',[
  ['samples      '+cpu.samples,good],['locations    '+cpu.dictionary.location_table],['functions    '+cpu.dictionary.function_table]]],
 ['Check the candidate structure','validate '+bad,[
  ['exit '+valid.exit_code+'    '+valid.status,good],['samples      '+valid.statistics.inputs[0].counts.samples],['The indices are in range.',muted]]],
 ['Compare against both original exports',verify+bad,[
  ['exit '+fail.exit_code+'    '+d.code,warn],[d.path],['expected    '+d.expected,good],['actual      '+d.actual,warn]]],
 ['Verify the corrected candidate',verify+'fixtures/candidate-correct.json',[
  ['exit '+ok.exit_code+'    '+ok.status,good],['source files   '+ok.inputs.length],['All four samples verified.',good]]]
]
function text(x,y,t,c='#f1fafc',size=24){
  return '<text x="'+x+'" y="'+y+'" fill="'+c+'" font-family="Menlo,monospace" font-size="'+size+'">'+t.replaceAll('&','&amp;').replaceAll('<','&lt;')+'</text>'
}
async function make(){
  const frames=[], delay=[]
  for(const [i,[title,cmd,rows]] of scenes.entries()){
    const lines=('$ otelprof '+cmd).replace(' --candidate ','\n    --candidate ').split('\n')
    for(const n of [0,1,rows.length]){
      const svg='<svg xmlns="http://www.w3.org/2000/svg" width="1120" height="520"><rect width="1120" height="520" fill="#10272e"/><rect width="1120" height="70" fill="#193941"/>'+
        text(44,45,'otelprof  /  OTLP PROFILES',good,22)+text(975,45,'0'+(i+1)+' / 04',muted,21)+
        text(44,133,title,'white',32)+lines.map((l,j)=>text(44,202+34*j,l,'#a2ceff',23)).join('')+
        rows.slice(0,n).map(([t,c],j)=>text(44,300+39*j,t,c,23)).join('')+
        '<rect y="510" width="'+(280*(i+1))+'" height="10" fill="'+good+'"/></svg>'
      frames.push(await sharp(Buffer.from(svg)).removeAlpha().raw().toBuffer())
      delay.push(n===0?950:n===1?650:i===2?4500:2600)
    }
  }
  const file='docs/assets/demo.gif'
  await sharp(Buffer.concat(frames),{raw:{width,height:height*frames.length,channels:3,pageHeight:height}})
    .gif({delay,loop:0,colours:128}).toFile(file)
  const meta=await sharp(file,{animated:true}).metadata()
  if(meta.pages!==frames.length || meta.pageHeight!==height) throw Error('Invalid animation')
  console.log(meta.pages,fs.statSync(file).size)
}
make().catch(err=>{console.error(err);process.exitCode=1})
