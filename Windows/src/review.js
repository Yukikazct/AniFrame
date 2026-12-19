import {$, esc, icon, photo, score, votes, info} from './ui.js'
import {shelves} from './model.js'

const dimensions = ['剧情', '角色', '画面', '音乐']
const range = [1,2,3,4,5,6,7,8,9,10]
const selectButton = (value, label) => `<button type="button" data-value="${esc(value)}">${esc(label)}</button>`

export function showReview(card, entry, onSave, trackOnly = false) {
  const modal = $('#modal')
  if (modal.open) return
  const old = entry?.review
  let status = entry?.status || (trackOnly ? '想看' : '')
  let detail = !!old?.detail
  let direct = Math.round(old?.score || 0)
  const parts = dimensions.map((_, i) => old?.parts?.[i] ?? 8)
  const value = () => detail ? parts.reduce((sum, x) => sum + x, 0) / 4 : direct
  const summary = card.score
    ? `哔哩哔哩 ${score(card.score)} ${card.votes ? votes(card.votes) : ''}`
    : esc(info(card))

  modal.innerHTML = `<form class="rv">
    <div class="row rv-header">
      ${photo(card)}
      <div class="space"><strong id="rv-title">${esc(card.title)}</strong><small>${summary}</small></div>
      <button type="button" class="rv-close" aria-label="关闭">${icon('x',18)}</button>
    </div>
    <div class="rv-tracking">
      <strong>追番状态</strong>
      <div class="rv-status" role="group" aria-label="追番状态">
        ${shelves.map(s => selectButton(s,s)).join('')}${selectButton('','未加入')}
      </div>
    </div>
    ${trackOnly ? '' : `
    <div class="rv-rating">
      <div class="row">
        <strong class="space">我的评分</strong>
        <div class="rv-mode" role="group" aria-label="评分方式">
          ${selectButton('direct','直接打分')}${selectButton('parts','分项打分')}
        </div>
      </div>
      <div class="rv-direct row">
        <div class="rv-stars" role="group" aria-label="直接打分">
          ${range.map(n => `<button type="button" data-value="${n}" title="${n} 分" aria-label="${n} 分">${icon('star',24)}</button>`).join('')}
        </div>
        <output></output>
      </div>
      <div class="rv-parts">
        ${dimensions.map((title,i) => `<label class="row">${title}
          <input type="range" min="1" max="10" step="1" value="${Number(parts[i])}"><output></output>
        </label>`).join('')}
        <div class="row"><span class="space">四项平均</span><output></output></div>
      </div>
    </div>
    <textarea aria-label="我的短评" placeholder="写一句短评，仅自己可见" maxlength="500" rows="3">${esc(old?.note || '')}</textarea>`}
    <div class="row rv-actions">
      ${trackOnly ? '' : '<button type="button" class="rv-clear">清除评分</button>'}
      <div class="space"></div>
      <button type="button" class="rv-cancel">取消</button>
      <button class="pill primary" type="submit">保存</button>
    </div>
  </form>`
  modal.setAttribute('aria-labelledby','rv-title')
  const form = modal.querySelector('form')
  const find = selector => form.querySelector(selector)
  const all = selector => [...form.querySelectorAll(selector)]
  const save = find('button[type=submit]')
  const statusButtons = all('.rv-status button')
  const modes = all('.rv-mode button')
  const stars = all('.rv-stars button')
  const sliders = all('.rv-parts input')
  function showStars(n) {
    stars.forEach((button,i) => {
      button.classList.toggle('rv-filled', i < n)
      button.setAttribute('aria-pressed', String(i + 1 === direct))
    })
    find('.rv-direct output').textContent = n ? n + ' 分' : '待评分'
  }
  function refresh() {
    statusButtons.forEach(button => button.setAttribute('aria-pressed', String(button.dataset.value === status)))
    save.disabled = !entry && !status && !value()
    if (trackOnly) return
    modes.forEach(button => button.setAttribute('aria-pressed', String(detail === (button.dataset.value === 'parts'))))
    find('.rv-direct').hidden = detail
    find('.rv-parts').hidden = !detail
    find('.rv-clear').hidden = !value()
    if (detail) {
      sliders.forEach((slider,i) => {
        slider.value = parts[i]
        slider.nextElementSibling.textContent = parts[i]
      })
      find('.rv-parts div output').textContent = value() + ' 分'
    } else showStars(direct)
  }
  statusButtons.forEach(button => {
    button.onclick = () => { status = button.dataset.value; refresh() }
  })
  if (!trackOnly) {
    modes.forEach(button => {
      button.onclick = () => { detail = button.dataset.value === 'parts'; refresh() }
    })
    stars.forEach((button,i) => {
      button.onmouseenter = () => showStars(i + 1)
      button.onclick = () => { direct = i + 1; refresh() }
    })
    find('.rv-stars').onmouseleave = () => showStars(direct)
    sliders.forEach((slider,i) => {
      slider.oninput = () => { parts[i] = Number(slider.value); refresh() }
    })
    find('.rv-clear').onclick = () => {
      direct = 0
      detail = false
      parts.fill(8)
      find('textarea').value = ''
      refresh()
    }
  }
  find('.rv-close').onclick = find('.rv-cancel').onclick = () => modal.close()
  form.onsubmit = event => {
    event.preventDefault()
    if (save.disabled) return
    const review = trackOnly && old ? old : {score:value(), parts, detail, note:find('textarea')?.value.trim().slice(0,500) || ''}
    modal.close()
    onSave({status, review})
  }
  modal.addEventListener('close', () => {
    if (!modal.contains(form)) return
    modal.removeAttribute('aria-labelledby')
    form.remove()
  }, {once:true})
  refresh()
  modal.showModal()
}
