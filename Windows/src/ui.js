import icons from '../.generated/icons.js'

export const $ = selector=>document.querySelector(selector)
export const esc = (value='')=>String(value??'').replace(/[&<>"']/g, ch=>({
  '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'
})[ch])
export const icon = (id,n=18)=>`<svg aria-hidden="true" width="${n}" height="${n}" viewBox="0 0 24 24" stroke="currentColor" fill="none" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round">${icons[id]||''}</svg>`
export function button(action,label,v='',cls='',hint=''){
  return `<button type="button" class="${cls}" data-action="${action}" data-v="${esc(v)}" ${hint?'title="'+esc(hint)+'"':''}>${label}</button>`
}
export const chip = (action,v,label,active)=>button(action,esc(label),v,'chip'+(active?' active':''))
export const section = (title,actions='')=>`<div class="row section"><h2>${title}</h2><div class="space"></div>${actions}</div>`
export const score = n=>n>0?`<span class="score">${icon('star',14)}${(+n).toFixed(1)}</span>`:''
export const votes = n=>n?(n<10000?n:(n/10000).toFixed(1)+' 万')+' 人评分':''
export const genres = card=>(card.tags||[]).filter(x=>!['漫画改','小说改','原创','声控','游戏改'].includes(x))
export const info = card=>[card.year,...genres(card).slice(0,2)].filter(Boolean).join(' · ')||card.subtitle||card.note||''
export function art(src,wide=false,lazy=true){
  if (!/^https:\/\//i.test(src)) return ''
  const sized=/^https:\/\/[\w.-]+\.hdslb\.com\/[^?@]+$/i.test(src)
  return `<img class="art" alt="" draggable="false" ${lazy?'loading="lazy"':''} decoding="async" src="${esc(src)}${sized?(wide?'@1440w.webp':'@440w.webp'):''}" ${sized?'data-original="'+esc(src)+'"':''}>`
}
export const photo = card=>`<div class="photo">${icon('clapperboard',32)}${art(card.cover)}</div>`
export function hint(symbol,title,detail='',actions=''){
  return `<div class="hint">${symbol?`<i>${icon(symbol,28)}</i>`:'<div class="spinner"></div>'}<strong>${esc(title)}</strong>${detail?`<span>${esc(detail)}</span>`:''}${actions}</div>`
}
export const loading = text=>hint('',text)
export const retry = message=>hint('cloud-off','暂时无法加载',message,button('retry',icon('refresh-cw',15)+'重试','','pill'))
export const options = (items,current)=>items.map(([v,label])=>`<option value="${esc(v)}" ${v===current?'selected':''}>${esc(label)}</option>`).join('')
export const errorText = err=>String(err?.message||err).replace(/^Error invoking remote method .*?: (?:Error: )?/,'')
let notice
export function toast(msg){
  const el=$('#toast')
  clearTimeout(notice)
  el.textContent=msg
  el.hidden=false
  notice=setTimeout(()=>el.hidden=true,2900)
}
document.addEventListener('error',event=>{
  const img=event.target
  if (!img.classList?.contains('art')) return
  if (img.dataset.original){
    img.src=img.dataset.original
    delete img.dataset.original
  } else img.remove()
},true)
