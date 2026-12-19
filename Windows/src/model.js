export const defaults = {autoNext:true, autoHD:true, autoDanmu:true, skipAds:true, theme:'system', disabled:[], customSites:[]}
export const shelves = ['想看','在看','看过','搁置','弃番']
export const filters = {region:1,genre:-1,year:-1,sort:3,minScore:0,free:false,finished:-1}
export const sorts = [[3,'追番最多'],[4,'评分最高'],[0,'最近更新'],[5,'最新开播'],[2,'播放最多']]
export const styles = [[-1,'全部'],[10018,'奇幻'],[10016,'热血'],[10029,'恋爱'],[10022,'日常'],[10025,'治愈'],[10021,'搞笑'],[10026,'校园'],[10020,'战斗'],[10023,'科幻'],[10032,'冒险'],[10040,'音乐'],[10041,'推理'],[10038,'运动'],[10044,'催泪'],[10024,'萌系'],[10045,'美食'],[10017,'穿越'],[10043,'智斗'],[10039,'励志'],[10033,'历史'],[10035,'机战'],[10031,'魔法'],[10048,'职场'],[10046,'偶像']]
export const key = card=>card.special || (card.sid?'ss'+card.sid:'title:'+card.title.normalize('NFKC').toLowerCase().replace(/\s+/g,''))
export function fill(card,extra){
  const result = {...extra}
  for(const [k,value] of Object.entries(card)) {
    if(value!=null && value!=='' && (!Array.isArray(value)||value.length)) result[k]=value
  }
  return result
}
function toCard(s){
  const local=/^(file|link):/.test(s.id)
  return {title:s.title,sid:s.sid,relatedSeasons:s.relatedSeasons,cover:s.image,year:s.year,tags:s.tags,summary:s.summary,score:s.score,votes:s.votes,
    note:s.episodes.length>1?s.episodes.length+' 集':s.remarks,special:local||s.category==='公开视频'?s.id:undefined}
}
function film(s){
  return s.episodes.length<=3 && s.episodes.every(ep=>ep.number==null) &&
    (/电影|动画片/.test(s.category)||s.episodes.some(e=>/^HD/.test(e.name)))
}
export function groupSources(rows){
  const groups = []
  for(const src of rows){
    if (!src.episodes?.length) continue
    const card=toCard(src)
    const match=groups.find(g=>{
      const other=g.sources[0]
      if((other.key||other.title)!==(src.key||src.title)) return false
      if(card.sid&&g.card.sid&&card.sid!==g.card.sid) return false
      if(+card.year>1900 && +g.card.year>1900 && Math.abs(card.year-g.card.year)>1) return false
      if(card.special||g.card.special) return card.special===g.card.special
      return !(film(other)&&src.episodes.length>3 || film(src)&&other.episodes.length>3)
    })
    if(match){
      match.sources.push(src)
      match.card=src.sid?fill(card,match.card):fill(match.card,card)
    } else groups.push({card,sources:[src]})
  }
  const seen=new Set()
  for(const group of groups){
    if(seen.has(key(group.card))) group.card.special=key(group.card)+':'+group.sources[0].id
    seen.add(key(group.card))
  }
  return groups
}
export function catalogue(sources){
  const lengths=new Set(sources.filter(s=>s.episodes.every((ep,i)=>ep.number===i+1)).map(s=>s.episodes.length))
  let index=0, best=-1
  sources.forEach((source,i)=>{
    const eps=source.episodes
    const first=eps[0]?.number
    if(/第[二三四五六七八九十]+季/.test(source.key||source.title) && eps.length>=3 && lengths.has(eps.length) &&
       first>=6 && first>eps.length && eps.every((ep,j)=>ep.number===j+first)) eps.forEach((ep,j)=>ep.number=j+1)
    const numbers=new Set(eps.map(ep=>ep.number).filter(n=>n>0))
    let n=0
    while(numbers.has(n+1)) n++
    const weight=n*1000000+numbers.size*2+Number(!!source.sid)
    if(weight>best){index=i;best=weight}
  })
  return index
}
export function classifyInput(input){
  const raw=input.trim()
  if(!raw) return {}
  // Never send a pasted Windows path or file URL to remote providers.
  if(/^["']?(?:[a-z]:[\\/]|\\\\|file:)/i.test(raw)) return {error:'请按 Ctrl + O 打开本地视频，或直接拖入视频文件'}
  if(raw.includes('://')){
    let url
    try{url=new URL(raw)}catch{return {error:'请输入有效的视频地址'}}
    if(url.username||url.password||!/^https?:$/.test(url.protocol)) return {error:'请输入有效的视频地址'}
    if(url.protocol==='https:' && /\.(m3u8|mp4|mov|m4v|webm)$/i.test(url.pathname)){
      let name=url.pathname.split('/').pop()
      try{name=decodeURIComponent(name)}catch{}
      return {direct:{name,url:url.href}}
    }
    if(!/(^|\.)bilibili\.com$/i.test(url.hostname)) return {error:'支持哔哩哔哩页面或 HTTPS 视频直链'}
    return {query:url.origin+url.pathname}
  }
  return {query:raw.slice(0,180)}
}
export function filesToSource(files){
  const first=files[0]
  const local=first.url.startsWith('file:')
  const title=files.length===1?first.name.replace(/\.[^.]+$/,''):first.folder||'本地播放列表'
  const id=files.length>1?'file:list:'+JSON.stringify(files.map(f=>f.url)):(local?'file:':'link:')+first.url
  return {id,title,provider:local?'本地视频':'网络直链',image:'',category:'视频',remarks:files.length+' 个视频',
    episodes:files.map(({name,url},i)=>({id:url,name:files.length>1?'P'+(i+1)+' '+name:title,url,locked:false,number:i+1}))}
}
