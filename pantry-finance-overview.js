(()=>{
'use strict';
const cfg=window.SNACK_PASS_CONFIG||{};
if(!window.supabase||!cfg.supabaseUrl||!cfg.supabaseAnonKey)return;
const db=window.supabase.createClient(cfg.supabaseUrl,cfg.supabaseAnonKey);
const $=id=>document.getElementById(id);
const money=value=>'$'+Number(value||0).toFixed(2);
const safe=value=>String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let busy=false;
async function refresh(){
 if(!window.PANTRY_CAN_VIEW_FINANCE_SUMMARY||busy)return;
 busy=true;
 $('overview-status').textContent='Loading current financial report...';
 try{
  const {data,error}=await db.rpc('get_pantry_finance_overview');
  if(error)throw error;
  const metrics={
   'overview-cash-count':data.last_cash_count===null?'Not counted':money(data.last_cash_count),
   'overview-sales':money(data.snack_sales),
   'overview-units':String(data.units_sold??0),
   'overview-profit':money(data.gross_profit),
   'overview-cogs':money(data.cost_of_goods),
   'overview-stock':money(data.stock_selling_value),
   'overview-payment-cash':money(data.cash_received),
   'overview-payment-cashapp':money(data.cash_app_received),
   'overview-payment-stripe':money(data.stripe_received),
   'overview-payment-other':money(data.unclassified_received)
  };
  for(const [id,value] of Object.entries(metrics))$(id).textContent=value;
  $('overview-activity-rows').innerHTML=(data.activity||[]).map(item=>
   '<tr><td>'+safe(new Date(item.date).toLocaleString())+'</td><td>'+safe(item.item)+'</td>'+
   '<td>'+safe(item.method)+'</td><td>'+money(item.amount)+'</td></tr>'
  ).join('')||'<tr><td colspan="4" class="empty">No transactions yet.</td></tr>';
  const notes=[];
  if(Number(data.uncosted_sales)>0)notes.push(data.uncosted_sales+' sales have unknown cost');
  if(Number(data.untracked_stock_count)>0)notes.push(data.untracked_stock_count+' stock items are untracked');
  $('overview-status').textContent='Read-only report. Latest physical cash count is not necessarily current drawer balance.'+
   (notes.length?' Note: '+notes.join('; ')+'.':'');
 }catch(error){
  $('overview-status').textContent='Could not load overview: '+error.message+'. Run PANTRY_FIVE_ROLES_UPGRADE.sql in Supabase.';
 }finally{busy=false;}
}
$('overview-refresh').addEventListener('click',refresh);
const nav=document.querySelector('[data-tab="finance-overview"]');
nav.addEventListener('click',()=>{
 if(!window.PANTRY_CAN_VIEW_FINANCE_SUMMARY)return;
 for(const tab of ['checkout','pos','students','snacks','activity','finances','admin']){
   $('tab-'+tab)?.classList.add('hidden');
 }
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