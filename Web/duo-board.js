(() => {
  'use strict';
  const key = 'xz-board-v1';
  const titles = {home:'上次车况',charge:'下次出行',range:'续航对比',cost:'本月账本',stations:'充电站对比',health:'停车与胎压'};
  const known = id => typeof id==='string' && Object.hasOwn(titles,id);
  let slots = ['home','charge'];
  try {
    const saved=JSON.parse(localStorage.getItem(key));
    if (Array.isArray(saved) && saved.length===2 && saved.every(known) && saved[0]!==saved[1]) slots=saved;
  } catch {}
  const ok = (n,max=1e7) => Number.isFinite(n) && n>=0 && n<=max;
  const fmt = (n,d=1) => String(+n.toFixed(d));
  const esc = s => window.esc(String(s));
  const yuan = n => '¥'+n.toFixed(2);
  const note = text => '<p class="mini muted">'+text+'</p>';
  const line = (k,v) => '<div class="row"><span class="mini muted">'+k+'</span><strong>'+v+'</strong></div>';
  const dateOK = d => typeof d==='string' && /^\d{4}-\d{2}-\d{2}$/.test(d);
  const db = () => window.db;
  function stamp(s) {
    const saved=typeof s.updatedAt==='string' && Number.isFinite(Date.parse(s.updatedAt)) ?
      new Date(s.updatedAt).toLocaleString('zh-CN',{year:'numeric',month:'numeric',day:'numeric',hour:'2-digit',minute:'2-digit',hour12:false}) : '';
    const source=window.automaticVehicle?'车辆上报':typeof s.reported==='string' && /^(?:[01]\d|2[0-3]):[0-5]\d$/.test(s.reported) ? '上报 '+s.reported+' · 记录' : '手动记录';
    return note((saved?source+' '+esc(saved):'未记录电量时间')+' · 非实时');
  }
  function car(s) {
    const f=window.forecast(s), recorded=ok(s.soc,100);
    const remaining=recorded && ok(s.reserve,100) && f.rate>0 ? Math.floor(Math.max(0,s.soc-s.reserve)*f.rate+1e-8) : null;
    return `<section class="panel stack">
      <div><p class="mini muted">剩余电量</p><div class="big accent">${recorded?fmt(s.soc)+'%':'—'}</div></div>
      ${stamp(s)}
      ${line('表显续航',ok(s.range,3000)?fmt(s.range)+' km':'—')}
      ${line('扣除预留后估算',ok(remaining)?remaining+' km':'—')}
      ${line('车辆总里程',ok(s.odometer)?fmt(s.odometer)+' km':'—')}
      ${window.automaticVehicle?'':'<button type="button" class="btn" data-update>'+(recorded?'更新车况':'记录车况')+'</button>'}
    </section>`;
  }
  function ranges(s) {
    const f=window.forecast(s);
    const rows=['城市','高速','混合'].map(scene=>{
      const group=window.forecast({...s,samples:s.samples.filter(r=>r.scene===scene)});
      return group.count?line(scene+' · '+group.count+' 段',fmt(group.rate,2)+' km / 1%'):'';
    }).join('');
    return `<section class="card stack">
      <div><h3>每下降 1% 电量</h3><div class="big accent">${f.rate>0?fmt(f.rate,2)+' km':'—'}</div></div>
      ${note(esc(f.basis))}${rows || note('添加连续行驶且中途未充电的行程，比较各路况表现。')}
      ${f.count?note('按总里程与总电量降幅折算，温度与速度会影响结果。'):''}
    </section>`;
  }
  function plan(s,km,round,scene) {
    if (!ok(km,100000) || !km) return note('输入单程距离，试算出发电量。');
    const f=window.forecast(s,scene);
    if (!(Number.isFinite(f.rate)&&f.rate>0)) return note('请先在续航页填写参考电耗或添加实测。');
    if (!ok(s.reserve,100)) return note('请先设置预留电量。');
    const length=km*(round?2:1), drop=length/f.rate, target=Math.ceil(drop+s.reserve-1e-9);
    const basis=note(fmt(length)+' km · 预留 '+fmt(s.reserve)+'% · '+esc(f.basis));
    if (target>100) return '<h3>需要安排途中补电</h3>'+basis+note('满电出发并留足余量，预计可行驶 '+Math.floor((100-s.reserve)*f.rate)+' km。');
    const goal='<div class="big accent">建议 ≥ '+target+'%</div>'+basis;
    if (!ok(s.soc,100)) return goal+note('还没有电量记录，请核对车端电量。');
    const extra=Math.max(0,target-s.soc);
    return goal+'<strong>'+(extra?'还需补 '+fmt(extra)+' 个百分点':'按上次记录，预计可保留余量')+'</strong>'+
      note('上次电量 '+fmt(s.soc)+'%')+stamp(s);
  }
  function trip(s) {
    const p=s.plan||{}, scenes=['全部','城市','高速','混合'], scene=scenes.includes(p.scene)?p.scene:'全部';
    const km=ok(p.km,100000)?p.km:'', round=p.round===true;
    return `<section class="card stack">
      <div class="grid">
        <label>单程 km<input data-b-km type="number" inputmode="decimal" step="any" min="0" max="100000" value="${km}" placeholder="输入里程"></label>
        <label>路线<select data-b-round><option value="one">单程</option><option value="both" ${round?'selected':''}>往返</option></select></label>
      </div>
      <label>路况<select data-b-scene>${scenes.map(x=>'<option'+(scene===x?' selected':'')+'>'+x+'</option>').join('')}</select></label>
      <div class="stack soft" data-b-plan aria-live="polite">${plan(s,km,round,scene)}</div>
      ${note('仅在看板试算，不修改已保存的行程。')}
    </section>`;
  }
  function costs(s) {
    const m=window.day().slice(0,7), km=s.months[m];
    const bills=s.bills.filter(b=>dateOK(b.date) && b.date.slice(0,7)===m && ok(b.amount));
    const total=bills.reduce((n,b)=>n+Math.round(b.amount*100),0)/100;
    const groups=['家充','公充','停车','保险','保养','过路费','其他'].map(k=>{
      const list=bills.filter(b=>b.kind===k);
      if (!list.length) return '';
      return line(k+' · '+list.length+' 笔',yuan(list.reduce((n,b)=>n+Math.round(b.amount*100),0)/100));
    });
    return `<section class="card stack"><div><h3>${m} 已记支出</h3><div class="big accent">${bills.length?yuan(total):'—'}</div></div>
      ${note(bills.length?bills.length+' 笔 · '+(bills.some(b=>b.estimated)?'含估算账单':'均为实付'):'本月还没有账单。')}
      ${groups.join('')}
      ${line('当月行驶里程',ok(km)?fmt(km)+' km':'—')}
      ${line('每公里支出',bills.length && ok(km) && km>0?fmt(total/km,3)+' 元':'—')}
    </section>`;
  }
  function compare(s,energy) {
    if (!s.stations.length) return note('先在充电站页添加单价、停车费和时间。');
    if (!ok(energy,1000)||!energy) return note('输入同一充电量后比较费用与用时。');
    const rows=[];
    for (const station of s.stations) {
      if (typeof station.name!=='string' || ![station.parking,station.price,station.detour,station.wait].every(v=>ok(v))) continue;
      const samples=s.bills.filter(b=>b.station===station.name && ['家充','公充'].includes(b.kind) &&
        ok(b.energy,1000)&&b.energy>0 && ok(b.minutes,10080)&&b.minutes>0 && 60*b.energy/b.minutes<=3000);
      const kw=samples.length?60*samples.reduce((n,b)=>n+b.energy,0)/samples.reduce((n,b)=>n+b.minutes,0):station.power;
      if (!ok(kw,3000)||!kw) continue;
      const money=(Math.round(Math.round(energy*1000)*Math.round(station.price*100000)/1000000)+Math.round(station.parking*100))/100;
      rows.push({name:station.name,money,minutes:energy*60/kw+station.detour+station.wait,measured:samples.length});
    }
    rows.sort((a,b)=>a.money-b.money||a.minutes-b.minutes);
    return note(rows.length<2?'资料完整的站点不足两个，暂不推荐。':'按预计支付排序，列出费用最低的三站。')+
      rows.slice(0,3).map(r=>'<div>'+line(esc(r.name),yuan(r.money))+note('约 '+fmt(r.minutes)+' 分钟 · '+(r.measured?r.measured+' 笔实测折算':'手填平均功率'))+'</div>').join('');
  }
  function health(s) {
    const latest=items=>items.filter(x=>dateOK(x.date)).sort((a,b)=>b.date.localeCompare(a.date))[0];
    const p=latest(s.parks), t=latest(s.tyres);
    const valid=p&&ok(p.start,100)&&ok(p.end,100)&&ok(p.hours)&&p.hours>0;
    const tyres=t&&Array.isArray(t.kpa)&&t.kpa.length===4&&t.kpa.every(v=>ok(v,1000));
    return `<section class="card stack"><h3>最近停车</h3>
      ${valid?line(p.date,fmt(p.start)+'% → '+fmt(p.end)+'%')+note(fmt(p.hours,2)+' 小时 · 每小时'+(p.start>=p.end?'下降 ':'回升 ')+fmt(Math.abs(p.start-p.end)/p.hours,3)+' 个百分点'):note('暂无停车记录。')}
      <hr><h3>最近冷胎胎压</h3>
      ${tyres?note(t.date+' · kPa')+['左前','右前','左后','右后'].map((w,i)=>line(w,fmt(t.kpa[i],2))).join(''):note('暂无胎压记录。')}
      ${note('手动记录仅供比较，请以车辆提示为准。')}
    </section>`;
  }

  const render={home:car,range:ranges,charge:trip,cost:costs,health,stations:s=>`<section class="card stack">
    <label>计划充入 kWh<input type="number" inputmode="decimal" min="0" step="0.001" data-b-energy placeholder="输入充电量"></label>
    <div class="stack" data-b-chargers aria-live="polite">${compare(s,null)}</div>
    ${note('费用含停车费，用时含绕行与等待。无实时空闲信息。')}</section>`};
  const links={charge:'打开补能页',range:'添加实测',cost:'打开账本',stations:'完整站点对比',health:'查看记录'};
  function leaf(id,index) {
    const choices=Object.entries(titles).map(([key,title])=>'<option value="'+key+'"'+(id===key?' selected':'')+'>'+title+'</option>').join('');
    return `<div class="leaf" data-b-id="${id}">
      <div class="row"><select aria-label="面板 ${index+1}" data-b-slot="${index}">${choices}</select>
      ${index===0?'<button type="button" class="btn alt" style="flex:none" data-b-swap>⇄ 交换</button>':''}</div>
      ${render[id](db())}
      ${links[id]?'<button type="button" class="btn alt full" data-go="'+id+'">'+links[id]+'</button>':''}
    </div>`;
  }
  window.boardPage = () => '<div class="stack duo" data-b-root>'+slots.map(leaf).join('')+'</div>';

  window.refreshBoardReadings = () => {
    const root=document.querySelector('[data-b-root]');
    if (!root) return;
    const carPanel=root.querySelector('[data-b-id="home"] section');
    if (carPanel) carPanel.outerHTML=car(db());
    const rangePanel=root.querySelector('[data-b-id="range"] section');
    if (rangePanel) rangePanel.outerHTML=ranges(db());
    const distance=root.querySelector('[data-b-km]');
    if (distance) distance.dispatchEvent(new Event('input',{bubbles:true}));
  };

  // Move the actual input nodes on swap so a partially typed distance survives.
  function switchViews(root,index,next) {
    if (!known(next)||slots[index]===next) return;
    const leaves=[...root.querySelectorAll('[data-b-id]')];
    if (slots[1-index]===next) {
      slots.reverse();
      const first=leaves[0],second=leaves[1];
      second.firstElementChild.append(first.querySelector('[data-b-swap]'));
      root.insertBefore(second,first);
      [second,first].forEach((node,i)=>{
        const select=node.querySelector('[data-b-slot]');
        select.dataset.bSlot=String(i);
        select.setAttribute('aria-label','面板 '+(i+1));
        select.value=slots[i];
      });
    } else {
      slots[index]=next;
      leaves[index].outerHTML=leaf(next,index);
    }
    try { localStorage.setItem(key,JSON.stringify(slots)); }
    catch { window.toast('面板已切换，仅本次页面生效。'); }
  }
  document.addEventListener('click',e=>{
    const b=e.target.closest('[data-b-swap]');
    if (b) switchViews(b.closest('[data-b-root]'),0,slots[1]);
  });
  document.addEventListener('change',e=>{
    const target=e.target;
    if (!target.matches('[data-b-slot]')) return;
    switchViews(target.closest('[data-b-root]'),Number(target.dataset.bSlot),target.value);
  });
  document.addEventListener('input',e=>{
    const node=e.target.closest('[data-b-id]');
    if (!node) return;
    const get=selector=>node.querySelector(selector);
    if (node.dataset.bId==='charge') {
      get('[data-b-plan]').innerHTML=plan(db(),get('[data-b-km]').valueAsNumber,get('[data-b-round]').value==='both',get('[data-b-scene]').value);
    } else if (node.dataset.bId==='stations') get('[data-b-chargers]').innerHTML=compare(db(),get('[data-b-energy]').valueAsNumber);
  });
})();
