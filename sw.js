const SHELL = 'funambola-shell-v14';
const root = new URL('./', self.location.href).href;

self.addEventListener('install', event => {
  event.waitUntil(caches.open(SHELL)
    .then(cache => cache.addAll([root, './circus-clown.webp', './icon-192.png', './icon-512.png', './manifest.webmanifest']))
    .then(() => self.skipWaiting()));
});

self.addEventListener('activate', event => {
  event.waitUntil(Promise.all(['funambola-shell-v13', 'funambola-shell-v12', 'funambola-shell-v11', 'funambola-shell-v10', 'funambola-shell-v9', 'funambola-shell-v8', 'funambola-shell-v7', 'funambola-shell-v6', 'funambola-shell-v5', 'funambola-shell-v1', 'funambola-shell-v2', 'funambola-shell-v3', 'funambola-shell-v4'].map(key => caches.delete(key)))
    .then(() => self.clients.claim()));
});

self.addEventListener('fetch', event => {
  if (event.request.mode !== 'navigate' || !event.request.url.startsWith(root)) return;
  event.respondWith(fetch(event.request, {cache: 'no-cache'}).catch(async () => (await caches.match(root)) || Response.error()));
});

// Keep badge state across service-worker restarts, separately from the cached shell.
const pushStateCache='funambola-push-state-v1';
async function readPushState(){const c=await caches.open(pushStateCache);const r=await c.match(new URL('push-state',root).href);return r?await r.json():{pending:[],enabled:true}}
async function writePushState(state){const c=await caches.open(pushStateCache);await c.put(new URL('push-state',root).href,new Response(JSON.stringify(state)));if(self.navigator.setAppBadge){try{if(state.pending.length)await self.navigator.setAppBadge(state.pending.length);else await self.navigator.clearAppBadge()}catch{}}}
self.addEventListener('push',event=>{
 event.waitUntil((async()=>{
  let data;try{data=event.data?.json()||{}}catch{data={}}
  const state=await readPushState();if(state.enabled===false)return;
  if(state.userId&&data.userId&&state.userId!==data.userId)return;
  const targets=['chat','entrenos','calendario','buzon','acceso','notificaciones','cuotas'];
  const target=targets.includes(data.target)?data.target:'notificaciones',id=typeof data.id==='string'?data.id:'general';
  if(!state.pending.includes(id))state.pending.push(id);state.pending=state.pending.slice(-100);await writePushState(state);
  await self.registration.showNotification(data.title||'Novedad · Funámbola',{body:data.body||'Hay novedades en la asociación.',icon:new URL('icon-192.png',root).href,badge:new URL('icon-192.png',root).href,tag:'funambola-'+id,data:{target,id},renotify:false});
 })());
});
self.addEventListener('notificationclick',event=>{
 event.notification.close();event.waitUntil((async()=>{
  const state=await readPushState();state.pending=state.pending.filter(id=>id!==event.notification.data?.id);await writePushState(state);
  const u=new URL(root);u.searchParams.set('push',event.notification.data?.target||'notificaciones');u.searchParams.set('notice',event.notification.data?.id||'');
  const windows=await self.clients.matchAll({type:'window',includeUncontrolled:true});
  const existing=windows.find(c=>c.url.startsWith(root));if(existing){await existing.navigate(u.href);await existing.focus()}else await self.clients.openWindow(u.href);
 })());
});
self.addEventListener('message',event=>{
 if(!['PUSH_ACCOUNT','PUSH_CLEAR','PUSH_READ'].includes(event.data?.type))return;
 event.waitUntil((async()=>{const state=await readPushState();if(event.data.type==='PUSH_ACCOUNT'){state.enabled=true;state.userId=event.data.userId;state.pending=[]}else if(event.data.type==='PUSH_READ'){state.pending=state.pending.filter(id=>id!==event.data.id)}else{state.pending=[];state.enabled=false;state.userId=null;const notifications=await self.registration.getNotifications();notifications.forEach(n=>n.close())}await writePushState(state)})());
});
