const supported=()=>globalThis.isSecureContext&&'serviceWorker' in navigator&&'PushManager' in window&&'Notification' in window;
function keyBytes(value){const str=value.replace(/-/g,'+').replace(/_/g,'/');return Uint8Array.from(atob(str+'='.repeat((4-str.length%4)%4)),c=>c.charCodeAt(0));}
async function registration(){const r=await navigator.serviceWorker.getRegistration();if(!r)throw Error('Install or refresh the app before enabling notifications.');return r;}
export async function notificationStatus(db){
 if(!supported())return 'unsupported';
 if(Notification.permission==='denied')return 'denied';
 const reg=await navigator.serviceWorker.getRegistration(),sub=await reg?.pushManager.getSubscription();
 if(!sub)return 'off';
 const {data,error}=await db.from('vd_push_subscriptions').select('id').eq('endpoint',sub.endpoint).maybeSingle();
 return !error&&data?'on':'off';
}
export async function enableNotifications(db){
 if(!supported())throw Error('Push notifications are not supported here. On iPhone or iPad, install the app on your Home Screen first.');
 const permission=await Notification.requestPermission();
 if(permission!=='granted')throw Error('Notification permission was not granted. You can change it in your device settings.');
 const reg=await registration();
 const {data:key,error:ke}=await db.rpc('vd_push_public_key');if(ke||!key)throw Error('The notification service is not ready. Try again shortly.');
 let sub=await reg.pushManager.getSubscription();
 if(sub){
  const {data:existing}=await db.from('vd_push_subscriptions').select('id').eq('endpoint',sub.endpoint).maybeSingle();
  if(existing)return;
  await sub.unsubscribe();sub=null;
 }
 sub=await reg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:keyBytes(key)});
 const json=sub.toJSON();
 const {error}=await db.from('vd_push_subscriptions').insert({endpoint:sub.endpoint,p256dh:json.keys.p256dh,auth_key:json.keys.auth});
 if(error){await sub.unsubscribe();throw Error('Unable to register this device. Please try again.');}
}
export async function disableNotifications(db){
 if(!supported())return;
 const reg=await navigator.serviceWorker.getRegistration(),sub=await reg?.pushManager.getSubscription();
 if(!sub)return;
 const {error}=await db.from('vd_push_subscriptions').delete().eq('endpoint',sub.endpoint);
 await sub.unsubscribe();
 if(error)throw Error('Device permission was removed, but notification registration could not be deleted.');
}
