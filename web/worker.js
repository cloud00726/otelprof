importScripts('fixtures.js', 'engine.js')

function read(file, fallback) {
  if (!file) return {data:fixtures[fallback], json:fallback.endsWith('.json')}
  if (!file.size || file.size>2097152 || !/\.(pb|protobuf|json)$/i.test(file.name))
    throw Error('请选择非空的 PB 或 JSON 文件，单个文件最大 2 MiB。')
  const bytes=new Uint8Array(new FileReaderSync().readAsArrayBuffer(file))
  let raw=''
  for(let i=0;i<bytes.length;i+=16384) raw+=String.fromCharCode(...bytes.subarray(i,i+16384))
  return {data:btoa(raw),json:/\.json$/i.test(file.name)}
}
const pack=x=>x ? (x.json?'json:':'')+x.data : ''
function invoke(mode,x,a,b) {
  return JSON.parse(otelprofRun(mode,x.data,pack(a),pack(b),x.json))
}
function decode(x,label) {
  const r=invoke('document',x)
  if(!r.document) throw Error(label+'：'+(r.error||r.validation?.diagnostics?.[0]?.message||'文件无效'))
  return r.document
}

// One unit per sample record, independent of measurement units. OTLP stores leaf first.
function flame(doc) {
  const d=doc.dictionary||{}, tree=[{name:'全部样本',parent:-1,count:0}]
  const edges=new Map(), stacks=new Map()
  let visits=0
  for(const r of doc.resourceProfiles||[]) for(const s of r.scopeProfiles||[])
    for(const p of s.profiles||[]) for(const sample of p.samples||[]) {
      const id=sample.stackIndex||0
      stacks.set(id,(stacks.get(id)||0)+1)
    }
  for(const [id,count] of stacks) {
    const frames=[]
    for(const i of d.stackTable?.[id]?.locationIndices||[]) {
      const loc=d.locationTable?.[i]
      if(!loc?.lines?.length) frames.push(loc?.address?'地址 '+loc.address:'未知位置')
      for(const l of loc?.lines||[]) {
        const fn=d.functionTable?.[l.functionIndex]
        frames.push(d.stringTable?.[fn?.nameStrindex]||d.stringTable?.[fn?.systemNameStrindex]||'匿名函数')
      }
      if(frames.length>4096) throw Error('调用栈过深，请使用 CLI 检查。')
    }
    if(!frames.length) frames.push('无调用栈')
    let parent=0
    tree[0].count+=count
    for(const name of frames.reverse()) {
      if(++visits>250000 || tree.length>25000 || name.length>4096) throw Error('火焰图超出浏览器预算，请使用较小的采样。')
      const key=parent+':'+name
      if(!edges.has(key)) {
        edges.set(key,tree.length)
        tree.push({name,parent,count:0})
      }
      parent=edges.get(key)
      tree[parent].count+=count
    }
  }
  return tree
}

// Only report a concrete key chain when both diagnostic paths resolve to the stated values.
function trace(doc,path,value) {
  const m=/\.resource_profiles\[(\d+)\]\.resource\.attributes\[(\d+)\]\.key$/.exec(path)
  if(!m) return
  const resource=doc.resourceProfiles?.[+m[1]]
  const index=resource?.resource?.attributes?.[+m[2]]?.keyStrindex
  if(index==null || doc.dictionary?.stringTable?.[index]!==value) return
  let samples=0
  for(const s of resource.scopeProfiles||[]) for(const p of s.profiles||[]) samples+=p.samples?.length||0
  return {index,samples}
}
function analyze(d,sources,target) {
  const m=/^(?:input|before)\[(\d+)\]/.exec(d.source)
  const left=m && sources[+m[1]]
  const a=left && trace(left,d.source,d.expected), b=trace(target,d.candidate,d.actual)
  if(a && b) {
    const matches=[]
    target.dictionary.stringTable.forEach((v,i)=>{if(v===d.expected) matches.push(i)})
    return {category:'资源属性键引用不一致',sourceIndex:a.index,candidateIndex:b.index,
      matchingIndices:matches.slice(0,8),matchCount:matches.length,resourceSamples:b.samples,
      suggestion:matches.length===1?'检查字符串表重映射及属性写入步骤。候选表中有一个同名条目。':
        matches.length?'同名条目不唯一，需核对合并记录。':'候选表缺少预期键，需检查字典构建过程。'}
  }
  const path=d.path||''
  const category=/stack|location|function/.test(path)?'调用栈差异':
    /attributes/.test(path)?'属性差异':/values|timestamps/.test(path)?'采样值或时间差异':
    /sample/.test(path)?'样本差异':'分组或记录差异'
  return {category,suggestion:'请按字段路径对照源记录。现有证据无法唯一确定产生差异的步骤。'}
}
onmessage=({data:{mode,name,file,first,second}})=>{
  try {
    const x=read(file,name)
    const a=read(first,mode==='diff'?'candidate-correct.json':'a.pb')
    const b=read(second,'b.pb')
    const sources=mode==='verify'?[decode(a,'源 A'),decode(b,'源 B')]:
      mode==='diff'?[decode(a,'变更前')]:[]
    const result=invoke(mode,x,a,b)
    if(result.validation?.valid) {
      if(mode==='inspect') result.flame=flame(decode(x,'采样'))
      const verdict=result.diff||result.verification
      if(sources.length && verdict) {
        const errors=verdict.diagnostics.filter(d=>d.severity==='error').slice(0,10)
        if(errors.length) {
          const target=decode(x,'候选')
          result.findings=errors.map(d=>({diagnostic:d,...analyze(d,sources,target)}))
        }
      }
    }
    postMessage({result,json:x.json})
  } catch(e) { postMessage({result:{error:String(e)}}) }
}
