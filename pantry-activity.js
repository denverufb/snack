(()=>{
'use strict';
const cfg=window.SNACK_PASS_CONFIG||{};if(!window.supabase||!cfg.supabaseUrl||!cfg.supabaseAnonKey)return;
const db=window.supabase.createClient(cfg.supabaseUrl,cfg.supabaseAnonKey);
const $=id=>document.getElementById(id);
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let records=[],busy=false,loadedOnce=false,showing=false;
window.PANTRY_ACTIVITY_ACTIVE=true;
const status=s=>{$('activity-feedback').textContent=s;};
async function rpc(fn,args){const {data,error}=await db.rpc(fn,args);if(error)throw error;return data;}
async function load(){
 if(!window.PANTRY_CAN_VIEW_ACTIVITY)return;
 if(busy)return;
 busy=true;status('Loading activity...');
 try{
  const [tx,students,snacks,direct]=await Promise.all([
   db.from('transactions').select('id,kind,student_id,snack_id,delta_points,balance_after,note,created_at,archived_at').is('archived_at',null).order('created_at',{ascending:false}).limit(200),
   db.from('students').select('id,full_name').limit(1000),
   db.from('snacks').select('id,name').limit(1000),
   db.from('pantry_direct_sales').select('id,student_id,snack_name,sale_amount,payment_method,created_at')
      .is('voided_at',null).order('created_at',{ascending:false}).limit(200)
  ]);
  if(tx.error)throw tx.error;if(students.error)throw students.error;if(snacks.error)throw snacks.error;
  if(direct.error && !/pantry_direct_sales|schema cache|not found|does not exist/i.test(direct.error.message||''))throw direct.error;
  const sn=new Map((students.data||[]).map(x=>[x.id,x.full_name]));
  const pr=new Map((snacks.data||[]).map(x=>[x.id,x.name]));
  records=(tx.data||[]).map(t=>({...t,studentName:sn.get(t.student_id)||'Unlinked student',productName:pr.get(t.snack_id)||t.note||'—'}));
  records=records.concat(((direct.error?[]:direct.data)||[]).map(t=>({
    ...t,kind:'direct_sale',studentName:sn.get(t.student_id)||'Unlinked student',
    productName:t.snack_name+' ('+({cash:'Cash',cash_app:'Cash App',stripe:'Stripe'}[t.payment_method]||'Unknown')+')',
    delta_points:0,balance_after:'—'
  }))).sort((a,b)=>new Date(b.created_at)-new Date(a.created_at)).slice(0,200);
  loadedOnce=true;draw();status('Showing '+records.length+' visible transactions.');
 }catch(e){status('Activity could not load. Run upgrade_activity_inventory.sql in Supabase. '+e.message);}
 finally{busy=false;}
}
function draw(){
 const kind=$('activity-kind').value;
 const found=records.filter(t=>kind==='all'||t.kind===kind);
 const action=t=>window.PANTRY_IS_ADMIN?'<button type="button" class="btn smallbtn danger" data-remove-entry="'+esc(t.id)+'">Remove</button>':'View only';
 $('activity-rows').innerHTML=found.map(t=>'<tr data-id="'+esc(t.id)+'"><td>'+esc(new Date(t.created_at).toLocaleString())+'</td><td>'+esc(t.studentName)+'</td><td>'+esc(t.kind)+'</td><td>'+esc(t.productName)+'</td><td>'+(t.kind==='direct_sale'?'$'+Number(t.sale_amount).toFixed(2):t.delta_points)+'</td><td>'+t.balance_after+'</td><td>'+action(t)+'</td></tr>').join('')||'<tr><td colspan="7" class="empty">No visible records.</td></tr>';
 $('activity-explanation').textContent=window.PANTRY_IS_ADMIN
  ?'Remove hides a test entry from Activity and the financial report. It does not change student points or stock. The original remains in the Supabase audit trail.'
  :'This is read-only access. Only the administrator can remove activity.';
}
$('activity-rows').addEventListener('click',async e=>{
 const btn=e.target.closest('[data-remove-entry]');if(!btn)return;
 e.preventDefault();e.stopImmediatePropagation();
 const tx=records.find(x=>x.id===btn.dataset.removeEntry);
 if(!tx)return;
 if(!window.PANTRY_IS_ADMIN){status('Only administrators can remove activity.');return;}
 if(!confirm('Hide this '+tx.kind+' from Activity and financial reports? Points and inventory stay unchanged.'))return;
 const adminCode=await window.PANTRY_SCAN_ADMIN_BARCODE();
 if(!adminCode)return;
 btn.disabled=true;btn.textContent='Removing...';status('Verifying administrator barcode...');
 try{
  if(tx.kind==='direct_sale')await rpc('admin_remove_direct_sale',{p_sale_id:tx.id,p_admin_barcode:adminCode});
  else await rpc('admin_remove_activity',{p_transaction_id:tx.id,p_admin_barcode:adminCode});
  records=records.filter(x=>x.id!==tx.id);
  draw();status('Entry removed from Activity and reporting.');
  window.dispatchEvent(new Event('pantry-updated'));
 }catch(err){btn.disabled=false;btn.textContent='Remove';status('Removal failed: '+err.message);}
},true);
$('activity-kind').addEventListener('change',draw);
$('refresh-activity').addEventListener('click',()=>load(),true);
document.querySelector('[data-tab="activity"]').addEventListener('click',()=>{
 if(!window.PANTRY_CAN_VIEW_ACTIVITY)return;
 if(!loadedOnce)load();else draw();
},true);
window.addEventListener('pantry-updated',()=>{loadedOnce=false;});
window.addEventListener('pantry-role-ready',()=>{
 if(window.PANTRY_CAN_VIEW_ACTIVITY&&!$('tab-activity').classList.contains('hidden')){
  if(!loadedOnce)load();else draw();
 }
});
})();
