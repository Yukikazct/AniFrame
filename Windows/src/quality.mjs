import {QualityCache, route, samples} from './quality-cache.mjs';

// All overlapping windows of work share four decoder slots, even while a
// previous measurement is winding down after navigation.
export function createQualityPicker(probe, cache = new QualityCache(), timeout = 15000) {
  const pending = new Map();
  const queue = [];
  let active = 0;
  function runNext() {
    while (active < 4 && queue.length) {
      const {sources, item, signal, resolve} = queue.shift();
      if (signal.aborted) { resolve(null); continue; }
      active++;
      probe(sources, item, signal).then(resolve, () => resolve(null)).finally(() => {
        active--;
        runNext();
      });
    }
  }
  function enqueue(sources, item, signal) {
    return new Promise(resolve => {
      queue.push({sources, item, signal, resolve});
      runNext();
    });
  }

  function cancelQuality(group) {
    pending.get(group)?.controller.abort();
    pending.delete(group);
  }
  function invalidateQuality(sources, item, group) {
    cancelQuality(group);
    const key = route(sources, item, group);
    if (key) cache.store([[key, null]]);
  }
  const qualityOptions = (sources, candidates, group) => cache.ranked(sources, candidates, group);

  function measure(sources, missing, group, signal) {
    const controller = new AbortController();
    const deadline = new AbortController();
    const aborted = AbortSignal.any([signal, controller.signal]);
    const stop = AbortSignal.any([aborted, deadline.signal]);
    const batch = {controller, aborted, results:new Map(), listeners:new Set()};
    pending.set(group, batch);
    const timer = setTimeout(() => deadline.abort(), timeout);
    batch.done = Promise.all(missing.map(async item => {
      const check = await enqueue(sources, item, stop);
      if (aborted.aborted) return;
      const key = route(sources, item, group);
      batch.results.set(key, check);
      for (const update of batch.listeners) update(key, check);
    })).then(() => {
      // Publish the whole batch at once so an early 360p response cannot
      // outrank a 1080p stream that is still loading.
      if (!aborted.aborted) cache.store(batch.results);
    }).finally(() => {
      clearTimeout(timer);
      if (pending.get(group) === batch) pending.delete(group);
    });
    return batch;
  }

  async function select(sources, candidates, group, signal, report = () => {}, refresh, background) {
    if (signal.aborted) return [];
    if (refresh) cancelQuality(group);
    const reported = new Set();
    const items = new Map();
    let options = qualityOptions(sources, candidates, group);
    for (const item of options) {
      const k = route(sources, item, group);
      if (k) items.set(k, item);
    }
    // Background probes may use another episode or a different source order.
    // Notify the UI with the current episode's indices instead of sample indices.
    function publish(k, check) {
      const item = items.get(k);
      if (!item || reported.has(k) || signal.aborted) return;
      reported.add(k);
      report({si:item.si, ei:item.ei}, check);
    }
    if (!refresh) {
      for (const item of options) {
        if (item.success !== undefined) publish(route(sources, item, group), item.success ? item : null);
      }
    }
    if (options.length < 2 && !refresh || !items.size) return signal.aborted ? [] : options;
    while (!signal.aborted) {
      if (!refresh && !background && options[0]?.success) break;
      const missing = options.filter(item => (refresh || item.success === undefined) && route(sources, item, group));
      if (!missing.length) break;
      const previous = pending.get(group);
      const joined = previous && !previous.aborted.aborted;
      const batch = joined ? previous : measure(sources, missing, group, signal);
      for (const [k, check] of batch.results) publish(k, check);
      batch.listeners.add(publish);
      let abort;
      try {
        await Promise.race([batch.done, new Promise(resolve => {
          abort = resolve;
          if (signal.aborted) resolve();
          else signal.addEventListener('abort', resolve, {once:true});
        })]);
      } finally {
        signal.removeEventListener('abort', abort);
        batch.listeners.delete(publish);
      }
      if (signal.aborted || batch.controller.signal.aborted) return [];
      options = qualityOptions(sources, candidates, group);
      if (!joined) break;
    }
    return signal.aborted ? [] : options;
  }

  function preloadQuality(sources, preferred, group, signal, report) {
    return select(sources, samples(sources, preferred), group, signal, report, false, true);
  }

  function rank(sources, candidates, signal, report, refresh = false, group) {
    return select(sources, candidates, group, signal, report, refresh, false);
  }

  return {cancelQuality, invalidateQuality, qualityOptions, preloadQuality, rank};
}
