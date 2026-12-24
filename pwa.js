/* Vacation Destinations: automatic, version-aware PWA updates.
   GitHub Pages writes the deployed revision into pwa-release.json. */
(() => {
  'use strict';
  const script = document.currentScript;
  if (!script || !window.isSecureContext) return;
  const root = new URL('.', script.src);
  const releaseURL = new URL('pwa-release.json', root);
  const workerURL = new URL('service-worker.js', root);
  const key = 'vd-pwa-release:' + root.pathname;
  const reloadKey = '__vd_app_update';
  const UPDATE_INTERVAL = 60_000;
  const memory = new Map(), dirtyForms = new Set();
  let registration = null, registrationReady = Promise.resolve(null);
  let checking = false, updating = false, refreshing = false, lastCheck = 0;
  let pending = null, notice = null;

  function read(k) {
    try { return localStorage.getItem(k) ?? memory.get(k) ?? null; }
    catch { return memory.get(k) ?? null; }
  }
  function write(k, value) {
    memory.set(k, value);
    try { localStorage.setItem(k, value); } catch { /* Private storage: this tab still works. */ }
  }
  function parseRelease(value) {
    if (!value || typeof value.revision !== 'string' ||
        !/^[a-zA-Z0-9._-]{7,100}$/.test(value.revision) ||
        !Number.isFinite(Number(value.builtAt))) return null;
    return {revision:value.revision, builtAt:Number(value.builtAt)};
  }
  function knownRelease() {
    try { return parseRelease(JSON.parse(read(key) || 'null')); } catch { return null; }
  }
  function remember(release) {
    const known = knownRelease();
    if (!known || known.builtAt <= release.builtAt) write(key, JSON.stringify(release));
  }
  // Keep a per-page baseline: updating another tab must not hide this tab's update.
  let loaded = knownRelease();
  const address = new URL(location.href);
  if (address.searchParams.has(reloadKey)) {
    address.searchParams.delete(reloadKey);
    history.replaceState(history.state, '', address.href);
  }

  function markDirty(event) {
    const form = event.target?.closest?.('form');
    if (form) dirtyForms.add(form);
  }
  document.addEventListener('input', markDirty, true);
  document.addEventListener('change', markDirty, true);
  document.addEventListener('reset', event => dirtyForms.delete(event.target), true);

  function safeToRefresh() {
    if (document.visibilityState === 'hidden' || navigator.onLine === false) return false;
    // Preserve checkout, cart, payment-return and auth/recovery sessions in flight.
    if (/(?:^|\/)(?:cart|checkout|payment-return)(?:\.html)?\/?$/i.test(location.pathname)) return false;
    if (/[?&#](?:access_token|refresh_token|code|type)=/i.test(location.search + location.hash)) return false;
    if (document.querySelector('dialog[open], [aria-modal="true"], form[aria-busy="true"]')) return false;
    for (const form of dirtyForms) {
      if (!form.isConnected || form.closest('dialog:not([open])')) dirtyForms.delete(form);
      else return false;
    }
    return !document.activeElement?.matches?.('input, textarea, select, [contenteditable="true"]');
  }
  function removeNotice() { notice?.remove(); notice = null; }
  function showNotice() {
    if (notice) return;
    notice = document.createElement('aside');
    notice.className = 'vd-pwa-update';
    notice.setAttribute('role', 'status');
    notice.setAttribute('aria-live', 'polite');
    notice.innerHTML = '<div class="vd-pwa-update-main"><img alt="" width="44" height="44"><div><h2>New update available</h2><p>Updating automatically…</p></div></div>';
    notice.querySelector('img').src = new URL('pwa-icons/icon-192.png', root).href;
    document.body.append(notice);
  }
  const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
  async function latestRelease() {
    const url = new URL(releaseURL);
    url.searchParams.set('check', String(Date.now()));
    const response = await fetch(url, {cache:'no-store', credentials:'same-origin'});
    return response.ok ? parseRelease(await response.json()) : null;
  }
  async function waitForInstall(worker) {
    if (!worker || ['installed','activated','redundant'].includes(worker.state)) return;
    await new Promise(resolve => {
      const stop = () => { clearTimeout(timer); worker.removeEventListener('statechange', changed); resolve(); };
      const changed = () => { if (['installed','activated','redundant'].includes(worker.state)) stop(); };
      const timer = setTimeout(stop, 8000);
      worker.addEventListener('statechange', changed);
      changed();
    });
  }
  async function activateWaiting(worker) {
    if (!worker) return;
    await new Promise((resolve, reject) => {
      const finish = () => {
        clearTimeout(timer);
        navigator.serviceWorker.removeEventListener('controllerchange', finish);
        resolve();
      };
      const timer = setTimeout(() => {
        navigator.serviceWorker.removeEventListener('controllerchange', finish);
        if (worker.state === 'activated') resolve();
        else reject(new Error('Worker activation pending'));
      }, 8000);
      navigator.serviceWorker.addEventListener('controllerchange', finish, {once:true});
      try { worker.postMessage({type:'VD_ACTIVATE_UPDATE'}); }
      catch (error) {
        clearTimeout(timer);
        navigator.serviceWorker.removeEventListener('controllerchange', finish);
        reject(error);
      }
    });
  }
  async function applyUpdate() {
    if (updating || refreshing || !pending || !safeToRefresh()) return;
    updating = true;
    try {
      const latest = await latestRelease();
      if (!latest || latest.builtAt < pending.builtAt || latest.revision === loaded?.revision) return;
      pending = latest;
      const reg = registration || await registrationReady;
      if (reg) {
        await reg.update();
        await waitForInstall(reg.installing);
        if (reg.installing) return; // Retry instead of reloading against a half-installed release.
        if (!safeToRefresh()) return;
        if (reg.waiting) await activateWaiting(reg.waiting);
      }
      if (!safeToRefresh()) return;
      showNotice();
      await sleep(1400);
      if (!safeToRefresh()) return;
      remember(latest);
      const next = new URL(location.href);
      next.searchParams.set(reloadKey, latest.revision);
      refreshing = true;
      location.replace(next.href);
      // Navigation is in progress; do not start a second update in this document.
      return;
    } catch { refreshing = false; /* Offline or mid-deploy: automatically retry on next check. */ }
    finally {
      if (!refreshing) removeNotice();
      updating = false;
    }
  }
  async function check(force = false) {
    if (checking || updating || refreshing || document.visibilityState === 'hidden' ||
        (!force && Date.now() - lastCheck < 10000)) return;
    checking = true;
    lastCheck = Date.now();
    try {
      const release = await latestRelease();
      if (!release) return;
      if ((loaded && release.builtAt < loaded.builtAt) ||
          (pending && release.builtAt < pending.builtAt)) return;
      if (!loaded) { loaded = release; remember(release); return; } // First visit/install is silent.
      if (loaded.revision === release.revision) return;
      pending = release;
    } catch { /* Retry when online or when the app returns to the foreground. */ }
    finally { checking = false; }
    if (pending) void applyUpdate();
  }

  if ('serviceWorker' in navigator) {
    registrationReady = navigator.serviceWorker.register(workerURL.href, {scope:root.pathname, updateViaCache:'none'})
      .then(reg => {
        registration = reg;
        reg.addEventListener('updatefound', () => {
          const worker = reg.installing;
          if (worker) worker.addEventListener('statechange', () => {
            if (worker.state === 'installed') void check(true);
          });
        });
        return reg;
      }).catch(() => null);
    registrationReady.then(() => check(true));
  }
  // An open app polls; a suspended Home Screen app checks as soon as it is reopened.
  void check(true);
  window.addEventListener('focus', () => check(true));
  window.addEventListener('online', () => check(true));
  window.addEventListener('pageshow', () => check(true));
  window.addEventListener('hashchange', () => { if (pending) void applyUpdate(); });
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') void check(true); });
  document.addEventListener('focusout', () => { if (pending) setTimeout(() => applyUpdate(), 250); });
  document.addEventListener('close', () => { if (pending) setTimeout(() => applyUpdate(), 250); }, true);
  setInterval(() => { if (pending) void applyUpdate(); else void check(); }, UPDATE_INTERVAL);
})();
