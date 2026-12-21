(() => {
 'use strict';
 const send=window.webkit?.messageHandlers?.legacyState;
 if(!send)return;
 let source=null;
 const savedForecast=window.forecast;
 window.forecast=(state,scene)=>{
   const f=savedForecast(state,scene);
   if(!source?.rate || (!source.measured&&f.rate))return f;
   return {...f,rate:source.rate,basis:source.basis};
 };
 const report=action=>{
   if(locked)return;
   const metric=savedForecast(db);
   const state={bills:db.bills,rate:metric.rate||null,real:metric.count>0,referenceCost:metric.referenceCost??null};
   if(['settings','replace','erase'].includes(action))state.reserve=db.reserve;
   if(!window.automaticVehicle&&action==='erase')state.eraseReadings=true;
   if(!window.automaticVehicle&&['load','settings','replace','capture'].includes(action)&&db.updatedAt&&numeric(db.soc,100)){
     state.source={soc:db.soc,range:db.range,odometer:db.odometer,at:db.updatedAt};
   }
   send.postMessage(state);
 };
 const original=window.commit;
 window.commit=(msg,action)=>{
   const ok=original(msg);
   if(ok)report(action);
   return ok;
 };
 window.iosCaptureSaved=()=>report('capture');
 window.iosLedgerChange=change=>{
   if(locked)return false;
   try{
     const bills=change.add?[change.add,...db.bills]:db.bills.filter(b=>b.id!==change.remove);
     const next=sanitizeLocal({...forStorage(db),bills});
     localStorage.setItem(key,JSON.stringify(next));
     window.db=forDisplay(next);report();return true;
   }catch{return false}
 };
 // While a driver edits a plan, only redraw the parts calculated from the reading.
 function refreshReading(previousReserve,switched){
   if(tab==='board'&&document.querySelector('[data-b-root]'))return window.refreshBoardReadings();
   if(tab==='range'&&document.querySelector('.r-page'))return window.refreshRangeReading(previousReserve);
   if(tab==='stations'&&document.querySelector('[data-z-root]'))return window.refreshStationPlan();
   const distance=document.querySelector('[data-q-km]');
   if(tab==='charge'&&distance)return distance.dispatchEvent(new Event('input',{bubbles:true}));
   if(['radius','brief','more','habits'].includes(tab)&&document.querySelector('[data-reader-output]')){
     const updated=document.createElement('template');
     updated.innerHTML=window.toolsPage(tab);
     const current=document.querySelectorAll('[data-reader-output]');
     updated.content.querySelectorAll('[data-reader-output]').forEach((node,index)=>current[index].replaceWith(node));
     return;
   }
   if((tab==='data'&&switched)||['home','board','range','charge','radius','stations','brief','more','habits'].includes(tab))paint();
 }
 window.iosFeed=value=>{
   const first=!source;
   const automatic=value.automatic===true;
   const switched=automatic!==!!window.automaticVehicle;
   window.automaticVehicle=automatic;
   const rateChanged=source?.rate!==value.rate||source?.basis!==value.basis;
   source=value;
   const cap=value.capacity;
   const changed=Number.isFinite(cap)&&cap>=10&&cap<=250&&Math.round(cap*100)/100===cap&&cap!==window.batteryKWh;
   if(changed)window.batteryKWh=cap;
   if(switched){
     if($('sheet').open){
       $('sheet').close();
       if(automatic)window.toast('已切换为自动车况，未保存手动读数。');
     }
     window.iosPending({});
     Object.assign(db,emptyReading);
   }
   if(first||changed)report(first?'load':'capacity');
   if(automatic){
     syncedReading=value.at&&numeric(value.soc,100)?{soc:value.soc,range:value.range??null,odometer:value.odometer??null,
       updatedAt:value.at,reported:null}:emptyReading;
     const fresh=Object.keys(syncedReading).some(k=>syncedReading[k]!==db[k]);
     const previousReserve=db.reserve;
     if(fresh&&db.plan){db.plan.plug='unknown';db.plan.plugAt=null}
     Object.assign(db,syncedReading,{reserve:value.reserve});
     if(changed)paint();
     else if(first||switched||fresh||previousReserve!==db.reserve||rateChanged)refreshReading(previousReserve,switched);
     return;
   }
   if(locked||$('sheet').open)return;
   const newer=value.at&&(!db.updatedAt||db.updatedAt<value.at);
   if(newer||db.reserve!==value.reserve){
     const next={...db,reserve:value.reserve};
     if(newer)Object.assign(next,{soc:value.soc,range:value.range,odometer:value.odometer,reported:null,
       updatedAt:value.at,plan:db.plan?{...db.plan,plug:'unknown',plugAt:null}:null});
     try{
       localStorage.setItem(key,JSON.stringify(sanitizeLocal(next)));
       window.db=next;
     }catch{window.toast('未能保存本机车况或预留，请检查本机存储。')}
   }
   if(changed||switched)paint();
 };
})();
