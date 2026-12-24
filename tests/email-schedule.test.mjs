import test from 'node:test';
import assert from 'node:assert/strict';
import {validTimeZone,zoneLabel,localDate,scheduleInstant,formatEmailTime,localTime,canManageEmail,splitScheduledBody,joinScheduledBody} from '../email-schedule.mjs';
const zone='America/New_York', now=Date.parse('2026-01-01T00:00:00Z');
test('winter and summer Eastern offsets',()=>{
 assert.equal(scheduleInstant('2026-12-24','10:00',zone,now),'2026-12-24T15:00:00.000Z');
 assert.equal(scheduleInstant('2026-07-01','10:00',zone,now),'2026-07-01T14:00:00.000Z');
});
test('nonexistent and ambiguous local times are rejected',()=>{
 assert.throws(()=>scheduleInstant('2026-03-08','02:30',zone,now),/does not exist/);
 assert.throws(()=>scheduleInstant('2026-11-01','01:30',zone,now),/occurs twice/);
});
test('invalid and past times are rejected',()=>{
 for(const [date,time] of [['2026-02-30','10:00'],['2026-12-24','24:00'],['',''],['2026-13-01','10:00']]) assert.throws(()=>scheduleInstant(date,time,zone,now),/valid/);
 assert.throws(()=>scheduleInstant('2026-01-01','00:00',zone,Date.parse('2026-01-02T00:00:00Z')),/future/);
});
test('dates, timezone, and labels are consistent',()=>{
 assert.equal(validTimeZone(undefined),zone);
 assert.equal(validTimeZone('invalid'),zone);
 assert.equal(zoneLabel(zone),'Eastern time (America/New_York)');
 assert.equal(localDate('2026-12-24T02:00:00Z',zone),'2026-12-23');
 assert.match(formatEmailTime('2026-12-24T15:00:00Z',zone),/10:00 AM EST/);
 assert.match(formatEmailTime('2026-07-01T14:00:00Z',zone),/10:00 AM EDT/);
 assert.equal(formatEmailTime(null,zone),'—');
});
test('other business timezones including fractional offsets',()=>{
 assert.equal(scheduleInstant('2026-12-24','10:00','Asia/Kolkata',now),'2026-12-24T04:30:00.000Z');
});

test('editing existing schedule uses business-local time',()=>{
 assert.equal(localTime('2026-12-24T15:00:00Z',zone),'10:00');
 assert.equal(localTime('2026-07-01T14:00:00Z',zone),'10:00');
});
test('only unclaimed queued jobs may be changed',()=>{
 const job={status:'queued',attempts:0,providerId:null,leaseUntil:null};
 assert.equal(canManageEmail(job),true);
 for(const status of ['sending','sent','failed','cancelled'])assert.equal(canManageEmail({...job,status}),false);
 assert.equal(canManageEmail({...job,attempts:1}),false);
 assert.equal(canManageEmail({...job,providerId:'provider'}),false);
 assert.equal(canManageEmail({...job,leaseUntil:'future'}),false);
 assert.equal(canManageEmail(null),false);
});
test('editing preserves the generated payment block',()=>{
 const block='Secure payment\nPackage — $99\nTotal due: $99\nPay: https://square.link/u/test';
 const original='Hello!\n\n'+block;
 assert.deepEqual(splitScheduledBody(original),{message:'Hello!',paymentBlock:block});
 assert.equal(joinScheduledBody('Updated!',splitScheduledBody(original).paymentBlock),'Updated!\n\n'+block);
 assert.equal(joinScheduledBody('',splitScheduledBody(block).paymentBlock),block);
 assert.deepEqual(splitScheduledBody('Plain text'),{message:'Plain text',paymentBlock:''});
});
