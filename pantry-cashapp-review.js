(()=>{
'use strict';
const cfg=window.SNACK_PASS_CONFIG||{};
if(!window.supabase||!cfg.supabaseUrl||!cfg.supabaseAnonKey)return;
const db=window.supabase.createClient(cfg.supabaseUrl,cfg.supabaseAnonKey);
const $=id=>document.getElementById(id);
const fmt=n=>'$'+Math.abs(Number(n||0)).toFixed(2);
const signed=n=>(Number(n)<0?'−':'')+fmt(n);
const escape=s=>String(s??'').replace(/[&<>"']/g,c=>({
 '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'
}[c]));
const methods={cash:'Cash',cash_app:'Cash App',stripe:'Stripe'};
let fetching=false,recording=false,updating=false;
const isAdmin=()=>window.PANTRY_IS_ADMIN===true;
const onFinance=()=>!$('tab-finances')?.classList.contains('hidden');
const set=(id,txt)=>{if($(id))$(id).textContent=txt;};
async function rpc(name,args){
 const {data,error}=await db.rpc(name,args||{});
 if(error)throw error;
 return data;
}
function renderPosition(data){
 const cash=data.physical_cash,app=data.cash_app_balance;
 const fullyKnown=cash!==null&&app!==null;
 const net=fullyKnown?Number(data.net_after_school):data.cash_only_after_school;
 const formatted=net===null?'—':signed(Number(net));
 set('finance-hero-profit',formatted);
 set('finance-net-school-cash',formatted);
 const label=fullyKnown?'cash and verified Cash App':
   app===null?'physical cash only (Cash App balance not verified)':
   'verified balances (cash needs counting)';
 const note=net===null?'Net money cannot be estimated until your physical cash count is recorded.':
   'Money available after '+fmt(data.school_due)+' owed to school, using '+label+
   '. This is not accounting profit.';
 set('finance-net-hero-caption',note);
 set('finance-net-school-explain',note);
 const hero=document.querySelector('#tab-finances .finance-hero-profit');
 hero?.classList.toggle('negative',net!==null&&Number(net)<0);
 const after=$('finance-net-school-cash');
 if(after)after.style.color=net!==null&&net>=0?'#0b805b':'#a74432';
 if(app===null){
  set('finance-cashapp-verified','Not verified');
  set('finance-cashapp-asof',
   'You reported $105 in Cash App on November 30. Confirm whether that was an available balance or payments received before adding it to net money.');
 }else{
  set('finance-cashapp-verified',fmt(app));
  set('finance-cashapp-asof',
   'Balance recorded '+new Date(data.cash_app_verified_at).toLocaleString()+
   '. Only a confirmed available balance belongs in money on hand.');
 }
}
async function loadPosition(){
 if(!isAdmin()||!onFinance())return;
 try{renderPosition(await rpc('get_pantry_funds_position'));}
 catch(e){set('finance-cashapp-status','Could not load available-money position: '+e.message+
   '. Run CASHAPP_RECONCILE_EXCLUDE_PERSONAL_TAB.sql in Supabase.');}
}
function reviewRows(data){
 const rows=Array.isArray(data.records)?data.records:[];
 set('cashapp-matched',fmt(data.cash_app_total));
 set('cashapp-review-total',fmt(data.recorded_total));
 $('cashapp-review-rows').innerHTML=rows.map(r=>
  '<tr><td>'+escape(new Date(r.date).toLocaleString())+'</td>'+
  '<td>'+escape(r.student)+'</td><td>'+escape(r.item)+'</td>'+
  '<td><strong>'+fmt(r.amount)+'</strong></td>'+
  '<td>'+escape(methods[r.payment_method]||'Unclassified')+
   (r.evidence?'<div class="small">Evidence: '+escape(r.evidence)+'</div>':'')+'</td>'+
  '<td><div class="cashapp-reclassify"><select class="field" aria-label="Correct payment method" data-review-method="'+
  escape(r.id)+'" style="max-width:120px"><option value="cash"'+(r.payment_method==='cash'?' selected':'')+
  '>Cash</option><option value="cash_app"'+(r.payment_method==='cash_app'?' selected':'')+
  '>Cash App</option><option value="stripe"'+(r.payment_method==='stripe'?' selected':'')+
  '>Stripe</option></select>'+
  '<button type="button" class="btn smallbtn" data-review-kind="'+escape(r.kind)+
  '" data-review-id="'+escape(r.id)+'" data-review-old="'+escape(r.payment_method||'unknown')+
  '" data-review-amount="'+Number(r.amount)+'">Correct</button></div></td></tr>'
 ).join('')||'<tr><td colspan="6">No recorded reload or direct-payment receipts for this date.</td></tr>';
 set('cashapp-review-status','Found '+rows.length+' recorded receipts. Verify sender, date, time and amount in Cash App before changing any method.');
}
async function loadReview(){
 if(!isAdmin()||!onFinance()||fetching)return;
 const date=$('cashapp-review-date').value;
 if(!/^\d{4}-\d{2}-\d{2}$/.test(date)){
  set('cashapp-review-status','Choose a valid date.');return;
 }
 fetching=true;$('cashapp-review-load').disabled=true;
 set('cashapp-review-status','Checking recorded reloads and direct payments...');
 try{reviewRows(await rpc('get_pantry_receipts_for_review',{p_day:date}));}
 catch(e){
  set('cashapp-review-status','Could not read transaction candidates: '+e.message+
   '. Run CASHAPP_RECONCILE_EXCLUDE_PERSONAL_TAB.sql in Supabase.');
 }finally{fetching=false;$('cashapp-review-load').disabled=false;}
}
$('cashapp-review-load')?.addEventListener('click',loadReview);
$('cashapp-review-rows')?.addEventListener('click',async e=>{
 const btn=e.target.closest('[data-review-id]');
 if(!btn||!isAdmin()||updating)return;
 const select=$('cashapp-review-rows').querySelector('select[data-review-method="'+btn.dataset.reviewId+'"]');
 const method=select?.value,old=btn.dataset.reviewOld;
 if(!method){set('cashapp-review-status','Choose a payment method.');return;}
 if(old===method){
  set('cashapp-review-status','Already marked '+(methods[method]||method)+'. No change made.');return;
 }
 const evidence=prompt(
  'What outside evidence confirms this was paid by '+(methods[method]||method)+
  '? Give the payer / Cash App timestamp and amount, or statement transaction ID. Changes are audited.',
  ''
 );
 if(evidence===null)return;
 if(evidence.trim().length<4){
  set('cashapp-review-status','A real payment source is required. No method changed.');return;
 }
 if(!confirm('Change the existing '+fmt(btn.dataset.reviewAmount)+' receipt from '+
   (methods[old]||old)+' to '+(methods[method]||method)+
   '? No additional money or sale will be recorded.'))return;
 updating=true;btn.disabled=true;
 try{
  const data=await rpc('correct_pantry_receipt_method',{
    p_kind:btn.dataset.reviewKind,p_id:btn.dataset.reviewId,
    p_method:method,p_evidence:evidence.trim()
  });
  set('cashapp-review-status','Verified payment method updated for '+fmt(data.amount)+'. Totals refreshed without duplicating a sale.');
  await loadReview();
  window.dispatchEvent(new Event('pantry-updated'));
 }catch(err){
  set('cashapp-review-status','Payment method not updated: '+err.message);
 }finally{updating=false;btn.disabled=false;}
});
$('finance-cashapp-balance-form')?.addEventListener('submit',async e=>{
 e.preventDefault();
 if(!isAdmin()||recording)return;
 const raw=$('finance-cashapp-current').value.trim(),amount=Number(raw);
 if(raw===''||!Number.isFinite(amount)||amount<0||amount>100000||
  Math.abs(amount*100-Math.round(amount*100))>.00001){
  set('finance-cashapp-status','Enter a verified available balance with up to two decimals.');return;
 }
 if(!confirm('Is '+fmt(amount)+' the amount currently AVAILABLE in Cash App? '+
  'This is a balance snapshot, not a new sale or receipt.'))return;
 recording=true;$('finance-cashapp-save').disabled=true;
 try{
  await rpc('record_pantry_cashapp_balance',{
    p_amount:amount,p_note:$('finance-cashapp-note').value.trim()
  });
  set('finance-cashapp-status','Current Cash App balance recorded. Net available funds updated.');
  e.target.reset();
  await loadPosition();
 }catch(error){
  set('finance-cashapp-status','Balance not recorded: '+error.message);
 }finally{recording=false;$('finance-cashapp-save').disabled=false;}
});
function showAdmin(){
 $('finance-cashapp-admin').style.display=isAdmin()?'':'none';
 $('finance-cashapp-review').style.display=isAdmin()?'':'none';
}
document.querySelector('[data-tab="finances"]')?.addEventListener('click',()=>{
 if(!isAdmin())return;
 showAdmin();
 // The existing finance panel is navigated asynchronously by other modules.
 queueMicrotask(()=>{loadPosition();loadReview();});
});
window.addEventListener('pantry-role-ready',showAdmin);
window.addEventListener('pantry-updated',()=>{
 if(isAdmin()&&onFinance())void loadPosition();
});
})();
