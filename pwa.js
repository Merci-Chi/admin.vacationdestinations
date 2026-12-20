/* Vacation Destinations: version-aware installable web app.
   GitHub Pages writes the deployed revision into pwa-release.json at build time. */
(() => {
  'use strict';
  const script = document.currentScript;
  if (!script || !window.isSecureContext) return;
  const root = new URL('.', script.src);
  const releaseURL = new URL('pwa-release.json', root);
  const workerURL = new URL('service-worker.js', root);
  const key = 'vd-pwa-release:' + root.pathname;
  const notifiedKey = key + ':notified';
  const reloadKey = '__vd_app_update';
  const UPDATE_INTERVAL = 60_000;
  let registration = null, checking = false, lastCheck = 0, updating = false;
  let current = null, pending = null, notice = null, updateButton = null;
  const memory = new Map();
  function read(k) {
    try { return localStorage.getItem(k) ?? memory.get(k) ?? null; }
    catch { return memory.get(k) ?? null; }
  }
  function write(k, value) {
    memory.set(k, value);
    try { localStorage.setItem(k, value); } catch { /* Private storage: current session still works. */ }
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
  function remember(release) { write(key, JSON.stringify(release)); }
  // Remove the one-use cache-busting parameter without changing other checkout/auth parameters.
  const address = new URL(location.href);
  if (address.searchParams.has(reloadKey)) {
    address.searchParams.delete(reloadKey);
    history.replaceState(history.state, '', address.href);
  }
  function removeNotice() { notice?.remove(); notice = null; updateButton = null; }
  function show(release) {
    pending = release;
    if (notice) { write(notifiedKey, release.revision); return; } // The open notice applies the newest revision.
    if (read(notifiedKey) === release.revision) return;
    write(notifiedKey, release.revision);
    notice = document.createElement('aside');
    notice.className = 'vd-pwa-update';
    notice.setAttribute('role', 'region');
    notice.setAttribute('aria-label', 'Application update');
    notice.innerHTML = '<div class="vd-pwa-update-main"><img alt="" width="44" height="44"><div><h2>Update available</h2><p>A new version is ready. Save any unfinished work before updating.</p></div></div><div class="vd-pwa-update-actions"><button type="button" data-vd-later>Later</button><button type="button" data-vd-update>Update now</button></div><div class="vd-pwa-update-status" role="status" aria-live="polite"></div>';
    notice.querySelector('img').src = new URL('pwa-icons/icon-192.png', root).href;
    updateButton = notice.querySelector('[data-vd-update]');
    notice.querySelector('[data-vd-later]').addEventListener('click', () => {
      // Do not repeatedly display the same release on future launches.
      removeNotice();
    });
    updateButton.addEventListener('click', applyUpdate);
    document.body.append(notice);
  }
  function reload(release) {
    // A client may have closed the notice in another tab; retain its latest observed deployment.
    remember(release);
    write(notifiedKey, release.revision);
    const next = new URL(location.href);
    next.searchParams.set(reloadKey, release.revision);
    location.replace(next.href);
  }
  async function waitForInstall(worker) {
    if (!worker || ['installed','activated','redundant'].includes(worker.state)) return;
    await new Promise(resolve => {
      const stop = () => { clearTimeout(timer); worker.removeEventListener('statechange', changed); resolve(); };
      const changed = () => { if (['installed','activated','redundant'].includes(worker.state)) stop(); };
      const timer = setTimeout(stop, 5000);
      worker.addEventListener('statechange', changed);
      changed();
    });
  }
  async function activateWaiting(worker) {
    await new Promise(resolve => {
      // Only the tab whose user chose Update now reloads. Other tabs keep their work.
      const finish = () => { clearTimeout(timer); navigator.serviceWorker.removeEventListener('controllerchange', finish); resolve(); };
      const timer = setTimeout(finish, 5000);
      navigator.serviceWorker.addEventListener('controllerchange', finish, {once:true});
      try { worker.postMessage({type:'VD_ACTIVATE_UPDATE'}); } catch { finish(); }
    });
  }
  async function applyUpdate() {
    if (updating || !pending) return;
    let target = pending;
    updating = true;
    if (updateButton) { updateButton.disabled = true; updateButton.textContent = 'Updating…'; }
    if (notice) {
      notice.querySelector('[data-vd-later]').disabled = true;
      notice.querySelector('[role=status]').textContent = 'Getting the latest version…';
    }
    try {
      if (navigator.onLine === false) throw new Error('Offline');
      const url = new URL(releaseURL);
      url.searchParams.set('check', String(Date.now()));
      const response = await fetch(url, {cache:'no-store', credentials:'same-origin'});
      const latest = response.ok ? parseRelease(await response.json()) : null;
      if (!latest || latest.builtAt < target.builtAt) throw new Error('Release unavailable');
      target = latest;
      if (registration) {
        await registration.update().catch(() => {});
        await waitForInstall(registration.installing);
        if (registration.waiting) await activateWaiting(registration.waiting);
      }
      // No application data is cleared. The worker does not store private responses.
      reload(target);
    } catch {
      // A network interruption must not reset the user's session or swallow an update.
      updating = false;
      if (updateButton) { updateButton.disabled = false; updateButton.textContent = 'Try again'; }
      if (notice) {
        notice.querySelector('[data-vd-later]').disabled = false;
        notice.querySelector('[role=status]').textContent = 'Could not update. Check your connection and try again.';
      }
    }
  }
  async function check(force = false) {
    if (checking || updating || document.visibilityState === 'hidden' ||
        (!force && Date.now() - lastCheck < 10000)) return;
    checking = true;
    lastCheck = Date.now();
    try {
      const url = new URL(releaseURL);
      url.searchParams.set('check', String(Date.now()));
      const response = await fetch(url, {cache:'no-store', credentials:'same-origin'});
      if (!response.ok) return;
      const release = parseRelease(await response.json());
      if (!release) return;
      const previous = knownRelease();
      // Do not mistake a lagging edge cache for a newer deployment.
      if ((current && release.builtAt < current.builtAt) ||
          (previous && release.builtAt < previous.builtAt)) return;
      current = release;
      if (!previous) { remember(release); return; } // Initial visit/install is silent.
      if (previous.revision === release.revision) {
        if (notice && !updating) removeNotice();
        return;
      }
      show(release);
      if (registration) registration.update().catch(() => {});
    } catch { /* Offline or temporarily mid-deploy: retry on focus/next interval. */ }
    finally { checking = false; }
  }
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.register(workerURL.href, {scope:root.pathname, updateViaCache:'none'})
      .then(reg => {
        registration = reg;
        // The first installation never triggers a popup; only the release check can do so.
        reg.addEventListener('updatefound', () => {
          const worker = reg.installing;
          if (worker) worker.addEventListener('statechange', () => {
            if (worker.state === 'installed') check(true);
          });
        });
        check(true);
      }).catch(() => { check(true); });
  }
  // Open browsers and Home Screen apps detect deployments while open or when reopened.
  check(true);
  window.addEventListener('focus', () => check());
  window.addEventListener('online', () => check(true));
  window.addEventListener('pageshow', () => check());
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') check(); });
  window.addEventListener('storage', event => {
    if (event.key === key && pending && knownRelease()?.revision === pending.revision && !updating) removeNotice();
  });
  setInterval(() => check(), UPDATE_INTERVAL);
})();
