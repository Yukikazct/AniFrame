import {readSubtitle} from './subtitles.mjs'
import {identifyEpisode} from './danmu-core.mjs'

function preferences(key, fallback) {
  try { return localStorage.getItem('aniframe:tracks:'+key) ?? fallback }
  catch { return fallback }
}
function save(key, value) {
  try { localStorage.setItem('aniframe:tracks:'+key, value) } catch {}
}
const label = (track,i)=>track.name || track.label || track.lang || track.language || String(i+1)
function fill(select, items, chosen) {
  if (select.length !== items.length || items.some(([key,text],i)=>
    select.options[i].value!==key || select.options[i].text!==text)) {
    select.replaceChildren(...items.map(([key,text])=>new Option(text,key)))
  }
  if (select.value!==chosen) select.value=chosen
}

export function createTracks({stage,video,button,notify,options}) {
  const panel = document.createElement('section')
  panel.className='tracks-panel'
  panel.hidden=true
  panel.innerHTML=`
    <div class="tracks-row tracks-heading">
      <strong>字幕与配音</strong>
      <button class="tracks-import" title="载入 SRT、VTT、ASS 或 SSA 字幕">导入字幕</button>
      <input type="file" hidden accept=".srt,.vtt,.ass,.ssa" class="tracks-file">
      <button class="tracks-close" aria-label="关闭字幕与配音">×</button>
    </div>
    <label class="tracks-row">字幕<select class="tracks-subs"></select></label>
    <div class="tracks-external" hidden>
      <label class="tracks-row">字号<input class="tracks-size" type="range" min="14" max="42" step="1"><output></output></label>
      <div class="tracks-row tracks-delay">偏移
        <button data-step="-0.5">提前 0.5s</button><output>+0.0s</output>
        <button data-step="0.5">延后 0.5s</button><button data-step="0">归零</button>
      </div>
    </div>
    <span class="tracks-hint">可拖入 SRT、VTT、ASS 或 SSA 字幕</span>
    <div class="tracks-sound">
      <label class="tracks-row">音轨<select class="tracks-audio"></select></label>
      <span>当前视频仅有默认音轨</span>
    </div>
    <div class="tracks-versions" hidden><strong>配音版本</strong><div class="tracks-voices"></div></div>`
  const overlay=document.createElement('div')
  overlay.className='tracks-overlay'
  overlay.setAttribute('aria-hidden','true')
  stage.append(overlay,panel)
  const $=selector=>panel.querySelector('.tracks-'+selector)
  const audio=$('audio'), subs=$('subs'), size=$('size'), file=$('file')
  const versions=$('versions'), voices=$('voices'), delayValue=$('delay output')
  const lifetime = new AbortController()
  const {signal} = lifetime
  let current, stream, active, delay=0, adOffset=0, raf=0
  let files=[], muted=false, importID=0, voiceID=0, audioKey, audioChoice
  let changing=false
  button.title='字幕与配音'
  button.setAttribute('aria-label',button.title)
  button.setAttribute('aria-expanded','false')
  size.value=preferences('size','22')
  function resize() {
    size.nextElementSibling.textContent=size.value+' px'
    overlay.style.fontSize=size.value+'px'
  }
  resize()
  size.oninput=()=>{ resize(); save('size',size.value) }

  function render() {
    const text=files[active]?.textAt(video.currentTime-delay-adOffset) || ''
    if (overlay.textContent!==text) overlay.textContent=text
    if (!raf && !signal.aborted && active!=null && !video.paused && !video.ended) {
      raf=requestAnimationFrame(()=>{raf=0; render()})
    }
  }
  for (const event of ['play','pause','seeked','loadedmetadata','timeupdate']) {
    video.addEventListener(event,render,{signal})
  }
  function setDelay(value) {
    delay=Math.min(120,Math.max(-120,value))
    delayValue.textContent=(delay>=0?'+':'')+delay.toFixed(1)+'s'
    render()
  }
  for (const control of panel.querySelectorAll('[data-step]')) {
    const step=Number(control.dataset.step)
    control.onclick=()=>setDelay(step ? delay+step : 0)
  }

  const audioTracks=()=>stream?.audioTracks?.length ? stream.audioTracks : Array.from(video.audioTracks || [])
  const subTracks=()=>stream?.subtitleTracks?.length ? stream.subtitleTracks :
    Array.from(video.textTracks || []).filter(t=>t.kind==='subtitles'||t.kind==='captions')
  function chooseAudio(i) {
    if (stream?.audioTracks?.length) {
      if (stream.audioTrack!==i) stream.audioTrack=i
    } else audioTracks().forEach((t,j)=>{ t.enabled=i===j })
  }
  function selectBuiltIn(i) {
    if (stream?.subtitleTracks?.length) {
      if (stream.subtitleTrack!==i) stream.subtitleTrack=i
    } else subTracks().forEach((t,j)=>{
      const mode=i===j?'showing':'disabled'
      if (t.mode!==mode) t.mode=mode
    })
  }

  function update() {
    if (signal.aborted || changing || !current) return
    changing=true
    try {
      const sound=audioTracks()
      const preferred=audioChoice && sound.findIndex((t,i)=>label(t,i)===audioChoice)
      if (preferred!=null && preferred>=0) chooseAudio(preferred)
      const selected=stream?.audioTracks?.length ? stream.audioTrack : sound.findIndex(t=>t.enabled)
      fill(audio, sound.map((t,i)=>[String(i),label(t,i)]),String(Math.max(0,selected)))
      audio.parentElement.hidden=!sound.length
      audio.disabled=sound.length<=1
      $('sound span').hidden=!!sound.length
      const external=active!=null
      if (muted || external) selectBuiltIn(-1)
      const builtIn=subTracks()
      const index=stream?.subtitleTracks?.length ? stream.subtitleTrack : builtIn.findIndex(t=>t.mode==='showing')
      const tag=external ? 'ext:'+active : index>=0&&!muted ? 'sub:'+index : 'off'
      fill(subs,[
        ['off','关闭字幕'],
        ...builtIn.map((t,i)=>['sub:'+i,label(t,i)]),
        ...files.map((t,i)=>['ext:'+i,t.name])
      ],tag)
      $('hint').hidden=external
      $('external').hidden=!external
      button.classList.toggle('on',tag!=='off')
      render()
    } finally { changing=false }
  }
  audio.onchange=()=>{
    const i=Number(audio.value)
    audioChoice=label(audioTracks()[i],i)
    save(audioKey,audioChoice)
    chooseAudio(i)
    update()
  }
  subs.onchange=()=>{
    const [kind,index]=subs.value.split(':')
    active=kind==='ext'?Number(index):null
    muted=kind==='off'
    selectBuiltIn(kind==='sub'?Number(index):-1)
    update()
  }
  for (const list of [video.audioTracks,video.textTracks]) {
    for (const type of ['addtrack','removetrack','change']) list?.addEventListener?.(type,update,{signal})
  }
  async function importSubtitle(input) {
    if (!input || signal.aborted) return
    const version=++importID
    try {
      const track=await readSubtitle(input)
      if (version!==importID || signal.aborted) return
      let id=files.findIndex(x=>x.name===track.name)
      if (id===-1) {
        if (files.length>=12) return notify('每集最多导入 12 个字幕文件')
        id=files.length
      }
      files[id]=track
      active=id
      muted=false
      setDelay(0)
      update()
      notify('已载入 '+track.name+' · '+track.count+' 条字幕')
    } catch (err) {
      if (version===importID&&!signal.aborted) notify(err.message || '无法读取字幕文件')
    }
  }

  function closePanel() {
    if (panel.hidden) return false
    voiceID++
    panel.hidden=true
    stage.classList.remove('tracks-open')
    button.setAttribute('aria-expanded','false')
    return true
  }
  async function showVoices() {
    const id=++voiceID
    versions.hidden=!options.getVoices || !current || current.local || current.source.category==='公开视频'
    if (versions.hidden) return
    voices.textContent='正在匹配相同季度…'
    try {
      const list=await options.getVoices()
      if (id!==voiceID || signal.aborted) return
      if (list.length<2) { voices.textContent='未找到其他配音版本'; return }
      voices.replaceChildren(...list.map((item,i)=>{
        const btn=document.createElement('button')
        const b=document.createElement('b'), text=document.createElement('span')
        b.textContent=item.label
        text.textContent=btn.title=item.title
        btn.append(b,text)
        btn.disabled=item.active
        btn.onclick=async()=>{
          closePanel()
          try { await options.onVoice(i) } catch { notify('配音切换失败，请稍后重试') }
        }
        return btn
      }))
    } catch {
      if (id===voiceID&&!signal.aborted) voices.textContent='配音版本查询失败，请稍后重试'
    }
  }
  button.onclick=()=>{
    if (closePanel()) return
    panel.hidden=false
    stage.classList.add('tracks-open')
    button.setAttribute('aria-expanded','true')
    update()
    showVoices()
  }
  $('import').onclick=()=>{closePanel();file.click()}
  file.onchange=()=>{importSubtitle(file.files[0]);file.value=''}
  $('close').onclick=closePanel
  panel.addEventListener('keydown',event=>{
    if (event.key==='Escape') { closePanel(); button.focus() }
    event.stopPropagation()
  })
  document.addEventListener('pointerdown',event=>{
    if (!panel.contains(event.target) && !button.contains(event.target) && !event.target.closest('.afp-hit')) closePanel()
  }, {capture:true,signal})

  return {
    setEpisode(data) {
      const identity=identifyEpisode(data)
      stream=null
      adOffset=0
      // A confirmed voice switch changes the season ID but keeps the same episode.
      if (identity.key!==current?.key && !data.preserve) {
        files=[]
        active=null
        muted=false
        importID++
        setDelay(0)
        closePanel()
      }
      current={...data,...identity}
      audioKey='audio:'+identity.show
      audioChoice=preferences(audioKey,null)
      update()
    },
    setStream(hls) { stream=hls; update() },
    update, importSubtitle, closePanel,
    setAdOffset(seconds) { adOffset=seconds; render() },
    destroy() {
      lifetime.abort()
      cancelAnimationFrame(raf)
      closePanel()
      button.onclick=null
      overlay.remove()
      panel.remove()
    }
  }
}
