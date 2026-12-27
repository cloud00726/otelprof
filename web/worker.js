importScripts('fixtures.js', 'engine.js')
onmessage = ({data:{mode,name,file}}) => {
  try {
    let data = fixtures[name]
    if (file) {
      const bytes = new Uint8Array(new FileReaderSync().readAsArrayBuffer(file))
      let raw = ''
      for (let i=0;i<bytes.length;i+=16384) raw += String.fromCharCode(...bytes.subarray(i,i+16384))
      data = btoa(raw)
    }
    const json = /\.json$/i.test(file ? file.name : name)
    const result = JSON.parse(otelprofRun(mode,data,fixtures['a.pb'],fixtures['b.pb'],json))
    postMessage({result,json})
  } catch(e) { postMessage({result:{error:String(e)}}) }
}
