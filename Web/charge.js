(() => {
  'use strict';
  const scenes = ['全部', '城市', '高速', '混合'];
  const plugs = { unknown: '未知', out: '未插枪', in: '已插枪' };
  const fmt = n => String(+n.toFixed(1));
  const stamp = iso => iso && Number.isFinite(Date.parse(iso))
    ? new Date(iso).toLocaleString('zh-CN', { month:'numeric', day:'numeric', hour:'2-digit', minute:'2-digit', hour12:false })
    : '时间未记录';
  const pct = x => Number.isFinite(x) && x >= 0 && x <= 100;
  const action = (key, label) => `<button type="button" class="btn alt" data-q-go="${key}">${label}</button>`;

  function result(plan) {
    const { soc, reserve, updatedAt } = window.db;
    const charge = pct(soc) ? `上次记录 ${fmt(soc)}% · ${stamp(updatedAt)}` : '尚无电量记录';
    const note = `<div class="q-sub">${charge} · 非实时</div>`;
    if (!Number.isFinite(plan.km) || plan.km <= 0) {
      return note + '<h3>填写单程距离，估算是否需要补电</h3>' + action('stations','比较充电站');
    }
    const distance = plan.km * (plan.round ? 2 : 1);
    const { rate, basis } = window.forecast(window.db, plan.scene);
    const title = `<div class="row"><h3>${plan.round ? '往返' : '单程'} ${fmt(distance)} km</h3><span>${plan.scene}工况</span></div>`;
    if (!(rate > 0 && Number.isFinite(rate))) {
      return title + note + '<p>请先补充行程记录或百公里电耗。</p>' + action('range','查看续航');
    }
    if (!pct(reserve)) return title + note + action('home','设置预留电量');
    const usage = distance / rate;
    const target = Math.ceil(usage + reserve - 1e-9);
    const intro = title + note + `<div class="q-sub">预计用电 ${fmt(usage)} 个百分点 · 预留 ${fmt(reserve)}%</div>`;
    const basisText = `<div class="q-sub">${window.esc(basis || '按当前续航估算')} · 每 1% 约 ${+rate.toFixed(2)} km</div>`;
    if (target > 100) {
      return intro + '<h2>请安排途中补电</h2>' +
        `<p>行程用电加预留约 ${target}%，超过满电容量。满电出发并留足余量，预计可行驶 ${Math.floor((100-reserve)*rate+1e-8)} km。</p>` +
        basisText + action('stations','比较充电站');
    }
    if (!pct(soc)) {
      return intro + `<h2>建议出发电量 ≥ ${target}%</h2>` + basisText + action('home',window.automaticVehicle?'查看车况':'记录电量');
    }
    const arrival = soc - usage;
    const extra = Math.max(0, target - soc);
    const message = extra > 0
      ? `建议充至 ${target}%，还需补 ${fmt(extra)} 个百分点。`
      : `按上次记录，预计能保留 ${fmt(reserve)}% 余量。`;
    const elapsed=Date.now()-Date.parse(plan.plugAt);
    const plugText = !(elapsed>=0 && elapsed<=15*60000) ? '请重新核对电量和插枪状态。' : plan.plug === 'in' ? '此前选择了已插枪，请确认实际充电状态。'
      : plan.plug === 'out' ? '若仍未插枪，请预留补电时间。' : '请在出发前确认车况。';
    return intro + (arrival < -1e-9
      ? '<h2>按记录电量，预计无法全程到达</h2>'
      : `<div>不补电，到达约 <strong class="q-number">${fmt(Math.max(0,arrival))}%</strong></div>`) +
      `<div>${message}</div>` + (extra ? `<div class="q-sub">${plugText}</div>` : '') + basisText +
      `<div class="grid">${action('home',window.automaticVehicle?'查看车况':'更新电量')}${action('stations','比较充电站')}</div>`;
  }

  window.chargePage = () => {
    const p = window.db.plan || {};
    const plan = { plugAt:p.plugAt, km: Number(p.km), round:p.round === true, scene:scenes.includes(p.scene) ? p.scene : '全部',
      plug: Object.hasOwn(plugs,p.plug) ? p.plug : 'unknown' };
    const options = (entries, selected) => entries.map(([value,label]) =>
      `<option value="${value}"${value === selected ? ' selected' : ''}>${label}</option>`).join('');
    return `<style>
      .q-page label{display:grid;gap:6px;min-width:0}.q-page select,.q-page input{box-sizing:border-box;width:100%;min-width:0;font-size:16px}
      .q-page .grid{grid-template-columns:repeat(2,minmax(0,1fr))}
      .q-page [data-q-result]{display:grid;gap:11px;line-height:1.5;font-variant-numeric:tabular-nums}
      .q-page .q-number{font-size:34px;font-weight:700;line-height:1.2;color:#c5f479}
      .q-page .q-sub{font-size:13px;color:#daede5}
      .q-page [data-q-result] .btn{width:100%;padding-inline:6px;background:#c5f479;color:#103f38}
      .q-page input[type=datetime-local]{display:block;max-width:100%;min-height:46px;-webkit-appearance:none}
    </style>
    <div class="stack q-page" data-q-page>
      <form class="card stack" data-q-plan>
        <h2>下次行程</h2>
        <div class="grid">
          <label>单程距离（km）<input data-q-km max="100000" type="number" inputmode="decimal" required min="0.1" step="0.1" placeholder="输入公里数" value="${plan.km > 0 && Number.isFinite(plan.km) ? plan.km : ''}"></label>
          <label>行程方式<select data-q-round>${options([['one','单程'],['both','往返']],plan.round?'both':'one')}</select></label>
          <label>参考工况<select data-q-scene>${options(scenes.map(s=>[s,s]),plan.scene)}</select></label>
          <label>手动确认插枪<select data-q-plug>${options(Object.entries(plugs),plan.plug)}</select></label>
        </div>
        <p class="muted mini" data-q-note>${plan.plug==='unknown' ? '不会自动检测插枪状态。' : '上次确认插枪状态 · '+stamp(p.plugAt)+'，不代表正在充电。'}</p>
        <button class="btn" type="submit">保存计划</button>
      </form>
      <section class="panel" data-q-result aria-live="polite">${result(plan)}</section>
      <section class="card stack">
        <h2>充电提醒</h2>
        <label>检查时间（本地）<input type="datetime-local" data-q-when required min="${window.day()}T00:00"></label>
        <button class="btn alt" type="button" data-q-ics>${window.webkit?.messageHandlers?.scheduleReminder?'设置本机提醒':'生成日历提醒'}</button>
        <button type="button" class="btn plain" data-cancel-local="充电">取消待发的充电提醒</button>
        <p class="mini muted">${window.webkit?.messageHandlers?.scheduleReminder?'经系统授权后仅安排通用本机提醒，不会自动查车。':'手动导入日历并核对提醒。若无法导入，请在 iPhone 日历中新建带提醒的日程。仅包含通用提醒和时间，不查车况。'}</p>
      </section>
    </div>`;
  };

  function read(form) {
    const field = key => form.querySelector(`[data-q-${key}]`).value;
    const plug = field('plug');
    return { km:Number(field('km')), round:field('round')==='both', scene:field('scene'), plug,
      plugAt:plug==='unknown' ? null : form.dataset.qChecked || window.db.plan?.plugAt || null };
  }
  document.addEventListener('input', e => {
    const form = e.target.closest('[data-q-plan]');
    if (!form) return;
    if (e.target.matches('[data-q-plug]')) {
      form.dataset.qChecked = new Date().toISOString();
      form.querySelector('[data-q-note]').textContent = '手动选择仅作参考，插枪不代表正在充电。';
    }
    form.closest('[data-q-page]').querySelector('[data-q-result]').innerHTML = result(read(form));
  });
  document.addEventListener('submit', e => {
    if (!e.target.matches('[data-q-plan]')) return;
    e.preventDefault();
    if (!e.target.reportValidity()) return;
    window.db.plan = { ...window.db.plan, ...read(e.target) };
    window.commit('补能计划已保存');
  });

  window.saveCalendarReminder = async (time, kind='充电') => {
    if (!Number.isFinite(time) || time <= Date.now()) return window.toast('请选择未来的时间');
    const parking = kind === '停车';
    const native=window.webkit?.messageHandlers?.scheduleReminder;
    if(native){native.postMessage({time,kind});return}
    const utc = ms => new Date(ms).toISOString().replace(/[-:]/g,'').replace(/\.\d{3}/,'');
    const uid = Array.from(crypto.getRandomValues(new Uint8Array(16)), n=>n.toString(16).padStart(2,'0')).join('');
    const ics = ['BEGIN:VCALENDAR','VERSION:2.0','PRODID:-//Car Reminder//ZH','BEGIN:VEVENT',
      'UID:'+uid+'@local.invalid','DTSTAMP:'+utc(Date.now()),'DTSTART:'+utc(time),'DTEND:'+utc(time+600000),
      parking?'SUMMARY:停车即将计费':'SUMMARY:检查车辆电量','BEGIN:VALARM','ACTION:DISPLAY','TRIGGER:PT0M',
      parking?'DESCRIPTION:请留意下一计费时段':'DESCRIPTION:请确认是否需要充电',
      'END:VALARM','END:VEVENT','END:VCALENDAR',''].join('\r\n');
    const file = new File([ics], parking?'停车提醒.ics':'充电提醒.ics', {type:'text/calendar;charset=utf-8'});
    if (navigator.share && navigator.canShare?.({files:[file]})) {
      try { await navigator.share({files:[file]}); return; }
      catch (err) { if (err.name==='AbortError') return; }
    }
    const link = document.createElement('a');
    link.href = URL.createObjectURL(file);
    link.download = file.name;
    document.body.append(link);
    link.click();
    link.remove();
    setTimeout(()=>URL.revokeObjectURL(link.href),60000);
  };
  document.addEventListener('click', e => {
    const btn = e.target.closest('[data-q-go],[data-q-ics]');
    if (!btn) return;
    if (btn.dataset.qGo) return window.go(btn.dataset.qGo);
    const input = btn.closest('[data-q-page]').querySelector('[data-q-when]');
    if (input.reportValidity()) window.saveCalendarReminder(new Date(input.value).getTime()).catch(()=>window.toast('生成失败，请用 Safari 重试'));
  });
})();
