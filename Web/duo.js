'use strict';
// Construct both panes once. On narrow displays the wrappers dissolve without moving any inputs.
function arrangeDuo(k){
 const root=document.querySelector('#page > .stack');
 if(!root)return;
 const parts=Array.from(root.children).filter(el=>el.tagName!=='STYLE');
 const cut={home:parts.findIndex(el=>el.classList.contains('features'))+1,range:2,charge:1,cost:parts.some(x=>x.tagName==='DETAILS')?4:2,stations:3,health:1,brief:1,more:1,data:2,habits:2,parking:root.hasAttribute('data-pk-start')?1:2,radius:1}[k]
 if(!cut||cut>=parts.length)return;
 root.classList.add('duo',k+'-duo')
 const first=document.createElement('div'),second=document.createElement('div');
 first.className=second.className='leaf';
 first.append(...parts.slice(0,cut));second.append(...parts.slice(cut));
 if(k==='range')first.append(parts.find(x=>x.hasAttribute('data-r-comparison'))||document.createElement('div'));
 if(k==='more')second.insertAdjacentHTML('afterbegin','<section class="panel stack inner-only"><h2>一边对照，一边规划</h2><p>展开时，续航测算和实测记录并排显示。补能页调整里程后可直接看到预计到达电量。</p></section>');
 if(k==='charge')first.insertAdjacentHTML('beforeend','<div class="card stack inner-only"><h3>出发前核对</h3><p class="muted mini">核对车端电量、充电预约和下一站。按当天实际路线调整里程，返程路况有变时分段计算。</p></div>')
 root.append(first,second)
}
window.iosVehicleText=text=>{
 if(window.automaticVehicle || !$('sheet').open || !$('raw'))return;
 if(typeof text!=='string'||!text.trim()){$('parseNote').textContent='没有读到文字，可以重新选图或手动录入。';return}
 $('raw').value=text.slice(0,12000);
 $('sheet').querySelector('[data-parse]').click()
};
window.iosReminderResult=ok=>toast(ok?'本机已安排提醒，请在系统通知设置里核对权限':'提醒未设置，请检查时间与通知权限');
window.iosShareResult=ok=>toast(ok?'已完成分享或保存':'没有导出文件');
document.addEventListener('click',e=>{
 if(!window.automaticVehicle&&e.target.closest('[data-ios-pick]'))window.webkit?.messageHandlers?.pickVehicle?.postMessage({})
});
function keepInputVisible(){
 const field=document.activeElement;
 if(!field?.matches('input,textarea,select'))return;
 clearTimeout(window._relayoutTimer);
 window._relayoutTimer=setTimeout(()=>{
   if(document.activeElement!==field || !field.isConnected)return;
   const rect=field.getBoundingClientRect(),viewport=window.visualViewport;
   const top=viewport?.offsetTop||0, height=viewport?.height||innerHeight;
   if(rect.top<top || rect.bottom>top+height || (innerWidth<550 && rect.bottom>innerHeight*0.48)){
     field.scrollIntoView({block:'center',inline:'nearest'});
     const delta=field.getBoundingClientRect().top-top-(height-rect.height)/2;
     if(Math.abs(delta)>height/3)window.scrollBy(0,delta)
   }
 },230)
}
window.addEventListener('resize',keepInputVisible);
window.visualViewport?.addEventListener('resize',keepInputVisible);


// The native container supplies only the active division in the WebView's own coordinates.
window.iosFold=({axis,start,end})=>{
 const root=document.documentElement;
 if(!['x','y'].includes(axis)||start<240||end<=start)axis='';
 const previous=root.dataset.fold||'';
 root.dataset.fold=axis;
 root.style.setProperty('--fold-start',Math.floor(start)+'px');
 root.style.setProperty('--fold-end',Math.ceil(end)+'px');
 if(previous!==axis){
   const field=document.activeElement;
   if(field?.matches('input,textarea,select')){
     requestAnimationFrame(()=>{if(document.activeElement===field)field.scrollIntoView({block:'center',inline:'nearest'})});
     keepInputVisible()
   }else window.scrollTo(0,0)
 }
};
