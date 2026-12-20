(() => {
  'use strict';
  const minute = 60000;
  const money = cents => '¥' + (cents / 100).toFixed(2);
  const clock = ms => new Date(ms).toLocaleString('zh-CN', {month:'numeric',day:'numeric',hour:'2-digit',minute:'2-digit',hour12:false});
  const duration = n => n < 60 ? n+' 分钟' : Math.floor(n/60)+' 小时 '+n%60+' 分钟';
  let timer;

  function live(p) {
    const now = Date.now(), elapsed = now - p.start;
    if (elapsed < 0) return '<p>开始时间晚于当前时间，请核对设备时钟。</p>';
    const freeEnd = p.start + p.free * minute;
    const cycles = now < freeEnd ? 0 : Math.floor((now-freeEnd)/(p.period*minute))+1;
    const fee = Math.round(p.fee * 100), cap = p.cap == null ? Infinity : Math.round(p.cap * 100);
    const total = Math.min(cycles * fee, cap);
    const next = freeEnd + cycles * p.period * minute;
    const left = (next-now)/minute;
    const lead = left > 5 ? 5 : left > 1 ? 1 : 0;
    const status = fee === 0 ? '仅计时' : total >= cap ? '已达本次封顶' : cycles ? '第 '+cycles+' 个计费周期' : '免费时段';
    return `<div class="row"><b>已停 ${duration(Math.floor(elapsed/minute))}</b><span class="pill">${status}</span></div>
      <div><small>预计费用</small><div class="big accent">${money(total)}</div></div>
      ${fee && total < cap ? `<div><h3>${cycles?'本周期':'免费时段'}还剩 ${left<1?'不足 1 分钟':duration(Math.floor(left))}</h3>
        <p class="muted mini">${clock(next)} 起预计增加 ${money(Math.min(fee,cap-total))}</p></div>
        ${lead ? `<button class="btn" type="button" data-pk-alert="${next-lead*minute}">提前 ${lead} 分钟提醒</button>
        <p class="muted mini">设置本地通知。结束停车后将取消未送达的停车提醒。</p>` :
        '<p>即将计费，当前已来不及设置提前提醒。</p>'}` : ''}`;
  }

  function refresh() {
    clearTimeout(timer);
    const zone = document.querySelector('[data-pk-live]'), p = window.db.parkClock;
    if (!zone || !p || document.hidden) return;
    zone.innerHTML = live(p);
    timer = setTimeout(refresh, minute - (Date.now()-p.start)%minute);
  }
  document.addEventListener('visibilitychange', refresh);
  window.parkingPage = () => {
    clearTimeout(timer);
    const p = window.db.parkClock;
    if (!p) return `<form class="stack" data-pk-start><section class="card stack">
      <h2>开始停车</h2>
      <label>入场时间 · 留空从现在开始<input type="datetime-local" name="start" style="min-width:0;max-width:100%;-webkit-appearance:none"></label>
      <label>楼层与车位（选填）<input name="note" maxlength="14" autocomplete="off" placeholder="如 B2 A区 018"></label>
      </section><section class="card stack"><h3>计费方式</h3>
      <div class="grid">
        <label>免费分钟<input name="free" type="number" min="0" max="10080" step="1" value="0" required inputmode="numeric"></label>
        <label>每周期分钟<input name="period" type="number" min="1" max="10080" step="1" value="60" required inputmode="numeric"></label>
        <label>每周期费用（元）<input name="fee" type="number" min="0" max="99999" step="0.01" required inputmode="decimal" value="0"></label>
        <label>本次封顶（元）<input name="cap" type="number" min="0" max="99999" step="0.01" inputmode="decimal" placeholder="不限留空"></label>
      </div>
      <p class="muted mini">费用填 0 可只计时。免费结束即收第一笔，每进入一个新周期收取一次，跨天不重置封顶。请以停车场实际收费为准。</p>
      <button class="btn" type="submit">开始计时</button>
    </section></form>`;
    timer = setTimeout(refresh, minute - (Date.now()-p.start)%minute);
    return `<div class="stack">
      <section class="panel stack" data-pk-live>${live(p)}</section>
      <section class="card stack">
        <div class="row"><h3>${window.esc(p.note || '本次停车')}</h3><span class="mini">${clock(p.start)} 入场</span></div>
        <p class="mini muted">先免 ${p.free} 分钟 · 每 ${p.period} 分钟 ${money(Math.round(p.fee*100))} · ${p.cap == null?'不封顶':'本次封顶 '+money(Math.round(p.cap*100))}。按进入的周期数估算。</p>
      </section>
      <form class="card stack" data-pk-pay>
        <h2>结束停车</h2><button type="button" class="btn plain" data-cancel-local="停车">取消待发的停车提醒</button>
        <label>实付金额（元）<input type="number" inputmode="decimal" name="amount" min="0" step="0.01" placeholder="按支付账单填写" required></label>
        <button class="btn" type="submit">确认实付，记账并结束</button>
        <button class="btn alt" type="button" data-pk-end>仅结束，不记账</button>
      </form>
    </div>`;
  };

  document.addEventListener('submit', e => {
    const form = e.target;
    if (!form.matches('[data-pk-start],[data-pk-pay]')) return;
    e.preventDefault();
    if (!form.reportValidity()) return;
    const value = k => form.elements.namedItem(k).value.trim();
    const price = k => /^\d{1,7}(?:\.\d{1,2})?$/.test(value(k)) && Number(value(k)) <= (k==='amount'?9999999:99999) ? Number(value(k)) : null;
    const db = window.db;
    if (form.matches('[data-pk-start]')) {
      if (db.parkClock) return;
      const start = value('start') ? new Date(value('start')).getTime() : Date.now();
      if (!Number.isFinite(start) || start <= 0 || start > Date.now()) return window.toast('请填写有效的过去时间');
      const note = value('note');
      if (note && (!/^[a-zA-Z0-9 区层号楼车位地上下负柱旁东西南北库-]{1,14}$/u.test(note) || /\d{5}/.test(note))) {
        return window.toast('只填楼层和车位，如 B2 A区 018');
      }
      const free = Number(value('free')), period = Number(value('period'));
      if (!/^\d{1,6}$/.test(value('free')) || !/^\d{1,6}$/.test(value('period')) || period < 1 || period > 10080 || free > 10080)
        return window.toast('请填整数分钟，周期至少 1 分钟');
      const fee = price('fee'), cap = price('cap');
      if (fee === null || (value('cap') && cap === null)) return window.toast('请输入有效费用，最多两位小数');
      db.parkClock = {start, free, period, fee, cap, note};
      window.commit('停车计时已开始');
    } else if (db.parkClock) {
      const amount = price('amount');
      if (amount === null) return window.toast('请核对实付金额，最多两位小数');
      const id = Array.from(crypto.getRandomValues(new Uint8Array(16)), x=>x.toString(16).padStart(2,'0')).join('');
      db.bills.unshift({id, date:window.day(), kind:'停车', amount, estimated:false});
      window.webkit?.messageHandlers?.clearLocalAlert?.postMessage({kind:'停车'});
      db.parkClock = null;
      window.commit('已结束停车，实付已记入账本');
    }
  });
  document.addEventListener('click', e => {
    const button = e.target.closest('[data-pk-alert],[data-pk-end]');
    if (!button || !window.db.parkClock) return;
    if (button.dataset.pkAlert) {
      const at = Number(button.dataset.pkAlert);
      if (at <= Date.now()) { refresh(); return window.toast('提醒时间已过，请查看当前计费时段'); }
      window.saveCalendarReminder(at, '停车').catch(()=>window.toast('生成失败，请用 Safari 重试'));
    } else if (window.confirm('结束本次停车且不记账？车位备注也会清除。')) {
      window.webkit?.messageHandlers?.clearLocalAlert?.postMessage({kind:'停车'});
      window.db.parkClock = null;
      window.commit('已结束停车，未记账');
    }
  });
})();
