(() => {
  'use strict';
  const labels = {money:'最省钱', time:'最快', score:'综合'};
  const n = (v, d=1) => String(+v.toFixed(d));
  const yuan = x => '¥'+x.toFixed(2);
  const ok = (num, max, min=0) => Number.isFinite(num) && num>=min && num<=max;
  const safe = s => window.esc(String(s));
  const stations = () => window.db.stations || [];
  const alias = s => s !== '__proto__' && typeof s === 'string' && /^[\p{L}0-9 _-]{1,12}$/u.test(s) && s.trim() && !/[0-9]{5}|[路街道][0-9]/.test(s);
  let kwh = '', order = 'money', hourly = '', fromPlan = false;

  function number(raw, max, min=0, digits=2) {
    const s = String(raw??'').trim();
    if (!new RegExp('^[0-9]{1,6}(?:\\.[0-9]{1,'+digits+'})?$').test(s)) return null;
    const value = Number(s);
    return ok(value,max,min) ? value : null;
  }

  function history(name) {
    if (!alias(name)) return null;
    const samples = window.db.bills.filter(b=>b && b.station===name && ['家充','公充'].includes(b.kind) &&
        ok(b.energy,1000,0.001) && ok(b.minutes,10080,0.01) && 60*b.energy/b.minutes<=3000);
    if (!samples.length) return null;
    const power = 60*samples.reduce((s,b)=>s+b.energy,0)/samples.reduce((s,b)=>s+b.minutes,0);
    return {power,count:samples.length};
  }

  function planEnergy(){
    const {plan:p, soc, reserve} = window.db;
    if (!ok(p?.km,100000,0.01) || !ok(soc,100) || !ok(reserve,100) || !window.forecast) return null;
    const {rate} = window.forecast(window.db,p.scene);
    if (!Number.isFinite(rate) || rate<=0) return null;
    const target = Math.ceil(p.km*(p.round===true ? 2:1)/rate+reserve-1e-9);
    if (!window.batteryKWh || target>100 || target<=soc) return null;
    return Math.ceil((target-soc)*window.batteryKWh/10-1e-9)/10;
  }

  function comparison() {
    const energy = number(kwh,1000,0.001,3);
    const value = number(hourly,10000);
    const ready = energy!==null && (order!=='score' || value!==null);
    const evaluated = stations().map((s,index)=>{
      const historyData = history(s.name);
      const power = historyData?.power ?? s.power;
      const complete = alias(s.name) && ok(power,3000,0.001) && ok(s.price,100) &&
            ok(s.parking,99999) && ok(s.detour,1440) && ok(s.wait,1440);
      const row = {s,index,power,count:historyData?.count,complete};
      if (!complete || !ready) return row;
      row.charging = energy*60/power;
      row.time = row.charging+s.detour+s.wait;
      row.money = (Math.round(Math.round(energy*1000)*Math.round(s.price*100000)/1000000)+Math.round(s.parking*100))/100;
      row.score = row.money+row.time*(value??0)/60;
      return row;
    });
    if (!evaluated.length) return '<section class="card"><h3>先记下常去的站</h3><p class="mini muted">有两个资料完整的站点后可比较。填入相同的充电量，再看费用与用时差别。</p></section>';
    const ranked = evaluated.filter(r=>r.complete && ready).sort((a,b)=>a[order]-b[order]);
    const unranked = evaluated.filter(r=>!r.complete || !ready);
    const result = r => order==='time'?n(r.time)+' 分钟':yuan(r[order]);
    const note = !ready ? (energy===null?'输入要充入的电量后计算。':'填写每小时时间价值后，才会计算综合成本。')
      : ranked.length<2 ? '资料完整的站点不足两个，暂不推荐。' : '按'+labels[order]+'排序 · 共 '+ranked.length+' 站';
    const tied = ranked.length>1 && result(ranked[0])===result(ranked[1]);
    return '<p class="mini muted" aria-live="polite">'+note+'</p>'+ranked.concat(unranked).map(row=>{
      const {s,index,power,count,complete} = row;
      const computed = ready && complete;
      const top = computed && ranked.length>1 && result(row)===result(ranked[0]);
      const title = order==='score'?'综合成本最低':order==='time'?'预计最快':'预计最省钱';
      return `<section class="card stack">
          <div class="row"><h3>${safe(s.name)}</h3>${top?'<span class="pill">'+(tied?'并列 · ':'')+title+'</span>':''}</div>
          ${computed?`<div class="grid">
             <div><div class="muted mini">预计支付</div><h2>${yuan(row.money)}</h2></div>
             <div><div class="muted mini">预计总用时</div><h2>${n(row.time)} 分钟</h2></div>
          </div>
          <div class="soft mini">${order==='score'?'<strong>综合成本 '+yuan(row.score)+'</strong> · 时间折价 '+yuan(row.score-row.money)+'<br>':''}充电 ${n(row.charging)} 分钟 ＋ 绕行 ${s.detour} 分钟 ＋ 等待 ${s.wait} 分钟</div>`:''}
          ${complete?`<p class="mini muted">每度 ${n(s.price,5)} 元 · 停车 ${yuan(s.parking)}${computed?'':' · 绕行 '+s.detour+' 分钟 · 等待 '+s.wait+' 分钟'}<br>
           平均功率 ${n(power,2)} kW · ${count?'同名站 '+count+' 笔账单折算':'手动预计'}</p>`:
           '<p class="mini warn">费用、用时或功率不完整，未参与排序。请补充站点资料。</p>'}
          <div class="row"><button type="button" class="btn plain" data-z-edit="${index}">更新资料</button>
          <button type="button" class="btn plain danger" data-z-delete="${index}">删除站点</button></div>
        </section>`;
    }).join('');
  }

  function entry() {
    const input = (name,label,placeholder='') => '<label>'+label+'<input name="'+name+'" inputmode="decimal" placeholder="'+placeholder+'"></label>';
    return `<details class="card" data-z-editor ${stations().length?'':'open'}>
      <summary>新增或更新站点</summary>
      <form class="stack" data-z-add autocomplete="off">
        <label>站点别名<input name="alias" maxlength="12" placeholder="如 A 站，与账本一致" required></label>
        <p class="mini muted" data-z-source>仅用别名，勿填真实地址。免费或无需等待请填 0。</p>
        <div class="grid">
          ${input('price','含服务费 · 元/度')}${input('parking','停车费 · 元/次')}
          ${input('detour','往返绕行 · 分钟')}${input('wait','预计等待 · 分钟')}
        </div>
        ${input('power','预计实际平均功率 · kW','无同站实测时必填')}
        <div class="danger mini" data-z-error role="alert"></div>
        <button type="submit" class="btn">保存站点</button>
        <button type="button" class="btn plain" hidden data-z-cancel>取消修改</button>
      </form></details>`;
  }

  window.stationsPage = () => {
    const planned = planEnergy();
    if (fromPlan) kwh = planned ? String(planned) : '';
    return `<style>
     .z-root .card{overflow-wrap:anywhere}.z-root [hidden]{display:none!important}
     .z-root [data-z-error]:empty{display:none}.z-root .z-sort{display:flex;background:#eff3f1;border-radius:13px;padding:4px}
     .z-root .z-sort button{flex:1;border-radius:10px;min-height:38px;font-size:15px}
     .z-root .z-sort [aria-pressed=true]{background:#103f38;color:#fff}
    </style><div class="stack z-root" data-z-root>
      <div class="row"><button type="button" class="btn plain" data-z-back>‹ 返回补能</button><span class="mini muted">不提供实时空闲信息</span></div>
      <section class="card stack">
        <label>计划充入电量 · kWh<input data-z-kwh inputmode="decimal" placeholder="输入预计充入度数" value="${safe(kwh)}"></label>
        <button type="button" class="btn alt" data-z-plan ${planned?'':'hidden'}>${planned?'按已保存行程填入 '+planned+' kWh':''}</button>
        <p data-z-plan-note class="mini muted" ${planned?'':'hidden'}>根据记录电量与建议出发电量之差，按设置的 ${window.batteryKWh} kWh 折算，未计充电损耗。</p>
        <div class="z-sort">${Object.entries(labels).map(([key,text])=>'<button type="button" aria-pressed="'+(order===key)+'" data-z-order="'+key+'">'+text+'</button>').join('')}</div>
        <label data-z-hour-wrap ${order==='score'?'':'hidden'}>时间价值 · 元/小时<input data-z-hour inputmode="decimal" value="${safe(hourly)}" placeholder="填写你的时间成本"></label>
      </section>
      ${entry()}<div class="stack" data-z-results>${comparison()}</div>
      <details class="card"><summary>怎么算的</summary><div class="stack mini">
        <p>预计支付 = 电量 × 含服务费单价 ＋ 停车费。价格与等待时间以你记录的值为准。</p>
        <p>总用时 = 充入电量 ÷ 平均功率 × 60 ＋ 往返绕行分钟 ＋ 等待分钟。综合成本在预计支付上加计总用时对应的时间价值。</p>
        <p>优先用同名站历史账单的总充电量除以总充电时长，仅纳入电量与时长齐全的记录。没有记录时需填写预计平均功率，勿用桩的峰值。</p>
        <p>不含绕行电费、过路费、占位费及未填入的折扣。电池温度、电量区间及站点负载会影响实际功率。</p>
      </div></details>
    </div>`;
  };

  function update(root) {
    root.querySelector('[data-z-results]').innerHTML = comparison();
  }
  window.refreshStationPlan = () => {
    const root = document.querySelector('[data-z-root]'), planned = planEnergy();
    const button = root.querySelector('[data-z-plan]');
    button.hidden = root.querySelector('[data-z-plan-note]').hidden = !planned;
    button.textContent = planned ? '按已保存行程填入 '+planned+' kWh' : '';
    if (fromPlan) {
      root.querySelector('[data-z-kwh]').value = kwh = planned ? String(planned) : '';
      update(root);
    }
  };
  function showSource(form) {
    const h = history(form.elements.alias.value.trim());
    form.querySelector('[data-z-source]').textContent = h?'已匹配 '+h.count+' 笔同名站账单，优先使用 '+n(h.power,2)+' kW。':'仅用别名，勿填真实地址。免费或无需等待请填 0。';
  }
  document.addEventListener('input', e=>{
    const root = e.target.closest('[data-z-root]');
    if (!root) return;
    if (e.target.matches('[data-z-kwh]')) { kwh=e.target.value; fromPlan=false; }
    else if (e.target.matches('[data-z-hour]')) hourly=e.target.value;
    else if (e.target.name==='alias') return showSource(e.target.form);
    else return;
    update(root);
  });
  document.addEventListener('click', e=>{
    const root = e.target.closest('[data-z-root]'), el=e.target.closest('button');
    if (!root || !el) return;
    const data = el.dataset;
    if ('zBack' in data) return window.go('charge');
    if ('zCancel' in data) {
      el.form.reset();
      el.form.elements.alias.readOnly=false;
      el.form.querySelector('[data-z-error]').textContent='';
      showSource(el.form);
      el.hidden=true;
      root.querySelector('[data-z-editor]').open=false;
      return;
    }
    if ('zPlan' in data) {
      const energy = planEnergy();
      if (!energy) return;
      fromPlan = true;
      kwh = String(energy);
      root.querySelector('[data-z-kwh]').value=kwh;
      return update(root);
    }
    if (Object.hasOwn(labels,data.zOrder)) {
      order=data.zOrder;
      root.querySelectorAll('[data-z-order]').forEach(b=>b.setAttribute('aria-pressed',String(order===b.dataset.zOrder)));
      root.querySelector('[data-z-hour-wrap]').hidden=order!=='score';
      return update(root);
    }
    const index = Number(data.zDelete??data.zEdit);
    const station = stations()[index];
    if (!station) return;
    if ('zDelete' in data) {
      if (!confirm('删除站点“'+station.name+'”？账单仍保留。')) return;
      stations().splice(index,1);
      return window.commit('站点已删除');
    }
    const form = root.querySelector('[data-z-add]');
    form.elements.alias.value=station.name;
    form.elements.alias.readOnly=true;
    form.querySelector('[data-z-cancel]').hidden=false;
    form.querySelector('[data-z-error]').textContent='';
    for (const key of ['price','parking','detour','wait','power']) form.elements[key].value=station[key]??'';
    showSource(form);
    root.querySelector('[data-z-editor]').open=true;
    form.scrollIntoView({block:'center'});
  });
  document.addEventListener('submit', e=>{
    const form = e.target;
    if (!form.matches('[data-z-add]')) return;
    e.preventDefault();
    const raw=Object.fromEntries(new FormData(form));
    const fail=msg=>{form.querySelector('[data-z-error]').textContent=msg;};
    const name=raw.alias.trim();
    if (!alias(name)) return fail('别名限 12 字以内，请勿填写地址或联系方式。');
    const price=number(raw.price,100,0,5), parking=number(raw.parking,99999);
    const detour=number(raw.detour,1440), wait=number(raw.wait,1440);
    const power=number(raw.power,3000,0.01);
    if (price===null || parking===null) return fail('请填写非负单价和停车费，免费请填 0。');
    if (detour===null || wait===null) return fail('请填写绕行及等待时间，各为 0–1440 分钟。');
    if (!power && (raw.power.trim() || !history(name))) return fail('请填写预计平均功率，范围 0.01–3000 kW。');
    const old=stations().find(s=>s.name===name);
    if (old && !confirm('更新站点“'+name+'”的资料？')) return;
    const id=old?.id??Array.from(crypto.getRandomValues(new Uint8Array(16)),v=>v.toString(16).padStart(2,'0')).join('');
    const station={id,name,price,parking,detour,wait,power};
    window.db.stations=[station,...stations().filter(s=>s.name!==name)];
    window.commit('站点已保存');
  });
})();
