// Payment email content is based on the server-confirmed checkout, never an editable amount.
export const paymentTemplate=id=>['payment','payment-reminder'].includes(id);
export const requiresPaymentLink=(template,balance)=>paymentTemplate(template)||(template==='confirmation'&&Number(balance)>0);
export const confirmationLabel=balance=>Number(balance)>0?'Send reservation confirmation with payment link':'Send reservation confirmation';
export function safeSquareLink(value){
 const u=new URL(value);
 if(u.protocol!=='https:'||u.username||u.password||!['square.link','square.site','squareup.com'].some(h=>u.hostname===h||u.hostname.endsWith('.'+h)))throw Error('Invalid Square checkout link.');
 return u.href;
}
export function paymentDetails(result,reservation,formatMoney){
 if(result.status==='paid')throw Error('Payment already received. Refresh the reservation before composing.');
 if(result.environment!=='production'||result.status!=='pending_payment'||!Number.isSafeInteger(result.amount_cents)||result.amount_cents<=0)throw Error('A live checkout link could not be verified.');
 const url=safeSquareLink(result.payment_url);
 const items=Array.isArray(result.payment_items)?result.payment_items:[];
 if(!items.length||items.some(x=>!x.name||!Number.isSafeInteger(x.amount_cents)||x.amount_cents<=0)||items.reduce((sum,x)=>sum+x.amount_cents,0)!==result.amount_cents)throw Error('Could not verify checkout package totals.');
 const combined=items.length>1;
 const amount=formatMoney(result.amount_cents/100);
 const summary=combined?items.map(x=>String(x.name)+' — '+formatMoney(x.amount_cents/100)).join('\n'):String(reservation.destination||items[0].name);
 return {url,amount,combined,block:'Secure payment\n'+summary+'\nTotal due: '+amount+'\nPay: '+url};
}
export function attachPayment(body,payment,previous=null,template='payment'){
 let text=String(body||'');
 if(previous?.block)text=text.replace(previous.block,'').trim();
 if(paymentTemplate(template))text=text.replace('Please contact reservations for a secure payment link.','').replace('Please contact us.','').trim();
 // The verified combined order total, not an individual reservation balance, belongs beside the link.
 if(payment.combined)text=text.replace(/Your (?:outstanding )?balance for [^\n]+? is \$[\d,.]+\./,'Your selected packages are part of a combined checkout.');
 return text+(text?'\n\n':'')+payment.block;
}
export function validatePaymentMessage(template,body,payment,balance=null){
 if(balance!==null&&paymentTemplate(template)&&Number(balance)<=0)throw Error('No outstanding balance. Refresh the reservation.');
 if(balance!==null&&template==='confirmation'&&Number(balance)<=0&&payment)throw Error('Payment has already been received. Send the confirmation without a payment link.');
 if(requiresPaymentLink(template,balance)&&!payment)throw Error('Generate the secure payment link before continuing.');
 if(payment&&(!String(body||'').includes(payment.url)||(payment.block&&!String(body||'').includes(payment.block))))throw Error('Keep the verified payment link and checkout amount together in the message.');
}
export function emailBucket(status,due,now=Date.now()){
 const s=String(status||'').toLowerCase();
 if(['sent','delivered'].includes(s))return 'Sent';
 if(['failed','bounced'].includes(s))return 'Failed';
 if(s==='cancelled')return 'Cancelled';
 if(s==='scheduled'||s==='queued'&&Date.parse(due)>now)return 'Scheduled';
 if(['queued','sending','unsynced','simulated'].includes(s))return 'Queued';
 return 'Other';
}
