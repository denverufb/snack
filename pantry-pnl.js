(()=>{
'use strict';
const cfg=window.SNACK_PASS_CONFIG||{};
if(!window.supabase||!cfg.supabaseUrl||!cfg.supabaseAnonKey)return;
const db=window.supabase.createClient(cfg.supabaseUrl,cfg.supabaseAnonKey);
const $=id=>document.getElementById(id);
const usd=n=>'$'+Math.abs(Number(n||0)).toFixed(2);
const signed=n=>n<0?'−'+usd(n):usd(n);
const escape=s=>String(s??'').replace(/[&<>"']/g,c=>({
 '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'
}[c]));
const methodName={cash:'Cash',cash_app:'Cash App',stripe:'Stripe',other:'Other funds'};
const categoryName={supplies:'Supplies',fees:'Payment fees',marketing:'Marketing',
 equipment:'Equipment',rent:'Rent / space',other:'Other'};
let loading=false,pendingSchool=null,pendingExpense=null,latestSchool=null,latestCash=null;
const viewing=()=>window.PANTRY_IS_ADMIN||window.PANTRY_CAN_VIEW_FINANCES===true;
const set=(id,value)=>{const n=$(id);if(n)n.textContent=value;};
function positiveAmount(value){
 const raw=String(value||'').trim();
 const n=Number(raw);
 if(raw===''||!Number.isFinite(n)||n<=0||n>100000||
   Math.abs(Math.round(n*100)-n*100)>.00001)return null;
 return Math.round(n*100)/100;
}
async function rpc(name,args){
 const {data,error}=await db.rpc(name,args||{});
 if(error)throw error;
 return data;
}
function schoolRender(data){
 latestSchool=data;
 const initial=Number(data.initial_amount||0);
 const paid=Number(data.total_repaid||0);
 const due=Number(data.remaining||0);
 for(const id of ['finance-school-due','finance-school-remaining'])set(id,usd(due));
 for(const id of ['finance-school-original','finance-school-total'])set(id,usd(initial));
 for(const id of ['finance-school-repaid','finance-school-total-repaid'])set(id,usd(paid));
 set('finance-school-progress-label',Number(data.percent_repaid||0).toFixed(1)+'% repaid');
 $('finance-school-progress-fill').style.width=Math.min(100,Math.max(0,Number(data.percent_repaid||0)))+'%';
 const rows=Array.isArray(data.repayments)?data.repayments:[];
 $('finance-school-history').innerHTML=rows.map(x=>
   '<tr><td>'+escape(new Date(x.date).toLocaleString())+'</td>'+
   '<td>'+usd(x.amount)+'</td><td>'+escape(methodName[x.method]||x.method)+'</td>'+
   '<td>'+escape(x.note||'—')+'</td></tr>'
 ).join('')||'<tr><td colspan="4">No payments to the school have been recorded.</td></tr>';
 const canRecord=window.PANTRY_IS_ADMIN===true&&due>0;
 $('finance-school-repay-admin').style.display=canRecord?'':'none';
 set('finance-school-status',due===0?'The school obligation is fully paid.':
   'School repayments reduce this balance, not your snack-sales profit. Record payments only after sending the money.');
 renderCoverage();
}
function cashRender(data){
 latestCash=data;
 if(!data||!data.available){
  set('finance-liquid-cash','—');
  set('finance-liquid-meta','No physical cash count yet. Record a drawer count to estimate cash available.');
  renderCoverage();
  return;
 }
 set('finance-liquid-cash',signed(Number(data.liquid_cash)));
 set('finance-liquid-meta',
   'Last count '+usd(data.last_count)+' + cash received '+usd(data.cash_since_count)+
   ' − school cash payments '+usd(data.cash_school_repayments)+
   ' − cash operating expenses '+usd(data.cash_operating_expenses)+'.');
 renderCoverage();
}
function renderCoverage(){
 if(!latestCash?.available||!latestSchool){
  set('finance-net-school-cash','—');
  set('finance-net-school-explain','Cash on hand minus the remaining school balance. This is not the P&L result.');
  return;
 }
 const remaining=Number(latestSchool.remaining||0);
 const cash=Number(latestCash.liquid_cash||0);
 const gap=cash-remaining;
 set('finance-net-school-cash',signed(gap));
 set('finance-net-school-explain',
  gap<0?'You need '+usd(-gap)+' more physical cash to cover the remaining amount owed to the school. This is NOT proof of an operating loss.':
   'Your recorded cash could cover the remaining school debt by '+usd(gap)+'. This does not equal net profit.');
 $('finance-net-school-cash').style.color=gap>=0?'#0a825d':'#a74432';
}
function pnlRender(data){
 const gross=data.gross_profit,net=data.net_profit;
 const unknown=Number(data.missing_cost_sales||0),estimated=Number(data.estimated_legacy_sales||0);
 set('pnl-sales',usd(data.sales));
 set('pnl-cogs','−'+usd(data.cogs));
 set('pnl-gross',gross===null?'Not final':usd(gross));
 set('pnl-expenses','−'+usd(data.operating_expenses));
 set('pnl-net',net===null?'Not final':signed(Number(net)));
 set('pnl-units',String(data.units_sold??0));
 set('pnl-margin',data.gross_margin_pct===null?'—':Number(data.gross_margin_pct).toFixed(1)+'%');
 set('finance-hero-profit',net===null?'—':signed(Number(net)));
 const label=document.querySelector('#tab-finances .finance-hero-profit .finance-hero-label');
 if(label)label.textContent=data.period==='month'?'NET OPERATING PROFIT · THIS MONTH':'NET OPERATING PROFIT · ALL RECORDED TIME';
 const hero=document.querySelector('.finance-hero-profit');
 hero?.classList.toggle('negative',net!==null&&Number(net)<0);
 const warnings=[];
 if(unknown)warnings.push(unknown+' sale(s) are missing cost information. Profit cannot yet be calculated reliably.');
 if(estimated)warnings.push(estimated+' older sales use estimates based on current unit costs.');
 if(!Number(data.expense_count))warnings.push('No operating expenses have been recorded. Net profit may be overstated until actual fees and expenses are added.');
 if(!warnings.length)warnings.push('Based on all sales and expenses recorded in Snack Pass. This does not include unentered expenses, taxes, or untracked deposits.');
 warnings.push('Payments toward the $282.11 school obligation reduce a debt, not operating profit a second time.');
 const note=$('pnl-status');
 note.textContent=warnings.join(' ');
 note.classList.toggle('warn',unknown>0||estimated>0||Number(data.expense_count)===0);
 const expenses=Array.isArray(data.recent_expenses)?data.recent_expenses:[];
 $('pnl-expense-rows').innerHTML=expenses.map(x=>
   '<tr><td>'+escape(new Date(x.date).toLocaleString())+'</td>'+
   '<td>'+escape(categoryName[x.category]||x.category)+'</td>'+
   '<td>'+escape(methodName[x.method]||x.method)+'</td><td>'+usd(x.amount)+'</td>'+
   '<td>'+escape(x.note||'—')+'</td></tr>'
 ).join('')||'<tr><td colspan="5">No recorded operating expenses for this period.</td></tr>';
 $('pnl-expense-admin').style.display=window.PANTRY_IS_ADMIN?'':'none';
}
async function load(){
 if(!viewing()||loading)return;
 loading=true;
 try{
  const period=$('pnl-period').value;
  const names=[
    db.rpc('get_pantry_pnl',{p_period:period}),
    db.rpc('get_pantry_school_finances'),
    db.rpc('get_pantry_liquid_cash')
  ];
  const [pnl,school,cash]=await Promise.all(names);
  if(pnl.error)throw pnl.error;
  if(school.error)throw school.error;
  if(cash.error)throw cash.error;
  pnlRender(pnl.data||{});
  schoolRender(school.data||{});
  cashRender(cash.data||{});
 }catch(error){
  set('pnl-status','P&L is unavailable: '+error.message+
    '. Run PANTRY_PNL_AND_SCHOOL_RUN_ONCE.sql in Supabase after previous setup migrations.');
  $('pnl-status').classList.add('warn');
  set('finance-school-status','School balance not loaded: '+error.message);
 }finally{loading=false;}
}
$('pnl-period').addEventListener('change',load);
$('finance-school-repay-form').addEventListener('submit',async e=>{
 e.preventDefault();
 if(!window.PANTRY_IS_ADMIN)return;
 const amount=positiveAmount($('finance-school-payment-amount').value);
 const method=$('finance-school-payment-method').value;
 const note=$('finance-school-payment-note').value.trim();
 if(amount===null){set('finance-school-status','Enter a valid payment with two decimal places.');return;}
 if(latestSchool&&amount>Number(latestSchool.remaining)){
  set('finance-school-status','That exceeds the remaining school balance.');return;
 }
 if(!confirm('Confirm that '+usd(amount)+' was ALREADY paid to the school by '+
  (methodName[method]||method)+'? This reduces what the school is owed.'))return;
 const button=$('finance-school-payment-save');
 if(!pendingSchool||pendingSchool.amount!==amount||pendingSchool.method!==method||
    pendingSchool.note!==note){
  pendingSchool={amount,method,note,id:crypto.randomUUID()};
 }
 button.disabled=true;
 try{
  await rpc('record_pantry_school_repayment',{
   p_amount:amount,p_payment_method:method,p_note:note,p_request_id:pendingSchool.id
  });
  pendingSchool=null;
  e.target.reset();
  set('finance-school-status',usd(amount)+' repayment recorded. School balance and cash updated.');
  await load();
  window.dispatchEvent(new Event('pantry-updated'));
 }catch(error){
  set('finance-school-status','Repayment not confirmed: '+error.message+
   '. Retrying the same details reuses the same transaction ID.');
 }finally{button.disabled=false;}
});
$('pnl-expense-form').addEventListener('submit',async e=>{
 e.preventDefault();
 if(!window.PANTRY_IS_ADMIN)return;
 const amount=positiveAmount($('pnl-expense-amount').value);
 const category=$('pnl-expense-category').value,method=$('pnl-expense-method').value;
 const note=$('pnl-expense-note').value.trim();
 if(amount===null){set('pnl-expense-status','Enter a valid amount with up to two decimals.');return;}
 if(!confirm('Record '+usd(amount)+' already PAID for '+(categoryName[category]||category)+
   ' using '+(methodName[method]||method)+'? Do not include snack inventory or school debt payments.'))return;
 if(!pendingExpense||pendingExpense.amount!==amount||pendingExpense.category!==category||
   pendingExpense.method!==method||pendingExpense.note!==note){
  pendingExpense={amount,category,method,note,id:crypto.randomUUID()};
 }
 const button=$('pnl-expense-save');
 button.disabled=true;
 try{
  await rpc('record_pantry_operating_expense',{
   p_amount:amount,p_category:category,p_payment_method:method,
   p_note:note,p_request_id:pendingExpense.id
  });
  pendingExpense=null;e.target.reset();
  set('pnl-expense-status','Recorded '+usd(amount)+' operating expense. P&L updated.');
  await load();window.dispatchEvent(new Event('pantry-updated'));
 }catch(error){
  set('pnl-expense-status','Expense not confirmed: '+error.message+
   '. Retrying the same details reuses the same transaction ID.');
 }finally{button.disabled=false;}
});
document.querySelector('[data-tab="finances"]')?.addEventListener('click',()=>{
 if(viewing())setTimeout(load,0);
});
$('finance-refresh').addEventListener('click',load);
window.addEventListener('pantry-updated',()=>{
 if(!$('tab-finances')?.classList.contains('hidden'))load();
});
window.addEventListener('pantry-role-ready',()=>{
 if(!window.PANTRY_IS_ADMIN)$('finance-school-repay-admin').style.display='none';
 if(!window.PANTRY_IS_ADMIN)$('pnl-expense-admin').style.display='none';
 if(viewing()&&!$('tab-finances').classList.contains('hidden'))load();
});
})();