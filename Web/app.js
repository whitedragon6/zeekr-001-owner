'use strict';
const $=id=>document.getElementById(id);
const key='xingzhi001-v1';
const emptyReading={soc:null,range:null,odometer:null,updatedAt:null,reported:null};
const blank=()=>({...emptyReading,reserve:15,trip:null,manualEc:null,samples:[],months:{},bills:[],tyres:[],parks:[],plan:null,stations:[],parkClock:null,routine:null,places:[]});
// The automatic reading lives only in memory. Tool storage and plain backups retain the old schema.
let syncedReading=emptyReading;
const forStorage=data=>window.automaticVehicle?{...data,...emptyReading}:data;
const forDisplay=data=>window.automaticVehicle?{...data,...syncedReading}:data;
window.esc=x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
window.day=(d=new Date())=>[d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-');
const numeric=(v,max=9999999)=>typeof v==='number'&&v>=0&&v<=max;
const val=(x,unit='')=>numeric(x)?x+unit:'—';
const ts=x=>x?new Date(x).toLocaleString('zh-CN',{month:'numeric',day:'numeric',hour:'2-digit',minute:'2-digit',hour12:false}):'未记录';
const icons={
home:'M3 12 5 7Q5.5 5 8 5H16Q18.5 5 19 7L21 12V19H18V17H6V19H3ZM3 12H21M6 14.5H8M16 14.5H18M2 10H3M21 10H22',
range:'M3 19a10 10 0 1 1 18 0ZM12 16l5-6M6 14H5M12 8V7M7 10l-1-1M18 14h1',
charge:'M13 2 4.8 14H11L10 22 19.4 9.5H13Z',
cost:'M20 8V5H5A2 2 0 0 0 3 7V18A2 2 0 0 0 5 20H21V8H5Q3 8 3 6M21 12H16Q13 14 16 16H21',
more:'M4 4H10V10H4ZM14 4H20V10H14ZM4 14H10V20H4ZM14 14H20V20H14Z',
health:'M2 12H7L10 5 14 19 17 12H22',
data:'M5 5Q12 1 19 5V19Q12 23 5 19ZM5 5Q12 10 19 5M5 12Q12 17 19 12',
station:'M3 21H15M5 21V5Q5 3 7 3H12Q14 3 14 5V21M5 10H14M14 12H16Q18 12 18 14V17Q21 21 21 16V9L18 5',
clock:'M21 12A9 9 0 1 1 3 12A9 9 0 0 1 21 12M12 6V12L16 14',
map:'M12 22S4 14 4 9A8 8 0 0 1 20 9Q20 14 12 22ZM15 9A3 3 0 1 1 9 9A3 3 0 0 1 15 9',
sun:'M17 12a5 5 0 1 1-10 0a5 5 0 1 1 10 0M12 2V4M12 20V22M2 12H4M20 12H22M5 5L6 6M18 18L19 19M5 19L6 18M18 6L19 5',
close:'M6 6L18 18M18 6L6 18',
shield:'M12 2L20 5V11Q20 18 12 22Q4 18 4 11V5ZM9 12L11 14L16 9'
};
function icon(name){return `<svg aria-hidden="true" class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="${icons[name]||icons.more}"/></svg>`}
const tabs={home:'车况',range:'续航',charge:'补能',cost:'账本',more:'更多'};
const names={board:'我的双栏',home:'极氪车主手记',range:'个人续航',charge:'出行与补能',cost:'用车账本',more:'更多工具',stations:'充电站对比',health:'停车与胎压',data:'本机数据',parking:'停车计时',brief:'出发简报',radius:'可达距离',habits:'用车习惯'};
let tab='home',timer,warning='';
let locked=false;
try{const previous=localStorage.getItem(key);window.db=previous?forDisplay(sanitizeLocal(JSON.parse(previous))):blank()}catch{window.db=blank();locked=true;warning='本机工具记录读取失败，原记录已保留。请检查设备日期和存储空间。'}
window.toast=msg=>{clearTimeout(timer);$('notice').textContent=msg;timer=setTimeout(()=>$('notice').textContent='',3000)};
window.commit=msg=>{
  if(locked){paint();toast('当前更改暂存在此页面，未覆盖原记录');return false}
  try{localStorage.setItem(key,JSON.stringify(forStorage(db)));warning=''}catch{warning='存储不可用或已满，这次变更可能无法保留。请先在本机备份。'}
  paint();if(msg)toast(warning||msg);return !warning
};
window.go=dest=>{
  if(!Object.hasOwn(names,dest))return;
  if(tab!==dest)history.pushState(null,'','#'+dest);
  route()
};
function route(){if(window.speechSynthesis?.speaking)window.speechSynthesis.cancel();const k=location.hash.slice(1);tab=Object.hasOwn(names,k)?k:'home';if($('sheet').open)$('sheet').close();paint();window.scrollTo(0,0)}
function paint(){
 const mainTab=Object.hasOwn(tabs,tab)?tab:'more';
 $('head').innerHTML=`<div class="brand"><img src="./icon.png" alt=""><div><h1>${names[tab]}</h1><small>${window.batteryKWh?'按 '+window.batteryKWh+' kWh 试算':'本机工具'}</small></div></div>`+(mainTab!==tab?'<button class="btn plain" data-go="more">返回工具</button>':`<button type="button" class="circle" data-go="data" aria-label="本机数据">${icon('shield')}</button>`);
 $('nav').innerHTML=Object.entries({...tabs,parking:'停车'}).map(([k,v])=>`<button class="${k==='parking'?'wideonly':''}" data-go="${k}" ${(tab==='parking'?k==='parking':mainTab===k)?'aria-current="page"':''}>${icon(k==='parking'?'clock':k)}${v}</button>`).join('');
 const fn={board:window.boardPage,home:homePage,data:window.dataPage,parking:window.parkingPage,range:window.rangePage,charge:window.chargePage,cost:window.costPage,stations:window.stationsPage,health:window.healthPage}[tab];
 $('page').innerHTML=(warning?`<p class="statusmsg">${warning}</p>`:'')+(fn?fn():window.toolsPage(tab))
 if(tab!=="board")arrangeDuo(tab)
 if(tab==="home")showCover()
}
function listItem(k,title,desc,ic=k){
 return `<button type="button" data-go="${k}" class="item"><span class="ficon">${icon(ic)}</span><span><strong>${title}</strong><small>${desc}</small></span></button>`
}
function homePage(){
 const f=forecast(db), known=numeric(db.soc,100), km=known&&f.rate?Math.floor(Math.max(0,db.soc-db.reserve)*f.rate+1e-8):null;
 const items=db.bills.filter(x=>x.date.startsWith(day().slice(0,7)));
 const cost=items.length?'¥'+(items.reduce((n,b)=>n+Math.round(b.amount*100),0)/100).toLocaleString('zh-CN',{maximumFractionDigits:2}):'未记账';
 const p=db.plan, planned=p?p.km*(p.round?2:1):0;
 const rate=p?forecast(db,p.scene).rate:0;
 const target=rate?Math.ceil(planned/rate+db.reserve-1e-9):null;
 const next=(!p?'算算下次出发要充多少电':`${p.round?'往返':'单程'} ${+planned.toFixed(1)} km · ${target===null?'缺少电耗数据':target>100?'需中途补电':'建议出发 '+target+'%'}`);
 const saved=known?(window.automaticVehicle?'车辆上报于 ':'记录于 ')+ts(db.updatedAt):'还没有车况记录';
 return `<div class="stack">
 <section class="hero">
 <div class="row"><span class="state">${known?'上次电量 · 非实时':'我的座驾'}</span><button type="button" data-cover aria-label="更换爱车封面"><svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" class="icon"><path d="M3 6h4l2-3h6l2 3h4a1 1 0 0 1 1 1v12a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1Z"/><circle cx="12" cy="13" r="4"/></svg>封面</button></div>
 <div class="row"><div class="heroNum">${known?db.soc+'<span class="unit">%</span>':'—'}</div>
 ${window.automaticVehicle?'<button type="button" data-go="range" class="heroBtn">试算设置</button>':'<button type="button" data-update class="heroBtn">'+(known?'更新车况':'记录车况')+'</button>'}</div>
 <div class="tag">${saved}${db.reported?' · 车况更新 '+esc(db.reported):''}<span class="illustration"> · 车辆示意图</span></div>
 <img class="wall" src="./side-layer.png" alt="车辆侧面示意图">
 <div class="stats"><div><small class="tag">表显续航</small><b>${val(db.range,' km')}</b></div><div><small class="tag">可用估算</small><b style="color:var(--ink)">${val(km,' km')}</b></div><div><small class="tag">预留电量</small><b>${db.reserve}%</b></div></div>
 </section>
 ${!known?'<div class="mini muted" style="margin:0 3px">'+(window.automaticVehicle?'暂无自动车况，请在座驾页检查同步状态。':'点「记录车况」可手动填写或选择极氪截图，核对后再保存。')+'</div>':''}
 <button class="btn alt full" data-go="board">我的双栏<span> · 选择两个面板</span></button><div class="features">${[['range','个人续航'],['charge','充电提醒'],['cost','用车成本']].map(([k,name])=>`<button class="tile card" data-go="${k}">${icon(k)}${name}</button>`).join('')}</div>
 <section class="card stack"><div class="row"><h2>下一程</h2><button class="btn plain" data-go="charge">${p?'修改计划':'规划出行'}</button></div>
 <div><b>${next}</b><p class="mini muted">${!f.rate?'先填写近期电耗，或用一段无补电行程校准。':esc(f.basis)+' · 已留出 '+db.reserve+'% 电量。'}</p></div>
 ${target&&known&&target>db.soc?'<p class="soft mini">按上次记录需补电，请确认最新电量与插枪状态。</p>':''}</section>
 <div class="row"><h2>本月用车</h2><button class="btn plain" data-go="cost">查看账本</button></div>
 <section class="card grid"><div><div class="mini muted">已记支出${items.some(x=>x.estimated)?' · 含估算':''}</div><b style="font-size:1.4rem">${cost}</b></div>
 <div><div class="mini muted">行驶里程</div><b style="font-size:1.4rem">${val(db.months[day().slice(0,7)],' km')}</b></div></section>
 ${db.parkClock?'<button class="btn alt full" data-go="parking">停车计时中 · 查看费用</button>':''}
 <div class="card list">${listItem('stations','充电站怎么选','把绕行、等待、电价一起算','station')}${listItem('health','停车掉电与胎压','看多次记录的变化趋势')}${listItem('brief','出发简报','核对电量、计划与出行准备','sun')}</div></div>`
}
const numField=(name,label,value='',max=9999999,hint='选填')=>`<label>${label}<input name="${name}" type="number" min="0" step="any" max="${max}" inputmode="decimal" value="${numeric(value)?value:''}" placeholder="${hint}"></label>`;
function openEdit(){
 if(window.automaticVehicle)return;
 const s=$('sheet');
 s.innerHTML=`<div class="row"><h2 id="sheettitle">更新车况</h2><button class="circle" data-dismiss aria-label="关闭">${icon('close')}</button></div>
 <form id="edit" autocomplete="off" class="stack" style="margin-top:16px"><div class="grid">
 ${numField('soc','剩余电量 %',db.soc,100,'例如 75')}${numField('reserve','到达预留 %',db.reserve,100)}
 ${numField('range','表显续航 km',db.range,3000)}${numField('odometer','总里程 km',db.odometer)}</div>
 ${numField('manualEc','近期参考电耗 kWh/100 km',db.manualEc,150,'可从行程统计填写')}
 <details ${window.webkit?.messageHandlers?.pickVehicle?'open':''}><summary>导入车况与行程</summary><div class="stack">
 <p class="mini muted">选择一张「爱车」或「行程统计」截图，本机识别后核对。也可粘贴文字。原文不保存。</p>
 ${window.webkit?.messageHandlers?.pickVehicle?'<button type="button" class="btn alt" data-ios-pick>选择截图 · 本机识别</button>':''}
 <textarea rows="4" id="raw"  spellcheck="false" placeholder="粘贴文本，不要输入密码或验证码"></textarea>
 <button type="button" class="btn alt" data-parse>本机识别并填入</button>
 <p class="mini" id="parseNote" role="status"></p></div></details>
 <details id="tripEdit"><summary>行程统计与能耗</summary><div class="stack">
 <div class="grid">${numField('distance','行驶里程 km',db.trip?.distance)}${numField('total','总电耗 kWh',db.trip?.total)}</div>
 ${numField('dynamic','动态电耗 kWh/100 km',db.trip?.dynamic,150)}
 <p class="mini muted">账本里程请确认月份后单独引用。里程与总电耗需来自同一统计周期。</p></div></details>
 <p class="mini muted">手填和相册截图都按保存时刻记入本机。请核对截图日期、电量和里程。</p>
 <p id="editError" class="danger mini" role="alert"></p><button class="btn full" type="submit">确认保存</button>
 </form>`;
 $('edit').elements.soc.addEventListener('input',e=>{delete e.target.form.dataset.reported;e.target.form.dataset.checked='yes'});
 s.showModal();s.scrollTop=0;s.querySelector('button').focus({preventScroll:true})
}
function parseNotes(raw){
 const out={},set=(k,v,max=9999999)=>{if(numeric(v,max))out[k]=v};
 if(raw.trim().startsWith('{')){
  try{const j=JSON.parse(raw);set('soc',j.battery_pct,100);set('range',j.range_km,3000);set('odometer',j.odometer_km);set('distance',j.distance_km);set('total',j.total_kwh);set('dynamic',j.dynamic_kwh_per_100km,150);if(typeof j.updated_hhmm==='string'&&/^(?:[01]\d|2[0-3]):[0-5]\d$/.test(j.updated_hhmm))out.reported=j.updated_hhmm}catch{}
  return out
 }
 const kmLabel='(?:[^\\n0-9]+(?:里程|续航)|里程|续航|位置|目的地|距离)',kmValue='[0-9]+(?:[.][0-9]+)?(?:km|公里)';
 // Bind each split-line kilometre value to a single label in reading order.
 const pair=new RegExp('^('+kmLabel+':?)\\n('+kmValue+')$|^('+kmValue+')\\n('+kmLabel+')$','gm');
 const t=raw.replace(/[①②③ⓘ]/g,'').normalize('NFKC').replace(/[ \t\r,]/g,'').toLowerCase().replace(pair,'$1$2$3$4');
 const pick=(k,label,unit,max)=>{const num='([0-9]{1,7}(?:[.][0-9]{1,3})?)',l='(?:'+label+')',u='(?:'+unit+')';
 const all=new Set();for(const pattern of [num+u+'\\n?'+l,l+':?\\n?'+num+u]){
  for(const x of t.matchAll(new RegExp('^'+pattern+'(?:[?？ⓘ③])?$','gm'))) all.add(Number(x[1]))
 }if(all.size===1)set(k,[...all][0],max)};
 if(/剩余电量|能量管理/.test(t)){
  pick('soc','剩余电量|当前电量','%',100);pick('range','剩余续航|剩余续航里程|表显续航|续航里程|电池续航|可续航里程','km|公里',3000);
  if(!/行程统计|本月数据|百公里电耗/.test(t))pick('odometer','总里程|车辆总里程|累计总里程','km|公里');
  const rows=t.split(/\n+/),i=rows.findIndex(x=>/^[•·]?更新于/.test(x));
  if(i>=0){
   const time=rows[i].match(/^[•·]?更新于:?(?:([01]\d|2[0-3]):([0-5]\d))$/);
   if(time)out.reported=time[1]+':'+time[2];
   // Only the unlabeled distance immediately after the battery can be a range.
   const bare=i>=2&&rows[i-1].match(/^(\d{1,4})(?:km|公里)$/);
   if(time&&bare&&/(?:%|剩余电量|当前电量|已驻车|充电中|已锁车|行驶中)$/.test(rows[i-2])&&!/续航/.test(t))set('range',+bare[1],3000);
  }
  if(out.soc==null)delete out.reported
 }
 if(/行程统计|本月数据|百公里电耗/.test(t)){
  pick('odometer','车辆总里程','km|公里');pick('distance','总里程|行驶里程','km|公里');pick('total','总电耗','kw[hn]|度');pick('dynamic','(?:平均)?动态百公里电耗','kwh/100km',150)
 }
 return out
}
document.addEventListener('click',e=>{
 const b=e.target.closest('button');if(!b)return;
 if(b.dataset.go)go(b.dataset.go);
 if(b.hasAttribute('data-dismiss'))$('sheet').close();
 if(b.hasAttribute('data-update'))openEdit();
 if(!window.automaticVehicle&&b.hasAttribute('data-parse')){
   const f=$('edit'), parsed=parseNotes($('raw').value.slice(0,12000));let count=0;
   for(const [k,v] of Object.entries(parsed))if(f.elements.namedItem(k)){f.elements.namedItem(k).value=v;count++}
   if(parsed.distance!=null||parsed.total!=null||parsed.dynamic!=null)$('tripEdit').open=true;
   if(parsed.soc!=null){
     f.dataset.reported=parsed.reported||'';
     for(const k of ['range','odometer'])if(parsed[k]==null)f.elements.namedItem(k).value='';
   }
   if(parsed.distance!=null||parsed.dynamic!=null||parsed.total!=null)for(const k of ['distance','total','dynamic'])if(parsed[k]==null)f.elements.namedItem(k).value='';
   $('raw').value='';$('parseNote').textContent=count?'识别 '+count+' 项，请逐项核对后保存。':'未匹配到可靠数字，请手填。'
 }
});
document.addEventListener('submit',e=>{
 if(e.target.id!=='edit')return;e.preventDefault();
 if(window.automaticVehicle)return;
 const f=e.target, read=k=>{const x=f.elements.namedItem(k).valueAsNumber;return Number.isFinite(x)?x:null};
 const soc=read('soc'),reserve=read('reserve'),manualEc=read('manualEc'),distance=read('distance'),total=read('total'),dynamic=read('dynamic');
 if(!numeric(reserve,100)||(manualEc!==null&&manualEc<5)||(dynamic!==null&&dynamic<5)||((distance===null)!==(total===null))||distance===0){
   $('editError').textContent='请核对预留和电耗，里程与总电耗请同时填写或同时留空。';return
 }
 if(soc===null&&db.soc!==null){$('editError').textContent='请填写电量。清空读数请前往本机数据。';return}
 const range=read('range'),odometer=read('odometer');
 if(soc===null&&(range!==null||odometer!==null)){$('editError').textContent='记录续航或总里程时，请同时填写本次电量。';return}
 const newData=soc!==db.soc || range!==db.range || odometer!==db.odometer || f.dataset.reported!==undefined || f.dataset.checked==='yes';
 const updatedAt=soc===null?null:(newData?new Date().toISOString():db.updatedAt);
 Object.assign(db,{soc,reserve,manualEc,updatedAt,reported:soc===null?null:(newData?f.dataset.reported||null:db.reported),range,odometer,trip:distance!==null||dynamic!==null?{distance,total,dynamic}:null});
 if(newData&&db.plan){db.plan.plug='unknown';db.plan.plugAt=null}
 $('sheet').close();commit('车况已在本机更新','settings')
});
$('sheet').addEventListener('close',()=>{$('sheet').innerHTML=''});
window.addEventListener('hashchange',route);
window.addEventListener('popstate',route);
route()

window.iosClearResult=()=>toast('已取消该类待发提醒');
document.addEventListener('click',event=>{
 const el=event.target.closest('[data-cancel-local]');
 if(el&&confirm('取消目前待发的'+el.dataset.cancelLocal+'提醒？'))window.webkit?.messageHandlers?.clearLocalAlert?.postMessage({kind:el.dataset.cancelLocal})
});
