(() => {
  'use strict';
  let url='', revision=0;
  // Only a rendered JPEG is kept, separately from the vehicle records.
  async function storage(value) {
    const db=await new Promise((resolve,reject)=>{
      const req=indexedDB.open('xingzhi-cover',1);
      req.onupgradeneeded=()=>req.result.createObjectStore('photo');
      req.onsuccess=()=>resolve(req.result);
      req.onblocked=req.onerror=reject
    });
    try {
      return await new Promise((resolve,reject)=>{
        const tx=db.transaction('photo',value===undefined?'readonly':'readwrite'), table=tx.objectStore('photo');
        const req=value===undefined?table.get(1):value===null?table.delete(1):table.put(value,1);
        tx.oncomplete=()=>resolve(req.result);
        tx.onabort=tx.onerror=reject
      })
    } finally {db.close()}
  }
  function display(blob) {
    if(url)URL.revokeObjectURL(url);
    url=blob?URL.createObjectURL(blob):'';
    window.showCover()
  }
  window.showCover=()=>{
    const hero=document.querySelector('.home-duo .hero');
    if(!hero)return;
    hero.querySelector('.private-photo')?.remove();
    hero.classList.toggle('with-photo',!!url);
    if(url){
      const img=new Image();
      img.alt='本机爱车封面';
      img.className='private-photo';
      img.src=url;
      hero.append(img)
    }
  };
  window.clearCover=async()=>{
    ++revision;
    if(window.indexedDB)await storage(null);
    display(null)
  };
  async function prepare(file){
    if(!/^image\/(jpeg|png|heic|heif|webp)$/.test(file.type) || !file.size || file.size>25*1024*1024)throw Error();
    const src=URL.createObjectURL(file);
    try{
      const image=new Image();
      image.src=src;
      await image.decode();
      const scale=Math.min(1,1600/Math.max(image.naturalWidth,image.naturalHeight));
      const canvas=document.createElement('canvas');
      canvas.width=Math.round(image.naturalWidth*scale);
      canvas.height=Math.round(image.naturalHeight*scale);
      canvas.getContext('2d').drawImage(image,0,0,canvas.width,canvas.height);
      return await new Promise((resolve,reject)=>canvas.toBlob(b=>b?resolve(b):reject(),'image/jpeg',0.9))
    } finally {URL.revokeObjectURL(src)}
  }
  document.addEventListener('click',e=>{
    if(!e.target.closest('[data-cover]'))return;
    const sheet=$('sheet');
    sheet.innerHTML=`<div class="stack">
      <div class="row"><h2 id="sheettitle">爱车封面</h2><button class="circle" data-dismiss aria-label="关闭">${icon('close')}</button></div>
      <p class="mini muted">建议选择横向侧面照。工具封面只保存在本机，与座驾封面分开，不写入账本备份。</p>
      <input type="file" hidden accept="image/jpeg,image/png,image/heic,image/heif,image/webp">
      <button class="btn" data-choose-cover>选取本机照片</button>
      ${url?'<button class="btn alt" data-default-cover>移除照片，恢复插画</button>':''}
      <p role="status" class="mini danger"></p></div>`;
    const input=sheet.querySelector('input'), pick=sheet.querySelector('[data-choose-cover]'), remove=sheet.querySelector('[data-default-cover]');
    pick.onclick=()=>input.click();
    async function change(file){
      const rev=++revision;
      pick.disabled=true;
      if(remove)remove.disabled=true;
      try{
        const blob=file?await prepare(file):null;
        const bytes=blob?await blob.arrayBuffer():null;
        if(revision!==rev||!input.isConnected||!sheet.open)return;
        await storage(bytes);
        if(revision!==rev)return;
        display(blob);
        if(input.isConnected)sheet.close();
        toast(blob?'封面已保存在本机':'已移除本机封面')
      }catch{
        if(input.isConnected)sheet.querySelector('[role=status]').textContent='操作未完成，请检查本机存储，或选择 25 MB 内的 JPEG 或 PNG。'
      }finally{pick.disabled=false;if(remove)remove.disabled=false}
    }
    input.onchange=()=>{const file=input.files[0];input.value='';if(file)change(file)};
    if(remove)remove.onclick=()=>change(null);
    sheet.showModal()
  });
  storage().then(data=>{if(!revision&&data instanceof ArrayBuffer)display(new Blob([data],{type:'image/jpeg'}))}).catch(()=>{})
})();
