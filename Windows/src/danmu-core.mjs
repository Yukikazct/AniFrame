// The source formats follow Danmu.swift. Ignore scripted comments and never
// insert text or markup from a track as HTML.
export const MAX_BYTES = 32 * 1024 * 1024
const MAX_COMMENTS = 100000
const invalid = '没有读到有效弹幕，请选择 XML 或 JSON 文件。'

function rgb(value) {
  let color = String(value ?? '').trim()
  if (/^#[a-f\d]{3}$/i.test(color)) color = '#' + color.slice(1).split('').map(v => v + v).join('')
  if (/^\d+$/.test(color)) return Number(color) & 0xffffff
  if (/^#?[a-f\d]{1,8}$/i.test(color)) return parseInt(color.replace('#', ''), 16) & 0xffffff
  return 0xffffff
}

function mode(value, compact) {
  const name = { top: 5, bottom: 4, left: 6, right: 1 }
  if (Object.hasOwn(name, value)) return name[value]
  const n = Number(value ?? 0)
  return compact && n === 1 ? 5 : compact && n === 2 ? 4 : n
}

function numeric(value) {
  return typeof value === 'number' || (typeof value === 'string' && value.trim() !== '') ? Number(value) : NaN
}

export function parseDanmu(input) {
  if (typeof input !== 'string') throw Error(invalid)
  if (input.length > MAX_BYTES || new TextEncoder().encode(input).length > MAX_BYTES) throw Error('弹幕文件不能超过 32 MB。')
  const text = input.trim()
  const rows = []

  function add(time, body, color, style) {
    const t = numeric(time)
    if (rows.length >= MAX_COMMENTS || !(t >= 0 && t < 604800) || !Number.isInteger(style) || style < 0 || style > 6) return
    if (typeof body !== 'string' || !body.trim()) return
    const line = body.trim().slice(0, 300).replace(/[\r\n]+/g, ' ')
    rows.push({ id: rows.length, time: t, text: line, color: rgb(color), mode: style > 3 ? style : 1 })
  }

  function packed(params, body, xml = false) {
    if (!params) return
    const parts = params.split(',', 7)
    const color = xml || parts.length >= 7 ? 3 : 2
    if (parts.length > color) add(parts[0], body, parts[color], Number(parts[1]))
  }

  function read(obj, depth = 0) {
    if (depth >= 8 || rows.length >= MAX_COMMENTS || !obj || typeof obj !== 'object') return
    if (Array.isArray(obj)) {
      if (obj.length >= 5 && typeof obj[4] === 'string' && Number.isFinite(numeric(obj[0]))) {
        add(obj[0], obj[4], obj[2], mode(obj[1], true))
      } else {
        for (const value of obj) {
          if (rows.length >= MAX_COMMENTS) break
          read(value, depth + 1)
        }
      }
      return
    }
    for (const key of ['comments', 'danmaku', 'danmakus', 'elems', 'data', 'list', 'result']) {
      if (obj[key] && typeof obj[key] === 'object') return read(obj[key], depth + 1)
    }
    const body = obj.m ?? obj.text ?? obj.content ?? obj.message
    if (typeof obj.p === 'string') packed(obj.p, body)
    else if (typeof obj.c === 'string') {
      const [time, color, style] = obj.c.split(',', 3)
      add(time, body, color, Number(style))
    } else {
      const time = obj.progress != null ? numeric(obj.progress) / 1000 : obj.time ?? obj.t ?? obj.timestamp
      add(time, body, obj.color, mode(obj.mode ?? obj.type, obj.mode == null))
    }
  }

  if (text.startsWith('<')) {
    if (/<!DOCTYPE|<!ENTITY|<\?xml-stylesheet|\0/i.test(text)) throw Error(invalid)
    const xml = new DOMParser().parseFromString(text, 'application/xml')
    if (xml.querySelector('parsererror')) throw Error(invalid)
    for (const node of xml.getElementsByTagName('d')) {
      if (rows.length >= MAX_COMMENTS) break
      packed(node.getAttribute('p'), node.textContent, true)
    }
  } else {
    try { read(JSON.parse(text)) } catch { throw Error(invalid) }
  }
  if (!rows.length) throw Error(invalid)
  return rows.sort((a, b) => a.time - b.time || a.id - b.id)
}

export function identifyEpisode({card, source, episode, index}) {
  const local = /^(file|link):/.test(source.id)
  const show = card.special || card.key || (card.sid ? 'ss' + card.sid : card.title)
  const individual = local || source.category === '公开视频'
  const part = individual ? (episode.id || episode.url || index) : (episode.number ?? episode.name ?? index)
  const key = individual ? JSON.stringify(['item', part]) : JSON.stringify(['show', show, part])
  return {key, local, show, number: episode.number || index + 1}
}

export function lowerBound(comments, time) {
  let lo = 0, hi = comments.length
  while (lo < hi) {
    const mid = (lo + hi) >>> 1
    if (comments[mid].time < time) lo = mid + 1
    else hi = mid
  }
  return lo
}

// Equal speed on each lane means the next comment can safely start as soon
// as the tail clears the edge. A direction change requires an empty lane.
export function schedule(lanes, item, screenWidth, size, measure) {
  const dir = item.mode === 6 ? 1 : item.mode === 1 ? -1 : 0
  const reserve = dir && lanes.length >= 5 ? 1 : 0
  const bottom = item.mode === 4
  for (let i = reserve; i < lanes.length - reserve; i++) {
    const row = bottom ? lanes.length - 1 - i : i
    const prev = lanes[row]
    if (prev && item.time < (dir && prev.dir === dir ? prev.tail : prev.empty)) continue
    const speed = Math.max(screenWidth / 7, size * 3.8)
    const width = Math.min(Math.ceil(measure(item.text)) + 8, screenWidth * (dir ? 1.2 : 0.96))
    const end = item.time + (dir ? (screenWidth + width) / speed : 4)
    const tail = item.time + (width + Math.max(14, size * 0.8)) / speed
    lanes[row] = {dir, tail, empty: end + 0.08}
    return {row, dir, width, end, speed}
  }
  return null
}
