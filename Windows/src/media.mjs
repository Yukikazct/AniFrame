import {titleKey} from './titles.mjs'
import {indexSources, isLocal} from './player-core.mjs'
import {groupSources, key} from './model.js'

const language = [
  [/((?:普通话|中文|国语|汉语)配音|普通话|国语|中配)版?$/, '普通话'],
  [/(粤语配音|粤语|粤配)版?$/, '粤语'],
  [/(日语配音|日语|日配)版?$/, '日语'],
  [/(英语配音|英语|英配)版?$/, '英语'],
  [/原声版?$/, '原声']
]
export function voiceVersion(card) {
  const title=card.title.trim(), bare=title.replace(/[】\]）)]+$/,'')
  for(const [pattern,label] of language) {
    const match=pattern.exec(bare)
    if(!match)continue
    const base=bare.slice(0,match.index).replace(/[\s【\[（(·-]+$/,'')
    if(base)return {base,label}
  }
  return {base:title,label:'原版'}
}

// A language suffix is not sufficient without a matching season and release.
export function isVoiceVersion(card,other) {
  const a=voiceVersion(card), b=voiceVersion(other)
  if(a.label===b.label || titleKey(a.base)!==titleKey(b.base))return false
  if(card.sid && other.relatedSeasons?.includes(card.sid) ||
     other.sid && card.relatedSeasons?.includes(other.sid))return true
  return !(+card.year>1900 && +other.year>1900 && Math.abs(card.year-other.year)>1)
}
export function canDub(source) {
  return !!source && !isLocal(source) && source.category!=='公开视频'
}
export function voiceChoices(card,sources,others=[]) {
  if(!canDub(sources[0]))return []
  const active={card,sources,label:voiceVersion(card).label,title:card.title,active:true}
  const result=[active], labels=new Set([active.label])
  for(const group of others) {
    if(!canDub(group.sources[0]) || key(card)===key(group.card) || !isVoiceVersion(card,group.card))continue
    const label=voiceVersion(group.card).label
    if(labels.has(label))continue
    labels.add(label)
    result.push({...group,label,title:group.card.title,active:false})
  }
  return result
}
export async function lookupVoices(detail,settings,sites,search) {
  const {card,sources}=detail
  const known=voiceChoices(card,sources,detail.groups)
  const query=voiceVersion(card).base
  if(known.length!==1 || !query || query.includes('://') || settings.disabled.includes('bili'))return known
  // Only query Bilibili, never pass a local file or direct URL to any site.
  const result=await search(query,{disabled:sites.filter(s=>s.id!=='bili').map(s=>s.id),customSites:[]})
  if(!result.sources.length && result.errors.length)throw Error('配音版本查询失败，请稍后重试')
  return voiceChoices(card,sources,groupSources(result.sources))
}

export function preferredEpisode(sources,si,record,auto,matcher=indexSources(sources)) {
  if(!record)return {si,ei:Math.max(0,sources[si].episodes.findIndex(ep=>ep.number===1))}
  let ei=matcher.match(si,record.episode)
  if(ei<0 && auto){
    const other=matcher.candidates(record.episode)[0]
    if(other)({si,ei}=other)
  }
  if(ei<0)return null
  if(record.duration>0 && record.position/record.duration>=.98){
    const next=matcher.next(si,ei,auto)
    if(next>=0) ei=next
  }
  return {si,ei}
}

// Unique vertical resolutions, using the highest advertised bitrate per height.
export function videoTiers(levels) {
  const tiers=new Map()
  levels.forEach((level,index)=>{
    if(!(level.width>0 && Number.isFinite(level.width) && level.height>=32 && level.height<32768))return
    const height=Math.round(level.height)
    const peak=Number.isFinite(level.bitrate) && level.bitrate>0 ? level.bitrate : 0
    const previous=tiers.get(height)
    if(!previous || peak>previous.peak)tiers.set(height,{height,index,peak})
  })
  return [...tiers.values()].sort((a,b)=>b.height-a.height)
}
export function setLimit(hls,height) {
  if(!hls)return null
  const choice=videoTiers(hls.levels).find(t=>t.height===height)
  hls.autoLevelCapping=choice?.index??-1
  return choice?.height??null
}
