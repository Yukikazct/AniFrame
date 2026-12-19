import {esc, icon, button, chip, section, photo, hint, loading, retry} from './ui.js'
import {countdown, status, nextRelease} from './airing-clock.mjs'
export {acceptDays} from './airing-clock.mjs'

function banner(days, ref, now) {
  const event = nextRelease(days, now)
  if (!event) return ''
  const {card, time} = event
  const label = [card.title, card.note].filter(Boolean).join(' · ')
  const date = days.find(d => d.items.includes(event)).date
  return button('open', `${photo(card)}
    <div class="airing-title">
      <span><b>即将更新</b>${esc(date)}　${esc(time)}</span>
      <strong class="truncate">${esc(label)}</strong>
    </div>
    ${icon('timer', 20)}
    <time data-airing="${event.date}">${countdown(event,now)}</time>
    ${icon('chevron-right', 16)}`, ref(card), 'airing-next', '查看番剧详情')
}

export function renderWeek(p, grid, ref) {
  const days = p.days || []
  const today = Math.max(0, days.findIndex(d => d.today))
  const upcoming = p.day >= today
  const tabs = !today ? '' : `<div class="airing-switch">
    ${chip('day',today-1,'往期回顾',!upcoming)}
    ${chip('day',today,'今天及以后',upcoming)}
  </div>`
  const refresh = p.busy ? '<span class="spinner airing-spinner" aria-label="刷新中"></span>'
    : button('retry',icon('refresh-cw',16),'','icon-btn','刷新放送表')
  const title = section('每周放送', tabs + '<small>哔哩哔哩 · 本地时间</small>' + refresh)
  if (!days.length) return title + (p.error ? retry(p.error) : loading('正在加载放送表…'))

  const now = Date.now()
  const dates = days.map((d,i) => {
    if ((i >= today) !== upcoming) return ''
    const label = d.today ? '今天' : '周' + '日一二三四五六'[d.weekday % 7]
    return button('day', `<b>${label}</b><span>${esc(d.date)}</span>`, i, p.day===i ? 'active' : '')
  }).join('')
  const items = days[p.day]?.items || []
  const posters = items.length ? grid(items.map(e => e.card), (_,i) => {
    const event = items[i]
    const text = [event.delayed ? '' : event.time, status(event,now)].filter(Boolean).join(' · ')
    return {badge: countdown(event,now), text}
  }) : hint('calendar-days','当天暂无排期')
  return title + (p.error ? '<small role="alert">放送表刷新失败，仍显示上次的排期</small>' : '') +
    (upcoming ? banner(days,ref,now) : '') + `<div class="week airing-days">${dates}</div>
      <div class="airing-posters">${posters}</div>`
}

// A timer only exists while the calendar is mounted. Updating text in-place
// avoids reloading posters or resetting scrolling and keyboard focus every second.
export function watchWeek(page, p, refresh, redraw) {
  const items = p.days?.[p.day]?.items || []
  const targets = []
  const next = page.querySelector('.airing-next time')
  if (next) targets.push([next, {date:Number(next.dataset.airing)}])
  page.querySelectorAll('.airing-posters .card').forEach((poster,i) => {
    const label = poster.querySelector('.badge')
    if (label && items[i]) targets.push([label,items[i]])
  })

  const interval = 300000
  if (!p.refreshDue || p.busy) p.refreshDue = Date.now() + interval
  let timer
  function tick() {
    clearTimeout(timer)
    if (document.hidden) return
    const now = Date.now()
    if (!p.busy && now >= p.refreshDue) {
      p.refreshDue = now + interval
      refresh()
      return
    }
    for (const [target, event] of targets) {
      const value = countdown(event,now)
      // A scheduled broadcast is not proof it aired. Replace the badge with
      // 待确认, and link the banner to the next eligible episode.
      if (!value) {
        redraw()
        return
      }
      if (target.textContent !== value) target.textContent = value
    }
    const wait = targets.length ? 1000 - now % 1000 : interval
    if (targets.length || !p.busy) timer = setTimeout(tick, p.busy ? wait : Math.min(wait,p.refreshDue-now))
  }
  document.addEventListener('visibilitychange', tick)
  timer = setTimeout(tick,0)
  return () => {
    clearTimeout(timer)
    document.removeEventListener('visibilitychange', tick)
  }
}
