export function status(event, now = Date.now()) {
  if (event.published) return '已更新'
  if (event.delayed) return '延期'
  if (!event.date) return '时间待定'
  return event.date > now ? '预计更新' : '待确认'
}

const upcoming = (event, now) => !event.published && !event.delayed && event.date > now

export function countdown(event, now = Date.now()) {
  if (!upcoming(event, now)) return ''
  const s = Math.ceil((event.date - now) / 1000)
  const days = Math.floor(s / 86400)
  const time = [Math.floor(s / 3600) % 24, Math.floor(s / 60) % 60, s % 60]
    .map(n => String(n).padStart(2, '0')).join(':')
  return (days ? days + ' 天 ' : '') + time
}

export function nextRelease(days, now = Date.now()) {
  for (const day of days) {
    const event = day.items.find(e => upcoming(e, now))
    if (event) return event
  }
}

export function acceptDays(p, days) {
  const selected = p.days?.[p.day]
  const keep = selected && !selected.today ? days.findIndex(d => d.id === selected.id) : -1
  p.day = keep >= 0 ? keep : Math.max(0, days.findIndex(d => d.today))
  p.days = days
}
