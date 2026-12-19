import { identifyEpisode, lowerBound, MAX_BYTES, parseDanmu, schedule } from './danmu-core.mjs'

const recent = new Map()
async function online(cid) {
  if (recent.has(cid)) return recent.get(cid)
  const data = parseDanmu(await window.api.danmuXML(cid))
  recent.set(cid, data)
  if (recent.size > 6) recent.delete(recent.keys().next().value)
  return data
}

const prefix = 'aniframe:danmu:'
function read(key, fallback) {
  try { return JSON.parse(localStorage.getItem(prefix + key)) ?? fallback }
  catch { return fallback }
}
function save(key, value) {
  try { localStorage.setItem(prefix + key, JSON.stringify(value)) }
  catch { window.api.report('本机存储空间不足，未能保存弹幕设置。') }
}

// Store the imported track or manual match as one record, so replacing one
// with the other cannot leave a stale file taking precedence on next launch.
let database
async function track(key, value) {
  database ??= new Promise((resolve, reject) => {
    const request = indexedDB.open('AniFrame.Danmu', 1)
    request.onupgradeneeded = () => request.result.createObjectStore('tracks')
    request.onerror = () => reject(request.error)
    request.onsuccess = () => resolve(request.result)
  })
  const db = await database
  return new Promise((resolve, reject) => {
    const tx = db.transaction('tracks', value === undefined ? 'readonly' : 'readwrite')
    const store = tx.objectStore('tracks')
    const request = value === undefined ? store.get(key) : value === null ? store.delete(key) : store.put(value, key)
    tx.oncomplete = () => resolve(request.result)
    tx.onabort = () => reject(tx.error)
  })
}

function overlay(stage, video, style) {
  const surface = document.createElement('div')
  surface.className = 'dm-overlay'
  surface.setAttribute('aria-hidden', 'true')
  stage.append(surface)
  const context = document.createElement('canvas').getContext('2d')
  const measure = text => context.measureText(text).width
  let comments = [], active = [], lanes = [], offset = 0
  let idx = 0, previous = null, raf = 0, width = 0, spacing = 0
  const events = new AbortController()
  function reset() {
    previous = null
    refresh()
  }
  function refresh() {
    cancelAnimationFrame(raf)
    const now = video.currentTime - offset
    if (previous === null || now < previous - 0.05 || now - previous > 1) {
      surface.replaceChildren()
      active = []
      if (!style.enabled || !comments.length) return
      const height = surface.clientHeight
      width = surface.clientWidth
      if (!width || !height) return
      surface.style.fontSize = style.size + 'px'
      surface.style.opacity = style.opacity / 100
      context.font = '700 ' + style.size + 'px "Microsoft YaHei UI", sans-serif'
      spacing = Math.ceil(style.size * 1.43) + 4
      const count = Math.max(1, Math.floor((height * 0.82 * style.area / 100 - 8) / spacing))
      lanes = Array(count)
      idx = lowerBound(comments, now - 16)
    }
    if (!style.enabled || !comments.length) return
    previous = now
    while (idx < comments.length && comments[idx].time <= now) {
      const item = comments[idx++]
      // Stable sample at every seek. Personal messages are never sampled out.
      if (item.id >= 0 && (Math.imul(item.id, 0x9e3779b1) >>> 0) / 4294967296 >= style.density / 100) continue
      const placement = schedule(lanes, item, width, style.size, measure)
      if (!placement || placement.end <= now) continue
      const node = document.createElement('span')
      node.textContent = item.text
      node.style.top = (8 + placement.row * spacing) + 'px'
      node.style.width = placement.width + 'px'
      node.style.color = '#' + item.color.toString(16).padStart(6, '0')
      if (item.id < 0) node.className = 'dm-own'
      else if (Math.max(item.color >> 16, item.color >> 8 & 255, item.color & 255) < 90) node.className = 'dm-dark'
      surface.append(node)
      active.push({...placement, node, start: item.time})
    }
    for (let i = active.length - 1; i >= 0; i--) {
      const current = active[i]
      if (current.end <= now) {
        current.node.remove()
        active.splice(i, 1)
        continue
      }
      const dx = (now - current.start) * current.speed
      const x = current.dir === 1 ? dx - current.width : current.dir === -1 ? width - dx : (width - current.width) / 2
      current.node.style.transform = 'translate3d(' + x + 'px,0,0)'
    }
    if (!video.paused && !video.ended && (active.length || idx < comments.length)) raf = requestAnimationFrame(refresh)
  }
  const observer = new ResizeObserver(reset)
  observer.observe(surface)
  for (const event of ['playing', 'pause', 'seeked', 'timeupdate']) {
    video.addEventListener(event, refresh, {signal: events.signal})
  }
  return {
    set(list) { comments = list; reset() },
    sync(seconds) { if (seconds !== offset) { offset = seconds; reset() } },
    reset,
    destroy() {
      events.abort()
      observer.disconnect()
      cancelAnimationFrame(raf)
      surface.remove()
    }
  }
}

export function createDanmu({stage, video, controls, settings = {}, sources = []}) {
  const style = {enabled: true, opacity: 91, size: 23, area: 63, density: 80, ...read('style', {})}
  const layer = overlay(stage, video, style)
  const events = new AbortController()
  const bar = document.createElement('form')
  bar.className = 'dm-bar'
  bar.innerHTML = `
    <button type="button" class="dm-toggle" title="弹幕开关 (D)" aria-label="显示弹幕">弹</button>
    <button type="button" class="dm-match" title="弹幕设置与匹配" aria-expanded="false">
      <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round">
        <path d="M3 7h4m6 0h8M3 17h8m6 0h4"/><circle cx="10" cy="7" r="3"/><circle cx="14" cy="17" r="3"/>
      </svg><span>匹配弹幕</span>
    </button>
    <div class="dm-draft"><input type="text" autocomplete="off" aria-label="本地弹幕" maxlength="80" placeholder="写一条仅自己可见的弹幕"><button disabled>发送</button></div>`
  controls.append(bar)
  const panel = document.createElement('section')
  panel.className = 'dm-settings'
  panel.hidden = true
  panel.innerHTML = `
    <div class="dm-heading"><strong>弹幕设置</strong><button class="dm-close" aria-label="关闭弹幕设置">×</button></div>
    <div class="dm-sliders"></div>
    <div class="dm-sync"><span>同步</span><button data-delta="-0.5">提前 0.5s</button><output>0.0s</output><button data-delta="0.5">延后 0.5s</button><button data-delta="0">归零</button></div>
    <input class="dm-delay" aria-label="同步偏移秒数" type="range" min="-180" max="180" step="0.5" value="0">
    <div class="dm-source"><span role="status"></span>
      <button class="dm-import" title="导入 XML 或 JSON 弹幕文件，最大 32 MB">导入</button>
      <input class="dm-file" type="file" accept=".xml,.json" hidden>
      <button class="dm-reset" title="清除本集的导入或手动匹配并重新查找">重置</button>
    </div>
    <form class="dm-search"><input type="text" aria-label="搜索弹幕" placeholder="番名、BV、ss、ep 或 cid:…" maxlength="256" autocomplete="off"><button>搜索</button></form>
    <div class="dm-tracks"></div>`
  stage.append(panel)
  const $ = selector => panel.querySelector(selector)
  const match = bar.querySelector('.dm-match')
  const toggleButton = bar.querySelector('.dm-toggle')
  const draft = bar.querySelector('input')
  const send = bar.querySelector('.dm-draft button')
  const query = $('.dm-search input')
  const fileInput = $('.dm-file')
  const status = $('.dm-source span')
  const tracks = $('.dm-tracks')
  let info, notes = [], comments = [], activeCID, loaded = false
  let revision = 0, adOffset = 0, delay = 0, busy = false, destroyed = false

  function showPanel(open) {
    stage.classList.toggle('dm-open', open)
    match.setAttribute('aria-expanded', String(open))
    panel.hidden = !open
  }
  function closePanel() {
    if (panel.hidden) return false
    showPanel(false)
    return true
  }
  for (const container of [panel, bar]) {
    for (const type of ['click', 'dblclick', 'pointerdown']) container.addEventListener(type, e => e.stopPropagation())
    container.addEventListener('keydown', e => {
      if (e.key === 'Escape') {
        if (!closePanel()) e.target.blur()
        e.stopPropagation()
      } else if (e.target.matches('input') || e.key === 'Enter' || e.key === ' ') e.stopPropagation()
    })
  }
  document.addEventListener('pointerdown', e => {
    // The player handles a click on the video itself, dismissing the panel
    // instead of also toggling playback.
    if (!stage.contains(e.target) && !bar.contains(e.target)) closePanel()
  }, {signal: events.signal, capture: true})
  match.onclick = () => showPanel(panel.hidden)
  $('.dm-close').onclick = closePanel

  function refreshStatus() {
    const count = notes.length + comments.length
    match.querySelector('span').textContent = busy ? '匹配中…' : count ? count.toLocaleString('zh-CN') + ' 条弹幕' : '匹配弹幕'
    match.title = status.textContent || '弹幕设置与匹配'
    toggleButton.setAttribute('aria-pressed', String(style.enabled))
    for (const row of tracks.children) row.setAttribute('aria-pressed', String(row.dataset.cid === String(activeCID)))
  }
  function message(text, pending = false) {
    busy = pending
    status.textContent = text
    refreshStatus()
  }
  function rebuild() {
    const own = notes.map((n, i) => ({time: n.time, text: n.text, id: -i - 1, mode: 5, color: 0xffb4d1}))
    layer.set(own.length ? own.concat(comments).sort((a, b) => a.time - b.time) : comments)
    refreshStatus()
  }
  function enable(value) {
    style.enabled = value
    save('style', style)
    layer.reset()
    refreshStatus()
  }
  function toggle() {
    enable(!style.enabled)
    if (style.enabled && !loaded && !busy) autoMatch()
  }
  toggleButton.onclick = toggle
  for (const [name, label, min, max, unit] of [
    ['opacity', '不透明度', 20, 100, '%'], ['size', '字号', 14, 36, 'px'],
    ['area', '覆盖区域', 20, 100, '%'], ['density', '密度', 10, 100, '%']
  ]) {
    const row = document.createElement('label')
    row.innerHTML = '<span></span><input type="range"><output></output>'
    row.firstElementChild.textContent = label
    const slider = row.querySelector('input')
    Object.assign(slider, {min, max, value: style[name]})
    row.lastElementChild.textContent = style[name] + unit
    slider.oninput = () => {
      style[name] = Number(slider.value)
      row.lastElementChild.textContent = style[name] + unit
      save('style', style)
      layer.reset()
    }
    $('.dm-sliders').append(row)
  }
  function setDelay(value, persist = true) {
    delay = Math.min(180, Math.max(-180, Number(value) || 0))
    $('.dm-delay').value = delay
    $('.dm-sync output').textContent = (delay > 0 ? '+' : '') + delay.toFixed(1) + 's'
    layer.sync(delay + adOffset)
    if (persist && info) save('delay:' + info.show, delay)
  }
  $('.dm-delay').oninput = e => setDelay(e.target.value)
  for (const button of panel.querySelectorAll('[data-delta]')) {
    const delta = Number(button.dataset.delta)
    button.onclick = () => setDelay(delta ? delay + delta : 0)
  }

  draft.oninput = () => { send.disabled = !draft.value.trim() }
  bar.onsubmit = e => {
    e.preventDefault()
    if (!info || !draft.value.trim()) return
    notes.push({time: Math.max(0, video.currentTime - delay - adOffset), text: draft.value.trim().slice(0, 80)})
    save('notes:' + info.key, notes)
    draft.value = ''
    send.disabled = true
    if (!style.enabled) toggle()
    rebuild()
  }

  async function select(cid, manual = false) {
    const version = ++revision
    message('正在载入弹幕…', true)
    try {
      const list = await online(cid)
      if (version !== revision) return
      comments = list
      activeCID = cid
      loaded = true
      if (manual) enable(true)
      rebuild()
      message('哔哩哔哩 · ' + list.length + ' 条')
      if (manual) await track(info.key, {cid}).catch(() => window.api.report('未能保存本集弹幕匹配。'))
    } catch {
      if (version === revision) message('未读到弹幕，可重置或导入文件。')
    }
  }

  async function search(text, automatic = false) {
    if (!info || !text.trim()) return
    const version = ++revision
    message('正在匹配弹幕…', true)
    tracks.replaceChildren()
    try {
      const results = await window.api.danmuSearch({query: text.trim(), number: info.number})
      if (version !== revision) return
      for (const result of results) {
        const row = document.createElement('button')
        row.dataset.cid = result.cid
        row.innerHTML = '<span></span><small></small>'
        row.firstElementChild.textContent = result.title
        row.lastElementChild.textContent = result.detail || 'CID ' + result.cid
        row.onclick = () => select(result.cid, true)
        tracks.append(row)
      }
      const exact = results.find(t => t.matched)
      if (automatic && exact) return select(exact.cid)
      message(results.length ? '请选择对应版本' : '没有匹配的弹幕，可导入 XML 或 JSON。')
    } catch {
      if (version === revision) message('在线匹配暂不可用，可稍后重试。')
    }
  }
  $('.dm-search').onsubmit = event => {
    event.preventDefault()
    search(query.value)
  }

  async function importDanmu(file) {
    if (!info || !file || destroyed) return
    const version = ++revision
    message('正在读取弹幕…', true)
    try {
      if (file.size > MAX_BYTES) throw Error('弹幕文件不能超过 32 MB。')
      const text = await file.text()
      if (version !== revision) return
      comments = parseDanmu(text)
      activeCID = null
      loaded = true
      enable(true)
      rebuild()
      message('本地弹幕 · ' + comments.length + ' 条')
      window.api.report('已导入 ' + comments.length + ' 条本地弹幕')
      await track(info.key, {text}).catch(() => window.api.report('本机存储空间不足，下次需重新导入。'))
    } catch (error) {
      if (version !== revision) return
      message(error.message || '无法读取弹幕文件。')
      window.api.report(status.textContent)
    }
  }
  $('.dm-import').onclick = () => fileInput.click()
  fileInput.onchange = () => {
    importDanmu(fileInput.files[0])
    fileInput.value = ''
  }

  async function autoMatch() {
    if (!info || destroyed) return
    const version = ++revision
    const {card, episode, source, local, key} = info
    message('正在读取弹幕…', true)
    const stored = await track(key).catch(() => null)
    if (version !== revision) return
    if (stored?.text) {
      try {
        comments = parseDanmu(stored.text)
        loaded = true
        rebuild()
        return message('本地弹幕 · ' + comments.length + ' 条')
      } catch { return message('已保存的弹幕无法读取，请重置或重新导入。') }
    }
    if (settings.autoDanmu === false) return message('已关闭在线自动匹配。')
    if (stored?.cid) return select(stored.cid)
    if (local) return message('可手动搜索或导入本地弹幕。')
    if (episode.allowDM === false) return message('本集未开放在线弹幕。')
    if (episode.cid) return select(episode.cid)
    if (episode.number == null && source.episodes.length > 1) return message('特别篇或不同配音，请手动匹配。')
    const bili = sources.find(s => s.provider === '哔哩哔哩' && s.category !== '公开视频')
    const matches = bili?.episodes.filter(e => e.number === episode.number && e.allowDM !== false && e.cid)
    if (matches?.length === 1) return select(matches[0].cid)
    const text = card.sid ? 'ss' + card.sid : card.title
    if (!text) return message('请手动搜索或导入本地弹幕。')
    return search(text, true)
  }
  $('.dm-reset').onclick = async () => {
    if (!info) return
    const version = ++revision
    comments = []
    loaded = false
    activeCID = null
    tracks.replaceChildren()
    rebuild()
    message('正在重置…', true)
    try {
      await track(info.key, null)
      if (version === revision) {
        enable(true)
        autoMatch()
      }
    } catch {
      if (version === revision) message('重置失败，请稍后重试。')
    }
  }

  return {
    setEpisode(data) {
      revision++
      sources = data.sources ?? sources
      info = {...data, ...identifyEpisode(data)}
      loaded = false
      activeCID = null
      adOffset = 0
      comments = []
      notes = read('notes:' + info.key, [])
      query.value = info.local ? '' : data.card.title || ''
      draft.value = ''
      send.disabled = true
      tracks.replaceChildren()
      setDelay(read('delay:' + info.show, 0), false)
      rebuild()
      message('弹幕已关闭')
      if (style.enabled) autoMatch()
    },
    setAdOffset(seconds) {
      adOffset = Number.isFinite(seconds) ? seconds : 0
      layer.sync(delay + adOffset)
    },
    toggle, closePanel, importDanmu,
    destroy() {
      revision++
      destroyed = true
      events.abort()
      closePanel()
      layer.destroy()
      bar.remove()
      panel.remove()
    }
  }
}
