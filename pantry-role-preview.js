(() => {
'use strict';
// A hands-on test account, not a login impersonation or snapshot of an employee.
// The embedded simulator has a sandboxed, isolated origin and uses only demo data.
const $=id=>document.getElementById(id);
const roleNames={
 admin:'Administrator',cashier:'Cashier',finance:'Finance',
 stocker:'Stocker',finance_viewer:'Finance Viewer'
};
let overlay=null,priorOverflow='',priorFocus=null;
function status(message){
 const el=$('role-preview-status');
 if(el)el.textContent=message;
}
function close(){
 if(!overlay)return;
 overlay.remove();
 overlay=null;
 document.body.style.overflow=priorOverflow;
 if(priorFocus?.isConnected)priorFocus.focus();
 priorFocus=null;
}
function enter(role){
 if(!window.PANTRY_IS_ADMIN){
  status('Sign in as the administrator to open test accounts.');
  return;
 }
 if(!Object.hasOwn(roleNames,role)){
  status('Choose one of the five account types.');
  return;
 }
 close();
 priorOverflow=document.body.style.overflow;
 priorFocus=document.activeElement;
 document.body.style.overflow='hidden';
 const modal=document.createElement('div');
 modal.className='role-preview-overlay';
 modal.setAttribute('role','dialog');
 modal.setAttribute('aria-modal','true');
 modal.setAttribute('aria-label',roleNames[role]+' interactive test account');
 modal.innerHTML=
  '<div class="role-preview-toolbar">'+
  '<div><span class="preview-kicker">INTERACTIVE TEST ACCOUNT</span>'+
  '<strong id="preview-account-name"></strong>'+
  '<small>Use this account as a cashier, stocker, or viewer would. Test changes stay in this window.</small></div>'+
  '<div class="role-preview-switch"><label for="role-preview-switcher">Switch account</label>'+
    '<select id="role-preview-switcher" aria-label="Switch test account">'+
      '<option value="admin">Administrator</option>'+
      '<option value="cashier">Cashier</option>'+
      '<option value="finance">Finance</option>'+
      '<option value="stocker">Stocker</option>'+
      '<option value="finance_viewer">Finance Viewer</option>'+
    '</select></div>'+
  '<button type="button" class="role-preview-exit" id="role-preview-exit">Return to Admin</button>'+
  '</div>'+
  '<div class="role-preview-shell">'+
  '<iframe id="preview-frame" class="role-preview-frame" title="Interactive test account" '+
  'sandbox="allow-scripts" referrerpolicy="no-referrer"></iframe>'+
  '</div>';
 document.body.appendChild(modal);
 overlay=modal;
 const name=modal.querySelector('#preview-account-name');
 const frame=modal.querySelector('#preview-frame');
 const switcher=modal.querySelector('#role-preview-switcher');
 const showRole=selected=>{
  name.textContent='Signed into '+roleNames[selected]+' · Practice Mode';
  // An isolated page containing NO Supabase client, credentials or network calls.
  // allow-same-origin is intentionally not included in the sandbox.
  frame.src='role-demo.html?role='+encodeURIComponent(selected);
 };
 switcher.value=role;
 switcher.addEventListener('change',()=>showRole(switcher.value));
 showRole(role);
 const exit=modal.querySelector('#role-preview-exit');
 exit.addEventListener('click',close);
 modal.addEventListener('keydown',event=>{
  if(event.key==='Escape'){event.preventDefault();close();}
 });
 exit.focus();
}
$('role-preview-open')?.addEventListener('click',()=>{
 enter($('role-preview-select').value);
});
window.addEventListener('pantry-role-ready',()=>{
 if(!window.PANTRY_IS_ADMIN)close();
});
window.addEventListener('pantry-enter-role-test',event=>{
 if(window.PANTRY_IS_ADMIN)enter(event.detail?.role);
});
})();