(() => {
  'use strict';
  const dimensions = {
    scene: ['城市', '高速', '混合'],
    climate: ['温和', '寒冷', '炎热'],
    speed: ['≤40', '41–80', '81–100', '101–120']
  };
  let scene = '全部', by = 'scene';
  const n = (x, digits = 1) => Number(x.toFixed(digits)).toString();
  const inRange = (x, low, high) => Number.isFinite(x) && x >= low && x <= high;
  const invalid = ({start, end, km, uninterrupted}) => {
    if (!uninterrupted) return '请先确认全程没有补电。';
    if (!inRange(start, 0, 100) || !inRange(end, 0, 100)) return '起止电量须在 0–100% 之间。';
    const drop = start - end;
    if (drop < 10 - 1e-8) return '结束电量应比起始电量低至少 10 个百分点。';
    if (!Number.isFinite(km) || km < 20) return '请记录至少 20 km 的连续行程。';
    if (!inRange(km / drop, 0.5, 15)) return '里程与降幅不符，请核对是否误填了累计总里程。';
    return '';
  };
  const samples = state => (Array.isArray(state.samples) ? state.samples : [])
    .filter(s => s && s.uninterrupted === true && !invalid(s));
  function aggregate(rows) {
    const km = rows.reduce((sum, s) => sum + s.km, 0);
    const drop = rows.reduce((sum, s) => sum + (s.start - s.end), 0);
    return {rate: drop ? km / drop : 0, count: rows.length, km};
  }
  function costs(s) {
    const {distance, total, dynamic} = s.trip || {};
    const overall = Number.isFinite(distance) && distance > 0 && Number.isFinite(total) ? total * 100 / distance : null;
    return [['手填', s.manualEc], ['综合', overall], ['动态', dynamic]].filter(([, value]) => inRange(value, 5, 150));
  }
  window.forecast = (state, selected = '全部') => {
    const all = samples(state);
    if (all.length) {
      const same = selected === '全部' ? all : all.filter(s => s.scene === selected);
      return same.length
        ? {...aggregate(same), basis: selected === '全部' ? '全部实测' : selected + '实测'}
        : {...aggregate(all), basis: '该场景暂无记录，采用全部实测'};
    }
    const [cost] = costs(state);
    const capacity = window.batteryKWh;
    return {rate: cost && capacity ? capacity / cost[1] : 0, count: 0, km: 0, referenceCost: cost?.[1],
      basis: cost && capacity ? '按 ' + capacity + ' kWh · ' + cost[0] + '电耗 ' + n(cost[1], 2) + ' 度/百公里' : '等待实测或参考电耗'};
  };

  const remaining = s => inRange(s.soc, 0, 100) && inRange(s.reserve, 0, 100)
    ? Math.max(0, s.soc - s.reserve) : null;
  const distanceLabel = (s, rate) => remaining(s) === null || !rate ? '—' : String(Math.floor(remaining(s) * rate + 1e-8));
  const options = (values, chosen) => values.map(v => '<option' + (v === chosen ? ' selected' : '') + '>' + v + '</option>').join('');
  const field = (title, key, value, tip, max = 100) => `<label>${title}
    <input name="${key}" type="number" inputmode="decimal" min="0" max="${max}" step="any"
      value="${Number.isFinite(value) ? value : ''}" placeholder="${tip}" autocomplete="off"></label>`;

  function summary(s) {
    const f = window.forecast(s, scene);
    const evidence = f.count ? `${f.count} 段 · ${n(f.km)} km · 每百分点 ${n(f.rate, 2)} km` : '';
    let hint = '气温、速度和可用容量都会影响实际里程。';
    if (remaining(s) === null) hint = window.automaticVehicle ? '暂无自动车况，请在座驾页检查同步状态。' : '填写当前电量和预留电量即可试算。';
    else if (!f.rate) hint = '填写百公里电耗、导入行程统计或保存一段实测。';
    else if (s.soc <= s.reserve) hint = '当前电量已达到或低于预留值。';
    else if (!f.count) hint = '按设置的电池容量折算，尚无个人实测。';
    else if (f.count < 3) hint = '样本较少，建议再记录相似路况。';
    return `<div class="r-km"><strong>${distanceLabel(s, f.rate)}</strong> km</div>
      <div>${window.esc(f.basis)}</div>${evidence ? '<div class="mini">' + evidence + '</div>' : ''}
      <div class="mini r-note">${hint}</div>`;
  }

  function comparison(s) {
    const rows = samples(s);
    const groups = dimensions[by].map(label => [label, aggregate(rows.filter(x => x[by] === label))]).filter(([, f]) => f.count);
    const max = Math.max(1, ...groups.map(([, f]) => f.rate));
    const lines = groups.map(([label, f]) => `<div>
      <div class="row"><b>${label}${by === 'speed' ? ' km/h' : ''}</b>
      <span class="mini muted">${f.count} 段 · ${n(f.km)} km</span><b>${n(f.rate, 2)} km</b></div>
      <meter min="0" max="${max}" value="${f.rate}" aria-label="${label}每百分点可行驶里程"></meter>
    </div>`).join('');
    const notes = (window.batteryKWh ? costs(s) : []).map(([name, cost]) => `<div class="row mini"><span>${name} · ${n(cost, 2)} 度/百公里</span><b>${distanceLabel(s, window.batteryKWh / cost)} km</b></div>`).join('');
    return `<h3>每下降 1 个百分点能跑多远</h3>
      <div class="r-switch">${[['scene','路况'],['climate','气温'],['speed','平均车速']].map(([key,title]) =>
        `<button type="button" data-r-by="${key}" aria-pressed="${by === key}">${title}</button>`).join('')}</div>
      ${lines}
      <p class="mini muted">${groups.length < 2 ? '至少记录两组不同条件，才方便比较。' : '各组按总里程除以电量总降幅计算。'} 未标记的区间不参与分组。</p>
      ${notes ? '<h3>按电池容量对照</h3>' + notes + '<p class="mini muted">按 ' + window.batteryKWh + ' kWh 和预留后的电量折算。综合电耗按行程总耗电量和总里程计算。</p>' : ''}`;
  }

  function history(s) {
    return samples(s).sort((a, b) => String(b.date).localeCompare(String(a.date))).map(x => {
      const tags = ['scene','climate','speed'].filter(k => dimensions[k].includes(x[k]))
        .map(k => x[k] + (k === 'speed' ? ' km/h' : '')).join(' · ');
      return `<div class="row r-record"><div><b>${n(x.km)} km</b>　${n(x.start)}% → ${n(x.end)}%
        <p class="mini muted">${window.esc(String(x.date))} · ${tags}</p></div>
        <button class="btn plain danger" type="button" data-r-remove="${window.esc(String(x.id))}">删除</button></div>`;
    }).join('');
  }
  const automaticSOC = () => '<div>车辆上报电量<p data-r-soc>'+(window.db.soc===null?'—':window.db.soc+'%')+'</p></div>';
  window.rangePage = () => {
    const s = window.db;
    const records = history(s);
    return `<div class="stack r-page">
      <style>
        .r-page .panel{background:#103f38;color:white;padding:18px;border-radius:20px}
        .r-page .r-scene{width:auto;min-width:88px;appearance:none;-webkit-appearance:none;color:white;background-color:#22564d;border:1px solid #ffffff38;padding:8px 28px 8px 10px;background-image:url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 14 10'%3E%3Cpath d='m2 2 5 5 5-5' stroke='white' stroke-width='2' fill='none'/%3E%3C/svg%3E");background-size:14px 10px}
        .r-page .r-km{margin:8px 0;font-size:20px;color:#c5f479}
        .r-page .r-km strong{font:700 48px/1.1 system-ui;font-variant-numeric:tabular-nums;letter-spacing:-1px}
        .r-page .r-note{margin-top:6px;color:#d8e6e0}
        .r-page .grid{grid-template-columns:repeat(2,minmax(0,1fr));gap:12px}
        .r-page label{display:grid;gap:6px;min-width:0}
        .r-page input,.r-page select{font-size:16px;min-width:0;box-sizing:border-box}
        .r-page input[type=date]{width:100%;max-width:100%;-webkit-appearance:none}
        .r-page form,.r-page [data-r-comparison]{display:grid;gap:13px;grid-template-columns:minmax(0,1fr)}
        .r-page .r-check{display:flex;align-items:center;gap:10px;min-height:38px}
        .r-page .r-check input{width:20px;height:20px;min-height:0;accent-color:#103f38}
        .r-page .r-switch{display:flex;padding:4px;background:#edf1ee;border-radius:12px}
        .r-page .r-switch button{flex:1;min-height:38px;padding:6px 2px;background:transparent;color:#103f38;border:0;font-size:14px}
        .r-page .r-switch [aria-pressed=true]{border-radius:9px;background:#103f38;color:white}
        .r-page meter{display:block;width:100%;height:10px;margin-top:6px;accent-color:#347460}
        .r-page meter::-webkit-meter-optimum-value{background:#347460}
        .r-page .r-record{padding:12px 0;border-bottom:1px solid #e3ebe7}
        .r-page .r-record button{width:auto;flex-shrink:0}
      </style>
      <section class="panel">
        <div class="row"><h3>扣除预留后预计可行驶</h3>
          <select class="r-scene" data-r-scene aria-label="试算路况">${options(['全部', ...dimensions.scene], scene)}</select></div>
        <div data-r-output>${summary(s)}</div>
      </section>
      <form class="card" data-r-form="settings" novalidate>
        <div class="grid">
          ${window.automaticVehicle ? automaticSOC() : field('当前电量 %','soc',s.soc,'请输入')}
          ${field('预留电量 %','reserve',s.reserve,'请输入')}
        </div>
        ${field('参考电耗 · 度/百公里','manualEc',s.manualEc,'可选，留空采用行程数据',150)}
        <p class="mini muted">有实测时优先使用实测。否则依次使用手填、综合或动态电耗。请以车端电量和路况为准。</p>
        <button type="submit" class="btn alt">保存试算设置</button>
      </form>
      <form class="card" data-r-form="sample" novalidate>
        <h2>记录一段实测</h2>
        <p class="mini muted">同一辆车连续行驶至少 20 km，电量至少下降 10 个百分点。不要重复记录同一段里程。</p>
        <div class="grid">
          ${field('起始电量 %','start',null,'出发时')}
          ${field('结束电量 %','end',null,'到达时')}
          ${field('本段里程 km','km',null,'两次里程之差',1500)}
          <label>路况<select name="scene"><option value="">请选择</option>${options(dimensions.scene)}</select></label>
          <label>气温<select name="climate">${options(['未记录', ...dimensions.climate])}</select></label>
          <label>平均车速 km/h<select name="speed">${options(['未记录', ...dimensions.speed])}</select></label>
        </div>
        <label>结束日期<input type="date" name="date" value="${window.day()}" max="${window.day()}"></label>
        <label class="r-check"><input type="checkbox" name="uninterrupted">确认区间内没有补电</label>
        <button class="btn" type="submit">保存实测</button>
      </form>
      <section class="card" data-r-comparison>${comparison(s)}</section>
      ${records ? '<section class="card"><h2>实测记录</h2>' + records + '</section>' : ''}
    </div>`;
  };

  function settings(form) {
    const read = name => {
      const input = form.elements.namedItem(name);
      if (input.validity.badInput) return NaN;
      return input.value === '' ? null : input.valueAsNumber;
    };
    return {soc: window.automaticVehicle ? window.db.soc : read('soc'), reserve: read('reserve'), manualEc: read('manualEc')};
  }

  function preview(page) {
    const state = {...window.db, ...settings(page.querySelector('[data-r-form="settings"]'))};
    page.querySelector('[data-r-output]').innerHTML = summary(state);
    page.querySelector('[data-r-comparison]').innerHTML = comparison(state);
  }

  window.refreshRangeReading = previousReserve => {
    const page = document.querySelector('.r-page');
    const old = page.querySelector('[name="soc"]')?.closest('label');
    if (old) old.outerHTML = automaticSOC();
    const field = page.querySelector('[name="reserve"]');
    if (field.valueAsNumber === previousReserve && field !== document.activeElement) field.value = window.db.reserve;
    page.querySelector('[data-r-soc]').textContent = window.db.soc === null ? '—' : window.db.soc+'%';
    preview(page);
  };

  document.addEventListener('input', e => {
    if (e.target.closest('[data-r-form="settings"]')) preview(e.target.closest('.r-page'));
  });
  document.addEventListener('change', e => {
    if (!e.target.matches('[data-r-scene]')) return;
    scene = e.target.value;
    preview(e.target.closest('.r-page'));
  });
  document.addEventListener('click', e => {
    const filter = e.target.closest('[data-r-by]');
    if (filter) {
      by = filter.dataset.rBy;
      preview(filter.closest('.r-page'));
      return;
    }
    const remove = e.target.closest('[data-r-remove]');
    if (!remove || !window.confirm('删除这段实测并重新计算续航？')) return;
    const i = window.db.samples.findIndex(x => String(x.id) === remove.dataset.rRemove);
    if (i < 0) return;
    window.db.samples.splice(i, 1);
    window.commit('已删除实测');
  });
  document.addEventListener('submit', e => {
    const form = e.target;
    if (!form.matches('[data-r-form]')) return;
    e.preventDefault();
    const s = window.db;
    if (form.dataset.rForm === 'settings') {
      const values = settings(form);
      if (values.soc !== null && !inRange(values.soc, 0, 100)) return window.toast('当前电量应在 0–100% 之间。');
      if (!inRange(values.reserve, 0, 100)) return window.toast('请填写 0–100% 的预留电量。');
      if (values.manualEc !== null && !inRange(values.manualEc, 5, 150)) return window.toast('请填写 5–150 度/百公里，或留空。');
      if (values.soc===null && s.soc!==null) return window.toast('请填写电量。清空读数请前往本机数据。');
      if (s.soc !== values.soc) {
        s.updatedAt = values.soc === null ? null : new Date().toISOString();
        s.reported = null;
        s.range = null;
        s.odometer = null;
        if(s.plan){s.plan.plug='unknown';s.plan.plugAt=null}
      }
      Object.assign(s, values);
      window.commit('已保存试算设置','settings');
      return;
    }
    const input = name => form.elements.namedItem(name);
    const {value: date} = input('date');
    const {value: road} = input('scene');
    const record = {
      date, start: input('start').valueAsNumber, end: input('end').valueAsNumber, km: input('km').valueAsNumber,
      scene: road, speed: input('speed').value, climate: input('climate').value, uninterrupted: input('uninterrupted').checked
    };
    const message = invalid(record);
    if (message) return window.toast(message);
    if (!dimensions.scene.includes(road)) return window.toast('请选择这段行程的路况。');
    if (!/^\d{4}-\d\d-\d\d$/.test(date) || !Number.isFinite(input('date').valueAsNumber) || date > window.day()) {
      return window.toast('请填写不晚于今天的结束日期。');
    }
    if (s.samples.some(x => ['date','start','end','km'].every(k => x[k] === record[k]))) {
      return window.toast('这段实测已经保存。');
    }
    record.id = 'r-' + Date.now().toString(36) + '-' + s.samples.length;
    s.samples.unshift(record);
    scene = '全部';
    window.commit('已保存，续航已按实测更新');
  });
})();
