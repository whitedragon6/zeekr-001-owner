(() => {
  'use strict';
  const kinds = ['家充', '公充', '停车', '保险', '保养', '过路费', '其他'];
  const charging = b => b.kind === '家充' || b.kind === '公充';
  const valid = x => Number.isFinite(x) && x >= 0;
  const num = (v, d = 2) => valid(v) ? v.toLocaleString('zh-CN', {maximumFractionDigits:d}) : '—';
  const money = v => valid(v) ? '¥' + v.toLocaleString('zh-CN', {minimumFractionDigits:2, maximumFractionDigits:2}) : '—';
  const sum = rows => rows.length ? rows.reduce((n,b) => n + Math.round(b.amount*100), 0)/100 : null;
  const fmtKM = km => valid(km) ? num(km,3) + ' km' : '未填里程';
  const rate = b => valid(b.minutes) && b.minutes > 0 && valid(b.energy) && b.energy > 0 ? 60*b.energy/b.minutes : null;
  const escape = s => window.esc(String(s));
  const here = () => window.day().slice(0,7);
  const button = (action, label, style='plain') => '<button type="button" class="btn '+style+'" data-c-action="'+action+'">'+label+'</button>';
  let month = '', annual = false;

  const css = `<style>
    .c-root{font-variant-numeric:tabular-nums;overflow-wrap:anywhere}
    .c-root summary{list-style:none;cursor:pointer}.c-root summary::-webkit-details-marker{display:none}
    .c-root details>summary:after{content:'＋';font-weight:500;margin-left:6px}
    .c-root details[open]>summary:after{content:'−'}
    .c-root details[open]>summary{margin-bottom:14px}
    .c-root .c-head{display:flex;justify-content:space-between;align-items:center;gap:6px;flex-wrap:wrap}
    .c-root button{white-space:nowrap}.c-root .c-nav button{min-width:34px;padding:6px 10px;min-height:36px}
    .c-root .c-nav{display:flex;align-items:center;gap:5px}.c-root .c-nav button:disabled{opacity:.35}
    .c-root .c-stat{display:flex;gap:8px;flex-wrap:wrap;margin-top:14px;border-top:1px solid #ffffff38;padding-top:13px}
    .c-root .c-stat>div{flex:1;min-width:72px}.c-root .c-stat b{display:block;font-size:16px;margin-top:4px}
    .c-root .c-amount{font-size:clamp(28px,9vw,38px);letter-spacing:-1px;font-weight:700;line-height:1.25;margin:6px 0}
    .c-root .c-note{font-size:12px;line-height:1.55;opacity:.82}
    .c-root .c-edit{padding-top:14px;border-top:1px solid #e4eae5;margin-top:14px}
    .c-root .c-item{padding:12px 0;border-bottom:1px solid #e6ebe8;line-height:1.5}
    .c-root .c-item:last-child{border:none;padding-bottom:0}
    .c-root .c-item .btn{min-height:30px;padding:3px 0;font-size:13px;width:auto}
    .c-root .c-bar{height:5px;background:#eef2ef;border-radius:6px;margin:6px 0 12px;overflow:hidden}
    .c-root .c-bar i{display:block;height:100%;background:#367961;border-radius:6px}
    .c-root form [hidden]{display:none!important}.c-root form label{min-width:0}
    .c-root form input,.c-root form select{box-sizing:border-box;width:100%;min-width:0;max-width:100%;font-size:16px}
    .c-root form input[type=date]{display:block;appearance:none;min-height:43px}
    .c-root form .grid{grid-template-columns:repeat(2,minmax(0,1fr))}
    .c-root form .c-error{font-size:13px;color:#9e3b28}.c-root .c-error:empty{display:none}
    .c-root .c-chart{width:100%;display:block;margin-top:8px;background:#f6f8f5;border-radius:10px}
    .c-root .c-reuse{font-size:13px;padding:8px 5px;min-height:36px;white-space:normal}
  </style>`;

  function editor() {
    const date = month === here() ? window.day() : '';
    return `<details class="card"><summary class="row"><strong>记一笔</strong></summary>
      <form data-c-form="bill" class="stack" autocomplete="off">
        <div class="grid">
          <label>日期<input name="date" type="date" min="1900-01-01" max="${window.day()}" value="${date}" required></label>
          <label>类别<select name="kind">${kinds.map(k=>'<option>'+k+'</option>').join('')}</select></label>
        </div>
        <div class="grid" data-c-charge>
          <label>电量 · kWh<input name="energy" inputmode="decimal" placeholder="充入电量"></label>
          <label>计费方式<select name="mode"><option value="paid">实付金额</option><option value="price">按单价估算</option></select></label>
        </div>
        <label><span data-c-caption>实际支付 · 元</span><input name="amount" inputmode="decimal" required placeholder="0.00"></label>
        <details data-c-charge>
          <summary class="row">站点与充电曲线（选填）</summary>
          <div class="stack">
            <div class="grid">
              <label>站点别名<input name="station" maxlength="12" placeholder="如 A 站"></label>
              <label>时长 · 分钟<input name="minutes" inputmode="decimal" placeholder="实际充电时长"></label>
              <label>起始电量 · %<input name="start" inputmode="decimal"></label>
              <label>结束电量 · %<input name="end" inputmode="decimal"></label>
            </div>
            <p class="muted mini">仅写别名，勿填地址。重复使用同一别名并填写时长，便可比较平均功率。</p>
            <label>功率点 · 分钟与千瓦<input name="points" maxlength="600" placeholder="0:75, 3:120, 10:90"></label>
            <p class="muted mini">从开始充电起计时，按“分钟:功率”输入至少两点，用逗号隔开。</p>
          </div>
        </details>
        <div class="c-error" role="alert"></div><button class="btn" type="submit">保存账单</button>
      </form></details>`;
  }

  function mileage(km) {
    const d = window.db.trip?.distance;
    return `<details class="card"><summary class="row"><strong>当月里程</strong><span class="muted mini">${fmtKM(km)}</span></summary>
      <form class="stack" data-c-form="km" autocomplete="off">
        <label>${month} 行驶里程 · km<input name="km" inputmode="decimal" required value="${valid(km)?km:''}"></label>
        ${valid(d) && d > 0 ? button('reuse','填入行程里程 '+num(d,3)+' km','alt c-reuse') : ''}
        <p class="muted mini">请确认行程统计月份一致。每公里支出按该月已记支出除以行驶里程计算。</p>
        <div class="c-error" role="alert"></div><button type="submit" class="btn">保存里程</button>
        ${valid(km)?button('forget','删除本月里程','plain danger'):''}
      </form></details>`;
  }

  function curve(points) {
    if (!Array.isArray(points) || points.length<2 || points.length>50 ||
        !points.every(p=>Array.isArray(p) && valid(p[0]) && valid(p[1]))) return '';
    const max = Math.max(1,...points.map(p=>p[1])), last = Math.max(1,...points.map(p=>p[0]));
    const coords = points.map(([t,w])=>[38+t*232/last,92-w*78/max]);
    return `<details class="c-edit"><summary class="row mini">手录功率曲线 · 峰值 ${num(Math.max(...points.map(p=>p[1])))} kW</summary>
      <svg viewBox="0 0 286 115" class="c-chart" role="img" aria-label="横轴分钟，纵轴千瓦，仅展示手录点">
        <path d="M38 14V92H270" stroke="#a3b5ad" fill="none"/>
        <g font-size="10" fill="#386256"><text x="5" y="16">${num(max)}</text><text x="5" y="30">kW</text>
        <text x="35" y="106">0</text><text x="270" y="106" text-anchor="end">${num(last)} 分钟</text></g>
        <polyline points="${coords.map(p=>p.join(',')).join(' ')}" stroke="#287760" fill="none" stroke-width="2"/>
        ${coords.map(([x,y])=>'<circle cx="'+x+'" cy="'+y+'" r="3" fill="#103f38"/>').join('')}
      </svg><p class="muted mini">${points.map(([t,w])=>num(t)+' 分 '+num(w)+' kW').join(' · ')}</p></details>`;
  }

  function stationReport(rows) {
    const groups = new Map();
    for (const b of rows) {
      if (!b.station || !rate(b)) continue;
      if (!groups.has(b.station)) groups.set(b.station,[]);
      groups.get(b.station).push(b);
    }
    const pairs = [...groups].filter(([,items])=>items.length>1);
    if (!pairs.length) return '';
    return `<section class="card"><h3>同站充电对比</h3>
      <p class="muted mini">平均功率按充入电量和时长折算。不同电量区间、温度会影响结果。</p>
      ${pairs.map(([name,items])=>`<details class="c-edit"><summary class="row"><b>${escape(name)}</b>
        <span class="mini">${items.length} 次 · 均值 ${num(items.reduce((n,b)=>n+b.energy,0)*60/items.reduce((n,b)=>n+b.minutes,0),1)} kW</span></summary>
        ${items.map(b=>`<div class="c-head"><span>${b.date.slice(5)} · ${num(b.minutes)} 分钟 ${soc(b)}</span><b>${num(rate(b),1)} kW</b></div>
          <div class="c-bar"><i style="width:${rate(b)*100/Math.max(...items.map(rate))}%"></i></div>`).join('')}</details>`).join('')}
      </section>`;
  }
  const soc = b => valid(b.start) && valid(b.end) ? num(b.start)+'% → '+num(b.end)+'%' : '';

  function line(b) {
    const details = [b.date.slice(5), b.station?escape(b.station):'', valid(b.energy)?num(b.energy,3)+' kWh':'',
      valid(b.minutes)?num(b.minutes)+' 分钟':'',rate(b)?num(rate(b),1)+' kW':'',soc(b),
      b.estimated && valid(b.price)?num(b.price,5)+' 元/度':''].filter(Boolean);
    return `<div class="c-item"><div class="c-head"><b>${b.kind}${b.estimated?' · 估算':' · 实付'}</b><b>${money(b.amount)}</b></div>
      <div class="row"><span class="muted mini">${details.join(' · ')}</span>${button('remove-'+window.db.bills.indexOf(b),'删除','plain danger')}</div>
      ${curve(b.points)}</div>`;
  }

  window.costPage = () => {
    month ||= here();
    const prefix = annual ? month.slice(0,4) : month;
    const rows = window.db.bills.filter(b=>b && /^\d{4}-\d{2}-\d{2}$/.test(b.date) && b.date.startsWith(prefix+'-') &&
      kinds.includes(b.kind) && valid(b.amount)).sort((a,b)=>b.date.localeCompare(a.date));
    const byMonth = [...new Set(rows.map(b=>b.date.slice(0,7)))];
    const distances = byMonth.map(m=>window.db.months[m]);
    const km = annual ? (distances.length && distances.every(valid) ? distances.reduce((a,b)=>a+b,0) : null) : window.db.months[month];
    const fees = rows.filter(charging), total = sum(rows), est = rows.filter(b=>b.estimated);
    const stat = (title,value)=>'<div><span class="c-note">'+title+'</span><b>'+value+'</b></div>';
    const now = annual ? here().slice(0,4) : here();
    return css+`<div class="stack c-root">
      <div class="c-head"><div class="c-nav">
        <button class="btn alt" aria-label="上一期" data-c-action="prev">‹</button>
        <strong>${annual?prefix+' 年':prefix.replace('-',' 年 ')+' 月'}</strong>
        <button class="btn alt" aria-label="下一期" data-c-action="next" ${prefix>=now?'disabled':''}>›</button></div>
        <div class="c-nav">${prefix!==now?button('now',annual?'今年':'本月'):''}${button('period',annual?'看月报':'看年报','alt')}</div>
      </div>
      <section class="panel"><div class="row"><strong>已记支出</strong><span class="c-note">${rows.length} 笔${est.length?' · 含估算':''}</span></div>
        <div class="c-amount">${money(total)}</div>
        <div class="c-note">${est.length?'实付 '+money(sum(rows.filter(b=>!b.estimated)))+' · 估算 '+money(sum(est)):annual?'按已记账月份合计':'按记账日期统计实付'}</div>
        <div class="c-stat">${stat('充电费',money(sum(fees)))}${stat('其他费',money(sum(rows.filter(b=>!charging(b)))))}
          ${stat('元 / 公里',valid(total) && km>0?num(total/km,3):'—')}</div>
        ${annual?'<p class="c-note">已记账 '+byMonth.length+' 个月 · '+(valid(km)?fmtKM(km):'各记账月份都填里程后折算每公里支出')+'</p>':''}
      </section>
      ${annual?'':editor()+mileage(km)}
      ${!rows.length?'<section class="card"><h3>本期还没有账单</h3><p class="muted">'+(annual?'回到月报添加记录。':'可先记一笔家充、公充或停车费。')+'</p></section>':
      `<section class="card"><h3>费用构成</h3>${kinds.map(kind=>{
        const list = rows.filter(b=>b.kind===kind);
        if (!list.length) return '';
        const fee = sum(list), units = list.every(b=>valid(b.energy)) ? ' · '+num(list.reduce((n,b)=>n+b.energy,0),2)+' kWh':'';
        return '<div class="c-item row"><span>'+kind+' · '+list.length+' 笔'+units+'</span><b>'+money(fee)+'</b></div>';
      }).join('')}</section>
      ${annual?'<section class="card"><h3>各月支出</h3>'+byMonth.map(m=>'<div class="c-item row">'+button('month-'+m,m.slice(5)+' 月 · '+fmtKM(window.db.months[m]))+'<b>'+money(sum(rows.filter(b=>b.date.startsWith(m))))+'</b></div>').join('')+'</section>':''}
      ${stationReport(fees)}
      <section class="card"><h3>账单明细</h3>${rows.map(line).join('')}</section>`}
    </div>`;
  };

  function decimal(raw, label, max, places=2, min=0) {
    const s = String(raw ?? '').trim();
    const n = Number(s);
    if (!new RegExp('^[0-9]{1,8}(?:\\.[0-9]{1,'+places+'})?$').test(s) || n<min || n>max)
      throw new Error(label+'须为 '+min+' 至 '+max+'，最多 '+places+' 位小数。');
    return n;
  }
  function parseBill(data) {
    const {kind,date} = data;
    if (!kinds.includes(kind)) throw new Error('请重新选择类别。');
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || date<'1900-01-01' || date>window.day() ||
        !Number.isFinite(Date.parse(date)) || new Date(date).toISOString().slice(0,10)!==date)
      throw new Error('请填写有效的记账日期，不能晚于今天。');
    const id = Array.from(crypto.getRandomValues(new Uint8Array(16)), n=>n.toString(16).padStart(2,'0')).join('');
    const b = {id,date,kind,estimated:false};
    b.estimated = charging(b) && data.mode==='price';
    if (charging(b)) {
      b.energy = decimal(data.energy,'充入电量',1000,3,0.001);
      if (data.minutes) b.minutes = decimal(data.minutes,'时长',10080,2,0.01);
      if (data.start || data.end) {
        b.start = decimal(data.start,'起始电量',100);
        b.end = decimal(data.end,'结束电量',100);
        if (b.end<b.start) throw new Error('结束电量不能低于起始电量。');
      }
      const station = data.station.trim();
      if (station) {
        if (station==='__proto__' || !/^[\p{L}0-9 _-]{1,12}$/u.test(station) || /[0-9]{5}|[路街道][0-9]/.test(station))
          throw new Error('请用简短站点别名，例如 A 站，勿填写地址或联系方式。');
        b.station = station;
      }
      const raw = data.points.trim();
      if (raw) {
        const list = raw.split(/[,，]/);
        if (list.length<2 || list.length>50) throw new Error('请用逗号分隔 2–50 个功率点。');
        b.points = [];
        for (const point of list) {
          const pair = point.split(/[:：]/);
          if (pair.length!==2) throw new Error('请按“分钟:功率”填写。');
          const t = decimal(pair[0],'采样分钟',b.minutes ?? 10080);
          const p = decimal(pair[1],'功率',3000);
          if (t <= (b.points.at(-1)?.[0] ?? -1)) throw new Error('功率点的分钟数须逐个递增。');
          b.points.push([t,p]);
        }
      }
    }
    if (b.estimated) {
      b.price = decimal(data.amount,'每度单价',100,5);
      b.amount = Math.round(Math.round(b.energy*1000)*Math.round(b.price*100000)/1000000)/100;
    } else b.amount = decimal(data.amount,'实付金额',9999999);
    return b;
  }
  document.addEventListener('change', e=>{
    const form = e.target.closest('[data-c-form="bill"]');
    if (!form || !['kind','mode'].includes(e.target.name)) return;
    const charge = kinds.slice(0,2).includes(form.elements.kind.value);
    form.querySelectorAll('[data-c-charge]').forEach(el=>el.hidden=!charge);
    if (!charge) form.elements.mode.value='paid';
    form.querySelector('[data-c-caption]').textContent = form.elements.mode.value==='price'?'每度单价 · 元/kWh':'实际支付 · 元';
    form.elements.amount.value='';
    form.querySelector('.c-error').textContent='';
  });
  document.addEventListener('submit', e=>{
    const form = e.target.closest('[data-c-form]');
    if (!form) return;
    e.preventDefault();
    const data = Object.fromEntries(new FormData(form));
    try {
      if (form.dataset.cForm==='km') {
        window.db.months[month] = decimal(data.km,'里程',999999,3);
      } else {
        const row = parseBill(data);
        month = row.date.slice(0,7);
        window.db.bills.unshift(row);
      }
    } catch (err) {
      form.querySelector('.c-error').textContent = err.message;
      return;
    }
    window.commit(form.dataset.cForm==='km'?'里程已保存':'账单已保存');
  });
  document.addEventListener('click', e=>{
    const el = e.target.closest('[data-c-action]');
    if (!el) return;
    const action = el.dataset.cAction;
    if (action==='reuse') {
      const d = window.db.trip?.distance;
      if (valid(d) && d>0) el.closest('form').elements.km.value = d;
      return;
    }
    if (action==='forget') {
      if (!confirm('删除 '+month+' 里程？已记账单不受影响。')) return;
      delete window.db.months[month];
      return window.commit('里程已删除');
    }
    if (/^remove-\d+$/.test(action)) {
      const index = Number(action.slice(7));
      const b = window.db.bills[index];
      if (!b || !confirm('删除 '+b.date+' 的'+b.kind+'账单 '+money(b.amount)+'？')) return;
      window.db.bills.splice(index,1);
      return window.commit('账单已删除');
    }
    if (action==='period') annual=!annual;
    if (action==='now') month=here();
    if (/^month-\d{4}-\d{2}$/.test(action)) { month=action.slice(6); annual=false; }
    if (action==='prev' || action==='next') {
      const [y,m] = month.split('-').map(Number);
      const next = new Date(Date.UTC(y,m-1+(annual?12:1)*(action==='next'?1:-1),1)).toISOString().slice(0,7);
      if (next<'1900-01') return;
      month=next;
    }
    if (month>here()) month=here();
    window.go('cost');
  });
})();
