(() => {
'use strict';
const cfg=window.SNACK_PASS_CONFIG||{};
if(!window.supabase||!cfg.supabaseUrl||!cfg.supabaseAnonKey)return;
const db=window.supabase.createClient(cfg.supabaseUrl,cfg.supabaseAnonKey);
const $=id=>document.getElementById(id);
const money=n=>'$'+Number(n||0).toFixed(2);
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const methodNames={cash:'Cash',cash_app:'Cash App',stripe:'Stripe',other:'Other funds'};
let pendingRepayment=null,loading=false,queued=false;
function display(id,value){const node=$(id);if(node)node.textContent=value;}
function safeDate(d){const date=new Date(d);return isNaN(date.getTime())?'—':date.toLocaleString();}
function showAmount(id,value){display(id,money(value));}
function showCashMinusDebt(id,noteId,cash,remaining){
 const node=$(id),note=$(noteId);if(!node||!note)return;
 if(!Number.isFinite(cash)){
  node.textContent='—';
  note.textContent='Record or verify a physical cash count to compare cash with the school balance. This is not net profit.';
  return;
 }
 const after=cash-remaining;
 node.textContent=(after<0?'-':'')+money(Math.abs(after));
 node.style.color=after<0?'#b3452d':'#147c57';
 note.textContent=after<0?
   'Short by '+money(Math.abs(after))+' in physical cash if the entire school balance were paid today. This is not net profit.':
   'Estimated physical cash left after settling the school balance. This is not net profit.';
}
function renderPayments(rows,full){
 const id=full?'finance-school-history':'overview-school-payments';
 const target=$(id);if(!target)return;
 target.innerHTML=(rows||[]).map(x=>{
  const method=esc(methodNames[x.method]||'Other funds');
  return '<tr><td>'+esc(safeDate(x.date))+'</td><td>'+money(x.amount)+
   '</td><td>'+method+'</td>'+
   (full?'<td>'+esc(x.note||'—')+'</td>':'')+'</tr>';
 }).join('')||'<tr><td colspan="'+(full?'4':'3')+'">No repayments recorded yet.</td></tr>';
}
function renderSchool(info,cashData){
 const remaining=Number(info.remaining??0);
 const opening=Number(info.initial_amount??282.11);
 const paid=Number(info.total_repaid??0);
 const pct=Math.max(0,Math.min(100,Number(info.percent_repaid)||0));
 const cash=Number(cashData?.liquid_cash);
 const available=cashData?.available&&Number.isFinite(cash);
 for(const prefix of ['finance','overview']){
  if(prefix==='finance'){
   showAmount('finance-school-due',remaining);
   showAmount('finance-school-original',opening);
   showAmount('finance-school-repaid',paid);
   showAmount('finance-school-total',opening);
   showAmount('finance-school-total-repaid',paid);
   showAmount('finance-school-remaining',remaining);
   display('finance-school-progress-label',pct.toFixed(1)+'% repaid');
   if($('finance-school-progress-fill'))$('finance-school-progress-fill').style.width=pct+'%';
   renderPayments(info.repayments,true);
   if(available){
    showAmount('finance-liquid-cash',cash);
    display('finance-liquid-meta','Estimated from last counted cash, plus receipts, minus '+money(cashData.cash_school_repayments||0)+' in school cash repayments since that count. Recount after other cash movements.');
   }
   showCashMinusDebt('finance-net-school-cash','finance-net-school-explain',
      available?cash:NaN,remaining);
  }else{
   showAmount('overview-school-due',remaining);
   showAmount('overview-school-total',opening);
   showAmount('overview-school-paid',paid);
   showAmount('overview-school-balance',remaining);
   display('overview-repaid-label',pct.toFixed(1)+'% repaid');
   display('overview-school-caption','Started at '+money(opening)+' · '+money(paid)+' paid back');
   if($('overview-school-progress-fill'))$('overview-school-progress-fill').style.width=pct+'%';
   renderPayments(info.repayments,false);
   if(available){
    showAmount('overview-cash-now',cash);
    display('overview-cash-caption','Estimated physical cash after recorded school cash repayments. Recount for other cash spending.');
   }else{
    display('overview-cash-now','Not counted');
    display('overview-cash-caption','Record a physical cash count to show available cash.');
   }
   showCashMinusDebt('overview-after-debt','overview-after-debt-note',
      available?cash:NaN,remaining);
  }
 }
 display('finance-school-status',remaining===0?
   'The school balance has been paid in full.':
   'Only confirmed payments should be recorded. No money is transferred by this website.');
}
async function refresh(){
 if(!window.PANTRY_ROLE_READY)return;
 const full=window.PANTRY_CAN_VIEW_FINANCES===true;
 const summary=window.PANTRY_CAN_VIEW_FINANCE_SUMMARY===true;
 if(!full&&!summary)return;
 if(loading){queued=true;return;}
 loading=true;
 try{
  // Show actual sales profit even if the new repayment migration is pending.
  if(full)db.rpc('get_snack_finances').then(({data,error})=>{
   if(!error)showAmount('finance-hero-profit',data?.gross_profit);
  }).catch(()=>{});
  if(summary)db.rpc('get_pantry_finance_overview').then(({data,error})=>{
   if(!error)showAmount('overview-profit-hero',data?.gross_profit);
  }).catch(()=>{});
  const [school,cash]=await Promise.all([
   db.rpc('get_pantry_school_finances'),db.rpc('get_pantry_liquid_cash')
  ]);
  if(school.error)throw school.error;
  if(cash.error)throw cash.error;
  renderSchool(school.data||{},cash.data||{});
 }catch(error){
  const text='Activate the school ledger with SCHOOL_BALANCE_REPAYMENTS_UPGRADE.sql. '+error.message;
  display('finance-school-status',text);
  display('overview-after-debt-note',text);
  display('finance-school-due','—');
  display('overview-school-due','—');
 }finally{
  loading=false;
  if(queued){queued=false;refresh();}
 }
}
const form=$('finance-school-repay-form');
form?.addEventListener('submit',async event=>{
 event.preventDefault();
 if(!window.PANTRY_IS_ADMIN)return;
 const amountRaw=$('finance-school-payment-amount').value.trim();
 const amount=Number(amountRaw);
 const method=$('finance-school-payment-method').value;
 const note=$('finance-school-payment-note').value.trim();
 const button=$('finance-school-payment-save');
 if(!amountRaw||!Number.isFinite(amount)||amount<=0||amount>100000||
    Math.abs(amount*100-Math.round(amount*100))>.00001){
  display('finance-school-status','Enter a valid positive payment amount with no more than two decimals.');
  return;
 }
 if(!Object.hasOwn(methodNames,method)){
  display('finance-school-status','Choose the method used to pay the school.');
  return;
 }
 if(!confirm('Have you ALREADY paid the school '+money(amount)+' by '+
  methodNames[method]+'? This only records a repayment; it does not transfer money.'))return;
 const details=JSON.stringify([amount,method,note]);
 if(!pendingRepayment||pendingRepayment.details!==details){
  pendingRepayment={details,id:crypto.randomUUID()};
 }
 button.disabled=true;
 display('finance-school-status','Recording payment to school...');
 try{
  const {data,error}=await db.rpc('record_pantry_school_repayment',{
   p_amount:amount,p_payment_method:method,p_note:note,
   p_request_id:pendingRepayment.id
  });
  if(error)throw error;
  pendingRepayment=null;
  form.reset();
  await refresh();
  display('finance-school-status','Recorded '+money(amount)+' paid to school. Remaining: '+$('finance-school-remaining').textContent+'.');
  window.dispatchEvent(new Event('pantry-updated'));
 }catch(error){
  display('finance-school-status','Payment was not confirmed: '+error.message+
   '. Check history before retrying the same details.');
 }finally{button.disabled=false;}
});
function onFinanceTab(){
 if(!window.PANTRY_ROLE_READY)return;
 $('finance-school-repay-admin').style.display=window.PANTRY_IS_ADMIN?'':'none';
 refresh();
}
document.querySelector('[data-tab="finances"]')?.addEventListener('click',onFinanceTab);
document.querySelector('[data-tab="finance-overview"]')?.addEventListener('click',refresh);
$('finance-refresh')?.addEventListener('click',onFinanceTab);
$('overview-refresh')?.addEventListener('click',refresh);
window.addEventListener('pantry-role-ready',()=>{
 if(!window.PANTRY_ROLE_READY)return;
 $('finance-school-repay-admin').style.display=window.PANTRY_IS_ADMIN?'':'none';
 refresh();
});
window.addEventListener('pantry-updated',refresh);
})();