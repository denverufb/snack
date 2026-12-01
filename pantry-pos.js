(()=>{
'use strict';
const cfg=window.SNACK_PASS_CONFIG||{};
if(!window.supabase||!cfg.supabaseUrl||!cfg.supabaseAnonKey)return;
const db=window.supabase.createClient(cfg.supabaseUrl,cfg.supabaseAnonKey);
const $=id=>document.getElementById(id);
const escape=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const money=n=>'$'+Number(n||0).toFixed(2);
const label=m=>({points:'Points',cash:'Cash',cash_app:'Cash App',stripe:'Stripe'}[m]||m);
let students=[],snacks=[],student=null,cart=[],mode='points',tender='cash',busy=false,booted=false,loading=false,pendingReload=null;
const status=(msg,bad=false)=>{const node=$('pos-status');node.textContent=msg;node.style.color=bad?'#fca5a5':'#86efac';};
const open=()=>!$('tab-pos').classList.contains('hidden')&&!$('app').classList.contains('hidden');
async function rpc(name,args){
 const {data,error}=await db.rpc(name,args||{});
 if(error)throw error;
 return data;
}
function setStudent(row){
 if(student&&row&&student.barcode!==row.barcode&&cart.length){
  if(!confirm('Start a new student? Unsold items will be cleared.'))return;
  cart=[];
 }
 student=row?{...row}:null;
 render();
 if(open())$('pos-scan').focus({preventScroll:true});
}
function render(){
 $('pos-user').innerHTML=student?
   '<div><strong>'+escape(student.full_name)+'</strong><small>Student ID linked</small></div><div class="pos-balance">'+Number(student.points||0)+' pts</div>':
   '<div><strong>No student selected</strong><small>Scan student ID to begin</small></div><div class="pos-balance">0 pts</div>';
 $('pos-cart').innerHTML=cart.length?cart.map((x,i)=>
   '<div class="pos-line"><div><strong>'+escape(x.name)+'</strong><div class="small">'+money(x.price)+'</div></div>'+
   '<button class="btn smallbtn" type="button" data-pos-remove="'+i+'">Remove</button></div>'
 ).join(''):'<p class="small">No items yet</p>';
 $('pos-total').textContent=money(cart.reduce((n,x)=>n+x.price,0));
 $('pos-charge').disabled=!student||!cart.length||busy;
 $('pos-charge').textContent=busy?'Processing...':
   mode==='points'?(cart.length?'Retry pending sale':'Auto-checkout enabled'):'Confirm '+label(mode)+' sale';
}
async function load(){
 if(loading)return;
 loading=true;
 try{
  const [a,b]=await Promise.all([
   db.from('students').select('id,barcode,full_name,points,active').order('full_name').limit(2000),
   db.from('snacks').select('id,barcode,name,price,stock,active').order('name').limit(2000)
  ]);
  if(a.error)throw a.error;
  if(b.error)throw b.error;
  students=a.data||[];
  snacks=b.data||[];
  if(student){
   const current=students.find(s=>s.barcode===student.barcode);
   student=current||null;
  }
  render();
 }catch(e){status('Could not load POS data: '+e.message,true);}
 finally{loading=false;}
}
function addProduct(sn){
 if(!student){status('Scan a student ID first.',true);return;}
 if(busy&&mode!=='points'){status('Finish the current payment first.',true);return;}
 const inCart=cart.filter(x=>x.barcode===sn.barcode).length;
 if(sn.stock!==null&&inCart>=sn.stock){status('Not enough '+sn.name+' remaining.',true);return;}
 cart.push({barcode:sn.barcode,name:sn.name,price:Number(sn.price),requestId:crypto.randomUUID()});
 status(mode==='points'?'Charging '+sn.name+'...':sn.name+' added to sale.');
 render();
 if(mode==='points'&&!busy)void charge(true);
 if(open())$('pos-scan').focus({preventScroll:true});
}
async function charge(automatic=false){
 if(busy||!student||!cart.length)return;
 const total=cart.reduce((n,x)=>n+x.price,0);
 const confirmation=mode==='points'
  ?'Charge '+money(total)+' in points to '+student.full_name+'?'
  :'Confirm '+label(mode)+' payment of '+money(total)+' already received from '+student.full_name+'?';
 if(!(automatic&&mode==='points')&&!confirm(confirmation))return;
 busy=true;render();
 let done=0;
 try{
  while(cart.length){
   const item=cart[0],sn=snacks.find(x=>x.barcode===item.barcode);
   const points=mode==='points';
   const result=points
    ?await rpc('checkout_snack',{p_student_barcode:student.barcode,p_snack_barcode:item.barcode,p_request_id:item.requestId})
    :await rpc('record_direct_snack_sale',{
      p_student_barcode:student.barcode,p_snack_barcode:item.barcode,
      p_payment_method:mode,p_request_id:item.requestId,p_fbla:false
    });
   if(points&&result.balance!==undefined)student.points=result.balance;
   if(sn&&result.stock!==undefined)sn.stock=result.stock;
   cart.shift();done++;
   render();
  }
  status('✓ '+done+' item'+(done===1?'':'s')+' sold using '+label(mode)+'. Ready for next scan.');
  window.dispatchEvent(new Event('pantry-updated'));
 }catch(e){
  status('Confirmed '+done+' item(s); next item not confirmed: '+e.message+'. Retry with the remaining items.',true);
  await load();
 }finally{busy=false;render();if(open())$('pos-scan').focus({preventScroll:true});}
}
async function reload(amount){
 if(!student){status('Select a student first.',true);return;}
 if(busy)return;
 if(!Number.isInteger(amount)||amount<1||amount>500){status('Enter a whole-dollar amount from 1 to 500.',true);return;}
 if(!confirm('Confirm '+money(amount)+' received via '+label(tender)+' for '+student.full_name+'?'))return;
 busy=true;render();
 try{
  if(!pendingReload||pendingReload.barcode!==student.barcode||
      pendingReload.amount!==amount||pendingReload.method!==tender){
   pendingReload={barcode:student.barcode,amount,method:tender,id:crypto.randomUUID()};
  }
  const result=await rpc('reload_points_tender',{
   p_student_barcode:student.barcode,p_points:amount,p_payment_method:tender,p_request_id:pendingReload.id
  });
  pendingReload=null;
  student.points=result.balance;
  const saved=students.find(x=>x.barcode===student.barcode);
  if(saved)saved.points=result.balance;
  status('Added '+amount+' points using '+label(tender)+'.');
  window.dispatchEvent(new Event('pantry-updated'));
 }catch(e){status('Reload not confirmed: '+e.message+'. Retrying the same amount uses the same transaction ID.',true);}
 finally{busy=false;render();}
}
function switchMode(value,attr){
 for(const btn of document.querySelectorAll('['+attr+']')){
  const selected=btn.getAttribute(attr)===value;
  btn.classList.toggle('selected',selected);
  btn.setAttribute('aria-pressed',String(selected));
 }
}
function showPos(){
 if(!window.PANTRY_CAN_CHECKOUT)return;
 for(const tab of ['checkout','students','snacks','activity','finances','admin'])$('tab-'+tab)?.classList.add('hidden');
 $('tab-pos').classList.remove('hidden');
 for(const button of document.querySelectorAll('.nav [data-tab]')){
  button.classList.toggle('active',button.dataset.tab==='pos');
 }
 load();
 $('pos-scan').focus({preventScroll:true});
}
const nav=document.querySelector('.nav [data-tab="pos"]');
nav.addEventListener('click',showPos);
for(const button of document.querySelectorAll('.nav [data-tab]:not([data-tab="pos"])')){
 button.addEventListener('click',()=>$('tab-pos').classList.add('hidden'));
}
$('pos-scan').addEventListener('keydown',e=>{
 if(e.key!=='Enter')return;
 e.preventDefault();
 const code=e.currentTarget.value.trim();e.currentTarget.value='';
 if(!code)return;
 const st=students.find(x=>x.barcode===code&&x.active);
 if(st&&busy){status('Previous sale is finishing. Scan this ID again when ready.',true);return;}
 if(st){setStudent(st);status(st.full_name+' selected.');return;}
 const sn=snacks.find(x=>x.barcode===code&&x.active);
 if(sn){addProduct(sn);return;}
 status('Barcode not registered: '+code,true);
});
$('pos-cart').addEventListener('click',e=>{
 const btn=e.target.closest('[data-pos-remove]');
 if(!btn||busy)return;
 cart.splice(Number(btn.dataset.posRemove),1);render();
});
$('pos-empty-cart').addEventListener('click',()=>{if(!busy){cart=[];render();}});
$('pos-reset-student').addEventListener('click',()=>{if(!busy){cart=[];setStudent(null);status('Ready for the next student.');}});
$('pos-charge').addEventListener('click',()=>charge(false));
for(const btn of document.querySelectorAll('[data-pos-mode]')){
 btn.addEventListener('click',()=>{
  if(busy)return;
  mode=btn.dataset.posMode;
  switchMode(mode,'data-pos-mode');render();
 });
}
for(const btn of document.querySelectorAll('[data-pos-tender]')){
 btn.addEventListener('click',()=>{
  tender=btn.dataset.posTender;
  switchMode(tender,'data-pos-tender');
 });
}
for(const btn of document.querySelectorAll('[data-pos-reload]')){
 btn.addEventListener('click',()=>reload(Number(btn.dataset.posReload)));
}
$('pos-custom-reload').addEventListener('click',()=>reload(Number($('pos-custom-amount').value)));
$('pos-student-form').addEventListener('submit',async e=>{
 e.preventDefault();
 const name=$('pos-student-name').value.trim(),barcode=$('pos-student-id').value.trim();
 if(!name||!barcode)return;
 const btn=e.target.querySelector('button[type=submit]');btn.disabled=true;
 try{
  const row=await rpc('save_student',{p_full_name:name,p_barcode:barcode});
  const i=students.findIndex(x=>x.id===row.id);
  if(i>=0)students[i]=row;else students.push(row);
  e.target.reset();
  setStudent(row);status(row.full_name+' registered and ready.');
  window.dispatchEvent(new Event('pantry-updated'));
 }catch(err){status('Student not saved: '+err.message,true);}
 finally{btn.disabled=false;}
});
$('pos-student-name').addEventListener('keydown',e=>{
 if(e.key==='Enter'){e.preventDefault();$('pos-student-id').focus();}
});
window.addEventListener('pantry-student-created',e=>{
 if(!e.detail)return;
 const row=e.detail;
 const i=students.findIndex(s=>s.id===row.id);
 if(i>=0)students[i]=row;else students.push(row);
 if(window.PANTRY_CAN_CHECKOUT){setStudent(row);nav.click();}
 status(row.full_name+' ready for checkout.');
});
window.addEventListener('pantry-updated',()=>{if(open())load();});
const app=$('app');
const observer=new MutationObserver(()=>{
 if(app.classList.contains('hidden')){booted=false;return;}
 if(!booted){
  booted=true;
  // Wait for the database's role result before selecting the first tab.
  // Finance and stocker accounts must never be pushed into checkout.
  if(window.PANTRY_ROLE_READY&&window.PANTRY_CAN_CHECKOUT&&
     !document.querySelector('.nav [data-tab].active:not([data-tab="pos"])'))
    nav.click();
 }
});
observer.observe(app,{attributes:true,attributeFilter:['class']});
if(!app.classList.contains('hidden'))booted=true;
})();