import test from 'node:test'
import assert from 'node:assert/strict'
import { identifyEpisode, lowerBound, parseDanmu, schedule } from '../src/danmu-core.mjs'

test('danmu imports Bili, dandanplay, AcFun and DPlayer formats, sorted by seconds', () => {
  const result = parseDanmu(JSON.stringify({data: [
    {progress:4500, mode:5, content:'顶部'},
    {p:'2.5,1,16777215,123', m:'滚动'},
    {c:'3,123,5,25,123456789', m:'固定'},
    [40,2,2147483647,'id','底部'],
    {time:1, color:'#f81', text:'逆向', mode:6},
    {time:-1, text:'非法时间'},
    {time:10, text:'脚本', mode:7}
  ]}))
  assert.deepEqual(result.map(t => t.time), [1, 2.5, 3, 4.5, 40])
  assert.deepEqual(result.map(t => t.mode), [6, 1, 5, 5, 4])
  assert.deepEqual(result.map(t => t.color), [0xff8811, 0xffffff, 123, 0xffffff, 0xffffff])
  assert.equal(lowerBound(result, 2.5), 1)
  assert.equal(lowerBound(result, 4.75), 4)
  assert.equal(lowerBound(result, 41), 5)
})

test('danmu rejects DTD, empty and invalid timestamped comments', () => {
  for (const text of ['', '{}', '<!DOCTYPE x><i/>', '<!ENTITY x "foo">', '[{"time":"nan","text":"异常"}]', '[{"text":"空时间"}]']) {
    assert.throws(() => parseDanmu(text), /有效弹幕/)
  }
})

test('danmu identifies local files separately and shares a key across sources for the same episode', () => {
  const card = {title:'测试', sid:123}
  const a = identifyEpisode({card, source:{id:'web:a'}, episode:{id:'a1', number:1}, index:0})
  const b = identifyEpisode({card, source:{id:'bili:ss123'}, episode:{id:'b1', number:1}, index:0})
  assert.equal(a.key, b.key)
  const file = id => identifyEpisode({card, source:{id:'file:1'}, episode:{id, number:1}, index:0})
  assert.equal(file('a').local, true)
  assert.notEqual(file('a').key, file('b').key)
})

test('danmu lanes keep spacing on scroll and refuse conflicting directions', () => {
  const lanes = new Array(1)
  const add = (time, mode) => schedule(lanes, {time, mode, text:'测试'}, 700, 20, () => 40)
  assert.equal(add(0,1).dir, -1)
  assert.equal(add(0.5,1), null)
  assert.equal(add(1,1).row, 0)
  assert.equal(add(3,6), null)
  assert.equal(add(4,4), null)
  assert.equal(add(9,6).dir, 1)
  assert.equal(add(18,5).end, 22)
})
