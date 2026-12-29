const $ = s => document.querySelector(s)
const modes = {
  diff: ['语义对比','按展开后的语义比较两份文件，字典编号变化本身不计为差异。','默认将正确合并结果与下方示例比较。可分别上传变更前、后的文件。',{'candidate-stale-resource.json':'变更后 · 属性键错绑','candidate-correct.json':'变更后 · 未改变','orphan.json':'变更后 · 仅新增孤立项'}],
  verify: ['合并核验','两个索引都合法，合并后指向的内容还一样吗？切换候选文件，对比同一批源数据的两种结果。','可分别替换两份源文件和候选文件。未选择的输入沿用示例。',{'candidate-stale-resource.json':'错绑候选 · 属性键被替换','candidate-correct.json':'正确候选 · 原始合并结果'}],
  inspect: ['采样检查','从真实 Go 采样中探索调用路径。按函数名搜索，点击色块聚焦，悬停查看占比。','示例由 Go runtime/pprof 采集并转换为 OTLP。自定义文件也应使用 OTLP 导出格式。',{'cpu.pb':'CPU · Go 运行时','heap.pb':'Heap · Go 堆内存'}],
  compact: ['字典压缩','删除不可达的字典项，重新编码并回读核验。只有核验通过才提供下载。','示例在正确候选的字符串表末尾追加了一个未使用的符号。',{'orphan.json':'含孤立字符串 · ProtoJSON','candidate-correct.json':'无孤立项 · ProtoJSON','cpu.pb':'CPU · Protobuf'}]
}
let mode, worker, timeout, url
const input=$('#file'), preset=$('#preset'), output=$('#result')
function add(parent,tag,text,cls='') {
  const e=document.createElement(tag)
  e.className=cls
  e.textContent=text
  parent.append(e)
  return e
}
function render(r,json) {
  clearTimeout(timeout)
  worker?.terminate()
  worker=null
  const title=$('#headline')
  if (r.error || !r.validation?.valid) {
    title.textContent='无法处理文件'
    add(output,'p',r.error || r.validation?.diagnostics?.[0]?.message || '请检查输入格式')
  } else {
    const s=r.statistics, v=r.verification
    const bar=add(output,'div','','stat')
    for (const [label,n] of Object.entries({'资源':s.resources,'作用域':s.scopes,'Profiles':s.profiles,'样本':s.samples})) {
      add(add(bar,'span',label),'b',n)
    }
    if(mode==='verify') {
      title.textContent=v.valid?'结构与语义均通过':'结构通过，语义不一致'
      if(v.valid) add(output,'p','候选文件保留了两份输入的分组、调用栈、属性和样本。')
      else findings(r)
    } else if(mode==='diff') {
      const d=r.diff
      title.textContent=!d.complete?'比较未完成':d.equal?'语义一致':'检测到语义差异'
      if(d.complete) {
        const counts=add(output,'div','','stat')
        for(const [key,value] of Object.entries({'新增':d.added,'移除':d.removed,'修改':d.changed}))
          add(add(counts,'span',key),'b',value)
        add(output,'p','上方为变更后文件规模。差异按记录计数，同一条记录的多处变化只计一次。')
      }
      if(!d.complete || !d.equal) findings(r)
    } else if(mode==='inspect') {
      title.textContent='采样火焰图'
      drawFlame(r.flame)
    } else {
      title.textContent=v.valid?'回读核验通过':'压缩后核验失败'
      add(output,'p','删除 '+Object.values(r.removed).reduce((a,b)=>a+b,0)+' 项。按同一编码格式比较，节省 '+(r.before-r.after)+' 字节。')
      const row=add(output,'div','','pair')
      add(add(row,'div','压缩前'),'code',r.before+' B')
      add(add(row,'div','压缩后'),'code',r.after+' B')
      if(v.valid && r.download) {
        const bytes=Uint8Array.from(atob(r.download),c=>c.charCodeAt(0))
        url=URL.createObjectURL(new Blob([bytes]))
        const link=add(output,'a','下载压缩文件 ↓')
        link.href=url
        link.download='compact.'+(json?'json':'pb')
        delete r.download
      }
    }
  }
  $('pre').textContent=JSON.stringify(r,null,2)
  $('details').hidden=false
  if(!url) {
    url=URL.createObjectURL(new Blob([$('pre').textContent],{type:'application/json'}))
    const save=add(output,'a','下载 JSON 报告 ↓')
    save.href=url
    save.download=mode+'-report.json'
  }
}
function run() {
  worker?.terminate()
  worker=null
  clearTimeout(timeout)
  if(url) URL.revokeObjectURL(url)
  url=null
  const file=input.files[0], name=preset.value
  output.replaceChildren()
  $('details').hidden=true
  $('details').open=false
  $('#caption').textContent=mode.toUpperCase()+' / '+(file?.name || name)
  $('#headline').textContent='正在本地计算…'
  if(file && (!file.size || file.size>2097152 || !/\.(pb|protobuf|json)$/i.test(file.name))) return render({error:'请选择非空的 PB 或 JSON 文件，最大 2 MiB。'})
  worker=new Worker('worker.js')
  const active=worker
  worker.onmessage=e=>active===worker && render(e.data.result,e.data.json)
  worker.onerror=()=>active===worker && render({error:'引擎加载失败，请刷新页面重试。'})
  timeout=setTimeout(()=>render({error:'处理超时，请改用 Native CLI。'}),15000)
  worker.postMessage({mode,name,file,first:$('#first').files[0],second:$('#second').files[0]})
}
function selectMode(next) {
  mode=next
  const [label,intro,note,choices]=modes[mode]
  for(const b of document.querySelectorAll('[data-mode]')) b.setAttribute('aria-pressed',b.dataset.mode===mode)
  $('#intro').textContent=intro
  $('#note').textContent=note
  $('#run').textContent='运行'+label+' →'
  $('#sources').hidden=!['verify','diff'].includes(mode)
  $('#secondBox').hidden=mode!=='verify'
  $('#firstLabel').textContent=mode==='diff'?'变更前 · 默认正确候选':'源 A · 默认 a.pb'
  $('#first').value=$('#second').value=''
  $('#uploadLabel').textContent=mode==='diff'?'变更后 · 默认使用示例':mode==='verify'?'或选择本地候选文件':'或选择本地文件'
  preset.replaceChildren(...Object.entries(choices).map(([value,text])=>new Option(text,value)))
  input.value=''
  run()
}
for(const b of document.querySelectorAll('[data-mode]')) b.onclick=()=>selectMode(b.dataset.mode)
$('#reset').onclick=()=>selectMode(mode)
$('#first').onchange=$('#second').onchange=run
preset.onchange=()=>{input.value='';run()}
input.onchange=run
$('#run').onclick=run
selectMode('verify')

function findings(r) {
  if(!r.findings?.length) return add(output,'p','没有可展示的差异明细，请检查完整报告。')
  add(output,'strong','根因分析 · 最多展示前 10 条错误')
  for(const f of r.findings) {
    const d=f.diagnostic
    const box=add(output,'section','','finding')
    add(box,'b',f.category)
    add(box,'p',d.message)
    const row=add(box,'div','','pair')
    function side(label,index,val,cls) {
      const cell=add(row,'div',label,cls)
      if(index!==undefined) add(cell,'small','stringTable['+index+']')
      const text=typeof val==='string'?val:JSON.stringify(val)??'—'
      add(cell,'code',text.length>200?text.slice(0,200)+'…':text)
    }
    side(mode==='diff'?'变更前':'源数据',f.sourceIndex,d.expected,'')
    side(mode==='diff'?'变更后':'候选数据',f.candidateIndex,d.actual,'bad')
    add(box,'div',[d.source,d.candidate||d.path].filter(Boolean).join('\n→ '),'path')
    if(f.matchCount!==undefined) {
      add(box,'p','该候选资源包含 '+f.resourceSamples+' 条样本。预期键在候选字符串表中的索引：'+
        (f.matchingIndices.join(', ')||'未找到')+(f.matchCount>8?' …':''))
    }
    add(box,'p','排查建议 · '+f.suggestion)
  }
}

function drawFlame(tree) {
  if(!tree?.[0]?.count) return add(output,'p','没有样本可绘制。')
  const children=tree.map(()=>[])
  tree.forEach((n,i)=>{if(i) children[n.parent].push(i)})
  const controls=add(output,'div','','tools')
  const search=add(controls,'input','')
  search.type='search'
  search.placeholder='搜索函数名'
  search.setAttribute('aria-label',search.placeholder)
  const up=add(controls,'button','上一级')
  const reset=add(controls,'button','全图')
  const tip=add(output,'div','','tip')
  const viewport=add(output,'div','','viewport')
  const graph=add(viewport,'div','','flame')
  const note=add(output,'p','')
  let focus=0
  const describe=n=>n.name+' · '+n.count+' 条 · 占全部 '+(100*n.count/tree[0].count).toFixed(1)+'%'
  function paint(id) {
    focus=id
    up.disabled=reset.disabled=!id
    graph.replaceChildren()
    const query=search.value.trim().toLowerCase()
    let depth=0,hits=0,shown=0
    const stack=[[id,0,100,0]]
    while(stack.length && shown<3000) {
      const [i,x,w,level]=stack.pop(), n=tree[i]
      depth=Math.max(level,depth)
      const hit=query && n.name.toLowerCase().includes(query)
      if(hit) hits++
      const btn=add(graph,'button',n.name,hit?'hit':'')
      btn.title=describe(n)
      btn.setAttribute('aria-label',btn.title)
      const hue=(n.name.charCodeAt(0)*7+n.name.length*13+level*17)%52
      Object.assign(btn.style,{left:x+'%',bottom:level*26+'px',width:w+'%',
        background:hit?'#064e48':'hsl('+hue+' 88% 74%)',opacity:query&&!hit?0.48:1})
      btn.onclick=()=>paint(i)
      btn.onmouseenter=btn.onfocus=()=>{tip.textContent=btn.title}
      btn.onmouseleave=btn.onblur=()=>{tip.textContent=describe(tree[focus])}
      let start=x
      for(const child of children[i]) {
        const width=w*tree[child].count/n.count
        stack.push([child,start,width,level+1])
        start+=width
      }
      shown++
    }
    graph.style.height=(depth+1)*26+'px'
    viewport.scrollTop=viewport.scrollHeight
    tip.textContent=describe(tree[id])
    note.textContent=(query?'当前图匹配 '+hits+' 个节点。':'')+'底部为根，宽度表示样本记录数，同一路径按函数名合并。'+
      (stack.length?'仅显示前 3,000 个节点，请聚焦分支查看。':'')
  }
  search.oninput=()=>paint(focus)
  up.onclick=()=>paint(tree[focus].parent)
  reset.onclick=()=>paint(0)
  paint(0)
}
