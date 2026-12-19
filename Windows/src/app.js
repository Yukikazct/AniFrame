import {$,esc,icon,button,toast,errorText} from './ui.js'
import {defaults,filters,fill,key,groupSources,catalogue,classifyInput,filesToSource} from './model.js'
import {indexSources,isLocal} from './player-core.mjs'
import {render,sidebar,homeFilter} from './views.js'
import {openPlayer} from './player.js'
import {showReview} from './review.js'
import {acceptDays,watchWeek} from './airing.js'
import {lookupVoices,preferredEpisode} from './media.mjs'
import {preloadQuality} from './player-stream.js'

const api=window.api, modal=$('#modal'), page=$('#page'), main=$('main'), term=$('#term')
const overlays=[$('#drop'),$('#toast')]
const queries=$('#queries'), root=$('#player'), darkMode=matchMedia('(prefers-color-scheme: dark)')
const ctx=await api.init()
const lib=ctx.lib={entries:{},history:[],searches:[],preferences:{},...ctx.library}
const settings=lib.settings={...defaults,...lib.settings}
let p={name:'home'}, cards=[], stack=[], player, stopWeek, preload
const history=card=>lib.history.find(h=>key(h.card)===key(card))
const entry=card=>lib.entries[key(card)]
const fail=err=>toast(errorText(err))
function save(){
  api.save(lib).catch(()=>toast('保存失败，请检查可用磁盘空间或文件权限'))
}
function theme(){
  const dark=settings.theme==='dark'||(settings.theme==='system'&&darkMode.matches)
  document.documentElement.dataset.theme=dark?'dark':'light'
  api.titleBar(dark,!root.hidden).catch(fail)
}
darkMode.addEventListener('change',theme)
function draw(){
  const y=main.scrollTop
  $('#side').innerHTML=sidebar(p,lib.history[0])
  $('#back').disabled=!stack.length&&p.name==='home'
  const result=render(p,ctx)
  cards=result.cards
  stopWeek?.()
  page.innerHTML=result.html
  stopWeek=p.name==='week'?watchWeek(page,p,()=>fetchPage(),draw):null
  main.scrollTop=y
}
function navigate(next,replace=false){
  if(player) closePlayer()
  stopPreload()
  queries.hidden=true
  if(!replace){
    if(next.name==='home') stack=[]
    else if(p.name!==next.name||next.name==='detail'){
      stack.push({...p,scroll:main.scrollTop,replay:false,busy:false,token:null,lookup:null})
      if(stack.length>10) stack.shift()
    }
  }
  p=next
  term.value=p.query||''
  main.scrollTop=0
  if(p.name==='index') p.filter={...filters,...p.filter}
  if(!p.loaded && (p.name==='home'&&p.tab || ['index','week','search','detail'].includes(p.name))) fetchPage()
  else {
    draw()
    if(p.name==='detail'&&p.sources?.length) startPreload()
  }
  main.scrollTop=p.scroll||0
}
function back(){
  if(!queries.hidden){queries.hidden=true;return}
  if(player) return closePlayer()
  navigate(stack.pop()||{name:'home'},true)
}
function stopPreload(){
  preload?.abort()
  preload=null
}
function startPreload(){
  stopPreload()
  if(!p.auto||p.busy||player||p.sources?.length<2||!p.sources?.[p.si])return
  const route=p
  const preferred=preferredEpisode(p.sources,p.si,history(p.card),true,p.match)||{si:p.si,ei:0}
  preload=new AbortController()
  const {signal}=preload
  p.measuring=true
  const update=()=>{
    if(p!==route||signal.aborted||player)return
    for(const label of page.querySelectorAll('.source small')){
      const i=Number(label.parentElement.dataset.v)
      label.textContent=i<0?(p.measuring?'正在后台检测…':'同季复用检测结果'):
        (p.heights[i]?'约 '+p.heights[i]+'P · ':'')+label.dataset.caption
    }
  }
  update()
  preloadQuality(p.sources,preferred,key(p.card),signal,({si},check)=>{
    if(signal.aborted||p!==route)return
    p.heights[si]=check?.height
    update()
  }).catch(()=>{}).finally(()=>{
    if(!signal.aborted&&p===route){p.measuring=false;update()}
  })
}
async function getVoices(){
  const target=p
  if(target.voices)return target.voices
  target.lookup??=lookupVoices(target,settings,ctx.sites,api.search)
  const request=target.lookup
  try{
    const list=await request
    if(target!==p || target.lookup!==request)return []
    return target.voices=list
  }finally{
    if(target.lookup===request)target.lookup=null
  }
}
async function voiceDialog(){
  const route=p
  modal.innerHTML=`<div class="row"><h2>配音版本</h2><div class="space"></div>${button('cancel',icon('x'),'','icon-btn','关闭')}</div>
    <div class="versions">正在匹配相同季度…</div>`
  const versions=modal.querySelector('.versions')
  modal.showModal()
  try{
    const list=await getVoices()
    if(route!==p||!versions.isConnected)return
    versions.innerHTML=list.length<2?'未找到其他配音版本':list.map((item,i)=>
      button('voice',`<b>${esc(item.label)}</b><span class="truncate">${esc(item.title)}</span><div class="space"></div>${item.active?icon('check',16):''}`,i,'row'+(item.active?' active':''))).join('')
  }catch{versions.textContent='配音版本查询失败，请稍后重试'}
}
function switchVoice(i){
  const next=p.voices?.[i]
  if(modal.open)modal.close()
  if(!next||next.active)return
  const best=catalogue(next.sources)
  if(player&&!player.switchVoice(next,best))return
  stopPreload()
  p.groups=p.voices
  p.voices=null
  p.lookup=null
  p.provider=''
  p.card=next.card
  p.errors=[]
  setupDetail(next.sources)
  choose(-1)
  draw()
  startPreload()
}
function choose(i){
  p.auto=i===-1
  p.si=p.auto?p.best:i
  const record=history(p.card)
  p.chunk=Math.max(0,Math.floor((record?p.match.match(p.si,record.episode):0)/60))
}
function setupDetail(sources){
  p.sources=sources
  p.heights=[]
  p.measuring=false
  if(!sources.length) return
  p.best=catalogue(sources)
  p.match=indexSources(sources)
  const pref=lib.preferences[key(p.card)]||history(p.card)?.source
  let i=sources.findIndex(s=>s.provider===p.provider||s.id===pref)
  if(i===-1) i=Math.max(0,sources.findIndex(s=>s.episodes.some(ep=>!ep.locked)))
  choose(settings.autoHD&&!p.provider&&!isLocal(sources[0])?-1:i)
}
async function fetchPage(more=false){
  if(p.name==='week'&&p.busy&&p.token)return
  const target=p,token=Symbol()
  Object.assign(p,{busy:true,token,loaded:false,error:'',errors:[]})
  const stale=()=>target!==p||target.token!==token
  if(!more) p.items=[]
  if(p.name==='detail'){
    stopPreload()
    Object.assign(p,{sources:[],voices:null,lookup:null,groups:[],measuring:false})
  }
  if(p.name==='search'){p.groups=[];p.source=''}
  draw()
  try{
    if(p.name==='detail'||p.name==='search'){
      const result=p.name==='search'?await api.search(p.query,settings):await api.details(p.card,settings)
      if(stale()) return
      p.errors=result.errors
      const groups=groupSources(result.sources)
      if(p.name==='search') p.groups=groups
      else {
        p.groups=groups
        const match=groups.find(g=>p.card.sid&&g.card.sid===p.card.sid)||groups[0]
        if(match){
          const previous=p.card
          p.card=fill(match.card,previous)
          if(previous.special) p.card.special=previous.special
          if(key(p.card)!==key(previous)) p.card.special=key(previous)
          setupDetail(match.sources)
        }
      }
    }else if(p.name==='week'){
      const days=await api.week()
      if(stale()) return
      acceptDays(p,days)
    }else if(p.name==='index'||p.name==='home'){
      const number=more?p.number+1:1
      const data=await api.catalog(p.name==='index'?p.filter:{...filters,...homeFilter(p.tab)},number)
      if(stale()) return
      p.number=number
      p.more=data.more
      p.items=p.items.concat(data.cards)
    }
  }catch(err){
    if(stale()) return
    p.error=errorText(err)
  }
  if(stale()) return
  p.busy=false
  p.loaded=true
  draw()
  if(p.replay&&p.sources?.length){p.replay=false;play()}
  else if(p.name==='detail') startPreload()
}
function openDetail({card,sources,record},replay=false){
  const local=record?.local||entry(card)?.local||history(card)?.local
  if(local) sources=[local]
  const provider=p.name==='search'?p.source:''
  if(!sources?.length && /^(file|link):/.test(card.special)) return toast('找不到原视频，请重新打开文件')
  const groups=p.name==='search'?p.groups:[]
  navigate({name:'detail',card,provider,replay,groups,loaded:!!sources?.length})
  if(sources?.length){
    setupDetail(sources)
    draw()
    if(replay){p.replay=false;play()}
    else startPreload()
  }
}
function openFiles(files){
  if(!files.length) return
  const source=filesToSource(files)
  const {card}=groupSources([source])[0]
  openDetail({card,sources:[source],record:{local:source}},true)
}
function search(input){
  queries.hidden=true
  const {error,query,direct}=classifyInput(input)
  if(error) return toast(error)
  if(direct){term.value='';return openFiles([direct])}
  if(!query) return term.focus()
  term.blur()
  lib.searches=[query,...lib.searches.filter(x=>x!==query)].slice(0,16)
  save()
  navigate({name:'search',query,source:''})
}
function put(card,fields){
  const id=key(card),e={...entry(card),card,...fields,date:Date.now()}
  if(!e.status&&!e.review?.score&&!e.review?.note) delete lib.entries[id]
  else{
    const local=p.name==='detail'&&key(p.card)===id&&p.sources?.[0]&&isLocal(p.sources[0])?p.sources[0]:history(card)?.local
    if(local) e.local=local
    lib.entries[id]=e
  }
  save()
  draw()
}
function review(card,track=false){
  showReview(card,entry(card),fields=>{put(card,fields);toast('记录已保存')},track)
}
function closePlayer(){
  stopPreload()
  p.measuring=false
  document.body.append(...overlays)
  player?.destroy()
  player=null
  root.hidden=true
  $('#shell').inert=false
  theme()
  draw()
}
function play(index){
  const {card,sources,auto,match}=p
  let si=p.si
  const prev=history(card)
  if(index===undefined){
    const preferred=preferredEpisode(sources,si,prev,auto,match)
    if(!preferred)return toast('当前线路没有上次观看的集数，请换源或重新选集')
    si=preferred.si
    index=preferred.ei
  }
  const ep=sources[si].episodes[index]
  if(!ep) return
  if(ep.locked&&(!auto||!match.candidates(ep).length)) return api.openExternal(ep.url).catch(fail)
  const resume=prev&&match.match(si,prev.episode)===index&&(!prev.duration||prev.position/prev.duration<.98)?prev.position:0
  root.hidden=false
  $('#shell').inert=true
  theme()
  player=openPlayer(root,{
    card,sources,sourceIndex:si,episodeIndex:index,auto,resume,settings,
    onClose:closePlayer,onRate:()=>review(p.card),onTrack:()=>review(p.card,true),
    getVoices,onVoice:switchVoice,
    onSource:(si,automatic)=>{
      choose(automatic?-1:si)
      if(!automatic&&!isLocal(p.sources[si])){
        lib.preferences[key(p.card)]=p.sources[si].id
        save()
      }
    },
    onMeasure:({si},check)=>{p.heights[si]=check?.height},
    onAutoNext:value=>{settings.autoNext=value;save()},
    onProgress:({card,sources,sourceIndex,episodeIndex,position,duration})=>{
      const source=sources[sourceIndex], episode=source.episodes[episodeIndex]
      const item={card,source:source.id,provider:source.provider,index:episodeIndex,episode,position,duration,date:Date.now()}
      if(isLocal(source)) item.local=source
      lib.history=[item,...lib.history.filter(h=>key(h.card)!==key(card))].slice(0,250)
      save()
    }
  })
}
function popup(){
  queries.innerHTML=`<div class="row"><b>最近搜索</b><div class="space"></div>${button('clear-search','清空','','text-btn')}</div>`+
    (lib.searches.length?lib.searches.slice(0,9).map((v,i)=>button('query',icon('clock',15)+'<span class="truncate">'+esc(v)+'</span>',i,'query')).join(''):'<small>还没有搜索记录</small>')
  queries.hidden=false
}
function confirmClear(){
  modal.innerHTML=`<h2>清空播放历史？</h2><p class="tip">清空后无法继续上次的播放进度。追番和评分会保留。</p>
    <div class="row"><div class="space"></div>${button('cancel','取消','','pill')}${button('confirm-clear','清空历史','','pill primary')}</div>`
  modal.showModal()
}
function addSite(){
  modal.innerHTML=`<h2>添加片源</h2><p class="tip">支持公开的 MacCMS HTTPS JSON 接口。</p>
    <form id="new-site"><input name="siteName" required maxlength="10" placeholder="来源名称" autocomplete="off">
    <input name="url" required type="url" maxlength="4096" placeholder="https://…/api.php/provide/vod/" autocomplete="off">
    <span class="pink" id="site-error"></span>
    <div class="row"><div class="space"></div>${button('cancel','取消','','pill')}<button class="pill primary">添加</button></div></form>`
  modal.showModal()
  $('#new-site').onsubmit=async event=>{
    event.preventDefault()
    const data=new FormData(event.target)
    const name=data.get('siteName').trim(),url=data.get('url').trim()
    const warn=text=>$('#site-error').textContent=text
    if(settings.customSites.length>=20) return warn('最多可添加 20 个自定义片源')
    if(!name||[...ctx.sites,...settings.customSites].some(s=>s.name===name||s.url===url)) return warn('请输入不重复的名称和接口')
    if(!await api.validAPI(url)) return warn('请填写有效的公网 HTTPS 接口')
    settings.customSites.push({name,url,id:crypto.randomUUID()})
    invalidateResults()
    save()
    modal.close()
    draw()
  }
}
function invalidateResults(){
  for(const route of stack){
    if(route.name==='search' || (route.name==='detail'&&!/^(file|link):/.test(route.card.special))) route.loaded=false
  }
}
function setFilter(changes){
  p.filter={...p.filter,...changes}
  fetchPage()
}
function actions(action,v){
  const item=cards[+v],c=item?.card
  switch(action){
    case 'go':return navigate({name:v})
    case 'back':return back()
    case 'files':return api.chooseFiles().then(openFiles).catch(fail)
    case 'open':return openDetail(item,!!item.record)
    case 'resume':return openDetail(lib.history[0],true)
    case 'slide':p.hero=+v;break
    case 'tab':p.tab=+v;p.token=null;p.busy=false;p.loaded=true;if(p.tab) return fetchPage();break
    case 'all':return navigate({name:'index',filter:homeFilter(p.tab||0)})
    case 'rank':return navigate({name:'index',filter:{sort:4}})
    case 'follow':{
      const status=entry(c)?.status?'':'想看'
      put(c,{status})
      return toast(status?'已加入「想看」':'已从追番移除')
    }
    case 'rate':return review(c)
    case 'track':return review(c,true)
    case 'forget':lib.history=lib.history.filter(h=>key(h.card)!==key(c));save();break
    case 'clear':return confirmClear()
    case 'confirm-clear':lib.history=[];modal.close();save();break
    case 'cancel':return modal.close()
    case 'expand':p.expand=!p.expand;break
    case 'filter':{const [k,value]=v.split('=');return setFilter({[k]:Number(value)})}
    case 'reset':return setFilter(filters)
    case 'more':return fetchPage(true)
    case 'day':p.day=+v;break
    case 'personal':p.value=v;break
    case 'provider':p.source=v;break
    case 'retry':return fetchPage()
    case 'recent':return queries.hidden?popup():queries.hidden=true
    case 'query':return search(lib.searches[+v])
    case 'clear-search':lib.searches=[];save();return popup()
    case 'summary':p.full=!p.full;break
    case 'original':return api.openExternal('https://www.bilibili.com/bangumi/play/ss'+p.card.sid).catch(fail)
    case 'voices':return voiceDialog()
    case 'voice':return switchVoice(+v)
    case 'source':
      choose(+v)
      lib.preferences[key(p.card)]=p.auto?'':p.sources[p.si].id
      save()
      if(p.auto)startPreload()
      else{stopPreload();p.measuring=false}
      break
    case 'play':return play()
    case 'episode':return play(+v)
    case 'data':return api.openData().then(err=>{if(err)toast(err)})
    case 'add-site':return addSite()
    case 'delete-site':
      settings.customSites=settings.customSites.filter(s=>s.id!==v)
      invalidateResults()
      settings.disabled=settings.disabled.filter(id=>id!==v)
      save();break
    default:return
  }
  draw()
}
document.addEventListener('click',e=>{
  if(!e.target.closest('#search')) queries.hidden=true
  const el=e.target.closest('[data-action]')
  if(el) actions(el.dataset.action,el.dataset.v)
})
document.addEventListener('contextmenu',event=>{
  const tile=event.target.closest('.card,.rank,.hero')
  if(tile){event.preventDefault();review(cards[+tile.dataset.v].card)}
})
page.addEventListener('change',event=>{
  const el=event.target,v=el.value
  switch(el.id){
    case 'year':return setFilter({year:+v})
    case 'free':return setFilter({free:el.checked})
    case 'chunk':p.chunk=+v;return draw()
    case 'sort-reviews':p.recent=v==='date';return draw()
    case 'theme':settings.theme=v;theme();return save()
  }
  if(el.dataset.pref) settings[el.dataset.pref]=el.checked
  else if(el.dataset.site){
    const id=el.dataset.site
    settings.disabled=settings.disabled.filter(x=>x!==id)
    if(!el.checked) settings.disabled.push(id)
  }else return
  if(el.dataset.site||el.dataset.pref==='autoHD') invalidateResults()
  save()
})
document.addEventListener('keydown',e=>{
  if(modal.open) return
  const k=e.key.toLowerCase()
  if(e.ctrlKey&&['f','o',','].includes(k)){
    e.preventDefault()
    if(k==='o') return actions('files')
    if(player) closePlayer()
    if(k===',') return navigate({name:'settings'})
    term.focus();term.select()
    return
  }
  if(player) return
  if(k==='escape'||e.altKey&&k==='arrowleft'){
    e.preventDefault()
    back()
  }else if(k==='enter'&&e.target.id==='jump'){
    const i=p.sources[p.si].episodes.findIndex(ep=>ep.number===Number(e.target.value))
    if(i<0)return toast('此线路没有该集')
    p.chunk=Math.floor(i/60)
    draw()
    page.querySelector('[data-action="episode"][data-v="'+i+'"]')?.focus()
  }
})
document.addEventListener('dragover',e=>{
  e.preventDefault()
  if(e.dataTransfer.types.includes('Files')){
    $('#drop').textContent=player?'松开以导入字幕、弹幕或播放视频':'松开以播放本地视频'
    $('#drop').hidden=false
  }
})
document.addEventListener('dragleave',e=>{if(!e.relatedTarget)$('#drop').hidden=true})
document.addEventListener('drop',async e=>{
  e.preventDefault()
  $('#drop').hidden=true
  if(modal.open)return
  const files=[...e.dataTransfer.files]
  if(files.length===1&&/\.(srt|vtt|ass|ssa)$/i.test(files[0].name)) return player?player.importSubtitle(files[0]):toast('请先播放视频，再拖入字幕文件')
  if(files.length===1&&/\.(xml|json)$/i.test(files[0].name)) return player?player.importDanmu(files[0]):toast('请先播放视频，再拖入弹幕文件')
  const videos=await api.dropFiles(files)
  if(videos.length)openFiles(videos)
  else toast('请选择 MP4、MOV、M4V、WebM 或其他受支持的视频')
})
document.addEventListener('fullscreenchange',()=>{
  const container=document.fullscreenElement||document.body
  container.append(...overlays)
})
window.addEventListener('af-toast',e=>toast(e.detail))
window.addEventListener('beforeunload',()=>player?.destroy())
window.addEventListener('unhandledrejection',e=>fail(e.reason))
$('#search').onsubmit=e=>{e.preventDefault();search(term.value)}
$('#back').innerHTML=icon('chevron-left',20)
$('#find').innerHTML=icon('search',17)
$('#recent').innerHTML=icon('chevron-down',15)
$('#local').innerHTML=icon('folder-open',17)+'本地视频'
$('#favorites').innerHTML=icon('heart',16)+'我的追番'
api.onOpen(openFiles)
theme()
draw()
if(ctx.warning) toast(ctx.warning)
openFiles(ctx.files)
