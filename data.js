import {cookiePolicy,cookieUpdatedAt} from './cookie-policy.js';
import {catalog, importedPolicies} from './source-data.js?v=20261219-live-1';
export const templateDefinitions = [
 ['verify','Authentication','Verify your email','Verify your email to securely access your vacation request.','At first verification'],
 ['sign-in','Authentication','Your sign-in code','Use your one-time code to sign in.','On sign-in'],
 ['invite','Authentication','You’re invited to Vacation Destinations','Accept your staff invitation and set up your account.','Staff invitation'],
 ['reset','Authentication','Reset your password','Follow your secure reset link.','Password reset request'],
 ['email-change','Authentication','Confirm your new email','Verify your new email address.','Email change'],
 ['security','Authentication','Account security notification','A security change was made to your account.','Security event'],
 ['request','Reservations','We received your reservation request {{reference}}','Hi {{first_name}},\n\nThank you for choosing Vacation Destinations! We received your request for {{destination}}. Our team will check eligibility and availability. Your stay is pending confirmation.\n\nReference: {{reference}}\nRequested dates: {{requested_dates}}\n\nQuestions? Contact our reservations team.','Request received'],
 ['info','Reservations','A little more information is needed','Hi {{first_name}},\nWe need some additional information about your {{destination}} request. Please contact our reservations team with reference {{reference}}.','Manual request'],
 ['dates','Reservations','Choose your travel dates','Hi {{first_name}},\nLet us know your preferred dates for {{destination}} so we can check availability.','Dates undecided'],
 ['alternative','Reservations','Let’s find your next available getaway','Hi {{first_name}},\nPlease contact us to review alternative travel dates for your request {{reference}}.','Alternative offered'],
 ['declined','Reservations','An update on your vacation request','Hi {{first_name}},\nPlease contact our team for an update on your request {{reference}}.','Declined'],
 ['payment','Payments','Complete your vacation payment','Hi {{first_name}},\nYour balance for {{destination}} is {{balance}}. Please contact reservations for a secure payment link.','Payment requested'],
 ['payment-reminder','Payments','Your vacation payment reminder','Hi {{first_name}},\nYour outstanding balance for {{reference}} is {{balance}}. Please contact us.','Before payment deadline'],
 ['paid','Payments','Your payment has been received','Hi {{first_name}},\nWe recorded payment for {{reference}}. Amount paid: {{paid}}.','Verified payment'],
 ['failed-payment','Payments','Payment unsuccessful','Hi {{first_name}},\nWe were unable to confirm payment for {{reference}}. Please contact reservations.','Verified failure'],
 ['refund','Payments','Refund update for {{reference}}','Hi {{first_name}},\nPlease check your refund status with our team.','Verified refund'],
 ['confirmation','Confirmed travel','Your vacation is confirmed!','Hi {{first_name}},\n\nIt’s official! Your stay at {{destination}} has been confirmed.\n\nReservation: {{reference}}\nResort confirmation: {{resort_confirmation}}\nCheck-in: {{checkin}}\nCheck-out: {{checkout}}\n\nYour welcome letter and travel reminders will follow.','Immediately upon confirmation'],
 ['reminder-30','Confirmed travel','30 days until your getaway','Hi {{first_name}},\nYour vacation at {{destination}} is coming up on {{checkin}}. Contact us if you need assistance.','30 days before arrival'],
 ['reminder-14','Confirmed travel','Get ready for your vacation!','Hi {{first_name}},\nYour confirmed arrival at {{destination}} is {{checkin}}. Please review your travel instructions.','14 days before arrival'],
 ['welcome','Confirmed travel','Your welcome letter for {{destination}}','Hi {{first_name}},\n\nWelcome to {{destination}}!\nReservation: {{reference}}\nResort confirmation: {{resort_confirmation}}\nCheck-in: {{checkin}}\nCheck-out: {{checkout}}\n\n{{instructions}}\n\nContact reservations for help.','7 days before arrival'],
 ['checkin','Confirmed travel','Your check-in is almost here','Hi {{first_name}},\nYour vacation begins {{checkin}}. Please review the instructions in your welcome letter and bring the required documentation.','48 hours before arrival'],
 ['presentation','Confirmed travel','Your presentation appointment reminder','Hi {{first_name}},\nPlease review your presentation appointment details and contact our team with questions.','24 hours before appointment'],
 ['checkout','Confirmed travel','Checkout reminder','Hi {{first_name}},\nYour departure date is {{checkout}}. We hope you enjoyed your stay!','Evening before departure'],
 ['thanks','After travel','Thank you for traveling with us','Hi {{first_name}},\nWe hope you loved your stay at {{destination}}. Thank you for choosing Vacation Destinations!','1 day after checkout'],
 ['review','After travel','Tell us about your vacation','Hi {{first_name}},\nWe would love to hear about your vacation at {{destination}}.','3 days after checkout'],
 ['returning','Marketing','Ready for another getaway?','Hi {{first_name}},\nExplore our returning guest offers!','30 days after checkout, opt-in only'],
 ['change-request','Changes','We received your date change request','Hi {{first_name}},\nOur team will review availability before confirming a change to {{reference}}.','Change requested'],
 ['updated','Changes','Your reservation has been updated','Hi {{first_name}},\nYour confirmed dates are {{checkin}} to {{checkout}}. Please review the updated instructions.','Approved change'],
 ['cancellation-request','Changes','Cancellation request received','Hi {{first_name}},\nOur team will review your request for {{reference}}.','Cancellation requested'],
 ['cancelled','Changes','Reservation {{reference}} cancelled','Hi {{first_name}},\nYour reservation has been cancelled. Please contact reservations about applicable refund terms.','Cancellation'],
 ['expired','Changes','Vacation package expiration notice','Hi {{first_name}},\nPlease contact reservations to review the expiration of {{reference}}.','Expiration']
].map(([id,group,subject,body,trigger])=>({id,group,subject,body,trigger}));
export const rules = [
 ['request','Request acknowledgment','submission',0,true],['confirmation','Confirmation email','confirmation',0,true],
 ['reminder-30','30-day reminder','arrival',-30,true],['reminder-14','14-day reminder','arrival',-14,true],
 ['welcome','Welcome letter','arrival',-7,true],['checkin','Check-in instructions','arrival',-2,true],
 ['checkout','Checkout reminder','departure',-1,true],['thanks','Thank-you email','departure',1,true],
 ['review','Review request','departure',3,true],['returning','Returning guest offer','departure',30,false],
 ['dates','Travel dates follow-up','manual',7,false],['payment-reminder','Payment reminder','manual',-1,false],
 ['presentation','Presentation reminder','manual',-1,false]
].map(([id,name,event,days,enabled])=>({id,name,event,days,enabled}));
export const policyDefinitions = [
 ['package-terms','Package Terms & Conditions',importedPolicies['package-terms']],
 ['sms-consent','SMS & Communications Consent',importedPolicies['sms-consent']],
 ['privacy-policy','Privacy Policy',importedPolicies['privacy-policy']],
 ['cookie-policy','Cookie Policy',cookiePolicy],
 ['cancellation','Cancellation Policy',''],['refund','Refund Policy',''],['date-change','Date Change Policy',''],
 ['website','Website Terms of Use',''],['marketing','Marketing Consent','']
].map(([id,title,content])=>({id,title,content,draft:content,version:content?1:0,published:!!content,scope:'All destinations',required:id==='package-terms',publishedAt:id==='cookie-policy'?cookieUpdatedAt:id==='privacy-policy'?'2024-01-01':null,history:content?[{version:1,content,publishedAt:id==='cookie-policy'?cookieUpdatedAt:id==='privacy-policy'?'2024-01-01':null}]:[]}));
export const seed = {package:catalog,policy:policyDefinitions,template:templateDefinitions,rule:rules,
  document:catalog.map(p=>({id:p.id,title:p.title+' welcome letter',content:'Welcome, {{first_name}}!\n\nYour vacation at {{destination}} is confirmed.\nReservation: {{reference}}\nResort confirmation: {{resort_confirmation}}\nArrival: {{checkin}}\nDeparture: {{checkout}}\n\nCheck-in location and times: {{instructions}}\n\nBring any documents and payment method required by your accepted package terms. Review the resort fees and presentation details before traveling.\n\nQuestions? Contact Reservations@vacationdestinationsfl.com or (863) 345-0578.'})),
  setting:[{id:'business',name:'Vacation Destinations',replyTo:'Reservations@vacationdestinationsfl.com',sender:'Reservations@vacationdestinationsfl.com',phone:'(863) 345-0578',timezone:'America/New_York',processor:'Disconnected'}]};
// No fictional reservations, staff, or email records are bundled in production.
export function demoData(){return {...structuredClone(seed),reservation:[],email:[],staff:[]};}
export const statuses=['New request','Under review','Needs information','Awaiting dates','Awaiting resort','Awaiting payment','Confirmed','Checked in','Completed','Cancelled','Declined','Expired'];
export const qualification=['Not reviewed','Needs information','Qualified','Not qualified'];
export const tokens=['first_name','destination','reference','requested_dates','checkin','checkout','resort_confirmation','balance','paid','instructions'];
