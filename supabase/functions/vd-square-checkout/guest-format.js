// Shared guest formatting for the public form and its Edge Function.
export const US_STATES = Object.freeze(["Alabama","Alaska","Arizona","Arkansas","California","Colorado","Connecticut","Delaware","District of Columbia","Florida","Georgia","Hawaii","Idaho","Illinois","Indiana","Iowa","Kansas","Kentucky","Louisiana","Maine","Maryland","Massachusetts","Michigan","Minnesota","Mississippi","Missouri","Montana","Nebraska","Nevada","New Hampshire","New Jersey","New Mexico","New York","North Carolina","North Dakota","Ohio","Oklahoma","Oregon","Pennsylvania","Rhode Island","South Carolina","South Dakota","Tennessee","Texas","Utah","Vermont","Virginia","Washington","West Virginia","Wisconsin","Wyoming","American Samoa","Guam","Northern Mariana Islands","Puerto Rico","U.S. Virgin Islands"]);
export const CA_PROVINCES = Object.freeze(["Alberta","British Columbia","Manitoba","New Brunswick","Newfoundland and Labrador","Northwest Territories","Nova Scotia","Nunavut","Ontario","Prince Edward Island","Quebec","Saskatchewan","Yukon"]);
export const statesFor = country => country==="United States"?US_STATES:country==="Canada"?CA_PROVINCES:[];
export const cleanSpace = value => String(value??"").trim().replace(/\s+/g," ");
export function formatWords(value){
 return cleanSpace(value).replace(/[\p{L}\p{M}]+/gu,word=>{
  if(/^(?:NE|NW|SE|SW|PO|USA|UK)$/i.test(word))return word.toUpperCase();
  if(word!==word.toLowerCase()&&word!==word.toUpperCase()&&/^\p{Lu}/u.test(word))return word;
  return word.charAt(0).toUpperCase()+word.slice(1).toLowerCase();
 });
}
export const formatNotes=value=>String(value??"").trim().replace(/(^|[.!?]\s+|\n\s*)(\p{Ll})/gu,(_,start,ch)=>start+ch.toUpperCase());
export const validName=value=>typeof value==="string"&&/\p{L}/u.test(value)&&/^[\p{L}\p{M} .’'\-]+$/u.test(value);
export const emailValue=value=>String(value??"").trim().toLowerCase();
export const validEmail=value=>/^[^\s@,;]+@[^\s@,;]+\.[^\s@,;]+$/.test(value);
export const digitsOnly=value=>String(value??"").replace(/[^0-9]/g,"");
export function integer(value,min,max){
 if(typeof value!=="number"&&(typeof value!=="string"||!/^\d+$/.test(value)))return null;
 const n=Number(value);return Number.isSafeInteger(n)&&n>=min&&n<=max?n:null;
}
// The displayed prefix grows as more than ten digits are entered.
// Keep at most 15 digits; punctuation never consumes the digit allowance.
export function formatPhone(value,country,finish=false){
 const raw=String(value??"").trim(),explicit=raw.startsWith("+");
 let digits=digitsOnly(raw).slice(0,15);
 if(!digits)return explicit&&!finish?"+":"";
 if(finish&&!explicit&&digits.length===10&&(country==="United States"||country==="Canada"))digits="1"+digits;
 if(digits.length>10){
  const national=digits.slice(-10),prefix=digits.slice(0,-10);
  return "+"+prefix+"("+national.slice(0,3)+")-"+national.slice(3,6)+"-"+national.slice(6);
 }
 if(explicit||!(country==="United States"||country==="Canada"))return "+"+digits;
 return "("+digits.slice(0,3)+(digits.length>3?")-"+digits.slice(3,6):"")+(digits.length>6?"-"+digits.slice(6):"");
}
export function validPhone(value,country){
 const raw=String(value??"").trim();
 if(!/^\+?[0-9() .-]+$/.test(raw))return false;
 const digits=digitsOnly(raw);
 if(raw.startsWith("+"))return /^[1-9]\d{7,14}$/.test(digits);
 return (country==="United States"||country==="Canada")&&/^\d{10}$/.test(digits);
}
export function postalValue(value,country){
 const raw=String(value??"").toUpperCase();
 if(country==="United States"){const d=digitsOnly(raw).slice(0,9);return d.length>5?d.slice(0,5)+"-"+d.slice(5):d;}
 if(country==="Canada"){const s=raw.replace(/[^A-Z0-9]/g,"").slice(0,6);return s.length>3?s.slice(0,3)+" "+s.slice(3):s;}
 return raw.replace(/[^A-Z0-9 -]/g,"").slice(0,20);
}
export function validPostal(value,country){
 if(country==="United States")return /^\d{5}(?:-\d{4})?$/.test(value);
 if(country==="Canada")return /^[A-Z]\d[A-Z] \d[A-Z]\d$/.test(value);
 return /^[A-Z0-9][A-Z0-9 -]{0,19}$/.test(value);
}
export function validDate(value){
 if(typeof value!=="string"||!/^\d{4}-\d{2}-\d{2}$/.test(value))return false;
 const d=new Date(value+"T00:00:00Z");return !Number.isNaN(d.getTime())&&d.toISOString().slice(0,10)===value;
}
export function ageFromDob(value,now=new Date()){
 if(!validDate(value))return null;
 const [y,m,d]=value.split("-").map(Number);
 let age=now.getFullYear()-y;
 if(now.getMonth()+1<m||(now.getMonth()+1===m&&now.getDate()<d))age--;
 return age;
}
