const $ = s => document.querySelector(s)
const modes = {
  verify: ['合并核验','两个索引都合法，合并后指向的内容还一样吗？切换候选文件，对比同一批源数据的两种结果。','源文件固定为 a.pb 和 b.pb，各有两条样本。可替换候选文件。',{'candidate-stale-resource.json':'错绑候选 · 属性键被替换','candidate-correct.json':'正确候选 · 原始合并结果'}],
  inspect: ['采样检查','从真实 Go 运行时采样中展开第一条调用栈，查看样本数量和函数名。','示例由 Go runtime/pprof 采集并转换为 OTLP。自定义文件也应使用 OTLP 导出格式。',{'cpu.pb':'CPU · Go 运行时','heap.pb':'Heap · Go 堆内存'}],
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
      else {
        const d=v.diagnostics.find(x=>x.severity==='error') || v.diagnostics[0]
        if(d) {
          if(d.expected!==undefined || d.actual!==undefined) {
            const row=add(output,'div','','pair')
            const show=x=>typeof x==='string'?x:JSON.stringify(x)??'—'
            add(add(row,'div','源数据'),'code',show(d.expected))
            add(add(row,'div','候选数据','bad'),'code',show(d.actual))
          }
          add(output,'p',d.message)
          add(output,'div',d.path,'path')
        }
      }
    } else if(mode==='inspect') {
      title.textContent='结构校验通过'
      const frames=r.sample?.[0]?.sample?.stack?.locations?.flatMap(l=>l.lines?.map(x=>x.function?.name || '匿名函数') || []) || []
      add(output,'strong',frames.length?'首条调用栈 · 从叶帧开始':'首个分组没有可展示的符号栈')
      const list=add(output,'ol','')
      frames.slice(0,10).forEach(f=>add(list,'li',f))
      if(frames.length>10) add(output,'p','其余栈帧见 JSON 报告。')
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
}
function run() {
  worker?.terminate()
  clearTimeout(timeout)
  if(url) URL.revokeObjectURL(url)
  const file=input.files[0], name=preset.value
  output.replaceChildren()
  $('details').hidden=true
  $('details').open=false
  $('#caption').textContent=mode.toUpperCase()+' / '+(file?.name || name)
  $('#headline').textContent='正在本地计算…'
  if(file && (!file.size || file.size>2097152 || !/\.(pb|protobuf|json)$/i.test(file.name))) return render({error:'请选择非空的 PB 或 JSON 文件，最大 2 MiB。'})
  worker=new Worker('worker.js')
  worker.onmessage=e=>render(e.data.result,e.data.json)
  worker.onerror=()=>render({error:'引擎加载失败，请刷新页面重试。'})
  timeout=setTimeout(()=>render({error:'处理超时，请改用 Native CLI。'}),15000)
  worker.postMessage({mode,name,file})
}
function selectMode(next) {
  mode=next
  const [label,intro,note,choices]=modes[mode]
  for(const b of document.querySelectorAll('[data-mode]')) b.setAttribute('aria-pressed',b.dataset.mode===mode)
  $('#intro').textContent=intro
  $('#note').textContent=note
  $('#run').textContent='运行'+label+' →'
  $('#uploadLabel').textContent=mode==='verify'?'或选择本地候选文件':'或选择本地文件'
  preset.replaceChildren(...Object.entries(choices).map(([value,text])=>new Option(text,value)))
  input.value=''
  run()
}
for(const b of document.querySelectorAll('[data-mode]')) b.onclick=()=>selectMode(b.dataset.mode)
preset.onfocus=()=>{if(input.files.length){input.value='';run()}}
preset.onchange=()=>{input.value='';run()}
input.onchange=run
$('#run').onclick=run
selectMode('verify')
