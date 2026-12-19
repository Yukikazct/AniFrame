import {icon,errorText} from './ui.js';
import {createDanmu} from './danmu.js';
import {clock, isLocal, indexSources, adIntervals} from './player-core.mjs';
import {connect, mediaUrl, rank, qualityOptions, cancelQuality, invalidateQuality} from './player-stream.js';
import {key} from './model.js';
import {videoTiers, setLimit, isVoiceVersion} from './media.mjs';
import {createTracks} from './tracks.js';

const speeds = [.5,.75,1,1.25,1.5,1.75,2];
const btn = (name, label, glyph) =>
  `<button class="afp-btn afp-${name}" title="${label}" aria-label="${label}">${icon(glyph,19)}</button>`;

function view() {
  return `
  <div class="afp">
    <div class="afp-header">
      ${btn('back','返回选集 (Esc)','chevron-left')}
      <strong class="afp-title"></strong><span class="afp-label"></span>
      <div class="afp-grow"></div>
      <span class="afp-provider"></span>
      <label class="afp-quality">
        ${icon('sparkles',13)}<span>画质</span>${icon('chevron-down',13)}
        <select aria-label="清晰度" title="选择画质与线路"></select>
      </label>
      ${btn('track','追番','heart')}${btn('rate','评分','star')}${btn('side','选集与线路','panel-right')}
    </div>
    <div class="afp-main">
      <div class="afp-column">
        <div class="afp-stage">
          <video playsinline preload="auto"></video>
          <div class="afp-hit"></div>
          <div class="afp-spinner"><i></i><span>正在缓冲</span></div>
          <button class="afp-center" title="播放" hidden>${icon('play',32)}</button>
          <div class="afp-error" hidden>${icon('circle-alert',32)}
            <span></span>
            <div><button class="afp-retry">重新播放</button><button class="afp-return">返回选集</button></div>
          </div>
          <div class="afp-check" hidden>
            <strong>${icon('sparkles',19)} 正在优选最高画质</strong>
            <div class="afp-candidates"></div>
            <small>按实际画面分辨率、码率和出画时间选择</small>
            <button class="afp-recheck-cancel">取消检测</button>
          </div>
          <button class="afp-undo" hidden>已跳过标注广告 · 撤销</button>
          <div class="afp-notice" hidden></div>
        </div>
        <div class="afp-controls">
          <div class="afp-timeline">
            <input type="range" class="afp-seek" aria-label="进度" min="0" max="1" value="0" step="0.05">
            <output hidden></output>
          </div>
          <div class="afp-bar">
            ${btn('play','播放或暂停 (空格)','play')}${btn('next','下一集','skip-forward')}
            <span class="afp-clock">00:00 / 00:00</span>
            <div class="afp-grow"></div>
            <select class="afp-speed" title="播放速度">
              ${speeds.map(s => `<option value="${s}">${s}×</option>`).join('')}
            </select>
            ${btn('tracks','字幕与配音','captions')}
            ${btn('mute','静音 (M)','volume-2')}
            <input type="range" class="afp-volume" title="音量 (↑ ↓)" min="0" max="1" step=".01">
            ${btn('full','全屏 (F)','maximize')}
          </div>
          <div class="afp-danmu"></div>
        </div>
      </div>
      <div class="afp-rail">
        <div class="afp-links">
          <div class="afp-line">
            <strong>播放线路</strong>
            <button class="afp-auto">${icon('sparkles',14)} 重新检测</button>
          </div>
          <div class="afp-sources"></div>
        </div>
        <div class="afp-line">
          <strong>选集 <span class="afp-count"></span></strong>
          <label>自动连播 <input type="checkbox" class="afp-autonext"></label>
        </div>
        <input type="search" class="afp-jump" placeholder="输入集数，按回车定位" hidden>
        <div class="afp-episodes"></div>
      </div>
    </div>
  </div>`;
}

function row(parent, text, tail = '') {
  const button = document.createElement('button');
  const label = document.createElement('span');
  label.textContent = button.title = text;
  const value = document.createElement('small');
  value.textContent = tail;
  button.append(label, value);
  parent.append(button);
  return button;
}

export function openPlayer(root, options) {
  const {settings, onProgress} = options;
  let {card, sources} = options;
  let {match, candidates, next} = indexSources(sources);
  root.innerHTML = view();
  const player = root.querySelector('.afp');
  const get = name => player.querySelector('.afp-' + name);
  const video = player.querySelector('video');
  const stage = get('stage');
  const controls = get('controls');
  const dm = createDanmu({stage, video, controls:get('danmu'), settings, sources});
  const tracks = createTracks({stage,video,button:get('tracks'),notify,options});
  const quality = get('quality').querySelector('select');
  const lifetime = new AbortController();
  const {signal} = lifetime;
  let session = new AbortController();
  let active = {si:options.sourceIndex, ei:options.episodeIndex};
  let base = active.si;
  let auto = options.auto && !isLocal(sources[base]);
  let phase, alternatives = [], qualities = new Map();
  let stream, limit, limitSource, trial, runAfterLoad = true;
  let savedAt, pendingTime, noticeTimer, quietTimer, clickTimer, undoTimer;
  let railOpen = localStorage.getItem('player.side') !== 'false';
  let scrubbing = false;
  const current = () => sources[active.si].episodes[active.ei];
  const position = () => phase === 'ready' ? video.currentTime : pendingTime;
  const duration = () => Number.isFinite(video.duration) ? video.duration : 0;
  const visibleIndex = () => match(base, current());
  const successor = () => next(base,visibleIndex(),auto);
  const fullscreen = () => document.fullscreenElement === player;

  get('title').textContent = card.title;
  get('autonext').checked = settings.autoNext !== false;
  get('autonext').onchange = event => options.onAutoNext?.(event.target.checked);
  get('back').onclick = get('return').onclick = () => options.onClose();
  get('rate').onclick = () => options.onRate();
  get('track').onclick = () => options.onTrack();
  get('auto').onclick = () => start(active, position(), true, true);
  get('recheck-cancel').onclick = () => {
    if (!trial) return;
    if (phase !== 'ready') return options.onClose();
    cancelTrial(true);
    renderPanel();
  };
  get('retry').onclick = () => start(active, pendingTime, auto, true);
  get('next').onclick = () => {
    const ei = successor();
    if (ei >= 0) start({si:base,ei},0,auto);
  };
  get('jump').onkeydown = event => {
    if (event.key !== 'Enter') return;
    const index = sources[base].episodes.findIndex(ep => ep.number === Number(event.target.value));
    if (index < 0) return notify('该线路没有这一集');
    const target = get('episodes').children[index];
    target.scrollIntoView({block:'center'});
    target.focus({preventScroll:true});
  };

  function notify(text) {
    clearTimeout(noticeTimer);
    get('notice').textContent = text;
    get('notice').hidden = false;
    noticeTimer = setTimeout(() => get('notice').hidden = true, 2800);
  }

  function showRail() {
    const shown = railOpen && !fullscreen();
    get('rail').hidden = !shown;
    get('side').classList.toggle('on',shown);
    get('side').hidden = fullscreen();
    if (shown) get('episodes').querySelector('.on')?.scrollIntoView({block:'nearest'});
  }

  function renderPanel() {
    const ep = current();
    get('label').textContent = isLocal(sources[base]) && sources[base].episodes.length === 1 ? '' : ep.name;
    get('links').hidden = isLocal(sources[base]);
    get('sources').replaceChildren();
    get('auto').classList.toggle('on', auto);
    if (!get('links').hidden) sources.forEach((source,si) => {
      const ei = match(si,ep);
      const locked = source.episodes[ei]?.locked;
      const tail = ei < 0 ? '暂无本集' : locked ? '未开放' : qualities.get(si) || source.episodes.length + ' 集';
      const button = row(get('sources'),source.provider,tail);
      button.classList.toggle('on',si === active.si);
      button.disabled = ei < 0 || !!locked;
      button.onclick = () => chooseLine({si,ei});
    });
    const episodes = sources[base].episodes;
    get('count').textContent = episodes.length;
    get('jump').hidden = episodes.length <= 80;
    const fragment = document.createDocumentFragment();
    const index = visibleIndex();
    episodes.forEach((episode,ei) => {
      const locked = episode.locked && !(auto && candidates(episode).length);
      const label = auto && !locked ? episode.name.split(' · ')[0] : episode.name;
      const button = row(fragment,label);
      if (locked) button.lastChild.innerHTML = icon('lock-keyhole',14);
      if (ei === index) {
        button.classList.add('on');
        button.insertAdjacentHTML('afterbegin',icon('play',13));
      }
      button.onclick = () => {
        if (locked) window.api.openExternal(episode.url);
        else if (ei !== index || phase === 'error') start({si:base,ei},0,auto);
      };
    });
    get('episodes').replaceChildren(fragment);
    get('episodes').children[index]?.scrollIntoView({block:'center'});
    get('next').disabled = !!trial || successor() < 0;
    updateQuality();
  }

  function updateQuality() {
    const height = phase === 'ready' && video.videoHeight ? video.videoHeight + 'P' : '';
    get('provider').textContent = sources[active.si].provider;
    const local = isLocal(sources[active.si]);
    get('quality').querySelector('span').textContent = height || '画质';
    get('quality').querySelector('svg').toggleAttribute('hidden',!auto || !!limit);
    const entries = [new Option(local ? '自动' : '自动 · 优先高清','auto')];
    const tiers = videoTiers(stream?.levels || []);
    if (tiers.length > 1) {
      for (const t of tiers) entries.push(new Option(t.height+'P · 自适应上限','hls:'+t.height));
    }
    if (!local) {
      for (const item of qualityOptions(sources,candidates(current()),key(card))) {
        const currentLine = item.si === active.si;
        if (!currentLine && !item.success) continue;
        const resolution = currentLine ? height : '约 '+item.height+'P';
        entries.push(new Option([resolution,sources[item.si].provider].filter(Boolean).join(' · '),'line:'+item.si));
      }
      entries.push(new Option('重新检测线路','retry'));
    } else if (tiers.length < 2) {
      const only = new Option('当前视频仅提供一种画质','only');
      only.disabled = true;
      entries.push(only);
    }
    quality.replaceChildren(...entries);
    quality.value = limit && tiers.length > 1 ? 'hls:'+limit : auto || local ? 'auto' : 'line:'+active.si;
    quality.disabled = !!trial || phase !== 'ready';
    const selected = get('sources').querySelector('.on small');
    if (height && selected) selected.textContent = height;
  }

  function setCeiling(value) {
    const previous = limit;
    limit = setLimit(stream,value);
    // Re-evaluate buffered fragments on a user change while keeping ABR enabled.
    if (stream && phase === 'ready' && previous !== limit) stream.nextLevel = -1;
    limitSource = limit ? sources[active.si].id : null;
    updateQuality();
  }
  function chooseLine(item) {
    setCeiling(null);
    if (phase !== 'ready' || item.si !== active.si || trial) return start(item,position(),false);
    auto = false;
    alternatives = [];
    base = item.si;
    cancelQuality(key(card));
    options.onSource(base,false);
    renderPanel();
  }
  quality.onchange = () => {
    const [type,n] = quality.value.split(':');
    quality.blur();
    if (type === 'retry') return get('auto').click();
    if (type === 'hls') return setCeiling(Number(n));
    if (type === 'line') {
      const item = candidates(current()).find(item=>item.si===Number(n));
      if (item) chooseLine(item);
      return;
    }
    setCeiling(null);
    if (!auto && !isLocal(sources[active.si])) start(active,position(),true);
  };

  function remember() {
    if (phase !== 'ready' || video.seeking || !(video.currentTime > .1)) return;
    savedAt = video.currentTime;
    onProgress({card,sources,sourceIndex:active.si,episodeIndex:active.ei,position:savedAt,duration:duration()});
  }

  function reset(item, time) {
    remember();
    session.abort();
    session = new AbortController();
    phase = 'loading';
    stream = null;
    if (limitSource !== sources[item.si].id) limit = null;
    active = item;
    pendingTime = time || 0;
    savedAt = -1;
    scrubbing = false;
    clearTimeout(clickTimer);
    clearTimeout(undoTimer);
    get('tracks').disabled = false;
    for (const key of ['error','check','undo','notice','center']) get(key).hidden = true;
    get('spinner').hidden = false;
    get('play').disabled = true;
    renderPanel();
    progress();
    reveal();
  }

  function cancelTrial(restore = false) {
    if (!trial) return;
    const {controller,wasPlaying} = trial;
    trial = null;
    controller.abort();
    cancelQuality(key(card));
    get('check').hidden = true;
    get('tracks').disabled = false;
    if (restore && wasPlaying && !signal.aborted) video.play().catch(()=>{});
    if (restore && phase === 'ready') showPlayState();
  }

  function displayMeasurements(list) {
    qualities.clear();
    for (const item of list) {
      if (item.success !== undefined) {
        qualities.set(item.si,item.success ? '约 '+item.height+'P' : '未出画面');
        options.onMeasure(item,item.success ? item : null);
      }
    }
  }

  async function start(item,time,automatic,refresh = false) {
    const ep = sources[item.si].episodes[item.ei];
    const same = phase === 'ready' && match(item.si,current()) === item.ei;
    runAfterLoad = !same || !!trial?.wasPlaying || !video.paused || video.ended;
    cancelTrial();
    const group = key(card);
    const choices = automatic ? candidates(ep) : ep.locked ? [] : [item];
    if (!choices.length) return notify('本集暂无开放的播放线路。');
    if (!automatic) cancelQuality(group);
    const ranked = qualityOptions(sources,choices,group);
    function begin(list) {
      auto = !!automatic;
      if (!auto || match(base,ep)<0) base = item.si;
      options.onSource(base,auto);
      displayMeasurements(auto ? list : qualityOptions(sources,candidates(ep),group));
      const [best,...rest] = list;
      alternatives = rest;
      play(best,time);
      if (auto && best.success === false) notify('试播未完成，正在直接尝试可用线路');
    }
    if (!automatic || !refresh && (ranked.length === 1 || ranked[0].success ||
        ranked.every(r=>r.success !== undefined))) return begin(ranked);

    // Leave the previous stream intact during an explicit check. Cancellation
    // returns to its exact position and play state without a new network load.
    const controller = new AbortController();
    trial = {controller,wasPlaying:phase==='ready' && !video.paused};
    video.pause();
    get('check').hidden = false;
    get('spinner').hidden = get('center').hidden = true;
    get('tracks').disabled = get('next').disabled = quality.disabled = true;
    const list = get('candidates');
    list.replaceChildren();
    const rows = new Map();
    for (const candidate of ranked) {
      const button = row(list,sources[candidate.si].provider,'直接播放');
      const status = document.createElement('span');
      status.textContent = '试播中…';
      rows.set(candidate.si,status);
      button.insertBefore(status,button.lastChild);
      button.onclick = () => start(candidate,time,false);
    }
    const result = await rank(sources,choices,controller.signal,(candidate,check) => {
      const row = rows.get(candidate.si);
      if (row) row.textContent = check ? check.height + 'P' : '未出画面';
      options.onMeasure(candidate,check);
    },refresh,group);
    if (controller.signal.aborted || signal.aborted) return;
    trial = null;
    get('check').hidden = true;
    begin(result.length ? result : ranked);
  }

  function failed(message) {
    cancelTrial();
    invalidateQuality(sources,active,key(card));
    options.onMeasure(active,null);
    qualities.delete(active.si);
    const t = position();
    if (auto && alternatives.length) {
      play(alternatives.shift(),t);
      notify('当前线路失败，已切换到' + sources[active.si].provider);
      return;
    }
    remember();
    session.abort();
    phase = 'error';
    pendingTime = t;
    get('check').hidden = get('spinner').hidden = get('center').hidden = true;
    get('error').querySelector('span').textContent = message;
    get('error').hidden = false;
    get('play').disabled = quality.disabled = true;
    reveal();
  }

  function switchVoice(group,best) {
    if (trial || phase !== 'ready' || !isVoiceVersion(card,group.card)) {
      notify('请等当前视频准备好后再切换配音');
      return false;
    }
    const updated = indexSources(group.sources);
    const episode = current();
    const choices = qualityOptions(group.sources,updated.candidates(episode),key(group.card));
    if (!choices.length) {
      notify('此配音的对应集数暂未开放，已保留当前播放');
      return false;
    }
    const seconds = position();
    runAfterLoad = !video.paused;
    remember();
    cancelQuality(key(card));
    phase = 'loading';
    session.abort();
    ({card,sources} = group);
    ({match,candidates,next} = updated);
    get('title').textContent = card.title;
    auto = true;
    base = match(best,episode)>=0 ? best : choices[0].si;
    alternatives = choices.slice(1);
    qualities.clear();
    for (const c of choices) if (c.success) qualities.set(c.si,'约 '+c.height+'P');
    play(choices[0],seconds,true);
    return true;
  }

  async function play(item,time,preserve = false) {
    reset(item,time);
    const source = sources[item.si], ep = current();
    const {signal:stop} = session;
    const data = {card,source,sources,episode:ep,index:item.ei,preserve};
    dm.setEpisode(data);
    tracks.setEpisode(data);
    let marks = [], shift = 0;
    const visited = new Set();
    const listen = (event,fn) => video.addEventListener(event,fn,{signal:stop});
    let timer;
    function watch() {
      clearTimeout(timer);
      timer = setTimeout(() => failed('播放超时，请重试或切换线路。'),35000);
    }
    stop.addEventListener('abort',() => clearTimeout(timer),{once:true});
    function updateTracks() {
      if (!stop.aborted) tracks.update();
    }
    function onHls(h) {
      stream = h;
      tracks.setStream(h);
      const E = window.Hls.Events;
      h.on(E.MANIFEST_PARSED,()=>{ if (!stop.aborted) setCeiling(limit); });
      if (settings.skipAds !== false) h.on(E.LEVEL_UPDATED,(_, {details}) => marks = adIntervals(details));
      for (const event of [E.AUDIO_TRACKS_UPDATED,E.SUBTITLE_TRACKS_UPDATED,E.AUDIO_TRACK_SWITCHED,E.SUBTITLE_TRACK_SWITCH]) {
        h.on(event,updateTracks);
      }
    }
    function checkAd(t) {
      const offset = marks.reduce((sum,m) => m.end <= t+.02 ? sum + (m.end-m.start) : sum,0);
      if (shift !== offset) {
        dm.setAdOffset(shift = offset);
        tracks.setAdOffset(shift);
      }
      if (video.paused || video.seeking) return;
      const ad = marks.find(m => m.start <= t && t < m.end-.12 && !visited.has(m.id));
      if (!ad || ad.end > duration()) return;
      visited.add(ad.id);
      seek(ad.end);
      get('undo').hidden = false;
      get('undo').onclick = () => {
        get('undo').hidden = true;
        seek(ad.start);
      };
      clearTimeout(undoTimer);
      undoTimer = setTimeout(() => get('undo').hidden = true,6000);
    }
    watch();
    try {
      const url = await mediaUrl(source,ep);
      if (stop.aborted) return;
      listen('loadedmetadata',() => {
        phase = 'ready';
        get('play').disabled = false;
        video.playbackRate = +get('speed').value;
        if (pendingTime >= 1 && duration() > pendingTime) seek(pendingTime);
        updateTracks();
        updateQuality();
        progress();
      });
      listen('loadeddata',() => {
        if (!runAfterLoad && video.paused) { clearTimeout(timer); showPlayState(); }
      });
      listen('resize',updateQuality);
      listen('durationchange',progress);
      listen('timeupdate',() => {
        if (phase !== 'ready') return;
        if (!video.paused) watch();
        checkAd(video.currentTime);
        progress();
        if (savedAt < 0 || Math.abs(savedAt-video.currentTime) >= 5) remember();
      });
      listen('waiting',() => get('spinner').hidden = video.paused);
      listen('playing',() => { watch(); showPlayState(); });
      listen('pause',() => { clearTimeout(timer); remember(); showPlayState(); });
      listen('ended',() => {
        if (get('autonext').checked && successor() >= 0) get('next').click();
      });
      connect(video,url,stop,{fail:failed,resume:time,onHls});
      if (!stop.aborted && runAfterLoad) await video.play();
    } catch (e) {
      if (stop.aborted || e.name === 'AbortError') return;
      if (e.name === 'NotAllowedError') {
        clearTimeout(timer);
        showPlayState();
      } else failed(errorText(e) || '无法播放，请切换线路。');
    }
  }

  function showPlayState() {
    get('play').innerHTML = icon(video.paused ? 'play' : 'pause',19);
    get('center').hidden = !video.paused || !!trial;
    get('spinner').hidden = true;
    reveal();
  }

  const slider = get('seek');
  const preview = get('timeline').querySelector('output');
  function progress() {
    const total = duration();
    slider.disabled = phase !== 'ready' || !total;
    const t = scrubbing ? +slider.value : position();
    if (!scrubbing) {
      slider.max = total || 1;
      slider.value = t;
    }
    slider.style.setProperty('--played',(total ? 100*t/total : 0)+'%');
    get('clock').textContent = clock(t) + ' / ' + clock(total);
  }
  function seek(t) {
    if (phase === 'ready' && duration()) video.currentTime = Math.min(duration(),Math.max(0,t));
  }
  slider.oninput = () => { scrubbing = true; progress(); };
  slider.onchange = () => { scrubbing = false; seek(+slider.value); };
  slider.onpointerup = slider.onpointercancel = slider.onblur = () => scrubbing = false;
  slider.onpointermove = event => {
    if (!duration()) return;
    const box = slider.getBoundingClientRect();
    const x = Math.min(box.width, Math.max(0,event.clientX-box.left));
    preview.hidden = false;
    preview.style.left = Math.max(36,Math.min(box.width-36,x)) + 'px';
    preview.textContent = clock(duration()*x/box.width);
  };
  slider.onpointerleave = () => preview.hidden = true;

  function volume(v) {
    video.volume = Math.min(1,Math.max(0,v));
    video.muted = false;
    get('volume').value = video.volume;
    get('mute').innerHTML = icon(video.volume ? 'volume-2' : 'volume-x',19);
    localStorage.setItem('player.volume',video.volume);
  }
  volume(+(localStorage.getItem('player.volume') ?? .65));
  let priorVolume = video.volume || .65;
  get('volume').oninput = e => volume(+e.target.value);
  get('mute').onclick = () => {
    if (video.volume) { priorVolume = video.volume; volume(0); }
    else volume(priorVolume);
  };
  const speed = +localStorage.getItem('player.speed');
  get('speed').value = speeds.includes(speed) ? speed : 1;
  get('speed').onchange = e => {
    video.playbackRate = +e.target.value;
    localStorage.setItem('player.speed',video.playbackRate);
  };
  get('play').onclick = get('center').onclick = () => {
    if (phase !== 'ready' || trial) return;
    if (video.paused) video.play().catch(() => {});
    else video.pause();
  };
  get('hit').onclick = () => {
    clearTimeout(clickTimer);
    if (!tracks.closePanel() && !dm.closePanel()) clickTimer = setTimeout(() => get('play').click(),225);
  };
  get('hit').ondblclick = () => { clearTimeout(clickTimer); get('full').click(); };
  get('side').onclick = () => {
    railOpen = !railOpen;
    localStorage.setItem('player.side',railOpen);
    showRail();
  };
  get('full').onclick = async () => {
    try {
      if (fullscreen()) await document.exitFullscreen();
      else await player.requestFullscreen();
    } catch {
      if (!signal.aborted) notify('无法切换全屏，请稍后再试');
    }
  };
  document.addEventListener('fullscreenchange',() => {
    get('full').innerHTML = icon(fullscreen() ? 'minimize':'maximize',19);
    showRail();
    reveal();
  },{signal});
  function reveal() {
    clearTimeout(quietTimer);
    player.classList.remove('afp-quiet');
    if (fullscreen() && !video.paused) {
      quietTimer = setTimeout(() => {
        if (!controls.matches(':hover') && !controls.querySelector('input[type=text]:focus, input:not([type]):focus') &&
            !stage.matches('.dm-open,.tracks-open') && !trial && !scrubbing &&
            !get('header').matches(':hover')) player.classList.add('afp-quiet');
      },3100);
    }
  }
  player.onpointermove = reveal;
  player.addEventListener('click',e => e.target.closest('button')?.blur());
  document.addEventListener('keydown',e => {
    if (e.defaultPrevented || e.ctrlKey || e.altKey || e.metaKey || document.querySelector('dialog[open]')) return;
    if (e.key === 'Escape') {
      if (e.repeat) return;
      e.preventDefault();
      if (trial) { get('recheck-cancel').click(); return; }
      if (!tracks.closePanel() && !dm.closePanel()) {
        if (fullscreen()) document.exitFullscreen();
        else options.onClose();
      }
      return;
    }
    if (trial || stage.matches('.dm-open,.tracks-open') || e.target.closest('input:not([type=range]), textarea, select, [contenteditable]')) return;
    switch (e.key.toLowerCase()) {
      case ' ': get('play').click(); break;
      case 'arrowleft': seek(video.currentTime-10); break;
      case 'arrowright': seek(video.currentTime+10); break;
      case 'arrowup': volume(video.volume+.05); break;
      case 'arrowdown': volume(video.volume-.05); break;
      case 'd': dm.toggle(); break;
      case 'm': get('mute').click(); break;
      case 'f': get('full').click(); break;
      default: return;
    }
    e.preventDefault();
    reveal();
  },{signal});

  showRail();
  start(active,options.resume,auto);
  window.addEventListener('beforeunload',remember,{signal});
  return {
    switchVoice,
    importSubtitle:file => tracks.importSubtitle(file),
    importDanmu:file => dm.importDanmu(file),
    destroy() {
      if (signal.aborted) return;
      remember();
      cancelTrial();
      cancelQuality(key(card));
      lifetime.abort();
      session.abort();
      [noticeTimer,quietTimer,clickTimer,undoTimer].forEach(clearTimeout);
      dm.destroy();
      tracks.destroy();
      if (fullscreen()) document.exitFullscreen().catch(() => {});
      root.replaceChildren();
    }
  };
}
