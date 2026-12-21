(() => {
  'use strict';
  const limit = 8 * 1024 * 1024;
  const check = ok => { if (!ok) throw new Error('invalid'); };
  const valid = test => v => { check(test(v)); return v; };
  const num = (min, max, whole=false) => valid(v=>Number.isFinite(v) && v>=min && v<=max && (!whole || Number.isInteger(v)));
  const text = re => valid(v=>typeof v==='string' && re.test(v));
  const choice = (...values) => valid(v=>values.includes(v));
  const nullable = f => v=>v===null ? null : f(v);
  const optional = f => v=>v===undefined ? undefined : f(v);
  const list = (f,max=10000,min=0) => items=>{
    check(Array.isArray(items) && items.length>=min && items.length<=max);
    return items.map(v=>f(v));
  };
  const plain = v=>v && typeof v==='object' && Object.getPrototypeOf(v)===Object.prototype;
  const time = text(/^(?:[01]\d|2[0-3]):[0-5]\d$/);
  const iso = valid(v=>typeof v==='string' && /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/.test(v) &&
    Number.isFinite(Date.parse(v)) && new Date(v).toISOString()===v);
  const date = valid(v=>typeof v==='string' && /^\d{4}-\d\d-\d\d$/.test(v) && v<=window.day() &&
    Number.isFinite(Date.parse(v)) && new Date(v).toISOString().slice(0,10)===v);
  const pct=num(0,100), id=text(/^[a-zA-Z0-9-]{1,64}$/), bool=choice(true,false);
  const alias = text(/^(?!__proto__$)(?!.*\d{5})[\p{L}0-9 _-]{1,12}$/u);
  const dayOfWeek = num(1,7,true);
  const kinds = choice('家充','公充','停车','保险','保养','过路费','其他');
  const point = p=>{ check(Array.isArray(p) && p.length===2); return [num(0,10080)(p[0]),num(0,3000)(p[1])]; };

  // Both directions build new records. Extra keys are dropped on export and refused on restore.
  function clean(source, strict) {
    const object = (fields,rule=()=>true) => input=>{
      check(plain(input));
      if (strict) check(Object.keys(input).every(k=>Object.hasOwn(fields,k)));
      const out = {};
      for (const [k,f] of Object.entries(fields)) {
        const value = f(Object.hasOwn(input,k)?input[k]:undefined);
        if (value!==undefined) out[k]=value;
      }
      check(rule(out));
      return out;
    };
    const months = v=>{
      check(plain(v));
      const out={};
      for (const [k,d] of Object.entries(v)) {
        if (!/^\d{4}-(0[1-9]|1[012])$/.test(k)) { check(!strict); continue; }
        out[k]=num(0,999999)(d);
      }
      return out;
    };
    const bill = object({id,date,kind:kinds,amount:num(0,9999999.99),estimated:bool,
      energy:optional(num(0.001,1000)),minutes:optional(num(0.01,10080)),station:optional(alias),
      start:optional(pct),end:optional(pct),price:optional(num(0,100)),points:optional(list(point,50,2))}, b=>{
      if (b.kind!=='家充' && b.kind!=='公充') return !b.estimated && Object.keys(b).length===5;
      if (!b.energy || b.estimated !== (b.price!==undefined)) return false;
      if ((b.start===undefined)!==(b.end===undefined) || b.start>b.end) return false;
      if (b.estimated && b.amount!==Math.round(Math.round(b.energy*1000)*Math.round(b.price*100000)/1000000)/100) return false;
      return !b.points || b.points.every(([t],i)=>t<=(b.minutes??10080) && (!i || t>b.points[i-1][0]));
    });
    const sample = object({id,date,start:pct,end:pct,km:num(20,1500),uninterrupted:choice(true),
      scene:choice('城市','高速','混合'),climate:choice('未记录','温和','寒冷','炎热'),
      speed:choice('未记录','≤40','41–80','81–100','101–120')},
      r=>r.start-r.end>=10-1e-8 && r.km/(r.start-r.end)>=0.5 && r.km/(r.start-r.end)<=15);
    const schema = object({
      soc:nullable(pct),reserve:pct,range:nullable(num(0,3000)),odometer:nullable(num(0,9999999)),
      updatedAt:nullable(iso),reported:nullable(time),manualEc:nullable(num(5,150)),
      trip:nullable(object({distance:nullable(num(Number.MIN_VALUE,9999999)),total:nullable(num(0,9999999)),
        dynamic:nullable(num(5,150))},t=>(t.distance===null)===(t.total===null))),
      months,bills:list(bill),samples:list(sample),
      parks:list(object({id,date,start:pct,end:pct,hours:num(0.01,9999),sentry:bool})),
      tyres:list(object({id,date,temp:num(-99,99,true),kpa:list(num(0.001,999.999),4,4)})),
      plan:nullable(object({km:num(Number.MIN_VALUE,100000),round:bool,scene:choice('全部','城市','高速','混合'),
        plug:choice('unknown','in','out'),plugAt:nullable(iso)})),
      stations:list(object({id,name:alias,price:num(0,100),parking:num(0,99999),detour:num(0,1440),
        wait:num(0,1440),power:nullable(num(0.01,3000))}),500),
      parkClock:nullable(object({start:num(1,Date.now(),true),free:num(0,999999,true),period:num(1,999999,true),
        fee:num(0,9999999.99),cap:nullable(num(0,9999999.99)),note:text(/^(?!.*\d{5})[a-zA-Z0-9 区层号楼车位地上下负柱旁东西南北库-]{0,14}$/u)})),
      routine:nullable(object({days:list(dayOfWeek,7,1),km:num(Number.MIN_VALUE,3000),time},r=>new Set(r.days).size===r.days.length)),
      places:list(object({name:alias,km:num(Number.MIN_VALUE,5000)}),500)
    });
    const result = schema(source);
    for (const group of ['bills','samples','parks','tyres','stations']) {
      check(new Set(result[group].map(r=>r.id)).size===result[group].length);
    }
    return result;
  }

  window.sanitizeLocal = data => clean(data,true);
  const counts = d=>[['账单',d.bills.length],['月里程',Object.keys(d.months).length],['续航实测',d.samples.length],
    ['充电站',d.stations.length],['停车掉电',d.parks.length],['胎压记录',d.tyres.length],['常用地点',d.places?.length||0]];
  let pending = null;
  window.dataPage = () => {
    pending=null;
    return `<div class="stack" data-d-root>
      <section class="panel stack">
        <h2>本机工具记录</h2>
        <div class="grid">${counts(window.db).map(([k,v])=>'<div class="row"><span class="mini muted">'+k+'</span><b>'+v+'</b></div>').join('')}</div>
        <p class="mini muted">工具记录保存在这台设备上。账单也会显示在 App 的账本中。</p>
      </section>
      <section class="card stack"><h3>备份范围</h3>
        <p class="mini muted">包括账单、工具设置、实测区间${window.automaticVehicle?'。自动车况和配对信息不导出':'和最近一条手动或截图读数'}。车型与电池容量、早期车况读数、月报、导入的行程和照片不在此备份中。</p>
      </section>
      <section class="card stack">
        <h2>备份与恢复</h2>
        <p class="mini muted">JSON 备份未加密，包含账单、站点别名和用车设置等信息。请选择「在我的 iPhone 上」。存到 iCloud 云盘或分享给其他人，数据会离开本机。</p>
        <button class="btn" data-d-act="download">保存本机备份</button>
        ${!window.webkit?.messageHandlers?.shareFile && navigator.share && navigator.canShare?'<button class="btn alt" data-d-act="share">打开分享菜单</button>':''}
        <input hidden type="file" accept=".json,application/json" data-d-input style="display:none">
        <button class="btn alt" data-d-act="choose">选择备份文件恢复</button>
        <p class="mini muted">恢复会替换工具记录和账单。${window.automaticVehicle?'备份里的车况会跳过，保留自动车况。':'车况按时间合并，同一时刻采用备份中的读数。'}请先备份当前数据。</p>
        <div data-d-preview></div>
      </section>
      <section class="card stack">
        <h3>清空工具记录</h3><p class="mini muted">${eraseNote()}月报、导入的行程、座驾封面、已导出的文件和提醒不受影响。</p>
        <button class="btn alt danger" data-d-act="clear">清空本机工具记录…</button>
        <div data-d-warning></div>
      </section>
    </div>`;
  };

  async function backup(share) {
    if (locked) return window.toast('暂时无法读取原记录，已停止导出，避免保存空备份。');
    const data=clean({routine:null,places:[],...forStorage(window.db)},false);
    const file=new File([JSON.stringify({format:'xingzhi001-v1',data})],'极氪车主手记-'+window.day()+'.json',{type:'application/json'});
    check(file.size<=limit);
    if(window.webkit?.messageHandlers?.shareFile){
      window.webkit.messageHandlers.shareFile.postMessage({name:file.name,text:await file.text()});return
    }
    if (share) {
      if (!navigator.canShare?.({files:[file]})) return window.toast('此浏览器无法分享 JSON，请改用下载。');
      await navigator.share({files:[file]});
    } else {
      const a=document.createElement('a');
      a.href=URL.createObjectURL(file); a.download=file.name;
      document.body.append(a); a.click(); a.remove();
      setTimeout(()=>URL.revokeObjectURL(a.href),60000);
    }
  }
  const dismiss = root=>{
    pending=null;
    root.querySelector('[data-d-preview]').innerHTML='';
    root.querySelector('[data-d-warning]').innerHTML='';
  };
  const eraseNote=()=>window.automaticVehicle?'将删除账单、工具记录、工具封面和设置。自动车况和配对不受影响。':'将删除账单、工具设置、工具封面、手动或截图读数历史、区间排除和抵达复盘。';
  function preview(root,data) {
    dismiss(root);
    pending=data;
    const overview=data?counts(data).map(([k,v])=>k+' '+v).join(' · '):eraseNote()+'月报和导入的行程会保留。';
    const section=root.querySelector(data?'[data-d-preview]':'[data-d-warning]');
    section.innerHTML=`<div class="stack soft"><b>${data?'备份已校验':'确定清空？'}</b>
      <p class="mini">${overview}</p><div class="grid"><button class="btn alt" data-d-act="cancel">取消</button>
      <button class="btn" data-d-act="${data?'replace':'erase'}">${data?'替换记录':'继续清空'}</button></div></div>`;
    section.scrollIntoView({block:'nearest'});
  }

  document.addEventListener('change',async e=>{
    if (!e.target.matches('[data-d-input]')) return;
    const file=e.target.files[0],root=e.target.closest('[data-d-root]');
    e.target.value='';
    if (!file) return;
    try {
      check(file.size>0 && file.size<=limit && /\.json$/i.test(file.name));
      const doc=JSON.parse(await file.text());
      check(plain(doc) && Object.keys(doc).length===2 && doc.format==='xingzhi001-v1');
      if (root.isConnected) preview(root,clean(doc.data,true));
    } catch { window.toast('文件无效或超过 8 MB，现有记录未更改。'); }
  });
  document.addEventListener('click',async e=>{
    const el=e.target.closest('[data-d-act]');
    if (!el) return;
    const root=el.closest('[data-d-root]'),act=el.dataset.dAct;
    if (act==='download'||act==='share') {
      backup(act==='share').catch(err=>{if (err.name!=='AbortError') window.toast('备份未完成，请检查本机记录和浏览器权限。');});
    } else if (act==='choose') {
      dismiss(root);
      root.querySelector('[data-d-input]').click();
    } else if (act==='clear') preview(root,null);
    else if (act==='cancel') dismiss(root);
    else if (act==='erase' || (act==='replace' && pending)) {
      if (!window.confirm(act==='erase'?eraseNote()+'确认清空？此操作无法撤销。':'用备份替换本机工具记录和账单？此操作无法撤销。')) return;
      const next=act==='erase'?blank():forStorage(pending);
      try { localStorage.setItem(key,JSON.stringify(next)); }
      catch { return window.toast('本机存储不可用或空间不足，现有记录未更改。'); }
      if (act==='erase') {
        window.clearCapture();
        localStorage.removeItem('xz-board-v1');
      }
      let coverError=false;
      if(act==='erase') {
        try { await window.clearCover() } catch { coverError=true }
      }
      window.db=forDisplay(next);
      if(typeof locked!=='undefined')locked=false;
      pending=null;
      window.commit(coverError?'工具记录已清空，工具封面清除未确认，请重试':act==='erase'?'工具记录已清空':'已恢复工具记录',act);
    }
  });
})();
