(() => {
'use strict';
const cfg=window.SNACK_PASS_CONFIG||{};
if(!window.supabase||!cfg.supabaseUrl||!cfg.supabaseAnonKey)return;
const db=window.supabase.createClient(cfg.supabaseUrl,cfg.supabaseAnonKey);
const $=id=>document.getElementById(id);
window.PANTRY_IS_ADMIN=false;
window.PANTRY_CAN_VIEW_ACTIVITY=false;
window.PANTRY_CAN_VIEW_FINANCES=false;
window.PANTRY_CAN_CHECKOUT=false;
window.PANTRY_CAN_VIEW_STUDENTS=false;
window.PANTRY_CAN_VIEW_SNACKS=false;
window.PANTRY_CAN_MANAGE_STOCK=false;
window.PANTRY_CAN_VIEW_FINANCE_SUMMARY=false;
window.PANTRY_ROLE_READY=false;

function scanAdminBarcode(){
 return new Promise(resolve=>{
  const backdrop=document.createElement('div');
  backdrop.style.cssText='position:fixed;inset:0;background:rgba(4,20,35,.72);z-index:999;display:flex;align-items:center;justify-content:center;padding:20px';
  const panel=document.createElement('div');
  panel.style.cssText='background:#fff;color:#102c40;padding:26px;border-radius:16px;max-width:460px;width:100%;box-shadow:0 20px 60px #0004';
  const title=document.createElement('h2');
  title.textContent='Scan administrator student ID';
  const copy=document.createElement('p');
  copy.textContent='Scan your registered student ID barcode to authorize this removal. You must also be signed in as administrator.';
  const input=document.createElement('input');
  input.type='password';input.className='field';input.autocomplete='off';
  input.placeholder='Scan your ID here, then Enter';
  input.setAttribute('aria-label','Administrator barcode');
  const cancel=document.createElement('button');
  cancel.type='button';cancel.className='btn';cancel.textContent='Cancel';
  let done=false;
  const close=value=>{
   if(done)return;done=true;backdrop.remove();resolve(value);
  };
  input.addEventListener('keydown',e=>{
   if(e.key==='Enter'){e.preventDefault();close(input.value.trim());}
   else if(e.key==='Escape'){e.preventDefault();close(null);}
  });
  cancel.addEventListener('click',()=>close(null));
  panel.append(title,copy,input,cancel);
  backdrop.appendChild(panel);
  document.body.appendChild(backdrop);input.focus();
 });
}
window.PANTRY_SCAN_ADMIN_BARCODE=scanAdminBarcode;

const section=$('tab-admin');
const adminNav=document.querySelector('[data-tab="admin"]');
const financeNav=document.querySelector('[data-tab="finances"]');
const activityNav=document.querySelector('[data-tab="activity"]');
const snackForm=$('snack-form')?.closest('section.card');
const summaryNav=document.querySelector('[data-tab="finance-overview"]');
let role=null,opening=false;
let cashiers=[],selectedCashierId=null;
let staffFilter='all',editingStaffId=null;
const staffRoleLabels={cashier:'Cashier',staff:'Cashier',finance:'Finance',stocker:'Stocker',finance_viewer:'Finance Viewer'};
const staffModules=['pos','students','snacks','activity','finances','overview','stock_edit'];

function applyAccess({isAdmin=false,canViewActivity=false,canViewFinances=false,
 canCheckout=false,canViewStudents=false,canViewSnacks=false,canManageStock=false,
 canViewSummary=false,ready=false}={}){
 window.PANTRY_IS_ADMIN=isAdmin;
 window.PANTRY_CAN_VIEW_ACTIVITY=canViewActivity;
 window.PANTRY_CAN_VIEW_FINANCES=canViewFinances;
 window.PANTRY_CAN_CHECKOUT=canCheckout;
 window.PANTRY_CAN_VIEW_STUDENTS=canViewStudents;
 window.PANTRY_CAN_VIEW_SNACKS=canViewSnacks;
 window.PANTRY_CAN_MANAGE_STOCK=canManageStock;
 window.PANTRY_CAN_VIEW_FINANCE_SUMMARY=canViewSummary;
 window.PANTRY_ROLE_READY=ready;
 const allowed={pos:canCheckout,checkout:isAdmin,students:canViewStudents,
   snacks:canViewSnacks,activity:canViewActivity,finances:canViewFinances,
   'finance-overview':canViewSummary,admin:isAdmin};
 for(const [tab,visible] of Object.entries(allowed)){
  const button=document.querySelector('.nav [data-tab="'+tab+'"]');
  if(button)button.style.display=visible?'':'none';
  if(!visible)$('tab-'+tab)?.classList.add('hidden');
 }
 if(snackForm)snackForm.style.display=isAdmin?'':'none';
 const tips=$('admin-only-note');
 if(tips)tips.style.display=isAdmin?'':'none';
 $('student-search')?.dispatchEvent(new Event('input'));
 window.dispatchEvent(new Event('pantry-role-ready'));
 if(ready&&!$('app')?.classList.contains('hidden')){
  const preferred=isAdmin||canCheckout?'pos':canViewSnacks?'snacks':
    canViewFinances?'finances':canViewSummary?'finance-overview':
    canViewActivity?'activity':null;
  const active=document.querySelector('.nav [data-tab].active')?.dataset.tab;
  if(preferred&&(!allowed[active]||!active||$('tab-'+active)?.classList.contains('hidden')))
    document.querySelector('.nav [data-tab="'+preferred+'"]')?.click();
 }
}
function cash(n){return '$'+Number(n||0).toFixed(2);}
function esc(value){return String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
async function rpc(name,args){
 const {data,error}=await db.rpc(name,args||{});
 if(error)throw error;return data;
}
async function loadAccount(){
 if(!window.PANTRY_IS_ADMIN||!section)return;
 const notice=$('admin-status');
 try{
  const data=await rpc('get_admin_account');
  notice.textContent=data.student_linked?'Administrator account is linked to '+data.student_name+'.':'Link your registered student barcode before enabling a tab or removing records.';
  $('admin-mode').value=data.account_mode||'points';
  $('admin-tab-balance').textContent=cash(data.tab_balance);
  $('admin-charged').textContent=cash(data.charged);
  $('admin-paid').textContent=cash(data.paid);
  $('admin-link-card').style.display=data.student_linked?'none':'';
  const [charges,payments]=await Promise.all([
    db.from('pantry_tab_charges').select('id,snack_name,amount,created_at')
      .is('voided_at',null).order('created_at',{ascending:false}).limit(100),
    db.from('pantry_tab_payments').select('id,amount,created_at')
      .is('voided_at',null).order('created_at',{ascending:false}).limit(100)
  ]);
  if(charges.error)throw charges.error;
  if(payments.error)throw payments.error;
  const events=[
    ...(charges.data||[]).map(x=>({id:x.id,label:x.snack_name,amount:x.amount,kind:'charge',time:x.created_at})),
    ...(payments.data||[]).map(x=>({id:x.id,label:'Payment received',amount:-x.amount,kind:'payment',time:x.created_at}))
  ].sort((a,b)=>new Date(b.time)-new Date(a.time));
  $('admin-tab-rows').innerHTML=events.map(t=>
   '<tr><td>'+new Date(t.time).toLocaleString()+'</td><td>'+
   String(t.label).replace(/[&<>]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;'}[c]))+
   '</td><td>'+cash(t.amount)+'</td><td><button class="btn smallbtn danger" data-admin-tab-remove="'+t.kind+'" data-id="'+t.id+'">Remove</button></td></tr>'
  ).join('')||'<tr><td colspan="4">No tab activity yet.</td></tr>';
 }catch(e){notice.textContent='Administrator setup unavailable: '+e.message;}
}
function showStaffAccounts(){
 const shown=cashiers.filter(c=>staffFilter==='all'||(staffFilter!=='admin'&&(c.role==='staff'?'cashier':c.role)===staffFilter));
 $('staff-primary-admin').style.display=staffFilter==='all'||staffFilter==='admin'?'flex':'none';
 for(const button of document.querySelectorAll('[data-staff-filter]')){
  button.classList.toggle('selected',button.dataset.staffFilter===staffFilter);
 }
 $('cashier-rows').innerHTML=shown.map(c=>
   '<tr class="'+(c.active?'':'inactive')+'"><td><strong>'+esc(c.display_name)+'</strong></td>'+
   '<td>'+esc(c.email||'Not recorded')+'</td><td><select class="field" aria-label="Role for '+esc(c.display_name)+'" data-cashier-role="'+esc(c.id)+'">'+
   ['cashier','finance','stocker','finance_viewer'].map(value=>'<option value="'+value+'" '+((c.role==='staff'?'cashier':c.role)===value?'selected':'')+'>'+staffRoleLabels[value]+'</option>').join('')+
   '</select></td><td><span class="tag '+(c.active?'green':'')+'">'+(c.active?'Active':'Disabled')+'</span></td>'+
   '<td>'+Number(c.purchase_count||0)+'</td><td>'+cash(c.sales_total)+'</td>'+
   '<td>'+(c.last_sale?esc(new Date(c.last_sale).toLocaleString()):'No purchases')+'</td>'+
   '<td class="actions"><button class="btn smallbtn" data-cashier-action="preview" data-id="'+c.id+'">Preview</button> '+
   '<button class="btn smallbtn primary" data-cashier-action="access" data-id="'+c.id+'">Access</button> '+
   '<button class="btn smallbtn" data-cashier-action="history" data-id="'+c.id+'">Purchases</button> '+
   '<button class="btn smallbtn" data-cashier-action="toggle" data-id="'+c.id+'">'+(c.active?'Disable':'Enable')+'</button> '+
   (c.email?'<button class="btn smallbtn" data-cashier-action="reset" data-id="'+c.id+'">Reset password</button>':'')+'</td></tr>'
 ).join('')||'<tr><td colspan="8" class="empty">'+(staffFilter==='admin'?'The primary administrator is shown above.':'No accounts in this category.')+'</td></tr>';
}
function openStaffAccess(account){
 if(!account||!window.PANTRY_IS_ADMIN)return;
 editingStaffId=account.id;
 $('staff-access-title').textContent='Access for '+account.display_name+' · '+(staffRoleLabels[account.role]||'Cashier');
 for(const module of staffModules){
  const checkbox=$('staff-access-form').elements.namedItem(module);
  if(checkbox)checkbox.checked=account.access?.[module]===true;
 }
 $('staff-access-status').textContent='Changes will only affect this account. Your own Admin controls remain private.';
 $('staff-access-editor').classList.remove('hidden');
 $('staff-access-editor').scrollIntoView({behavior:'smooth',block:'nearest'});
}
function closeStaffAccess(){
 editingStaffId=null;
 $('staff-access-editor').classList.add('hidden');
}
async function loadCashiers(){
 if(!window.PANTRY_IS_ADMIN)return;
 const status=$('cashier-status');
 status.textContent='Loading staff accounts...';
 try{
  const data=await rpc('get_admin_cashiers');
  cashiers=(data.cashiers||[]).map(x=>({...x,role:x.role||'cashier'}));
  const active=Number(data.active_count||0),limit=Number(data.limit||15);
  $('cashier-count').textContent=active+' of '+limit+' active staff accounts';
  $('cashier-create').disabled=active>=limit;
  const counts={all:cashiers.length+1,admin:1,cashier:0,finance:0,stocker:0,finance_viewer:0};
  for(const employee of cashiers){
   const role=employee.role==='staff'?'cashier':employee.role;
   if(Object.hasOwn(counts,role))counts[role]++;
  }
  for(const [role,count] of Object.entries(counts)){
   const node=$('role-count-'+role);if(node)node.textContent=count;
  }
  showStaffAccounts();
  if(editingStaffId){
   const current=cashiers.find(c=>c.id===editingStaffId);
   if(current)openStaffAccess(current);else closeStaffAccess();
  }
  status.textContent='Choose an account type above, or select Access beside a staff member to edit their sections.';
 }catch(e){
  status.textContent='Staff access is unavailable. Run RESTORE_ADMIN_AND_CUSTOM_ACCESS.sql in Supabase. '+e.message;
 }
}
async function loadCashierPurchases(staffId){
 if(!window.PANTRY_IS_ADMIN)return;
 const cashier=cashiers.find(c=>c.id===staffId);
 if(cashier)$('cashier-purchase-title').textContent=cashier.display_name+' purchase history';
 $('cashier-purchase-status').textContent='Loading purchase history...';
 try{
  const data=await rpc('get_admin_cashier_purchases',{p_staff_id:staffId,p_limit:250});
  const purchases=data.purchases||[];
  $('cashier-purchase-rows').innerHTML=purchases.map(p=>
   '<tr><td>'+esc(new Date(p.created_at).toLocaleString())+'</td><td>'+esc(p.student_name)+'</td><td>'+esc(p.snack_name)+'</td><td>'+cash(p.amount)+'</td><td>'+esc(p.payment_type)+'</td><td><span class="tag '+(p.status==='completed'?'green':'orange')+'">'+esc(p.status)+'</span></td></tr>'
  ).join('')||'<tr><td colspan="6" class="empty">No purchases recorded for this cashier.</td></tr>';
  $('cashier-purchase-status').textContent=purchases.length+' purchase record'+(purchases.length===1?'':'s')+' shown.';
 }catch(e){
  $('cashier-purchase-status').textContent='Could not load cashier purchases: '+e.message;
 }
}
async function loadAdminData(){
 await Promise.all([loadAccount(),loadCashiers()]);
 if(selectedCashierId&&cashiers.some(c=>c.id===selectedCashierId))loadCashierPurchases(selectedCashierId);
}
async function syncRole(){
 try{
  const {data:session,error}=await db.auth.getSession();if(error)throw error;
  if(!session.session){role=null;applyAccess();return;}
  const result=await rpc('get_pantry_role');
  role=result.role;
  const isAdmin=role==='admin';
  applyAccess({
   isAdmin,
   canViewActivity:isAdmin||result.can_view_activity===true,
   canViewFinances:isAdmin||result.can_view_finances===true,
   canCheckout:isAdmin||result.can_checkout===true,
   canViewStudents:isAdmin||result.can_view_students===true,
   canViewSnacks:isAdmin||result.can_view_snacks===true,
   canManageStock:isAdmin||result.can_manage_stock===true,
   canViewSummary:isAdmin||result.can_view_finance_summary===true,
   ready:true
  });
  if(isAdmin)loadAdminData();
 }catch(e){role=null;applyAccess();}
}
if(adminNav){
 adminNav.addEventListener('click',()=>{
  if(!window.PANTRY_IS_ADMIN)return;
  for(const id of ['checkout','pos','students','snacks','activity','finances','finance-overview']){
   $('tab-'+id)?.classList.add('hidden');
  }
  section.classList.remove('hidden');
  document.querySelectorAll('.nav button').forEach(b=>b.classList.toggle('active',b===adminNav));
  loadAdminData();
 });
 document.querySelectorAll('.nav button').forEach(button=>{
  if(button!==adminNav)button.addEventListener('click',()=>section.classList.add('hidden'));
 });
}
$('admin-refresh')?.addEventListener('click',loadAdminData);
$('cashier-refresh')?.addEventListener('click',loadCashiers);
$('cashier-form')?.addEventListener('submit',async e=>{
 e.preventDefault();
 if(!window.PANTRY_IS_ADMIN)return;
 const displayName=$('cashier-name').value.trim();
 const email=$('cashier-email').value.trim().toLowerCase();
 const password=$('cashier-password').value;
 const staffRole=$('cashier-role').value;
 const status=$('cashier-status');
 if(displayName.length<2||displayName.length>100){status.textContent='Enter the cashier’s full name.';return;}
 if(password.length<12||password.length>72){status.textContent='Temporary password must be 12 to 72 characters.';return;}
 const button=$('cashier-create');button.disabled=true;status.textContent='Creating the secure cashier login...';
 try{
  const {data:sessionResult,error:sessionError}=await db.auth.getSession();
  const session=sessionResult?.session;
  if(sessionError||!session?.access_token){
   throw new Error('Your login has expired. Sign out and back in as administrator.');
  }
  const {data,error}=await db.functions.invoke('create-cashier',{
    headers:{Authorization:'Bearer '+session.access_token},
    body:{display_name:displayName,email,password,role:staffRole}
  });
  if(error){
   const context=error.context;
   let message=error.message||'Cashier account could not be created.';
   if(context&&typeof context.clone==='function'){
    try{
     const body=await context.clone().json();
     message=body.error||body.message||message;
    }catch(_ignored){}
   }
   const code=Number(context?.status)||0;
   if(code===404){
    message='The create-cashier Edge Function is not deployed in Supabase. Open Edge Functions and deploy it.';
   }else if(code===401&&/non-2xx|jwt|invalid token/i.test(message)){
    message='Supabase rejected authentication (401). Sign in again, then check that create-cashier is deployed with legacy JWT verification OFF.';
   }else if(code===403&&/non-2xx/i.test(message)){
    message='Access denied (403). Sign in with the administrator account and verify its staff role.';
   }else if(error.name==='FunctionsFetchError'){
    message='Could not reach the create-cashier Edge Function. Check that it is deployed in your Supabase project and that browser CORS requests are allowed.';
   }else if(error.name==='FunctionsRelayError'){
    message='Supabase could not route the request to create-cashier. Check its deployment and Edge Function logs.';
   }
   throw new Error(message);
  }
  if(!data?.cashier?.id)throw new Error('No cashier was returned by Supabase. Review the function logs before retrying.');
  e.target.reset();
  const createdName=data?.cashier?.display_name||displayName;
  await loadCashiers();
  status.textContent='Created '+createdName+' as '+(staffRoleLabels[staffRole]||staffRole)+'. Share the temporary password privately.';
 }catch(err){status.textContent='Account creation failed: '+err.message;}
 finally{button.disabled=cashiers.filter(c=>c.active).length>=15;}
});
$('staff-role-filters')?.addEventListener('click',e=>{
 const button=e.target.closest('[data-staff-filter]');
 if(!button||!window.PANTRY_IS_ADMIN)return;
 staffFilter=button.dataset.staffFilter;
 closeStaffAccess();showStaffAccounts();
});
$('staff-access-cancel')?.addEventListener('click',closeStaffAccess);
$('staff-access-form')?.addEventListener('submit',async e=>{
 e.preventDefault();
 if(!window.PANTRY_IS_ADMIN||!editingStaffId)return;
 const staff=cashiers.find(c=>c.id===editingStaffId);
 if(!staff)return;
 const access=Object.fromEntries(staffModules.map(module=>[
  module,Boolean(e.target.elements.namedItem(module)?.checked)
 ]));
 const button=$('staff-access-save');
 button.disabled=true;
 $('staff-access-status').textContent='Saving account permissions...';
 try{
  await rpc('set_pantry_staff_access',{p_staff_id:staff.id,p_access:access});
  await loadCashiers();
  $('staff-access-status').textContent='Saved access for '+staff.display_name+'. This does not grant Admin or personal account access.';
 }catch(error){
  $('staff-access-status').textContent='Could not save permissions: '+error.message;
 }finally{button.disabled=false;}
});
$('cashier-rows')?.addEventListener('change',async e=>{
 const select=e.target.closest('[data-cashier-role]');
 if(!select||!window.PANTRY_IS_ADMIN)return;
 const account=cashiers.find(x=>x.id===select.dataset.cashierRole);
 if(!account)return;
 const nextRole=select.value;
 if(!confirm('Change '+account.display_name+' to '+nextRole.replace('_',' ')+'? Their available tabs and permissions will change when they next access the app.')){
  select.value=account.role==='staff'?'cashier':account.role;return;
 }
 select.disabled=true;
 try{
  await rpc('set_pantry_staff_role',{p_staff_id:account.id,p_role:nextRole});
  closeStaffAccess();await loadCashiers();
  $('cashier-status').textContent='Updated '+account.display_name+' to '+nextRole.replace('_',' ')+'.';
 }catch(error){
  select.disabled=false;
  select.value=account.role==='staff'?'cashier':account.role;
  $('cashier-status').textContent='Could not change role: '+error.message;
 }
});
$('cashier-rows')?.addEventListener('click',async e=>{
 const button=e.target.closest('[data-cashier-action]');if(!button||!window.PANTRY_IS_ADMIN)return;
 const cashier=cashiers.find(c=>c.id===button.dataset.id);if(!cashier)return;
 if(button.dataset.cashierAction==='preview'){
  window.dispatchEvent(new CustomEvent('pantry-open-staff-preview',{detail:{staffId:cashier.id}}));
  return;
 }
 if(button.dataset.cashierAction==='access'){
  openStaffAccess(cashier);return;
 }
 if(button.dataset.cashierAction==='history'){
  selectedCashierId=cashier.id;
  await loadCashierPurchases(cashier.id);
  return;
 }
 if(button.dataset.cashierAction==='toggle'){
  if(!confirm((cashier.active?'Disable ':'Enable ')+cashier.display_name+'?'))return;
  button.disabled=true;
  try{await rpc('set_cashier_active',{p_staff_id:cashier.id,p_active:!cashier.active});await loadCashiers();}
  catch(err){$('cashier-status').textContent=err.message;button.disabled=false;}
  return;
 }
 if(button.dataset.cashierAction==='reset'){
  if(!confirm('Send a password-reset email to '+cashier.email+'?'))return;
  button.disabled=true;
  try{
   const redirectTo=window.location.origin+window.location.pathname;
   const {error}=await db.auth.resetPasswordForEmail(cashier.email,{redirectTo});
   if(error)throw error;
   $('cashier-status').textContent='Password-reset email sent to '+cashier.email+'.';
  }catch(err){$('cashier-status').textContent='Reset email failed: '+err.message;}
  finally{button.disabled=false;}
 }
});
$('admin-link-card')?.addEventListener('click',async()=>{
 const barcode=await scanAdminBarcode();if(!barcode)return;
 try{
  const result=await rpc('link_admin_student_barcode',{p_barcode:barcode});
  $('admin-status').textContent='Linked student ID for '+result.student_name+'.';
  await loadAccount();
 }catch(e){$('admin-status').textContent=e.message;}
});
$('admin-mode')?.addEventListener('change',async e=>{
 const prior=e.target.value==='tab'?'points':'tab';
 const value=e.target.value;
 try{
  if(!confirm('Switch your account to '+(value==='tab'?'running tab':'prepaid points')+' for future purchases? Existing charges are not converted.')){e.target.value=prior;return;}
  await rpc('set_admin_account_mode',{p_mode:value});
  await loadAccount();
 }catch(err){e.target.value=prior;$('admin-status').textContent=err.message;}
});
$('admin-pay-tab')?.addEventListener('click',async()=>{
 const raw=prompt('Payment received toward your tab (dollars):');if(raw===null)return;
 const amount=Number(raw);
 if(!Number.isFinite(amount)||amount<=0||Math.round(amount*100)!==amount*100){$('admin-status').textContent='Enter a positive dollar amount with no more than two decimals.';return;}
 if(!confirm('Confirm you actually received $'+amount.toFixed(2)+' toward this tab?'))return;
 try{await rpc('record_admin_tab_payment_tender',{p_amount:amount,p_payment_method:$('admin-tab-tender').value,p_request_id:crypto.randomUUID()});await loadAccount();window.dispatchEvent(new Event('pantry-updated'));}
 catch(e){$('admin-status').textContent=e.message;}
});
$('admin-tab-rows')?.addEventListener('click',async e=>{
 const button=e.target.closest('[data-admin-tab-remove]');if(!button)return;
 const barcode=await scanAdminBarcode();if(!barcode)return;
 const fn=button.dataset.adminTabRemove==='charge'?'admin_remove_tab_charge':'admin_remove_tab_payment';
 const args=button.dataset.adminTabRemove==='charge'
  ?{p_charge_id:button.dataset.id,p_admin_barcode:barcode}
  :{p_payment_id:button.dataset.id,p_admin_barcode:barcode};
 try{await rpc(fn,args);await loadAccount();window.dispatchEvent(new Event('pantry-updated'));}
 catch(err){$('admin-status').textContent=err.message;}
});
if(db.auth.onAuthStateChange){
 db.auth.onAuthStateChange(()=>setTimeout(syncRole,0));
}
applyAccess();
syncRole();
})();
