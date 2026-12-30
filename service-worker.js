---
layout: null
---
/* Built automatically by GitHub Pages; no manual version bump is needed.
   Network-only navigation and static assets: never cache reservations, login or payment data. */
'use strict';
{% assign vd_fallback_revision = site.time | date: "%s" %}
{% capture vd_revision %}{{ site.github.build_revision | default: vd_fallback_revision | strip }}{% endcapture %}
const BUILD = {{ vd_revision | jsonify }};
const SCOPE = new URL(self.registration.scope);
const STATIC = /\.(?:js|mjs|css|png|jpe?g|webp|avif|svg|ico|woff2?|ttf|webmanifest)$/i;
self.addEventListener('install', () => { /* The next worker waits until the app safely activates it or old tabs close. */ });
self.addEventListener('activate', event => event.waitUntil(self.clients.claim()));
self.addEventListener('message', event => {
  if (event.data?.type === 'VD_ACTIVATE_UPDATE') event.waitUntil(self.skipWaiting());
});
self.addEventListener('fetch', event => {
  const request = event.request;
  if (request.method !== 'GET' || request.headers.has('Range')) return;
  const url = new URL(request.url);
  if (url.origin !== SCOPE.origin || !url.pathname.startsWith(SCOPE.pathname)) return;
  // Do not intercept API requests, OAuth calls, payments, or anything cross-origin.
  if (request.mode !== 'navigate' && !STATIC.test(url.pathname)) return;
  if (request.mode === 'navigate') {
    event.respondWith(fetch(request, {cache:'no-store'}).catch(() => new Response(
      '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Offline | Vacation Destinations</title><style>body{font:16px system-ui,sans-serif;color:#073844;background:#fffdf8;margin:0;padding:32px;display:grid;min-height:80vh;align-content:center}h1{color:#006058}a{color:#006058;font-weight:bold}</style><h1>You’re offline</h1><p>Connect to the internet to access Vacation Destinations and refresh the page.</p><p><a href="">Try again</a></p></html>',
      {status:503, headers:{'Content-Type':'text/html; charset=utf-8','Cache-Control':'no-store'}}
    )));
    return;
  }
  // Let the browser handle images directly, including Safari's installed-app image pipeline.
  if (request.destination === 'image' || /\.(?:png|jpe?g|webp|avif|svg|ico)$/i.test(url.pathname)) return;
  // Assets use a deployment-specific URL, avoiding stale browser/CDN copies after a revision.
  // No CacheStorage is used; the application never saves private responses for offline use.
  url.searchParams.set('__vd_build', BUILD);
  event.respondWith(fetch(new Request(url.href, request), {cache:'no-store'}).catch(() => fetch(request, {cache:'no-store'})));
});
 
// Never place personal guest details on a device's lock screen.
self.addEventListener('push',event=>{
 let msg={};try{msg=event.data?.json()||{}}catch{}
 const routes=['reservations','inquiries','appointments','payments','email'];
 const route=routes.includes(msg.route)?msg.route:'dashboard';
 event.waitUntil(self.registration.showNotification(String(msg.title||'Vacation Destinations').slice(0,100),{
  body:String(msg.body||'Open the admin app to review an update.').slice(0,180),tag:String(msg.tag||'vd-update'),icon:new URL('pwa-icons/icon-192.png',SCOPE).href,
  badge:new URL('pwa-icons/icon-192.png',SCOPE).href,data:{route}
 }));
});
self.addEventListener('notificationclick',event=>{
 event.notification.close();
 const allowed=['reservations','inquiries','appointments','payments','email','dashboard'];
 const route=allowed.includes(event.notification.data?.route)?event.notification.data.route:'dashboard';
 const u=new URL('#'+route,SCOPE).href;
 event.waitUntil((async()=>{
  for(const c of await self.clients.matchAll({type:'window',includeUncontrolled:true})){
   if(c.url.startsWith(SCOPE.href)){await c.navigate(u);return c.focus();}
  }
  return self.clients.openWindow(u);
 })());
});
