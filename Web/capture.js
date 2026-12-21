(() => {
  'use strict';
  const beijing = ms => new Date(ms + 28800000).toISOString();
  let current;
  const usable = item => {
    const now=Date.now(), at=Date.parse(item.at);
    return Number.isFinite(at) && now>=at && now-at<=1800000 &&
      beijing(now).slice(0,10)===beijing(at).slice(0,10) &&
      (!db.updatedAt || Date.parse(db.updatedAt)<at) && numeric(item.battery_pct,100) &&
      (item.range_km===null || numeric(item.range_km,3000)) &&
      (item.odometer_km===null || numeric(item.odometer_km));
  };
  function dismiss() {
    if(!current)return;
    const id=current.id;
    current=null;
    $('incoming').replaceChildren();
    window.webkit?.messageHandlers?.captureDone?.postMessage({id})
  }
  window.clearCapture=dismiss;
  window.iosPending=item=>{
    current=!window.automaticVehicle&&item?.id?item:null;
    const box=$('incoming');
    box.replaceChildren();
    if(!current)return;
    if(!usable(item)){dismiss();toast('截图已过期或已有更新车况，保留现有记录');return}
    box.innerHTML='<div class="card stack" style="margin-bottom:14px"><h2>快捷指令 · 核对截图</h2><strong></strong><p class="mini muted">按北京时间今天推算。仅凭时分无法识别昨天的旧截图，请核对日期和车辆。</p><div class="row"><button class="btn plain">忽略</button><button class="btn">确认更新</button></div></div>';
    box.querySelector('strong').textContent=[beijing(Date.parse(item.at)).slice(11,16),item.battery_pct+'%',item.range_km===null?'':'表显 '+item.range_km+' km',item.odometer_km===null?'':'总里程 '+item.odometer_km+' km'].filter(Boolean).join(' · ');
    const [skip,save]=box.querySelectorAll('button');
    skip.onclick=dismiss;
    save.onclick=()=>{
      if(window.automaticVehicle||current!==item)return;
      if(!usable(item)){dismiss();toast('截图已过期或已有更新车况');return}
      if(!['home','board'].includes(tab)){toast('请保存正在编辑的内容，回到车况页再确认');return}
      if(locked || $('sheet').open)return toast('请先检查本机存储或完成编辑');
      const next={...db,soc:item.battery_pct,updatedAt:item.at,reported:null,range:item.range_km,
        odometer:item.odometer_km,plan:db.plan?{...db.plan,plug:'unknown',plugAt:null}:null};
      try{localStorage.setItem(key,JSON.stringify(next))}catch{return toast('无法保存，已保留待核对结果')}
      window.db=next;
      window.iosCaptureSaved?.();
      dismiss();
      if(tab==='home')paint();
      else if(tab==='board')window.refreshBoardReadings();
      toast('车况已更新，插枪状态待确认')
    };
    if(window.scrollY>80 || $('sheet').open)toast('快捷指令已识别车况，请到页首核对')
  }
})();
