(() => {
'use strict';
// Training-only, in-memory implementation. No Supabase client, auth, API calls,
// persistent storage, fetch, or other network writes are used anywhere here.
const allowedRoles=['admin','cashier','finance','stocker','finance_viewer'];
const requested=new URLSearchParams(location.search).get('role')||'cashier';
const role=allowedRoles.includes(requested)?requested:'cashier';
const roleNames={admin:'Administrator',cashier:'Cashier',finance:'Finance',
 stocker:'Stocker',finance_viewer:'Finance Viewer'};
const tabs={
 admin:['pos','classic','students','snacks','activity','finances','overview','admin'],
 cashier:['pos','students'],
 finance:['activity','finances','overview'],
 stocker:['snacks','activity'],
 finance_viewer:['overview']
};
const tabNames={pos:'POS',classic:'Classic Checkout',students:'Students',
 snacks:'Snacks',activity:'Activity',finances:'Finances',
 overview:'Finance Overview',admin:'Admin'};
const $=id=>document.getElementById(id);
const fmt=n=>'$'+Number(n||0).toFixed(2);
const escapeHtml=s=>String(s??'').replace(/[&<>"']/g,c=>({
 '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'
}[c]));
const state={
 students:[
  {barcode:'STU1001',name:'Demo Student',points:8},
  {barcode:'STU1002',name:'Jordan Sample',points:5}
 ],
 snacks:[
  {barcode:'SNK1001',name:'Pringles',price:1,cost:.52,stock:27},
  {barcode:'SNK1002',name:'Nerd Clusters',price:2,cost:1.23,stock:24},
  {barcode:'SNK1003',name:'Rice Krispies',price:1,cost:.28,stock:40},
  {barcode:'SNK1004',name:'Goldfish',price:1,cost:.53,stock:30},
  {barcode:'SNK1005',name:'Skittles',price:2,cost:.93,stock:22}
 ],
 events:[
  {at:new Date(Date.now()-24*60*60000),kind:'reload',student:'Demo Student',
   snack:'Points reload',method:'cash',amount:10,cost:0},
  {at:new Date(Date.now()-80*60000),kind:'sale',student:'Demo Student',
   snack:'Nerd Clusters',method:'points',amount:2,cost:1.23},
  {at:new Date(Date.now()-3*60*60000),kind:'sale',student:'Jordan Sample',
   snack:'Skittles',method:'stripe',amount:2,cost:.93}
 ],
 selected:null,mode:'points',tender:'cash',cart:[],current:null,
 adminMode:'points',drawerSample:234,schoolOpening:282.11,schoolPayments:[],operatingExpenses:[],cashAppBalance:null
};
let currentRole=role;
function status(id,msg,bad=false){
 const el=$(id);if(!el)return;el.textContent=msg;
 el.classList.toggle('error',bad);
}
function findStudent(value){
 return state.students.find(x=>x.barcode.toLowerCase()===value.toLowerCase());
}
function findSnack(value){
 return state.snacks.find(x=>x.barcode.toLowerCase()===value.toLowerCase());
}
function payLabel(type){return ({
 points:'Points',cash:'Cash',cash_app:'Cash App',stripe:'Stripe'
})[type]||type;}
function addEvent(kind,person,item,method,amount,cost){
 state.events.unshift({at:new Date(),kind,student:person||'—',
  snack:item||'—',method:method||'—',amount:Number(amount)||0,cost:Number(cost)||0});
}
function navigate(tab){
 if(!tabs[currentRole].includes(tab))return;
 state.current=tab;
 for(const button of document.querySelectorAll('#nav [data-page]')){
  button.classList.toggle('current',button.dataset.page===tab);
  button.setAttribute('aria-current',button.dataset.page===tab?'page':'false');
 }
 for(const page of document.querySelectorAll('.page')){
  page.classList.toggle('current',page.id==='page-'+tab);
 }
 renderAll();
 if(tab==='pos')$('scan')?.focus();
 if(tab==='classic')$('classic-scan')?.focus();
}
function initialize(){
 $('role-label').textContent=roleNames[currentRole]+' account · test';
 const nav=$('nav');
 for(const tab of tabs[currentRole]){
  const button=document.createElement('button');
  button.type='button';button.dataset.page=tab;button.textContent=tabNames[tab];
  button.addEventListener('click',()=>navigate(tab));
  nav.appendChild(button);
 }
 navigate(tabs[currentRole][0]);
}
function selectStudent(person){
 if(state.selected&&state.selected.barcode!==person?.barcode&&state.cart.length){
  if(!confirm('Discard the pending practice purchase for the previous student?'))return false;
  state.cart=[];
 }
 state.selected=person||null;
 renderAll();
 return true;
}
function renderPos(){
 const person=state.selected;
 $('customer').innerHTML=person?
  '<div><strong>'+escapeHtml(person.name)+'</strong><small>ID: '+escapeHtml(person.barcode)+'</small></div><span class="pts">'+person.points+' pts</span>':
  '<div><strong>No student selected</strong><small>Scan an ID first</small></div><span class="pts">0 pts</span>';
 $('cart').innerHTML=state.cart.length?
  state.cart.map((item,i)=>
   '<div class="cart-row"><div><strong>'+escapeHtml(item.name)+
   '</strong><small>'+fmt(item.price)+'</small></div>'+
   '<button class="small-button" type="button" data-cart-remove="'+i+'">Remove</button></div>'
  ).join(''):'<span style="font-size:13px">No items yet</span>';
 const total=state.cart.reduce((sum,item)=>sum+item.price,0);
 $('total').textContent=fmt(total);
 $('sell').disabled=!person||!state.cart.length;
 $('sell').textContent=state.mode==='points'?
   (state.cart.length?'Complete point sale':'Automatic checkout'):
   'Complete '+payLabel(state.mode)+' sale';
 for(const button of document.querySelectorAll('[data-pay]')){
  button.classList.toggle('selected',button.dataset.pay===state.mode);
 }
 for(const button of document.querySelectorAll('[data-tender]')){
  button.classList.toggle('selected',button.dataset.tender===state.tender);
 }
}
function scanned(code,input){
 const student=findStudent(code),snack=findSnack(code);
 if(student){
  if(!selectStudent(student))return;
  status(input==='classic'?'classic-status':'pos-status',
   student.name+' loaded. Scan a snack.');
  return;
 }
 if(!snack){
  status(input==='classic'?'classic-status':'pos-status',
   'Barcode not recognized. Use STU1001 for a student or SNK1001 for Pringles.',true);
  return;
 }
 if(!state.selected){
  status(input==='classic'?'classic-status':'pos-status',
   'Scan a student ID first.',true);
  return;
 }
 if(snack.stock<=0){
  status(input==='classic'?'classic-status':'pos-status',
   snack.name+' is out of stock.',true);
  return;
 }
 const reserved=state.cart.filter(x=>x.barcode===snack.barcode).length;
 if(snack.stock<=reserved){
  status(input==='classic'?'classic-status':'pos-status','Not enough stock.',true);
  return;
 }
 if(state.mode==='points'||input==='classic'){
  if(state.selected.points<snack.price){
   status(input==='classic'?'classic-status':'pos-status',
    'Not enough points. Reload first.',true);
   return;
  }
  sellItem(snack,state.selected,'points');
  status(input==='classic'?'classic-status':'pos-status',
   '✓ '+snack.name+' sold for '+snack.price+' point(s). New balance: '+
   state.selected.points+'.');
 }else{
  state.cart.push({...snack});
  status('pos-status',snack.name+' added. Confirm '+payLabel(state.mode)+' payment.');
 }
 renderAll();
}
function sellItem(item,student,method){
 const current=findSnack(item.barcode);
 if(!current||current.stock<=0)throw Error('Out of stock');
 if(method==='points'){
  if(student.points<current.price)throw Error('Not enough points');
  student.points-=current.price;
 }
 current.stock--;
 addEvent('sale',student.name,current.name,method,current.price,current.cost);
}
function sellCart(){
 if(!state.selected||!state.cart.length)return;
 const total=state.cart.reduce((sum,item)=>sum+item.price,0);
 if(state.mode==='points'&&state.selected.points<total){
  status('pos-status','Not enough points. Reload first.',true);return;
 }
 if(state.mode!=='points'&&!confirm('Simulate '+payLabel(state.mode)+
   ' payment of '+fmt(total)+'? No real payment is collected.'))return;
 const items=[...state.cart];
 for(const item of items){
  try{sellItem(item,state.selected,state.mode)}
  catch(error){
   status('pos-status',error.message,true);
   renderAll();return;
  }
  state.cart.shift();
 }
 status('pos-status','✓ '+items.length+' practice sale(s) completed with '+
  payLabel(state.mode)+'.');
 renderAll();
}
function reloadPoints(amount){
 if(!state.selected){status('pos-status','Scan a student first.',true);return}
 if(!Number.isInteger(amount)||amount<1||amount>500){
  status('pos-status','Enter 1–500 whole dollars.',true);return
 }
 state.selected.points+=amount;
 addEvent('reload',state.selected.name,'Points reload',state.tender,amount,0);
 status('pos-status','✓ Added '+amount+' points by '+payLabel(state.tender)+
  '. New balance: '+state.selected.points+'.');
 renderAll();
}
function register(name,barcode,origin){
 const cleanName=name.trim(),cleanCode=barcode.trim();
 if(cleanName.length<2||!cleanCode){
  status(origin==='pos'?'pos-status':'student-status',
   'Enter a name, then scan an ID.',true);return false;
 }
 if(state.students.some(x=>x.barcode.toLowerCase()===cleanCode.toLowerCase())){
  status(origin==='pos'?'pos-status':'student-status',
   'That student barcode already exists.',true);return false;
 }
 const person={name:cleanName,barcode:cleanCode,points:0};
 state.students.push(person);
 if(!selectStudent(person))return false;
 navigate('pos');
 status('pos-status','✓ '+cleanName+' registered and selected. Scan a snack or reload points.');
 return true;
}
function renderStudents(){
 const query=$('student-search').value.trim().toLowerCase();
 const visible=state.students.filter(x=>(x.name+' '+x.barcode).toLowerCase().includes(query));
 $('student-rows').innerHTML=visible.map(person=>
  '<tr><td><strong>'+escapeHtml(person.name)+'</strong></td>'+
  '<td><code>'+escapeHtml(person.barcode)+'</code></td>'+
  '<td>'+person.points+'</td><td><button class="small-button" data-select-student="'+
   escapeHtml(person.barcode)+'">Use in POS</button></td></tr>'
 ).join('')||'<tr><td colspan="4">No students found.</td></tr>';
}
function renderSnacks(){
 const q=$('snack-search').value.trim().toLowerCase();
 const visible=state.snacks.filter(x=>(x.name+' '+x.barcode).toLowerCase().includes(q));
 $('snack-rows').innerHTML=visible.map(item=>
  '<tr><td><strong>'+escapeHtml(item.name)+'</strong></td>'+
  '<td><code>'+escapeHtml(item.barcode)+'</code></td><td>'+fmt(item.price)+'</td>'+
  '<td>'+item.stock+'</td><td>'+
  ((currentRole==='admin'||currentRole==='stocker')?
   '<button class="small-button" data-set-stock="'+escapeHtml(item.barcode)+'">Set stock</button> ':'')+
  (currentRole==='admin'?'<button class="small-button" data-set-price="'+
   escapeHtml(item.barcode)+'">Edit price</button>':'')+
  '</td></tr>'
 ).join('')||'<tr><td colspan="5">No snacks found.</td></tr>';
 $('stock-role-note').textContent=currentRole==='admin'?
  'Edit prices and stock':currentRole==='stocker'?'Count stock only':'Read only';
}
function when(d){
 return new Date(d).toLocaleString([],{month:'short',day:'numeric',
 hour:'numeric',minute:'2-digit'});
}
function renderActivity(){
 const filter=$('activity-filter').value;
 const list=state.events.filter(x=>filter==='all'||x.kind===filter);
 $('activity-rows').innerHTML=list.map(x=>
  '<tr><td>'+when(x.at)+'</td><td>'+escapeHtml(x.student)+'</td>'+
  '<td>'+escapeHtml(x.snack)+'</td><td>'+payLabel(x.method)+'</td>'+
  '<td>'+fmt(x.amount)+'</td></tr>'
 ).join('')||'<tr><td colspan="5">No matching activity.</td></tr>';
}
function metric(label,value){
 return '<div class="metric"><span>'+escapeHtml(label)+'</span>'+
  '<strong>'+escapeHtml(String(value))+'</strong></div>';
}
function financials(){
 const schoolPaid=state.schoolPayments.reduce((total,x)=>total+x.amount,0);
 const schoolRemaining=Math.max(0,state.schoolOpening-schoolPaid);
 const cashRepayments=state.schoolPayments.filter(x=>x.method==='cash')
   .reduce((sum,x)=>sum+x.amount,0);
 const operatingExpenses=state.operatingExpenses.reduce((sum,x)=>sum+x.amount,0);
 const cashExpenses=state.operatingExpenses.filter(x=>x.method==='cash').reduce((sum,x)=>sum+x.amount,0);
 const sales=state.events.filter(x=>x.kind==='sale');
 const receipts=state.events.filter(x=>x.kind==='reload'||
  (x.kind==='sale'&&x.method!=='points'));
 const revenue=sales.reduce((sum,e)=>sum+e.amount,0);
 const costs=sales.reduce((sum,e)=>sum+e.cost,0);
 const stockValue=state.snacks.reduce((sum,s)=>sum+s.price*s.stock,0);
 const received=method=>receipts.filter(x=>x.method===method)
  .reduce((sum,x)=>sum+x.amount,0);
 return {
  sold:sales.length,revenue,costs,profit:revenue-costs,operatingExpenses,netProfit:revenue-costs-operatingExpenses,stockValue,
  cash:received('cash'),cashapp:received('cash_app'),stripe:received('stripe'),
  schoolRemaining,schoolPaid,schoolOpening:state.schoolOpening,
  liquid:state.drawerSample-cashRepayments-cashExpenses+
   state.events.filter(x=>x.kind==='reload'&&x.method==='cash'&&
     x.at.getTime()>state.started).reduce((sum,x)=>sum+x.amount,0)+
   state.events.filter(x=>x.kind==='sale'&&x.method==='cash'&&
     x.at.getTime()>state.started).reduce((sum,x)=>sum+x.amount,0)
 };
}
function renderFinances(){
 const f=financials();
 const margin=f.liquid+(state.cashAppBalance===null?0:state.cashAppBalance)-f.schoolRemaining;
 for(const [id,value] of Object.entries({
  'demo-cash':fmt(f.liquid),'demo-overview-cash':fmt(f.liquid),
  'demo-school-due':fmt(f.schoolRemaining),
  'demo-overview-debt':fmt(f.schoolRemaining),
  'demo-gross-profit':(margin<0?'−':'')+fmt(Math.abs(margin)),
  'demo-overview-profit':(margin<0?'−':'')+fmt(Math.abs(margin)),
  'demo-pnl-sales':fmt(f.revenue),
  'demo-pnl-cogs':'−'+fmt(f.costs),
  'demo-pnl-gross':fmt(f.profit),
  'demo-pnl-expenses':'−'+fmt(f.operatingExpenses),
  'demo-pnl-net':(f.netProfit<0?'−':'')+fmt(Math.abs(f.netProfit)),
  'demo-overview-sales':fmt(f.revenue),
  'demo-overview-cogs':'−'+fmt(f.costs),
  'demo-overview-gross':fmt(f.profit),
  'demo-overview-expenses':'−'+fmt(f.operatingExpenses),
  'demo-overview-pnl-net':(f.netProfit<0?'−':'')+fmt(Math.abs(f.netProfit)),
  'demo-net-cash':(margin<0?'-':'')+fmt(Math.abs(margin)),
  'demo-overview-net':(margin<0?'-':'')+fmt(Math.abs(margin))
 })){const node=$(id);if(node)node.textContent=value;}
 const pct=f.schoolOpening===0?100:Math.min(100,100*f.schoolPaid/f.schoolOpening);
 $('demo-paid-percent').textContent=pct.toFixed(1)+'% repaid';
 $('demo-progress-fill').style.width=pct+'%';
 $('demo-overview-progress').style.width=pct+'%';
 $('demo-school-summary').textContent=
  fmt(f.schoolOpening)+' originally owed · '+fmt(f.schoolPaid)+' paid back · '+
  fmt(f.schoolRemaining)+' remaining';
 $('demo-overview-school-info').textContent=$('demo-school-summary').textContent;
 $('demo-repay-admin').style.display=currentRole==='admin'?'':'none';
 $('demo-wallet-admin').style.display=currentRole==='admin'?'':'none';
 $('demo-wallet-balance').textContent=state.cashAppBalance===null?'Not verified':fmt(state.cashAppBalance);
 $('demo-wallet-note').textContent=state.cashAppBalance===null?'Cash-only net shown until a practice Cash App balance is entered.':'Net available money now includes the entered practice Cash App balance.';
 $('demo-expense-admin').style.display=currentRole==='admin'?'':'none';
 $('demo-expenses').innerHTML=state.operatingExpenses.map(x=>
  '<tr><td>'+when(x.date)+'</td><td>'+escapeHtml(x.note)+'</td><td>'+payLabel(x.method)+'</td><td>'+fmt(x.amount)+'</td></tr>').join('')||
  '<tr><td colspan="4">No operating expenses recorded.</td></tr>';
 $('demo-school-history').innerHTML=state.schoolPayments.map(p=>
  '<tr><td>'+when(p.date)+'</td><td>'+fmt(p.amount)+'</td><td>'+
  payLabel(p.method)+'</td></tr>').join('')||
  '<tr><td colspan="3">No school repayments recorded yet.</td></tr>';
 const details=[
  ['Cash on hand (demo count)',fmt(f.liquid)],
  ['Snack sales',fmt(f.revenue)],['Units sold',f.sold],
  ['Gross profit',fmt(f.profit)],['Cost of goods sold',fmt(f.costs)],['Operating expenses',fmt(f.operatingExpenses)],['Net operating profit',(f.netProfit<0?'−':'')+fmt(Math.abs(f.netProfit))],
  ['Stock selling value',fmt(f.stockValue)]
 ];
 const html=details.map(x=>metric(x[0],x[1])).join('');
 $('finance-metrics').innerHTML=html;
 $('overview-metrics').innerHTML=html;
 const tenderInfo=[
  ['Cash',fmt(f.cash)],['Cash App',fmt(f.cashapp)],['Stripe',fmt(f.stripe)]
 ].map(x=>metric(x[0],x[1])).join('');
 $('payment-metrics').innerHTML=tenderInfo;
 $('overview-payments').innerHTML=tenderInfo;
 $('product-profit').innerHTML=
  '<p><strong>Snack sales:</strong> '+fmt(f.revenue)+'</p>'+
  '<p><strong>Cost of goods:</strong> '+fmt(f.costs)+'</p>'+
  '<p><strong>Gross profit:</strong> '+fmt(f.profit)+'</p>'+  '<p><strong>Operating expenses:</strong> '+fmt(f.operatingExpenses)+'</p>'+  '<p><strong>Net operating profit:</strong> '+(f.netProfit<0?'−':'')+fmt(Math.abs(f.netProfit))+'</p>'+
  '<p><strong>Stock selling value:</strong> '+fmt(f.stockValue)+'</p>';
 $('overview-rows').innerHTML=state.events.slice(0,12).map(x=>
  '<tr><td>'+when(x.at)+'</td><td>'+escapeHtml(x.snack)+'</td>'+
  '<td>'+payLabel(x.method)+'</td><td>'+fmt(x.amount)+'</td></tr>'
 ).join('')||'<tr><td colspan="4">No activity yet.</td></tr>';
}
function renderAll(){
 renderPos();renderStudents();renderSnacks();renderActivity();renderFinances();
}
function onEnter(id,fn){
 $(id).addEventListener('keydown',event=>{
  if(event.key==='Enter'){
   event.preventDefault();
   const value=event.currentTarget.value.trim();
   event.currentTarget.value='';
   if(value)fn(value);
  }
 });
}
state.started=Date.now();
initialize();
onEnter('scan',code=>scanned(code,'pos'));
onEnter('classic-scan',code=>scanned(code,'classic'));
$('next').addEventListener('click',()=>{if(selectStudent(null))status('pos-status','Ready for the next student.')});
$('clear').addEventListener('click',()=>{state.cart=[];renderAll()});
$('cart').addEventListener('click',e=>{
 const btn=e.target.closest('[data-cart-remove]');
 if(!btn)return;state.cart.splice(Number(btn.dataset.cartRemove),1);renderAll();
});
$('sell').addEventListener('click',sellCart);
$('modes').addEventListener('click',e=>{
 const b=e.target.closest('[data-pay]');if(!b)return;
 if(state.cart.length&&b.dataset.pay!==state.mode&&
  !confirm('Clear the pending cart to change payment method?'))return;
 if(b.dataset.pay!==state.mode)state.cart=[];
 state.mode=b.dataset.pay;renderAll();
});
$('tenders').addEventListener('click',e=>{
 const b=e.target.closest('[data-tender]');if(!b)return;
 state.tender=b.dataset.tender;renderAll();
});
document.querySelectorAll('[data-reload]').forEach(button=>
 button.addEventListener('click',()=>reloadPoints(Number(button.dataset.reload)))
);
$('custom-reload').addEventListener('click',()=>reloadPoints(Number($('custom').value)));
$('register-pos').addEventListener('submit',e=>{
 e.preventDefault();
 if(register($('pos-name').value,$('pos-barcode').value,'pos')){
  $('register-pos').reset();
 }
});
$('pos-name').addEventListener('keydown',e=>{
 if(e.key==='Enter'){e.preventDefault();$('pos-barcode').focus()}
});
$('register-students').addEventListener('submit',e=>{
 e.preventDefault();
 if(register($('student-name').value,$('student-barcode').value,'students')){
  $('register-students').reset();
 }
});
$('student-name').addEventListener('keydown',e=>{
 if(e.key==='Enter'){e.preventDefault();$('student-barcode').focus()}
});
$('student-search').addEventListener('input',renderStudents);
$('student-rows').addEventListener('click',e=>{
 const b=e.target.closest('[data-select-student]');if(!b)return;
 const person=findStudent(b.dataset.selectStudent);
 if(person&&selectStudent(person)){
  navigate('pos');status('pos-status',person.name+' selected.');
 }
});
$('snack-search').addEventListener('input',renderSnacks);
$('snack-rows').addEventListener('click',e=>{
 const stock=e.target.closest('[data-set-stock]');
 const price=e.target.closest('[data-set-price]');
 if(stock){
  if(!['admin','stocker'].includes(currentRole))return;
  const item=findSnack(stock.dataset.setStock);
  if(!item)return;
  const raw=prompt('Set practice stock count for '+item.name+':',String(item.stock));
  if(raw===null)return;
  const qty=Number(raw);
  if(!Number.isInteger(qty)||qty<0||qty>100000){
   status('stock-status','Enter a valid whole number from 0 to 100000.',true);return;
  }
  item.stock=qty;addEvent('stock','Inventory count',item.name,'count',0,0);
  status('stock-status','Updated test stock for '+item.name+' to '+qty+'.');
  renderAll();
 }
 if(price){
  if(currentRole!=='admin')return;
  const item=findSnack(price.dataset.setPrice);if(!item)return;
  const raw=prompt('Set practice selling price:',String(item.price));
  if(raw===null)return;
  const amount=Number(raw);
  if(!Number.isInteger(amount)||amount<1||amount>20){
   status('stock-status','Enter a whole-dollar price from 1 to 20.',true);return;
  }
  item.price=amount;
  status('stock-status','Changed demo price for '+item.name+' to '+fmt(amount)+'.');
  renderAll();
 }
});
$('activity-filter').addEventListener('change',renderActivity);
$('classic-open-pos').addEventListener('click',()=>navigate('pos'));
$('demo-school-form').addEventListener('submit',e=>{
 e.preventDefault();
 if(currentRole!=='admin')return;
 const amount=Number($('demo-school-amount').value);
 const method=$('demo-school-method').value;
 const remaining=financials().schoolRemaining;
 if(!Number.isFinite(amount)||amount<=0||
  Math.abs(amount*100-Math.round(amount*100))>0.00001){
  status('demo-school-status','Enter a positive amount with up to two decimal places.',true);
  return;
 }
 if(amount>remaining+0.000001){
  status('demo-school-status','Payment exceeds the '+fmt(remaining)+' owed.',true);
  return;
 }
 state.schoolPayments.unshift({date:new Date(),amount,method});
 status('demo-school-status','Recorded practice payment of '+fmt(amount)+
  '. Remaining owed: '+fmt(financials().schoolRemaining)+'.');
 $('demo-school-form').reset();
 renderAll();
});
$('demo-expense-form').addEventListener('submit',e=>{
 e.preventDefault();
 if(currentRole!=='admin')return;
 const amount=Number($('demo-expense-amount').value);
 const method=$('demo-expense-method').value;
 const note=$('demo-expense-note').value.trim();
 if(!Number.isFinite(amount)||amount<=0||Math.abs(amount*100-Math.round(amount*100))>.00001){
  status('demo-expense-status','Enter a valid positive amount.',true);return;
 }
 if(!note){status('demo-expense-status','Describe the operating expense.',true);return;}
 state.operatingExpenses.unshift({date:new Date(),amount,method,note});
 addEvent('expense','Store operating costs',note,method,-amount,0);
 status('demo-expense-status','Practice expense of '+fmt(amount)+' recorded. Net profit updated.');
 $('demo-expense-form').reset();
 renderAll();
});
$('demo-wallet-form').addEventListener('submit',e=>{
 e.preventDefault();if(currentRole!=='admin')return;
 const amount=Number($('demo-wallet-amount').value);
 if(!Number.isFinite(amount)||amount<0||Math.abs(amount*100-Math.round(amount*100))>.00001)return;
 state.cashAppBalance=amount;
 renderAll();
});
$('owner-mode').addEventListener('change',e=>{state.adminMode=e.target.value});
})();