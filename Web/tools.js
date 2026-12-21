(() => {
'use strict'
const days='日一二三四五六';
const drive=()=>{const f=forecast(db),available=numeric(db.soc,100)&&f.rate?Math.max(0,db.soc-db.reserve)*f.rate:null;return {...f,available}};
function mapBtn(){return '<button class="btn alt full" data-map-search>用高德搜充电站</button>'}
function shortText(){
 const f=drive(),plan=db.plan, t=db.trip,month=day().slice(0,7),bills=db.bills.filter(b=>b.date.startsWith(month+'-'));
 return [
  numeric(db.soc)?'上次记录电量 '+db.soc+'%，预留 '+db.reserve+'%':'',
  numeric(db.range)?'表显续航 '+db.range+' km':'',
  numeric(f.available)?'扣除预留后估算 '+Math.floor(f.available)+' km（'+f.basis+'）':'',
  t?.distance?'行程 '+t.distance+' km，耗电 '+t.total+' kWh':'',
  plan?'下次计划 '+(plan.km*(plan.round?2:1)).toFixed(1)+' km':'',
  bills.length?month+' 已记 '+bills.length+' 笔，共 '+bills.reduce((n,b)=>n+b.amount,0).toFixed(2)+' 元'+(bills.some(b=>b.estimated)?'（含估算）':''):''
 ].filter(Boolean).join('。')
}
function more(){
 return `<div class="stack"><section class="card list">
 ${listItem('board','我的双栏','选择两种视图并排显示','more')}
 ${listItem('brief','出发简报','快速核对下一次行程，可选设备语音','sun')}
 ${listItem('habits','通勤与用车习惯','按星期规划，预估下一次通勤','clock')}
 ${listItem('radius','能去多远','往返半径参考与常去地点对比','map')}
 ${listItem('stations','充电站对比','按费用、总用时或时间价值排序','station')}
 ${listItem('parking','停车计时','记楼层、算费用、设置计费前提醒','clock')}
 ${listItem('health','停车掉电与胎压','比较哨兵模式和同温胎压','health')}
 ${listItem('data','本机数据','备份、恢复与隐私设置','shield')}</section>
 <details class="card"><summary>我的用车摘要</summary><p data-reader-output style="user-select:all;-webkit-user-select:all">${esc(shortText()||'记录车况后在这里查看摘要。')}</p><p class="mini muted">长按选择复制。仅含用车摘要，不会自动发送。</p></details>
 ${mapBtn()}<p class="muted mini">高德由你主动打开，仅发送「充电站」搜索词。工具页不读取位置或发送车辆信息。</p>
 <details class="card"><summary>用快捷指令打开出发简报</summary><p>在系统快捷指令中添加「打开 URL」，填写 xingzhi001owner://open/brief 。在「自动化」中可选择连接车载蓝牙时执行。不会自动朗读或控车。</p></details></div>`
}
function upcoming(){
 const r=db.routine;if(!r)return null;
 const today=new Date()
 for(let n=0;n<8;n++){
   const d=new Date(today);d.setDate(today.getDate()+n);const [h,m]=r.time.split(':').map(Number);d.setHours(h,m,0,0)
   if(d>today&&r.days.includes(d.getDay()||7))return {time:(n===0?'今天':n===1?'明天':'周'+days[d.getDay()])+' '+r.time,km:r.km}
 }
 return null
}
const need=(km,rate)=>Math.ceil(db.reserve+km/rate-1e-9);
function habits(){
 const next=upcoming(),{rate}=drive(),r=db.routine;
 const rows=[1,2,3,4,5,6,7].map(i=>{const xs=db.samples.filter(s=>((new Date(s.date+'T12:00:00').getDay()||7)===i));return [days[i%7],xs.length,xs.reduce((a,s)=>a+s.km,0)]});
 const top=Math.max(1,...rows.map(r=>r[2]));
 return `<div class="stack">
 <section data-reader-output class="panel stack"><h3>下次通勤</h3>${next?`<h2>${next.time} · ${next.km} km</h2><p>${rate?(need(next.km,rate)>100?'需安排中途充电':'建议出发电量至少 '+need(next.km,rate)+'%'):'先在续航页添加参考电耗'}</p><button data-commute class="btn">用这段通勤规划补能</button>`:'<p>设置常用出行日后，按你的计划向前推算。</p>'}</section>
 <form id="routine" class="card stack"><h2>每周安排</h2>
 <div style="display:flex;justify-content:space-between">${rows.map(([d],i)=>`<label style="text-align:center">周${d}<br><input type="checkbox" name="weekday" value="${i+1}" ${(r?.days||[1,2,3,4,5]).includes(i+1)?'checked':''}></label>`).join('')}</div>
 <div class="grid"><label>出发时间<input type="time" name="time" required value="${esc(r?.time||'08:30')}"></label>${numField('km','当天总里程 km',r?.km,3000,'含返程')}</div>
 <button class="btn">保存安排</button>${r?'<button type="button" class="btn plain danger" data-routine-clear>移除安排</button>':''}</form>
 <section class="card stack"><h2>实测里程分布</h2>${rows.map(([d,c,k])=>`<div class="row mini"><span>周${d}</span><div style="flex:1;background:var(--field);height:8px;border-radius:6px"><div style="width:${100*k/top}%;height:100%;background:var(--ink);border-radius:6px"></div></div><span>${c} 段 · ${+k.toFixed(1)} km</span></div>`).join('')}<p class="mini muted">按实测结束日期分组。没有记录的日子不代表没开车。</p></section>
 </div>`
}
function radius(){
 const {rate,available,basis}=drive()
 return `<div class="stack">
 <section data-reader-output class="panel stack"><div>按路程估计 · 预留 ${db.reserve}%</div>
 <div class="grid"><div><div class="big accent">${available==null?'—':Math.floor(available/2)}</div>往返单边 km</div><div><div class="big">${available==null?'—':Math.floor(available)}</div>单程 km</div></div><small>${esc(basis)}。返程按相同里程和能耗，山区、高速、气温变化时需额外留量。</small></section>
 <section class="card stack"><h2>常去地点</h2>
 ${db.places.length?db.places.map((p,i)=>`<div class="row"><div><b>${esc(p.name)} · ${p.km} km</b><p data-reader-output class="mini muted">${available==null?'尚无估算':p.km*2<=available?'预计可往返':p.km<=available?'预计可到达，返程考虑补电':'单程也需提前规划补电'}</p></div><button class="btn plain danger" data-place="${i}">删除</button></div>`).join(''):'<p class="muted mini">用地图上的行车距离，不要用直线距离。</p>'}
 <form id="places" class="stack"><div class="grid"><label>地点代号<input name="nick" maxlength="12" required placeholder="如 A 地"></label>${numField('km','单程 km',null,5000,'按导航路线')}</div><button class="btn alt">加入对比</button></form></section>
 <button class="btn" data-go="charge">估算到达电量</button>${mapBtn()}</div>`
}
function briefText(){
 const p=db.plan,f=forecast(db,p?.scene),next=upcoming()
 const lines=['出行前，先确认最新车况。'];
 if(numeric(db.soc))lines.push('上次记录的电量为 '+db.soc+'%。'+(db.range==null?'':'表显续航 '+db.range+' 公里。'));
 else lines.push('尚未记录电量。');
 if(p){
    const km=p.km*(p.round?2:1)
    lines.push('已存计划共 '+km+' 公里。')
    if(f.rate){
      const t=need(km,f.rate)
      lines.push(t>100?'请安排途中补电。':'含预留，建议出发电量至少 '+t+'%。')
      if(numeric(db.soc)&&db.soc<t)lines.push('上次电量可能不足，请核实插枪状态和补电进度。')
    }
 }
 if(next)lines.push('下次通勤安排在'+next.time+'，当天约 '+next.km+' 公里。')
 lines.push('出发前请检查轮胎、车门与充电线。');
 return lines
}
function brief(){
 return `<div class="stack"><section data-reader-output class="panel stack"><h2>${day().replaceAll('-',' / ')}</h2><p class="mini muted">根据本机记录生成 · 不自动查车</p>
 ${briefText().map(x=>`<p>${esc(x)}</p>`).join('')}
 <button data-read class="btn">本机朗读 / 停止</button></section>
 <p class="mini muted">仅选用设备上的中文语音。请在停车时操作。没有本机中文声音时只显示文字。</p>
 <section class="card stack"><h2>离车前核对</h2>${['车窗和后备箱已关','随身物品已带走','已确认锁车和充电计划'].map(s=>`<label><input type="checkbox"> ${s}</label>`).join('')}
 <small class="muted">手动清单，仅本次显示，不代表传感器读数。</small></section>
 <div class="grid"><button data-go="habits" class="btn alt">通勤安排</button><button data-go="charge" class="btn">补能计划</button></div></div>`
}
window.toolsPage=k=>({more,habits,radius,brief}[k]||more)();
document.addEventListener('click',e=>{
 const a=e.target.closest('button');if(!a)return;
 if(a.hasAttribute('data-map-search')&&window.webkit?.messageHandlers?.openChargingMap){window.webkit.messageHandlers.openChargingMap.postMessage({});return}
 if(a.hasAttribute('data-routine-clear')&&confirm('移除本机通勤安排？')){db.routine=null;commit('已移除')}
 if(a.hasAttribute('data-place')&&confirm('删除这个代号？')){db.places.splice(+a.dataset.place,1);commit('已移除')}
 if(a.hasAttribute('data-commute')&&db.routine&&(!db.plan||confirm('将通勤里程设为新的补能计划？'))){db.plan={km:db.routine.km,round:false,scene:'全部',plug:'unknown',plugAt:null};commit('已写入补能计划');go('charge')}
 if(a.hasAttribute('data-read')){
    const synth=window.speechSynthesis;
    if(synth?.speaking){synth.cancel();return}
    const voice=synth?.getVoices().find(v=>v.localService&&/^zh/i.test(v.lang))
    if(!voice)return toast('未发现本机中文语音，请阅读文字简报')
    const u=new SpeechSynthesisUtterance(briefText().join(' '));u.voice=voice;u.lang=voice.lang;u.onerror=()=>toast('本机朗读已停止');synth.speak(u)
 }
});
document.addEventListener('submit',e=>{
 const f=e.target;if(!['routine','places'].includes(f.id))return
 e.preventDefault()
 const data=new FormData(f),km=Number(data.get('km'))
 if(!(km>0&&km<=5000))return toast('请填写大于零的公里数')
 if(f.id==='routine'){
  const days=data.getAll('weekday').map(Number);
  if(!days.length)return toast('至少选择一天');
  db.routine={days,time:data.get('time'),km}
 }else{
  const name=data.get('nick').trim();
  if(name==='__proto__'||!/^[\p{L}\d _-]{1,12}$/u.test(name)||/\d{5}|[路街道]\d/.test(name)||!/[\p{L}0-9]/u.test(name))return toast('请用简短代号，不填地址或号码')
  db.places=[{name,km},...db.places.filter(x=>x.name!==name)]
 }
 commit('已保存')
})
})()
