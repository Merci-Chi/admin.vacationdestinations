const DEFAULT_ZONE = 'America/New_York';
export function validTimeZone(value) {
  if (typeof value !== 'string' || !value.trim()) return DEFAULT_ZONE;
  try { new Intl.DateTimeFormat('en-US', {timeZone:value}).format(0); return value; }
  catch { return DEFAULT_ZONE; }
}
export function zoneLabel(zone) {
  zone = validTimeZone(zone);
  return zone === DEFAULT_ZONE ? 'Eastern time (America/New_York)' : zone.replaceAll('_',' ');
}
function wall(instant,zone) {
  const parts = new Intl.DateTimeFormat('en-CA', {timeZone:zone,year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).formatToParts(new Date(instant));
  const p = Object.fromEntries(parts.map(x => [x.type,x.value]));
  return p.year+'-'+p.month+'-'+p.day+'T'+p.hour+':'+p.minute;
}
export const localDate = (instant,zone) => wall(instant,validTimeZone(zone)).slice(0,10);
export const localTime = (instant,zone) => wall(instant,validTimeZone(zone)).slice(11,16);
export function scheduleInstant(date,time,zone,now=Date.now()) {
  zone = validTimeZone(zone);
  const input = String(date)+'T'+String(time);
  if (!/^[1-9]\d{3}-\d{2}-\d{2}T(?:[01]\d|2[0-3]):[0-5]\d$/.test(input)) throw Error('Choose a valid send date and time.');
  const naive = Date.parse(input+':00Z');
  if (!Number.isFinite(naive) || new Date(naive).toISOString().slice(0,16)!==input) throw Error('Choose a valid send date and time.');
  const matches = new Set();
  // Sample offsets on both sides of the requested date to catch daylight-saving transitions.
  for (let h=-36;h<=36;h+=6) {
    const sample = naive + h*3600000;
    const offset = Date.parse(wall(sample,zone)+':00Z')-sample;
    const instant = naive-offset;
    if (wall(instant,zone)===input) matches.add(instant);
  }
  if (!matches.size) throw Error('This local time does not exist because the clocks change. Choose another time.');
  if (matches.size>1) throw Error('This local time occurs twice when the clocks change. Choose another time.');
  const instant = [...matches][0];
  if (instant<=now) throw Error('Scheduled send time must be in the future.');
  return new Date(instant).toISOString();
}
export function formatEmailTime(value,zone) {
  if (!value || !Number.isFinite(Date.parse(value))) return '—';
  return new Intl.DateTimeFormat('en-US',{timeZone:validTimeZone(zone),year:'numeric',month:'short',day:'numeric',hour:'numeric',minute:'2-digit',timeZoneName:'short'}).format(new Date(value));
}

export function canManageEmail(email) {
 return !!email && String(email.status).toLowerCase()==='queued' && email.attempts===0 && !email.providerId && !email.leaseUntil;
}
// Only the prose is editable when a generated Square payment block is present.
export function splitScheduledBody(value) {
 const body=String(value||'');
 const marker='\n\nSecure payment\n', i=body.indexOf(marker);
 if(body.startsWith('Secure payment\n'))return {message:'',paymentBlock:body};
 return i<0?{message:body,paymentBlock:''}:{message:body.slice(0,i),paymentBlock:body.slice(i+2)};
}
export function joinScheduledBody(message,block) {
 return block?(message?message+'\n\n':'')+block:message;
}
