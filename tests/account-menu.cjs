const {JSDOM}=require('jsdom'),assert=require('node:assert/strict');
(async()=>{
 const dom=new JSDOM('<div id="app"></div><dialog id="dialog"></dialog><div id="toast"></div>',{url:'http://localhost/'});
 const w=dom.window;Object.assign(global,{document:w.document,window:w,location:w.location,localStorage:w.localStorage,FormData:w.FormData,HTMLImageElement:w.HTMLImageElement});
 const q=s=>{const e=document.querySelector(s);assert.ok(e,s);return e};
 const wait=()=>new Promise(r=>setTimeout(r,40));
 await import('../app.js');await wait();
 const site=q('.website');assert.equal(site.tagName,'BUTTON');assert.equal(site.disabled,true);assert.equal(site.hasAttribute('href'),false);site.click();assert.equal(location.hash,'');
 q('[data-account-toggle]').click();assert.equal(q('#account-dropdown').hidden,false);assert.equal(q('[data-account-toggle]').getAttribute('aria-expanded'),'true');
 q('[data-account-toggle]').click();assert.equal(q('#account-dropdown').hidden,true);
 q('[data-account-toggle]').click();q('.breadcrumb').click();assert.equal(q('#account-dropdown').hidden,true);
 q('[data-account-toggle]').click();document.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));assert.equal(q('#account-dropdown').hidden,true);assert.equal(document.activeElement,q('[data-account-toggle]'));
 q('[data-account-toggle]').click();q('#account-dropdown [data-id="settings"]').click();await wait();assert.equal(location.hash,'#settings');assert.equal(q('#account-dropdown').hidden,true);
 q('[data-account-toggle]').click();q('#account-dropdown [data-id="integrations"]').click();await wait();assert.equal(location.hash,'#integrations');assert.equal(q('#account-dropdown').hidden,true);
 q('[data-account-toggle]').click();q('#account-dropdown [data-action="logout"]').click();await wait();assert.ok(document.querySelector('.auth-wrap'));assert.equal(document.querySelector('#account-dropdown'),null);
 console.log('PASS: disabled website button; account dropdown toggle, dismissal, navigation and sign-out');w.close();process.exit(0)
})().catch(e=>{console.error(e);process.exit(1)});
