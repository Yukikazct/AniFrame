import {esc,icon,button as btn,chip,section,score,votes,genres,info,art,photo,hint,loading,retry,options} from './ui.js'
import {key,shelves,sorts,styles} from './model.js'
import {renderWeek} from './airing.js'
import {canDub,voiceVersion} from './media.mjs'
import {clock, isLocal} from './player-core.mjs'

export const pages={
  home:['发现','house'],index:['番剧索引','layout-grid'],week:['每周放送','calendar-days'],
  collection:['我的追番','heart'],ratings:['我的评分','star'],history:['播放历史','history'],settings:['偏好设置','settings']
}
const refresh=btn('retry',icon('refresh-cw',16),'','icon-btn','刷新')
const tabs=['精选','最近更新','免费专区','国创']
const priority=[41410,26801,43164,3398,21542,34430,36198,1660,1699,39462,2572,1173]
export const homeFilter=i=>[{}, {sort:0},{free:true},{region:4}][i]
export function sidebar(route,record){
  const nav=id=>btn('go',icon(pages[id][1],18)+pages[id][0],id,'nav'+(route.name===id?' active':''))
  return `<div class="brand"><img src="../.generated/Mark.png" alt="">AniFrame</div>
    ${nav('home')}${nav('index')}${nav('week')}
    <small>我的</small>${nav('collection')}${nav('ratings')}${nav('history')}
    <div class="space"></div>
    ${record?btn('resume',`<div class="mini">${art(record.card.wide||record.card.cover)}${icon('circle-play',25)}</div>
      <b class="truncate">${esc(record.card.title)}</b><span>继续观看 · ${clock(record.position)}</span>`,'','resume'):''}
    ${nav('settings')}`
}
export function render(p,ctx){
  const {featured,lib,sites,version}=ctx
  const entry=c=>lib.entries[key(c)]
  const history=c=>lib.history.find(h=>key(h.card)===key(c))
  const cards=[]
  const ref=(card,extra={})=>cards.push({card,...extra})-1
  const grid=(items,extras=()=>({}))=>`<div class="grid">${items.map((card,i)=>{
    const data=extras(card,i)
    const n=ref(card,data)
    const over=data.record
    const badge=data.badge||''
    let action=''
    if(over) action=btn('forget',icon('x',14),n,'corner','移除记录')
    else if(p.name==='ratings') action=btn('rate',icon('square-pen',14),n,'corner','修改评分')
    const text=data.text||info(card)
    return `<div class="tile">${btn('open',`<div class="poster">
      ${photo(card)}
      ${badge?`<small class="badge">${esc(badge)}</small>`:''}
      <div class="ribbon">${score(card.score)}<span class="truncate">${esc(card.note)}</span></div>
      ${over?.duration>0?`<progress max="${over.duration}" value="${over.position}"></progress>`:''}
      <i class="hover-play">${icon('play',21)}</i>
      </div><b class="truncate">${esc(card.title)}</b><span class="truncate caption" title="${esc(text)}">${esc(text)}</span>`,n,'card',card.title)}
      ${action}</div>`
  }).join('')}</div>`
  function home(){
    const i=p.hero||0,card=featured[i],n=ref(card)
    const followed=entry(card)?.status
    const picks=featured.slice(0,5)
    const ranked=[...featured].sort((a,b)=>b.score-a.score||b.votes-a.votes).slice(0,4)
    const hot=[...featured].sort((a,b)=>(priority.indexOf(a.sid)+1||100)-(priority.indexOf(b.sid)+1||100))
    const tab=p.tab||0
    return `<div class="spotlight"><div class="hero theme${i}" data-action="open" data-v="${n}">
      ${art(card.wide,true,false)}
      <div class="hero-copy"><span class="eyebrow">${icon('sparkles',14)}编辑精选</span>
        <div class="space"></div>
        <h1>${esc(card.title)}</h1>
        <div class="row meta">${score(card.score)}${esc(card.note)}<i></i>${esc(genres(card).slice(0,3).join('　'))}</div>
        <div class="subtitle">${esc(card.subtitle)}</div>
        <div class="space"></div>
        <div class="row">${btn('open',icon('play',15)+'选集播放',n,'pill primary')}
        ${btn('follow',icon(followed?'check':'plus',16)+(followed?'已追番':'追番'),n,'pill glass')}</div>
      </div>
      <div class="dots">${picks.map((x,j)=>btn('slide','<i></i>',j,j===i?'active':'',x.title)).join('')}</div>
      ${btn('slide',icon('chevron-right'),(i+1)%picks.length,'hero-next','下一部')}
    </div>
    <section class="chart">
      ${btn('rank',icon('trophy',19)+'精选高分榜<div class="space"></div>'+icon('chevron-right',16),'','chart-title')}
      ${ranked.map((r,j)=>btn('open',`<em>${j+1}</em>${photo(r)}<div class="chart-name"><b class="truncate">${esc(r.title)}</b><span>${votes(r.votes)}</span></div><strong>${r.score.toFixed(1)}</strong>`,ref(r),'rank')).join('')}
    </section></div>
    <div class="row section hot"><h2>${icon('flame',22)}热门番剧</h2>
    ${tabs.map((v,j)=>chip('tab',j,v,j===tab)).join('')}<div class="space"></div>
    ${btn('all','全部番剧'+icon('chevron-right',15),'','text-btn')}</div>
    ${!tab?grid(hot):p.busy?loading('正在更新番剧…'):p.error?retry(p.error):grid(p.items||[])}`
  }
  function index(){
    const f=p.filter
    const choices=(kind,items)=>items.map(([v,label])=>chip('filter',kind+'='+v,label,f[kind]===v)).join('')
    const y=new Date().getFullYear()
    const years=Array.from({length:y-1969},(_,i)=>[y-i,String(y-i)])
    return section('番剧索引',choices('region',[[1,'番剧'],[4,'国创']]))+
      `<div class="filters">
      <div><b>题材</b><div>${choices('genre',styles.slice(0,p.expand?undefined:9))}</div>
      ${btn('expand',(p.expand?'收起':'更多')+icon('chevron-down',14),'','text-btn')}</div>
      <div><b>年份</b><div>${choices('year',[[-1,'全部'],...years.slice(0,6)])}
      <select id="year">${options([[-1,'更早'],...years.slice(6)],f.year)}</select></div></div>
      <div><b>评分</b><div>${choices('minScore',[0,9.8,9.5,9,8,7].map(v=>[v,v?v.toFixed(1)+'+':'全部']))}</div></div>
      <div><b>状态</b><div>${choices('finished',[[-1,'全部'],[0,'连载中'],[1,'已完结']])}
      <label><input type="checkbox" id="free" ${f.free?'checked':''}>仅看 B 站免费</label></div>${btn('reset','重置筛选','','text-btn pink')}</div></div>
      <div class="row section">${choices('sort',sorts)}<div class="space"></div><small>数据来自哔哩哔哩</small></div>
      ${grid(p.items||[])}
      ${p.busy?loading('正在加载番剧…'):p.error?retry(p.error):p.more?`<div class="center">${btn('more',icon('chevron-down',15)+(p.items?.length?'加载更多':'继续查找符合条件的番剧'),'','pill')}</div>`:!p.items?.length?hint('list-filter','没有符合条件的番剧'):''}`
  }
  function week(){return renderWeek(p,grid,ref)}
  function errors(){
    return p.errors?.length?`<details class="network-errors"><summary>${p.errors.length} 个片源暂不可用</summary>${p.errors.map(esc).join('<br>')}</details>`:''
  }
  function search(){
    const groups=p.groups||[]
    const providers=[...new Set(groups.flatMap(g=>g.sources.map(s=>s.provider)))]
    const visible=groups.filter(g=>!p.source||g.sources.some(s=>s.provider===p.source))
    return section('搜索「'+esc(p.query.slice(0,26))+'」','<small>'+visible.length+' 部番剧</small>'+refresh)+
      `<div class="row choices">${['',...providers].map(v=>chip('provider',v,v||'全部来源',v===p.source)).join('')}
      <div class="space"></div>${btn('go',icon('sliders-horizontal',16),'settings','icon-btn','管理片源')}</div>`+
      (p.busy?loading('正在搜索各个来源…'):p.error?retry(p.error):visible.length?grid(visible.map(g=>g.card),(_,i)=>({sources:visible[i].sources,badge:visible[i].sources.length+' 个来源'})):hint('search','没有找到相关番剧','试试更短的番名或其他译名，也可在偏好设置中管理片源。'))+errors()
  }
  function personal(){
    const kind=p.name
    if(kind==='history'){
      const h=lib.history
      return section('播放历史',h.length?btn('clear',icon('trash-2',15)+'清空历史','','text-btn'):'')+
        (h.length?grid(h.map(x=>x.card),(_,i)=>({badge:h[i].provider,text:'第 '+(h[i].episode.number||h[i].index+1)+' 集 · '+clock(h[i].position),record:h[i]})):
          hint('history','暂无播放记录','看过的视频会出现在这里，点击海报就能继续播放。'))
    }
    const ratings=kind==='ratings'
    const filtered=Object.values(lib.entries).filter(e=>ratings?
      e.review?.score>0&&e.review.score>=Number(p.value||0):e.status&&(!p.value||p.value===e.status))
    filtered.sort((a,b)=>(ratings&&!p.recent?b.review.score-a.review.score:0)||b.date-a.date)
    return section(pages[kind][0],ratings?`<select id="sort-reviews">${options([['score','评分最高'],['date','最近记录']],p.recent?'date':'score')}</select>`:'')+
      `<div class="row choices">${['',...(ratings?['9','8','7','6']:shelves)].map(item=>chip('personal',item,item?(ratings?item+' 分以上':item):'全部',item===(p.value||''))).join('')}
      <div class="space"></div><small>${filtered.length} 部</small></div>`+
      (filtered.length?grid(filtered.map(e=>e.card),(_,i)=>({badge:ratings?'我评 '+filtered[i].review.score.toFixed(1):filtered[i].status,text:ratings?filtered[i].review.note:''})):
        hint(pages[kind][1],ratings?'这里还没有评分':'这个分类还没有番剧','可在番剧详情页评分或选择追番状态。',btn('go','去发现','home','pill')))
  }
  function detail(){
    const c=p.card,n=ref(c)
    const e=entry(c),h=history(c),src=p.sources?.[p.si]
    const auto=p.auto,local=src&&isLocal(src)
    const voices=canDub(src)?btn('voices',icon('audio-lines',16)+(p.voices?.length>1?'配音 · '+esc(voiceVersion(c).label):'配音版本'),'','text-btn pink'):''
    const top=`<section class="detail">
      ${photo(c)}
      <div class="description">
        <div class="row"><h1>${esc(c.title)}</h1><div class="space"></div>
        ${c.score?`<div class="rating">${score(c.score)}<small>B 站 ${votes(c.votes)}</small></div>`:''}</div>
        <div class="caption">${[c.year,c.note,...(c.tags||[])].filter(Boolean).map(esc).join('　·　')}</div>
        ${c.summary?btn('summary',esc(c.summary.trim().replace(/\n+/g,'\n')),'','summary'+(p.full?' full':''),'展开或收起简介'):''}
        <div class="space"></div>
        <div class="row">${src?btn('play',icon('play',15)+(h?'续播 · 第 '+(h.episode.number||h.index+1)+' 集':'立即播放'),'','pill primary'):''}
        ${btn('track',icon(e?.status?'check':'plus',16)+(e?.status||'追番'),n,'pill')}
        ${btn('rate',icon('star',16)+(e?.review?.score?'我的 '+e.review.score.toFixed(1):'评分'),n,'pill')}
        ${c.sid?btn('original','原站'+icon('arrow-up-right',14),'','text-btn'):''}</div>
      </div></section>`+section('播放来源',local?'':voices+refresh)
    if(!src) return top+(p.busy?loading('正在查找可用线路…'):p.error?retry(p.error):hint('monitor-play','暂未匹配到此版本','可换个关键词搜索，或在偏好设置里管理来源。',btn('go','管理片源','settings','pill')))+errors()
    function line(id,title,caption,on){
      const quality=p.heights?.[id]
      const hint=quality?'约 '+quality+'P · ':''
      const note=id<0&&p.measuring?'正在后台检测…':caption
      return btn('source','<b>'+esc(title)+'</b><small data-caption="'+esc(caption)+'">'+hint+esc(note)+'</small>',id,'source'+(on?' active':''))
    }
    const episodes=src.episodes,total=episodes.length,offset=p.chunk*60
    const last=h?p.match.match(p.si,h.episode):-1
    const jump=total<=60?'':`<input type="number" placeholder="跳到集数" id="jump"><select id="chunk">${options(Array.from({length:Math.ceil(total/60)},(_,i)=>[i,i*60+1+' – '+Math.min(total,(i+1)*60)]),p.chunk)}</select>`
    return top+`<div class="sources">${local?'':line(-1,'自动 · 最高画质','同季复用检测结果',auto)}
      ${p.sources.map((s,i)=>line(i,s.provider,s.remarks||s.episodes.length+' 集',!auto&&p.si===i)).join('')}</div>`+
      errors()+section('选集 <small>'+total+' 集</small>',jump)+
      `<div class="episodes ${local?'local-list':''}">${episodes.slice(offset,offset+60).map((ep,j)=>{
        const locked=ep.locked&&(!auto||!p.match.candidates(ep).length)
        return btn('episode',(locked?icon('lock-keyhole',13):'')+'<span class="truncate">'+esc(ep.name.split(' · ')[0])+'</span>',offset+j,'episode'+(last===offset+j?' active':''),ep.name)
      }).join('')}</div>`
  }
  const body=({home,index,week,detail,search,settings:()=>settings(lib.settings,sites,version)})[p.name]||personal
  return {html:body(),cards}
}

function settings(s,sites,version){
  const toggle=(id,label,text,on,site=false,custom=false)=>`<div class="preference"><div><b>${esc(label)}</b><small>${esc(text)}</small></div>
    ${custom?btn('delete-site',icon('trash-2',15),id,'icon-btn','删除片源'):''}
    <input type="checkbox" class="switch" aria-label="${esc(label)}" data-${site?'site':'pref'}="${esc(id)}" ${on?'checked':''}></div>`
  return section('偏好设置','<small>AniFrame '+esc(version)+'　·　Windows x64</small>')+
    `<div class="prefs">
      <div class="preference"><b>外观</b><div class="space"></div><select id="theme">${options([['system','跟随系统'],['light','浅色'],['dark','深色']],s.theme)}</select></div>
      ${toggle('autoHD','优先最高画质','打开详情时在后台检测线路，同季复用 12 小时。检测会额外消耗流量。',s.autoHD)}
      ${toggle('skipAds','仅跳过明确标注的广告','仅处理带明确时间范围的 HLS 广告标记。',s.skipAds)}
      ${toggle('autoNext','自动播放下一集','当前集播放结束后继续下一集。',s.autoNext)}
      ${toggle('autoDanmu','在线匹配弹幕','为网络番剧匹配哔哩哔哩弹幕。本地视频可手动匹配或导入。',s.autoDanmu)}
    </div>`+section('搜索来源',btn('add-site',icon('plus',16)+'添加来源','','text-btn pink'))+
    `<div class="prefs">${[...sites,...s.customSites].map((site,i)=>toggle(site.id,site.name,site.id==='bili'?'番剧与 BV 号搜索 · 游客公开画质':site.url,!s.disabled.includes(site.id),true,i>=sites.length)).join('')}</div>
    <p class="tip">搜索词会发给启用的片源。海报、索引、评分与放送表来自哔哩哔哩。请仅播放有权观看的内容，第三方片源的可用性与画质由相应站点决定。</p>
    <div class="row"><small>追番、评分、播放历史与导入的弹幕仅保存在此电脑。</small><div class="space"></div>${btn('data',icon('folder',16)+'打开数据目录','','text-btn')}</div>`
}
