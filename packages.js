import {packageMedia} from './package-media.js';
import {catalog} from './source-data.js?v=20261219-live-1';
const num=(s,word)=>Number(String(s||'').match(new RegExp('(\\d+)\\s*'+word,'i'))?.[1])||null;
const standard = {'Oceanfront studio':'Oceanfront studio','2-bedroom villa':'2-Bedroom Villa','Studio':'Studio'};
export function enrichPackage(p,index=0){
 const s=p.stay||'', variant=p.variant||Object.keys(standard).find(v=>s.toLowerCase().includes(v.toLowerCase()))||'';
 const source=packageMedia[p.detail]||[];
 const categories=['display','hotel','activities'];
 const canonical=url=>String(url||'').replace(/^images\//,'https://vacationdestinationfl.com/images/');
 let image=canonical(p.image)||source.find(x=>x.category==='display')?.url||'';
 let photos;
 if(!Array.isArray(p.photos))photos=source.map(x=>({...x}));
 else if(p.photos.every(x=>categories.includes(x.category)))photos=p.photos.map(x=>({...x,url:canonical(x.url)}));
 else photos=p.photos.flatMap(x=>{const url=canonical(x.url),matches=source.filter(s=>s.url===url);return categories.includes(x.category)?[{...x,url}]:matches.length?matches.map(s=>({...s,alt:x.alt||s.alt})): [{...x,url,category:'display'}]});
 photos=photos.filter((x,i,arr)=>arr.findIndex(y=>y.url===x.url&&y.category===x.category)===i);
 if(image&&!photos.some(x=>x.url===image&&x.category==='display')&&(!Array.isArray(p.photos)||p.photos.some(x=>!categories.includes(x.category))))photos.unshift({url:image,alt:'',category:'display'});
 if(!photos.some(x=>x.url===image&&x.category==='display'))image=photos.find(x=>x.category==='display')?.url||'';
 const details=Array.isArray(p.details)?p.details:[...new Set([...(s.match(/\b(?:up to )?\d+ guests\b/gi)||[]),...(s.match(/\bsleeps\s+\d+\b/gi)||[]),...(s.match(/\b\d+ queen(?: size)? beds?\b/gi)||[]),...(s.includes('taxes included')?['Taxes included']:[])].map(x=>x[0].toUpperCase()+x.slice(1)))];
 return {...p,sortOrder:Number.isInteger(p.sortOrder)?p.sortOrder:index,featured:!!p.featured&&!!p.published,rooms:p.rooms??null,days:p.days??num(s,'days?'),nights:p.nights??num(s,'nights?'),adults:p.adults??num(s,'adults?'),children:p.children??num(s,'children'),variant:standard[variant]||variant,details,photos,image};
}
export function normalizePackages(items,{defaultFeatured=false}={}){
 const seedRank=new Map(catalog.map((p,i)=>[p.id,i]));
 const sorted=items.map((p,i)=>enrichPackage(p,seedRank.get(p.id)??catalog.length+i)).sort((a,b)=>a.sortOrder-b.sortOrder||a.title.localeCompare(b.title));
 if(defaultFeatured&&!items.some(p=>Object.hasOwn(p,'featured'))){let n=0;for(const p of sorted)if(p.published&&n++<5)p.featured=true;}
 return sorted;
}
export function validPhoto(value,allowLocal=false){
 const v=String(value||'').trim();
 return /^https:\/\/[^\s]+$/i.test(v)||/^images\/[\w./%-]+$/i.test(v)||allowLocal&&/^data:image\/(?:png|jpeg|webp);base64,[a-z0-9+/=]+$/i.test(v);
}
export function buildStay(p){
 return [p.days!=null?p.days+' day'+(p.days===1?'':'s'):'',p.nights!=null?p.nights+' night'+(p.nights===1?'':'s'):'',p.rooms!=null?p.rooms+' room'+(p.rooms===1?'':'s'):'',p.variant,p.adults!=null?p.adults+' adult'+(p.adults===1?'':'s'):'',p.children!=null?p.children+' '+(p.children===1?'child':'children'):'',...(p.details||[])].filter(Boolean).join(' · ');
}
export function choices(items,property,defaults=[]){
 return [...new Set([...defaults,...items.flatMap(p=>Array.isArray(p[property])?p[property]:[p[property]])].map(x=>String(x||'').trim()).filter(Boolean))].sort((a,b)=>a.localeCompare(b,undefined,{numeric:true,sensitivity:'base'}));
}
