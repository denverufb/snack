(() => {
'use strict';
// A visual, read-only rendering of the actual current Snack Pass screens.
// No auth/session impersonation, database writes, or role changes are performed.
const cfg=window.SNACK_PASS_CONFIG||{};
if(!window.supabase||!cfg.supabaseUrl||!cfg.supabaseAnonKey)return;
const db=window.supabase.createClient(cfg.supabaseUrl,cfg.supabaseAnonKey);
const $=id=>document.getElementById(id);
const labels={
 pos:'POS',students:'Students',snacks:'Snacks',activity:'Activity',
 finances:'Finances','finance-overview':'Finance Overview'
};
const names={
 cashier:'Cashier',staff:'Cashier',finance:'Finance',
 stocker:'Stocker',finance_viewer:'Finance Viewer'
};
const roleDefaults={
 cashier:{pos:true,students:true},
 finance:{activity:true,finances:true,'finance-overview':true},
 stocker:{snacks:true,activity:true,stock_edit:true},
 finance_viewer:{'finance-overview':true}
};
const order=['pos','students','snacks','activity','finances','finance-overview'];
let employees=[],overlay=null,lastFocused=null,pending=false;
const status=message=>{if($('role-preview-status'))$('role-preview-status').textContent=message;};
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({
 '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'
}[c]));
function preset(role){return {...(roleDefaults[role]||roleDefaults.cashier)};}
function employeeAccess(employee){
 const base=preset(employee.role==='staff'?'cashier':employee.role);
 if(!employee.access||typeof employee.access!=='object')return base;
 const keys={pos:'pos',students:'students',snacks:'snacks',
   activity:'activity',finances:'finances',overview:'finance-overview',
   stock_edit:'stock_edit'};
 for(const [key,target] of Object.entries(keys)){
  if(typeof employee.access[key]==='boolean')base[target]=employee.access[key];
 }
 return base;
}
async function refreshEmployees(){
 if(!window.PANTRY_IS_ADMIN)return;
 try{
  const {data,error}=await db.rpc('get_admin_cashiers');
  if(error)throw error;
  employees=Array.isArray(data?.cashiers)?data.cashiers:[];
  const picker=$('role-preview-select');
  const previous=picker.value;
  const group=$('role-preview-employees');
  group.replaceChildren();
  for(const employee of employees){
   const opt=document.createElement('option');
   opt.value='staff:'+employee.id;
   opt.textContent=employee.display_name+' ('+
     (names[employee.role]||'Cashier')+')'+(employee.active?'':' · Disabled');
   group.appendChild(opt);
  }
  if([...picker.options].some(opt=>opt.value===previous))picker.value=previous;
  status('Choose a role or employee and select Preview. This view cannot change any data.');
 }catch(error){
  status('Role previews are available. Employee previews require the account list: '+error.message);
 }
}
function simulatedPage(tab,access){
 const source=$('tab-'+tab);
 if(!source)return null;
 const clone=source.cloneNode(true);
 clone.classList.remove('hidden');
 clone.style.display='';
 // Admin actions visible on the owner's copy are removed from employee views.
 clone.querySelectorAll('script,iframe,object,embed').forEach(node=>node.remove());
 clone.querySelectorAll('[data-remove-entry],[data-admin-tab-remove]').forEach(node=>{
  node.replaceWith(document.createTextNode('View only'));
 });
 if(tab==='students'){
  clone.querySelectorAll('[data-student-action]').forEach(node=>{
   if(node.dataset.studentAction!=='checkout')node.remove();
  });
 }
 if(tab==='snacks'){
  clone.querySelector('#snack-form')?.closest('section.card')?.remove();
  clone.querySelectorAll('[data-manage]').forEach(node=>{
   if(node.dataset.manage!=='stock'||access.stock_edit!==true)node.remove();
  });
 }
 if(tab==='finances'){
  clone.querySelector('#finance-cash-count-admin')?.remove();
  clone.querySelector('#finance-legacy-admin')?.remove();
  clone.querySelector('#admin-only-note')?.remove();
  // Personal account terminology belongs only to the owner's Admin area.
  clone.querySelectorAll('p').forEach(node=>{
   if(node.textContent?.includes('unpaid tab')){
    node.textContent=node.textContent.replace('unpaid tab','unpaid account balance');
   }
  });
 }
 if(tab==='finance-overview'){
  const info=clone.querySelector('#overview-status');
  if(info)info.textContent='Read-only account preview. Current totals appear when the employee signs in.';
  const activity=clone.querySelector('#overview-activity-rows');
  if(activity&&/Loading activity/.test(activity.textContent||'')){
   activity.innerHTML='<tr><td colspan="4">Recent activity displays here when the report is loaded.</td></tr>';
  }
 }
 if(tab==='activity'){
  clone.querySelectorAll('[data-cashier-action],[data-remove-entry]').forEach(node=>node.remove());
 }
 if(tab==='pos'){
  const selected=clone.querySelector('#pos-user');
  if(selected)selected.innerHTML='<div><strong>No student selected</strong><small>Scan a student ID to begin</small></div><div class="pos-balance">0 pts</div>';
  const cart=clone.querySelector('#pos-cart');
  if(cart)cart.innerHTML='<p class="small">No items yet</p>';
  const total=clone.querySelector('#pos-total');
  if(total)total.textContent='$0.00';
  const msg=clone.querySelector('#pos-status');
  if(msg)msg.textContent='Preview only: transactions are disabled.';
 }
 // Blank live data-entry fields. They cannot be used in this preview.
 clone.querySelectorAll('input:not([type="checkbox"]):not([type="radio"]),textarea')
   .forEach(node=>{node.value='';node.removeAttribute('value');});
 clone.querySelectorAll('form').forEach(node=>node.removeAttribute('action'));
 return clone.outerHTML;
}
function previewHTML(tab,access){
 const css=document.querySelector('head style')?.textContent||'';
 const html=simulatedPage(tab,access);
 if(!html)return '';
 const safeCss=css.replace(/<\/style/gi,'<\\/style');
 const guardCss=`
 html,body{min-height:100%;margin:0}
 body{overflow:auto}
 .role-preview-readonly{position:fixed;right:14px;bottom:14px;z-index:50;background:#183e53;color:#fff;border-radius:99px;font:700 12px sans-serif;padding:9px 13px;box-shadow:0 6px 18px #0003}
 input,select,textarea,button,a,[role="button"]{pointer-events:none!important;cursor:default!important}
 input,select,textarea{user-select:none!important}
 .shell{max-width:1200px}
 `;
 return '<!doctype html><html lang="en"><head><meta charset="utf-8">'+
  '<meta name="viewport" content="width=device-width,initial-scale=1">'+
  '<title>Read-only staff preview</title><style>'+safeCss+'\n'+guardCss+'</style></head>'+
  '<body><main id="app" class="shell" style="padding-top:18px;padding-bottom:24px">'+
  html+'</main><div class="role-preview-readonly">View only · no changes saved</div></body></html>';
}
function closePreview(){
 if(!overlay)return;
 overlay.remove();
 overlay=null;
 document.body.style.overflow=overlayPriorOverflow;
 if(lastFocused&&lastFocused.isConnected)lastFocused.focus();
 lastFocused=null;
}
let overlayPriorOverflow='';
function startPreview(options){
 if(!window.PANTRY_IS_ADMIN)return;
 const access=options.staff?employeeAccess(options.staff):preset(options.role);
 const type=options.staff?names[options.staff.role]||'Staff':names[options.role]||'Staff';
 const displayName=options.staff?options.staff.display_name+' · '+type:type+' account';
 const tabs=order.filter(t=>access[t]===true);
 if(!tabs.length){status('This account has no enabled pages. Grant access in the staff settings first.');return;}
 closePreview();
 lastFocused=document.activeElement;
 overlayPriorOverflow=document.body.style.overflow;
 document.body.style.overflow='hidden';
 const div=document.createElement('div');
 div.className='role-preview-overlay';
 div.setAttribute('role','dialog');
 div.setAttribute('aria-modal','true');
 div.setAttribute('aria-label','Staff view preview: '+displayName);
 // Account names are inserted as plain text, not HTML.
 div.innerHTML=`<div class="role-preview-toolbar">
   <div><span class="preview-kicker">READ-ONLY STAFF PREVIEW</span><strong id="preview-account-name"></strong>
   <small>Browse this account's visible screens. You're still signed in as administrator.</small></div>
   <button type="button" class="role-preview-exit" id="role-preview-exit">Back to Admin</button>
  </div><div class="role-preview-shell">
   <div class="role-preview-siteheader"><div class="preview-brand-icon">S</div>
    <div><strong>Snack Pass</strong><div class="preview-site-subtitle">School store points & checkout</div></div>
    <span class="preview-side-note" id="preview-role-badge"></span></div>
   <nav class="role-preview-tabs" id="preview-visible-tabs" aria-label="Preview account tabs"></nav>
   <iframe class="role-preview-frame" id="preview-frame" sandbox="" title="Read-only copy of the selected Snack Pass screen" referrerpolicy="no-referrer"></iframe>
  </div>`;
 document.body.appendChild(div);
 overlay=div;
 div.querySelector('#preview-account-name').textContent=displayName;
 div.querySelector('#preview-role-badge').textContent=type+' · preview';
 const nav=div.querySelector('#preview-visible-tabs');
 const frame=div.querySelector('#preview-frame');
 const showTab=tab=>{
  if(!tabs.includes(tab)||!overlay)return;
  for(const button of nav.querySelectorAll('button')){
   const selected=button.dataset.previewTab===tab;
   button.classList.toggle('selected',selected);
   button.setAttribute('aria-current',selected?'page':'false');
  }
  frame.srcdoc=previewHTML(tab,access);
 };
 for(const tab of tabs){
  const button=document.createElement('button');
  button.type='button';button.dataset.previewTab=tab;button.textContent=labels[tab];
  button.addEventListener('click',()=>showTab(tab));
  nav.appendChild(button);
 }
 div.querySelector('#role-preview-exit').addEventListener('click',closePreview);
 div.addEventListener('keydown',e=>{if(e.key==='Escape'){e.preventDefault();closePreview();}});
 showTab(tabs[0]);
 div.querySelector('#role-preview-exit').focus();
}
async function startFromSelection(){
 if(!window.PANTRY_IS_ADMIN||pending)return;
 pending=true;
 $('role-preview-open').disabled=true;
 try{
  const selection=$('role-preview-select').value;
  if(selection.startsWith('role:')){
   startPreview({role:selection.slice(5)});
  }else if(selection.startsWith('staff:')){
   let employee=employees.find(x=>x.id===selection.slice(6));
   if(!employee){await refreshEmployees();employee=employees.find(x=>x.id===selection.slice(6));}
   if(!employee){status('Staff account not found. Refresh the staff list.');return;}
   startPreview({staff:employee});
  }
 }finally{pending=false;$('role-preview-open').disabled=false;}
}
$('role-preview-open')?.addEventListener('click',()=>startFromSelection().catch(e=>status(e.message)));
document.querySelector('[data-tab="admin"]')?.addEventListener('click',refreshEmployees);
window.addEventListener('pantry-role-ready',()=>{
 if(!window.PANTRY_IS_ADMIN){closePreview();return;}
 if(!$('tab-admin').classList.contains('hidden'))void refreshEmployees();
});
window.addEventListener('pantry-open-staff-preview',async e=>{
 if(!window.PANTRY_IS_ADMIN||!e.detail?.staffId)return;
 const id=e.detail.staffId;
 let person=employees.find(x=>x.id===id);
 if(!person){await refreshEmployees();person=employees.find(x=>x.id===id);}
 if(person)startPreview({staff:person});
 else status('Could not find this employee. Refresh the account list.');
});
})();