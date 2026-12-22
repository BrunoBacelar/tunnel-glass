const lines = document.querySelector('#lines')
for (let i=0;i<56;i++){
 const path = document.createElementNS('http://www.w3.org/2000/svg','path')
 path.setAttribute('d',`M${-35+i*6} 830 C${250+i*4} 650 ${-180+i*8} ${190-i*3} 440 ${120-i*1.6} S${685+i*6} ${530+i*6} 950 ${430+i*6}`)
 path.setAttribute('stroke',`hsl(${17+i/3} 95% ${58+i/3}% / ${.15+.42*Math.sin(i*Math.PI/56)})`)
 lines.append(path)
}
const language = document.querySelector('#language')
language.addEventListener('change', () => location.assign(language.value))
window.addEventListener('pageshow', () => { language.value = language.querySelector('[selected]').value })
const labels = {
  en: ['Database', 'Internal API', 'connected', 'connected'],
  pt: ['Base de dados', 'API interna', 'ligado', 'ligados'],
  es: ['Base de datos', 'API interna', 'conectado', 'conectados']
}[document.documentElement.lang.slice(0, 2)]
const profiles=[[labels[0],'Local',15432],[labels[1],'Local',8080],['Proxy','SOCKS',1080]]
const buttons=profiles.map(([name,type,port],i)=>{
 const b=document.createElement('button')
 b.className='row'
 b.innerHTML=`<span><strong>${name}</strong><small>${type} · 127.0.0.1:${port}</small></span><i></i>`
 b.setAttribute('role','switch')
 b.setAttribute('aria-checked',i!==2)
 b.onclick=()=>{b.setAttribute('aria-checked',b.getAttribute('aria-checked')!=='true');refresh()}
 document.querySelector('#list').append(b)
 return b
})
function refresh(){
 const n=buttons.filter(b=>b.getAttribute('aria-checked')==='true').length
 document.querySelector('output').textContent=n+' '+labels[n===1?2:3]
 document.querySelector('#none').disabled=n===0
 document.querySelector('#all').disabled=n===buttons.length
}
for(const id of ['all','none']) document.querySelector('#'+id).onclick=()=>{buttons.forEach(b=>b.setAttribute('aria-checked',id==='all'));refresh()}
refresh()
