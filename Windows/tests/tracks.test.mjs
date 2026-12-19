import test from 'node:test'
import assert from 'node:assert/strict'
import {maxBytes,parseSubtitle,readSubtitle} from '../src/subtitles.mjs'

test('SRT handles Windows text, overlapping lines, duplicate cues and out-of-order seeks',async()=>{
  const raw='1\n00:00:02,050 --> 00:00:03,000\n<i>第二行</i>\n\n'+
    '2\n00:00:01,000 --> 00:00:05,000\n早上好\nおはよう\n\n'+
    '3\n00:00:05,000 --> 00:00:06,200\nA &amp; B'
  const file=new File(['\ufeff'+raw.replaceAll('\n','\r\n')],'双语.SRT')
  const track=await readSubtitle(file)
  assert.equal(track.name,'双语.SRT')
  assert.equal(track.count,3)
  assert.equal(track.textAt(2.05),'早上好\nおはよう\n第二行')
  assert.equal(track.textAt(3),'早上好\nおはよう')
  assert.equal(track.textAt(5),'A & B')
  assert.equal(track.textAt(6.2),'')
  assert.equal(track.textAt(1),'早上好\nおはよう')
  assert.equal(track.textAt(-1),'')
  assert.equal(track.textAt(NaN),'')
  assert.equal(parseSubtitle(Buffer.from(raw+'\n\n'+raw),'repeat.srt').textAt(5),'A & B')
})

test('UTF-16 WebVTT comments, cue styling, IDs, long times and timestamps',()=>{
  const vtt='\ufeffWEBVTT\n\nNOTE 不应当作字幕\n00:01.000 --> 00:02.000\n忽略\n\n'+
    'cc-1\n00:01.020 --> 00:03.000 line:80% align:center\n<v A><c.yellow>Hi</c> &lt;3<00:01.500>!\n\n'+
    'cc-2\n01:00:00.001 --> 01:00:01.000\n完'
  for (const data of [Buffer.from(vtt,'utf16le'),Buffer.from(vtt,'utf16le').swap16()]) {
    const track=parseSubtitle(data,'en.vtt')
    assert.equal(track.count,2)
    assert.equal(track.textAt(1),'')
    assert.equal(track.textAt(1.02),'Hi <3!')
    assert.equal(track.textAt(3600.001),'完')
  }
})

test('ASS strips drawings, comments and styles while preserving commas and line breaks',()=>{
  const ass=String.raw`[Script Info]
[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Comment: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,备注
Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,{\p1}m 1 2 l 3 4{\p0}
Dialogue: 0,0:00:01.25,0:00:03.00,Default,,0,0,0,,{\an8\bord3}你好, 世界\NHello,\hworld`
  const track=parseSubtitle(Buffer.from(ass),'双语.ass')
  assert.equal(track.count,1)
  assert.equal(track.textAt(1.24),'')
  assert.equal(track.textAt(1.25),'你好, 世界\nHello, world')
})

test('GB18030 SSA supports alternate field order',()=>{
  const data=Buffer.concat([Buffer.from('[Events]\nFormat: End, Start, Text\nDialogue: 0:00:01.50,0:00:00.10,'),Buffer.from('d7d6c4bb','hex')])
  assert.equal(parseSubtitle(data,'简体.ssa').textAt(0.1),'字幕')
})

test('rejects malformed, empty and oversized subtitle files',async()=>{
  const invalid='00:00:03,000 --> 00:00:01,000\n反向时间\n\n00:90:01,000 --> 00:99:02,000\n非法分钟\n\n00:00:00,000 --> 00:00:01,000\n<b></b>'
  for (const data of [Buffer.alloc(0),Buffer.from(invalid),Buffer.alloc(maxBytes+1)]) {
    assert.throws(()=>parseSubtitle(data,'invalid.srt'))
  }
  await assert.rejects(readSubtitle(new File(['abc'],'image.png')))
  await assert.rejects(readSubtitle({name:'large.srt',size:maxBytes+1}),/8 MB/)
})
