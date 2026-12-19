import test from 'node:test'
import assert from 'node:assert/strict'
import {parseWeek} from '../src/airing-calendar.cjs'
import {status, nextRelease, countdown, acceptDays} from '../src/airing-clock.mjs'
import providers from '../src/providers.cjs'

const start = 1797609600
const now = (start + 3600) * 1000
const first = {
  season_id:1, episode_id:10, title:'测试动画', pub_ts:start+7200, pub_time:'02:00',
  pub_index:'即将更新 第3话', published:0, cover:'http://example.org/1.jpg'
}
const rows = [first, first,
  {season_id:2,title:'延期',pub_ts:start+4200,delay:1},
  {season_id:3,title:'已更新',pub_ts:start+4800,published:1},
  {season_id:4,title:'待确认',pub_ts:start+1800},
  {season_id:5,title:'未知',pub_ts:0},
  {season_id:6,title:'错误单位',pub_ts:start*1000},
  {season_id:7,title:'时间待定',pub_ts:start,pub_time:'待定'},
  {title:'缺失番剧 ID'}
]
const tomorrow = {...first,episode_id:11,pub_ts:start+86400+7262}
const data = [{date_ts:start+86400,episodes:[tomorrow]},{date_ts:start,episodes:rows}]
const normalize = value => value?.replace(/^http:/,'https:') || ''
const shanghai = parseWeek(data,normalize,now,'Asia/Shanghai')

test('local calendar groups, sorts and deduplicates episodes, retaining unknown times',()=>{
  assert.equal(shanghai.length,2)
  const [day,second]=shanghai
  assert.deepEqual([day.date,day.weekday,day.today,second.today],['12-19',6,true,false])
  assert.deepEqual(day.items.map(e=>status(e,now)),['待确认','延期','已更新','预计更新','时间待定','时间待定','时间待定'])
  assert.deepEqual(day.items.slice(-3).map(e=>e.time),['','',''])
  assert.equal(day.items[3].card.cover,'https://example.org/1.jpg')
  assert.equal(day.items[3].note,'第3话')
  const extra = {...first,episode_id:12}
  const [double]=parseWeek([{date_ts:start,episodes:[first,extra]}],normalize,now,'Asia/Shanghai')
  assert.equal(double.items.length,2)
  assert.throws(()=>parseWeek([{date_ts:start*1000,episodes:[]}],normalize,now,'UTC'),/放送/)
  assert.throws(()=>parseWeek(null,normalize,now,'UTC'),/放送/)
})
test('next airing excludes delays and published episodes, counting down to pending confirmation',()=>{
  const item=nextRelease(shanghai,now)
  assert.equal(item.time,'02:00')
  assert.equal(countdown(item,now),'01:00:00')
  assert.equal(countdown(item,item.date-100),'00:00:01')
  assert.equal(countdown(item,item.date),'')
  assert.equal(status(item,item.date),'待确认')
  assert.equal(countdown(nextRelease(shanghai,item.date),item.date),'1 天 00:01:02')
  assert.equal(nextRelease(shanghai,Infinity),undefined)
})
test('UTC reassigns timed episodes and retains empty local days',()=>{
  const utc=parseWeek(data,normalize,now,'UTC')
  assert.equal(utc[0].date,'12-18')
  assert.equal(utc[0].today,true)
  assert.equal(nextRelease(utc,now).time,'18:00')
  assert.equal(utc.at(-1).items.length,0)
})
test('refresh follows today, but preserves an explicitly chosen date when still available',()=>{
  const route={}
  acceptDays(route,shanghai)
  assert.equal(route.day,0)
  const shifted=shanghai.map(d=>({...d,today:!d.today}))
  acceptDays(route,shifted)
  assert.equal(route.day,1)
  route.day=0
  acceptDays(route,[{id:'past'},...shifted])
  assert.equal(route.day,1)
  acceptDays(route,[shifted[1]])
  assert.equal(route.day,0)
})
test('official season links are retained for matching voice editions',async t=>{
  providers.setFetch(async ()=>new Response(JSON.stringify({code:0,result:{
    season_id:64,title:'旅途',episodes:[{id:10,title:'1',status:2,cid:12}],
    seasons:[{season_id:64},{season_id:77},{season_id:0},null]
  }})))
  t.after(()=>providers.setFetch())
  const {sources}=await providers.search('ss64',{disabled:[]})
  assert.deepEqual(sources[0].relatedSeasons,[64,77])
})
