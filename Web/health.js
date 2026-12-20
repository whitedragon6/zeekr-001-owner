(() => {
  'use strict';
  const wheel = ['左前', '右前', '左后', '右后'];
  const fmt = (v, digits = 2) => String(Number(v.toFixed(digits)));
  const signed = v => (v > 0.0005 ? '+' : '') + fmt(v, 3);
  const dateOK = d => {
    if (typeof d !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(d) || d > window.day()) return false;
    const t = new Date(d + 'T00:00:00Z');
    return Number.isFinite(t.getTime()) && t.toISOString().slice(0, 10) === d;
  };
  const inside = (v, low, high) => Number.isFinite(v) && v >= low && v <= high;
  const valid = {
    parks: x => inside(x.start, 0, 100) && inside(x.end, 0, 100) && inside(x.hours, 0.01, 9999) && typeof x.sentry === 'boolean',
    tyres: x => Number.isInteger(x.temp) && inside(x.temp, -99, 99) && Array.isArray(x.kpa) && x.kpa.length === 4 &&
      x.kpa.every(p => inside(p, 0.001, 999.999))
  };
  const sorted = kind => (window.db[kind] || []).filter(x => x && dateOK(x.date) && valid[kind](x))
    .sort((a, b) => b.date.localeCompare(a.date));
  const drop = x => (x.start - x.end) / x.hours;
  const input = (name, label, placeholder) => `<label>${label}<input type="text" name="${name}" autocomplete="off"
    inputmode="${name === 'temp' ? 'text' : 'decimal'}" maxlength="8" placeholder="${placeholder}"></label>`;
  const dateInput = label => `<label>${label}<input name="date" type="date" value="${window.day()}" max="${window.day()}"></label>`;
  const confirm = label => `<label class="h-check"><input name="confirmed" type="checkbox">${label}</label>`;
  const fold = (title, content, open = false) => `<details${open ? ' open' : ''}><summary>${title}</summary>${content}</details>`;

  function history(kind, rows) {
    if (!rows.length) return '';
    const line = x => kind === 'parks'
      ? `${x.sentry ? '哨兵开启' : '哨兵关闭'} · ${x.hours} 小时 · ${x.start}% → ${x.end}%`
      : `${x.temp} °C · ${x.kpa.join(' / ')} kPa`;
    return fold(`历史记录（${rows.length}）`, rows.map(x =>
      `<div class="row h-line"><div><b>${x.date}</b><p class="mini muted">${line(x)}</p></div>
        <button type="button" class="btn plain danger" data-h-delete="${kind}" data-h-id="${window.esc(String(x.id))}">删除</button></div>`).join(''));
  }

  function parking() {
    const rows = sorted('parks');
    const latest = rows[0];
    const grouped = [true, false].map(flag => {
      const group = rows.filter(x => x.sentry === flag);
      const hours = group.reduce((sum, x) => sum + x.hours, 0);
      const loss = group.reduce((sum, x) => sum + (x.start - x.end), 0);
      return `<div class="soft"><b>哨兵${flag ? '开启' : '关闭'}</b>
        <p class="h-number">${hours ? fmt(loss / hours, 3) : '—'}</p>
        <p class="mini muted">${hours ? group.length + ' 段 · ' + fmt(hours) + ' 小时' : '暂无记录'}</p></div>`;
    }).join('');
    const both = rows.some(x => x.sentry) && rows.some(x => !x.sentry);
    const form = `<form class="stack" data-h-form="parks" novalidate>
      <div class="grid">${input('start','停车电量 %','停车前')}${input('end','结束电量 %','离开时')}
        ${input('hours','停放小时数','可填小数')}
        <label>全程哨兵状态<select name="sentry"><option value="">请选择</option><option value="on">开启</option><option value="off">关闭</option></select></label>
      </div>
      ${dateInput('结束日期')}${confirm('期间没有开车，也没有充电')}
      <button type="submit" class="btn">保存停车记录</button></form>`;
    return `<section class="card stack">
      <div class="row"><h2>停车掉电</h2><span class="pill">百分点 / 小时</span></div>
      ${latest ? `<div><p class="mini muted">${latest.date} · 哨兵${latest.sentry ? '开启' : '关闭'} · ${latest.hours} 小时</p>
        <p class="h-number">最近每小时${drop(latest) < 0 ? '回升' : '下降'} ${fmt(Math.abs(drop(latest)), 3)} 个百分点</p></div>`
        : '<p class="muted">记下两次电量和停车时长，比较哨兵开启和关闭时的掉电速度。</p>'}
      <div class="grid">${grouped}</div>
      <p class="mini muted">${both ? '两组仅供对照。' : '两种状态各有记录后才能比较。'}各组按累计降幅除以总时长，负值表示电量回升。温度和电量取整也会影响读数，差异不能直接归因于哨兵。</p>
      ${fold('添加停车记录', form, !latest)}${history('parks', rows)}
    </section>`;
  }

  function tyres() {
    const rows = sorted('tyres');
    const latest = rows[0];
    const base = latest && rows.slice(1).find(x => x.temp === latest.temp);
    let report = '<p class="muted">同次测量四轮冷胎胎压，记录当时气温，便于和相近条件下的数据对照。</p>';
    if (latest) {
      const changes = base && latest.kpa.map((p, i) => p - base.kpa[i]);
      const middle = changes && [...changes].sort((a, b) => a - b);
      const common = base ? (middle[1] + middle[2]) / 2 : 0;
      report = `<div><p class="mini muted">${latest.date} · 气温 ${latest.temp} °C</p>
        <table><thead><tr><th>位置</th><th>冷胎</th><th>变化</th><th>相对变化</th></tr></thead>
        <tbody>${wheel.map((label, i) => `<tr><th>${label}</th><td>${latest.kpa[i]}</td>
          <td>${base ? signed(changes[i]) : '—'}</td><td>${base ? signed(changes[i] - common) : '—'}</td></tr>`).join('')}</tbody></table></div>
        <p class="mini muted">${base ? `对比上一次同温记录（${base.date}）。相对变化已扣除四轮变化的中位数（${signed(common)} kPa），便于看出单轮差异。`
          : '缺少相同整数气温下的另一条冷胎记录，暂不计算变化。'}</p>`;
    }
    const form = `<form class="stack" data-h-form="tyres" novalidate>
      <div class="grid">${wheel.map((label, i) => input('p' + i, label + ' kPa', '填 kPa 数值')).join('')}</div>
      ${input('temp', '环境气温 °C（取整数）', '可填负数')}${dateInput('测量日期')}
      ${confirm('四轮均为同一次冷胎测量')}
      <button type="submit" class="btn">保存胎压记录</button></form>`;
    return `<section class="card stack">
      <div class="row"><h2>四轮胎压趋势</h2><span class="pill">kPa</span></div>
      ${report}
      <p class="mini muted">仅用于对比记录，无法判断漏气或安全状况。以原车警报和用户手册为准。</p>
      ${fold('添加冷胎记录', form, !latest)}${history('tyres', rows)}
    </section>`;
  }

  window.healthPage = () => `<div class="stack h-health">
    <style>
      .h-health .h-number{font-size:1.17rem;color:#103f38;font-weight:660;margin:3px 0}
      .h-health .h-check{display:flex;gap:10px;align-items:center;min-height:42px}
      .h-health .h-check input{width:20px;height:20px;min-height:0;accent-color:#103f38}
      .h-health .h-line{padding:10px 0;border-bottom:1px solid #e3ebe7}
      .h-health .h-line button{flex-shrink:0}
      .h-health details[open] summary{margin-bottom:10px}
      .h-health table{width:100%;border-collapse:collapse;font-size:.9rem;text-align:right}
      .h-health th:first-child{text-align:left}
      .h-health td,.h-health th{border-bottom:1px solid #e3ebe7;padding:8px 0}
    </style>
    ${parking()}${tyres()}
  </div>`;

  document.addEventListener('submit', e => {
    const form = e.target;
    if (!form.matches('[data-h-form]')) return;
    e.preventDefault();
    const kind = form.dataset.hForm;
    const field = name => form.elements.namedItem(name);
    const read = name => {
      const str = field(name).value.trim().replace(',', '.').replace('−','-');
      return /^-?\d{1,4}(?:\.\d{1,3})?$/.test(str) ? Number(str) : NaN;
    };
    const date = field('date').value;
    if (!dateOK(date)) return window.toast('请填写有效日期，不能晚于今天。');
    const park = kind === 'parks';
    const row = park
      ? {date, hours: read('hours'), start: read('start'), end: read('end'), sentry: {on:true,off:false}[field('sentry').value]}
      : {date, temp: read('temp'), kpa: wheel.map((_, i) => read('p' + i))};
    if (!valid[kind](row)) return window.toast(park
      ? '请核对 0–100% 电量、至少 0.01 小时的停放时间和哨兵状态。'
      : '请填写整数气温及四轮 kPa 数值，勿带单位。');
    if (!field('confirmed').checked) return window.toast(park ? '请确认期间没有开车或充电。' : '请确认四轮均为同次冷胎测量。');
    const rows = window.db[kind] ??= [];
    if (rows.some(x => Object.keys(row).every(key => JSON.stringify(row[key]) === JSON.stringify(x[key])))) {
      return window.toast('同一天的这组数值已保存。');
    }
    rows.unshift({...row, id: kind + '-' + Date.now().toString(36) + '-' + rows.length});
    window.commit(park ? '停车记录已保存' : '胎压记录已保存');
  });
  document.addEventListener('click', e => {
    const b = e.target.closest('[data-h-delete]');
    if (!b) return;
    const rows = window.db[b.dataset.hDelete];
    const index = rows.findIndex(x => String(x.id) === b.dataset.hId);
    if (index < 0 || !window.confirm('删除这条记录并重新计算？')) return;
    rows.splice(index, 1);
    window.commit('记录已删除');
  });
})();
