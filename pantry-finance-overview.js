(()=>{
'use strict';
const cfg=window.SNACK_PASS_CONFIG||{};
if(!window.supabase||!cfg.supabaseUrl||!cfg.supabaseAnonKey)return;
const db=window.supabase.createClient(cfg.supabaseUrl,cfg.supabaseAnonKey);
const $=id=>document.getElementById(id);
const money=n=>'$'+Math.abs(Number(n||0)).toFixed(2);
const signed=n=>n<0?'−'+money(n):money(n);
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({
 '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'
}[c]));
const methods={cash:'Cash',cash_app:'Cash App',stripe:'Stripe',other:'Other'};
let busy=false,refreshRequested=false;
const set=(id,value)=>{if($(id))$(id).textContent=value;};
function renderBase(data){
 const metrics={
  'overview-cash-count':data.last_cash_count==null?'Not counted':money(data.last_cash_count),
  'overview-sales':money(data.snack_sales),'overview-units':String(data.units_sold??0),
  'overview-profit':money(data.gross_profit),
  'overview-cogs':money(data.cost_of_goods),
  'overview-stock':money(data.stock_selling_value),
  'overview-payment-cash':money(data.cash_received),
  'overview-payment-cashapp':money(data.cash_app_received),
  'overview-payment-stripe':money(data.stripe_received),
  'overview-payment-other':money(data.unclassified_received)
 };
 for(const [id,value] of Object.entries(metrics))set(id,value);
 $('overview-activity-rows').innerHTML=(data.activity||[]).map(x=>
  '<tr><td>'+esc(new Date(x.date).toLocaleString())+'</td><td>'+esc(x.item)+'</td>'+
  '<td>'+esc(x.method)+'</td><td>'+money(x.amount)+'</td></tr>'
 ).join('')||'<tr><td colspan="4">No recent activity recorded.</td></tr>';
}
function renderPnl(data){
 const complete=data.missing_cost_sales===0;
 const gross=data.gross_profit,net=data.net_profit;
 const values={
  'overview-pnl-sales':money(data.sales),
  'overview-pnl-cogs':'−'+money(data.cogs),
  'overview-pnl-gross':gross===null?'Not final':money(gross),
  'overview-pnl-expenses':'−'+money(data.operating_expenses),
  'overview-pnl-net':net===null?'Not final':signed(Number(net)),
  'overview-net-profit':net===null?'Not final':signed(Number(net)),
  'overview-operating-expenses':money(data.operating_expenses)
 };
 for(const [id,value] of Object.entries(values))set(id,value);
 const warnings=[];
 if(!complete)warnings.push(data.missing_cost_sales+' sold snack(s) are missing cost details, so final profit is unknown.');
 if(data.estimated_legacy_sales)warnings.push(data.estimated_legacy_sales+' old sales have estimated COGS.');
 if(data.expense_count===0)warnings.push('No operating expenses have been entered, so net profit could be overstated.');
 warnings.push('School debt repayments are NOT recorded as a second expense.');
 set('overview-pnl-status',warnings.join(' '));
 $('overview-pnl-status').classList.toggle('warn',!complete||data.expense_count===0);
}
function renderSchool(school,cash){
 const opening=Number(school.initial_amount||0),repaid=Number(school.total_repaid||0),due=Number(school.remaining||0);
 set('overview-school-due',money(due));set('overview-school-total',money(opening));
 set('overview-school-paid',money(repaid));set('overview-school-balance',money(due));
 set('overview-school-caption','Originally '+money(opening)+' · paid '+money(repaid)+'. This is debt, not operating loss.');
 set('overview-repaid-label',Number(school.percent_repaid||0).toFixed(1)+'% repaid');
 $('overview-school-progress-fill').style.width=Math.min(100,Math.max(0,Number(school.percent_repaid||0)))+'%';
 $('overview-school-payments').innerHTML=(school.repayments||[]).map(x=>
  '<tr><td>'+esc(new Date(x.date).toLocaleString())+'</td><td>'+money(x.amount)+'</td>'+
  '<td>'+esc(methods[x.method]||x.method)+'</td></tr>'
 ).join('')||'<tr><td colspan="3">No repayments to the school recorded.</td></tr>';
 if(!cash?.available){
  set('overview-cash-now','—');
  set('overview-cash-caption','A physical cash count is required to estimate cash available.');
  set('overview-after-debt','—');
  set('overview-after-debt-note','Cash after school debt cannot be calculated without a physical cash count.');
  return;
 }
 const available=Number(cash.liquid_cash||0);
 const afterDebt=available-due;
 set('overview-cash-now',signed(available));
 set('overview-cash-caption','Counted '+money(cash.last_count)+
 ' + received '+money(cash.cash_since_count)+
 ' − school payouts '+money(cash.cash_school_repayments)+
 ' − expenses '+money(cash.cash_operating_expenses)+'.');
 set('overview-after-debt',signed(afterDebt));
 set('overview-after-debt-note',afterDebt<0?
  'Short '+money(-afterDebt)+' of the school balance using current physical cash. This is NOT the store’s P&L loss.':
  'Cash remaining after covering the school obligation: '+money(afterDebt)+'. This is not net profit.');
 $('overview-after-debt').style.color=afterDebt<0?'#b4432c':'#0a825e';
}
function renderFunds(pos){
 const enough=pos.cash_app_balance!==null&&pos.physical_cash!==null;
 const gap=enough?pos.net_after_school:pos.cash_only_after_school;
 const txt=gap===null?'—':signed(Number(gap));
 const desc=gap===null?'Count the physical cash before calculating available funds.':
   'Money available after '+money(pos.school_due)+' owed to school, using '+
   (enough?'physical cash and a verified Cash App balance.':'physical cash only. Verify the Cash App balance to include it.');
 set('overview-profit-hero',txt);
 set('overview-net-hero-caption',desc);
 set('overview-after-debt',txt);
 set('overview-after-debt-note',desc+' This is not accounting operating profit.');
 const el=document.querySelector('#tab-finance-overview .finance-hero-profit');
 el?.classList.toggle('negative',gap!==null&&Number(gap)<0);
 const net=$('overview-after-debt');
 if(net)net.style.color=gap===null?'':Number(gap)<0?'#a74432':'#0b875d';
}
async function refresh(){
 if(!window.PANTRY_CAN_VIEW_FINANCE_SUMMARY)return;
 if(busy){refreshRequested=true;return;}
 busy=true;set('overview-status','Loading financial reports...');
 try{
  const [base,pnl,school,cash,funds]=await Promise.all([
   db.rpc('get_pantry_finance_overview'),
   db.rpc('get_pantry_pnl',{p_period:'all'}),
   db.rpc('get_pantry_school_finances'),
   db.rpc('get_pantry_liquid_cash'),
   db.rpc('get_pantry_funds_position')
  ]);
  if(base.error)throw base.error;
  renderBase(base.data||{});
  if(pnl.error){
   set('overview-pnl-status','Run PANTRY_PNL_AND_SCHOOL_RUN_ONCE.sql to enable Profit & Loss: '+pnl.error.message);
  }else renderPnl(pnl.data||{});
  if(school.error||cash.error){
   set('overview-school-caption','School cash and repayments need the finance SQL upgrade.');
   set('overview-after-debt-note',(school.error||cash.error).message);
  }else renderSchool(school.data||{},cash.data||{});
  if(funds.error){set('overview-net-hero-caption','Run CASHAPP_RECONCILE_EXCLUDE_PERSONAL_TAB.sql for verified net funds.');}
  else renderFunds(funds.data||{});
  const cautions=[];
  if(Number(base.data?.untracked_stock_count)>0)cautions.push('Some inventory quantities are not tracked.');
  set('overview-status','Read-only. School debt is tracked separately from profit. '+cautions.join(' '));
 }catch(error){
  set('overview-status','Report unavailable: '+error.message+'. Verify the financial SQL migrations are installed.');
 }finally{
  busy=false;
  if(refreshRequested){refreshRequested=false;refresh();}
 }
}
$('overview-refresh').addEventListener('click',refresh);
const nav=document.querySelector('[data-tab="finance-overview"]');
nav.addEventListener('click',()=>{
 if(!window.PANTRY_CAN_VIEW_FINANCE_SUMMARY)return;
 for(const tab of ['checkout','pos','students','snacks','activity','finances','admin'])
  $('tab-'+tab)?.classList.add('hidden');
 $('tab-finance-overview').classList.remove('hidden');
 document.querySelectorAll('.nav [data-tab]').forEach(x=>x.classList.toggle('active',x===nav));
 refresh();
});
document.querySelectorAll('.nav [data-tab]:not([data-tab="finance-overview"])').forEach(button=>
 button.addEventListener('click',()=>$('tab-finance-overview').classList.add('hidden'))
);
window.addEventListener('pantry-updated',()=>{
 if(!$('tab-finance-overview').classList.contains('hidden'))refresh();
});
})();