import {createQualityPicker} from './quality.mjs';
import {isLocal, byQuality} from './player-core.mjs';

export async function mediaUrl(source, episode) {
  if (episode.locked) throw new Error('本集需在原站授权。');
  const {url} = isLocal(source) ? episode : await window.api.resolve(episode);
  if (/^https:\/\//i.test(url) || (source.id.startsWith('file:') && /^file:\/\/\//i.test(url))) return url;
  throw new Error('没有可播放的地址，请切换线路。');
}

export function connect(video, url, signal, {fail, resume = 0, probe = false, onHls}) {
  let hls;
  signal.addEventListener('abort', () => {
    hls?.destroy();
    video.pause();
    video.removeAttribute('src');
    video.load();
  }, {once:true});
  video.addEventListener('error', () => {
    if (!video.error) return;
    fail(url.startsWith('file:') ? '无法播放本地视频，请检查文件路径及编码格式。' :
      '视频加载失败或编码不受支持，请重试或切换线路。');
  }, {signal});
  if (/\.m3u8(?:$|[?#])/i.test(url) && window.Hls?.isSupported()) {
    const Hls = window.Hls;
    hls = new Hls({autoStartLoad:false, maxBufferLength:probe ? 2 : 24, backBufferLength:30});
    hls.on(Hls.Events.ERROR, (_, e) => {
      if (e.fatal) fail('无法加载视频流，请重试或切换线路。');
    });
    // Let playback apply a remembered quality ceiling before choosing the first segment.
    onHls?.(hls);
    hls.on(Hls.Events.MANIFEST_PARSED, (_, {levels}) => {
      // Begin with the largest advertised rendition. ABR can adapt afterwards.
      if (levels.length) {
        const ranked = levels.map(({width, height, bitrate}, i) => ({width, height, bitrate, i, elapsed:0}));
        const cap = hls.autoLevelCapping;
        hls.startLevel = ranked.filter(level => !(cap >= 0) || level.i <= cap).sort(byQuality)[0].i;
      }
      hls.startLoad(resume > 0 ? resume : -1);
    });
    hls.attachMedia(video);
    hls.loadSource(url);
  } else {
    video.src = url;
  }
}

function probeOne(sources, item, stop) {
  const started = performance.now();
  const source = sources[item.si], episode = source.episodes[item.ei];
  return new Promise(resolve => {
    const controller = new AbortController();
    const signal = controller.signal;
    const cancel = () => finish(null);
    function finish(result) {
      if (signal.aborted) return;
      stop.removeEventListener('abort', cancel);
      controller.abort();
      resolve(result);
    }
    stop.addEventListener('abort', cancel, {once:true});
    mediaUrl(source, episode).then(url => {
      if (signal.aborted) return;
      const video = document.createElement('video');
      video.muted = true;
      let stream;
      video.addEventListener('loadeddata', () => {
        const width = video.videoWidth, height = video.videoHeight;
        const level = stream?.levels[stream.currentLevel];
        const bitrate = level?.averageBitrate || level?.bitrate || 0;
        finish(width && height ? {success:true, width, height, bitrate, elapsed:performance.now()-started} : null);
      }, {signal});
      connect(video, url, signal, {probe:true, fail:cancel, onHls:h => stream = h});
      video.play().catch(cancel);
    }).catch(cancel);
  });
}

export const {cancelQuality, invalidateQuality, qualityOptions, preloadQuality, rank} = createQualityPicker(probeOne);
