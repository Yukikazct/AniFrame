// Sidecar captions are plain text on the media clock. No embedded font,
// drawing instruction or HTML from a subtitle is handed to the renderer.
export const maxBytes = 8 * 1024 * 1024
const tooLarge = '字幕文件超过 8 MB 或包含过多字幕条目。'
const empty = '未找到有效字幕，请选择 SRT、VTT、ASS 或 SSA 文件。'
const utf8 = new TextEncoder()

function decode(bytes) {
  const encodings = bytes[0] === 0xff && bytes[1] === 0xfe ? ['utf-16le'] :
    bytes[0] === 0xfe && bytes[1] === 0xff ? ['utf-16be'] : ['utf-8', 'gb18030']
  for (const encoding of encodings) {
    try { return new TextDecoder(encoding,{fatal:true}).decode(bytes) } catch {}
  }
  throw Error('无法识别字幕编码，请另存为 UTF-8 后重试。')
}

// Match the SRT, WebVTT and ASS clocks in integer milliseconds so that an
// end and a start at the same time agree on the exact boundary.
function seconds(stamp) {
  const m = /^(?:(\d{1,3}):)?(\d{1,3}):(\d{1,3})[.,](\d{1,3})$/.exec(stamp.trim())
  if (!m || +m[2] >= 60 || +m[3] >= 60) return NaN
  return ((Number(m[1] || 0) * 3600 + Number(m[2]) * 60 + Number(m[3])) * 1000 +
    Number(m[4].padEnd(3, '0'))) / 1000
}

const entities = {lt:'<', gt:'>', nbsp:' ', quot:'"', apos:"'", '#39':"'", amp:'&'}
function plainText(raw) {
  let text = raw
  if (raw.includes('{')) {
    let drawing = false, start = 0
    text = ''
    for (const token of raw.matchAll(/\{[^{}]*\}/g)) {
      if (!drawing) text += raw.slice(start, token.index)
      for (const mode of token[0].matchAll(/\\p(\d+)/ig)) drawing = Number(mode[1]) > 0
      start = token.index + token[0].length
    }
    if (!drawing) text += raw.slice(start)
  }
  return text.replace(/\\[nN]/g,'\n').replace(/\\h/g,' ')
    .replace(/<br\s*\/?>/gi,'\n').replace(/<\/?[a-z0-9][^<>]*>/gi,'')
    .replace(/&(lt|gt|nbsp|quot|apos|#39|amp);/g,(_,name)=>entities[name]).trim()
}

function readDialogue(line, fields, append) {
  const separator = line.indexOf(':')
  if (separator < 0) return
  const type = line.slice(0,separator).toLowerCase()
  if (type === 'format') {
    const keys = line.slice(separator+1).toLowerCase().split(',').map(k=>k.trim())
    if (keys.at(-1) === 'text' && keys.includes('start') && keys.includes('end')) {
      fields.start = keys.indexOf('start')
      fields.end = keys.indexOf('end')
      fields.text = keys.length-1
    }
    return
  }
  if (type !== 'dialogue') return
  // Split only the declared fields. Remaining commas belong to the text.
  let offset = separator+1, start, end
  for (let i=0; i<fields.text; i++) {
    const comma = line.indexOf(',',offset)
    if (comma < 0) return
    if (i === fields.start) start = seconds(line.slice(offset,comma))
    if (i === fields.end) end = seconds(line.slice(offset,comma))
    offset = comma+1
  }
  append(start, end, line.slice(offset))
}

function subtitleTrack(name, cues) {
  if (!cues.length) throw Error(empty)
  cues.sort((a,b)=>a.start-b.start)
  let latest = 0
  for (const cue of cues) cue.latestEnd = latest = Math.max(latest,cue.end)

  function textAt(t) {
    if (!Number.isFinite(t) || t<0) return ''
    let low=0, high=cues.length
    while (low<high) {
      const mid = (low+high) >>> 1
      if (cues[mid].start <= t) low = mid+1
      else high = mid
    }
    // An earlier long cue may still be visible after a later short cue ends.
    const lines = []
    while (low && cues[low-1].latestEnd > t && lines.length < 8) {
      const cue = cues[--low]
      if (cue.end>t && !lines.includes(cue.text)) lines.push(cue.text)
    }
    return lines.reverse().join('\n')
  }
  return {name, count:cues.length, textAt}
}

export function parseSubtitle(buffer, name) {
  if (buffer.byteLength > maxBytes) throw Error(tooLarge)
  const raw = decode(buffer instanceof Uint8Array ? buffer : new Uint8Array(buffer))
  const ass = /\.(?:ass|ssa)$/i.test(name) || raw.startsWith('[Script Info]')
  const fields = {start:1,end:2,text:9}
  const cues = []
  let start, end, body = [], length = 0, skipped = false
  function append(a,b,source) {
    if (!(b>a)) return
    const text = plainText(source)
    if (!text) return
    if (cues.length>=100000) throw Error(tooLarge)
    cues.push({start:a,end:b,text})
  }
  function flush() {
    if (body.length) append(start,end,body.join('\n'))
    start = end = undefined
    body = []
    length = 0
  }
  function readLine(line) {
    if (!line) {
      if (!ass && (start != null || skipped)) { flush(); skipped=false }
      return
    }
    if (line.length>16384) return
    const size = utf8.encode(line).length
    if (size>16384) return
    if (ass) return readDialogue(line,fields,append)
    if (skipped) return
    if (start==null && /^(NOTE|STYLE|REGION)(?:\s|$)/.test(line)) { skipped = true; return }
    const arrow = line.indexOf('-->')
    if (arrow>=0) {
      flush()
      const a = seconds(line.slice(0,arrow))
      const b = seconds(line.slice(arrow+3).trim().split(/\s+/,1)[0])
      if (b>a) { start=a; end=b }
    } else if (start!=null && length+size <= 16384) {
      body.push(line)
      length+=size+1
    }
  }
  // Iterate instead of allocating an array for every line in a large file.
  const breaks = /\r\n|[\r\n\u2028\u2029]/g
  let offset=0, br
  while ((br=breaks.exec(raw))) {
    readLine(raw.slice(offset,br.index).trim())
    offset=breaks.lastIndex
  }
  readLine(raw.slice(offset).trim())
  flush()
  return subtitleTrack(name,cues)
}

export async function readSubtitle(file) {
  if (!file || !/\.(srt|vtt|ass|ssa)$/i.test(file.name)) throw Error(empty)
  if (file.size > maxBytes) throw Error(tooLarge)
  const buffer = await file.slice(0,maxBytes+1).arrayBuffer()
  return parseSubtitle(buffer,file.name)
}
