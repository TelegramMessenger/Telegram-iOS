(() => {
  "use strict";

  const reactionChoices = ["👍", "❤️", "🔥", "🎉", "😂", "😮"];
  const samplePhotos = [
    {name:"平江路的清晨.jpg", src:"assets/discover-canal.jpg"},
    {name:"花丛里的访客.jpg", src:"assets/discover-flower.jpg"},
    {name:"水边光影.jpg", src:"assets/discover-water.jpg"}
  ];
  const sampleVideo = {name:"水边光影.mp4", src:"assets/discover-water.mp4", video:true};
  const selection = new Map();
  const replies = new Map();
  let nextTimer;
  let flashTimer;

  const store = app => app.state.nativeMessages ??= {pins:{},scheduled:{},reactions:{},deleted:{}};
  const messages = (app,chat=app.route.id) => app.state.history[chat] || [];
  const getMessageById = (app,id,chat=app.route.id) => messages(app,chat).find(item=>item.id===id);
  const photoDataValid = url => /^(data:image\/|assets\/)/.test(url||"");
  const videoDataValid = url => /^(data:video\/|assets\/)/.test(url||"");
  const secret = (app,chat=app.route.id) => Boolean(window.callsNative?.secretFor(chat,app));
  const label = chat => chatById[chat]?.name || "会话";
  const localTime = (date=Date.now()) => new Date(date).toLocaleTimeString("zh-CN",{hour:"2-digit",minute:"2-digit",hour12:false});
  const localDate = (date=Date.now()) => {
    const d=new Date(date);
    return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,"0")}-${String(d.getDate()).padStart(2,"0")}`;
  };
  const close = app => {if(app.overlay)app.back();};
  const closeThenRender = app => { close(app);app.render(); };
  const fileLimit = 6;
  const audioWord = (m) => m.out?"你":m.author||"对方";
  const textFor = m => m.caption||m.text;
  const b = (title,act,value="",kind="secondary") => button(title,act,value,kind);
  const initialDay = () => localDate(Date.now()+86_400_000);

  function nativeContext(m,app) {
    if (!m) return "";
    const chat=app.route.id;
    const s=store(app);
    const pinned=(s.pins[chat]||[]).includes(m.id);
    const supportedEdit=m.out&&(!m.kind||m.album);
    return `<div class="nm-reaction-bar" role="group" aria-label="消息回应">${reactionChoices.map((emoji,i)=>`<button type="button" ${action("nm-react",m.id+"|"+i)} aria-label="回应 ${emoji}" aria-pressed="${s.reactions[chat]?.[m.id]===emoji}">${emoji}</button>`).join("")}</div>
      ${row("引用回复","","message-circle","nm-reply",m.id)}
      ${supportedEdit?row(m.album?"编辑配文":"编辑消息","","settings","nm-edit",m.id):""}
      ${row(pinned?"取消置顶消息":"置顶消息","","pin","nm-pin",m.id)}
      ${row("多选消息","","check","nm-select",m.id)}
      ${row("删除消息","","x","nm-delete",m.id)}`;
  }

  function messageBody(m,app,body="") {
    const chat=app.route.id;
    const s=store(app);
    const active=selection.has(chat);
    const chosen=selection.get(chat)?.has(m.id);
    const quote=m.replyTo?`<button type="button" class="nm-quote" ${action("nm-reveal",m.replyTo.id)}><b>${esc(m.replyTo.author)}</b><span>${esc(m.replyTo.text)}</span></button>`:"";
    const reaction=s.reactions[chat]?.[m.id];
    const album=m.album ? renderAlbum(m) : body;
    const edit=m.editedAt?`<span class="nm-edited">已编辑</span>`:"";
    const text=quote+album+edit+(reaction?`<button type="button" class="nm-reaction" ${action("nm-remove-reaction", m.id)} aria-label="移除回应 ${esc(reaction)}">${reaction} 1</button>`:"");
    if(active) return `<button type="button" class="nm-pick-message" ${action("nm-toggle-selection",m.id)} aria-pressed="${chosen}" aria-label="${chosen?"取消选中":"选中"}：${esc(textFor(m))}"><i>${chosen?icon("check"):""}</i></button>`+text;
    return text+`<button type="button" class="nm-message-options" aria-label="消息操作：${esc(textFor(m))}" ${action("openMessage",m.id)}>${icon("more")}</button>`;
  }

  function renderAlbum(m) {
    const media = m.album.filter(item=>item.video?videoDataValid(item.src):photoDataValid(item.src));
    const caption=m.caption ? `<p class="nm-caption">${esc(m.caption)}</p>` : "";
    if(!media.length) return `<span class="media-chip">${icon("file-text")}${esc(m.text)}</span>${caption}`;
    const content = media.map((item,index)=>item.video?
      `<button type="button" ${action("nm-open-album", m.id+"|"+index)} aria-label="播放 ${esc(item.name)}"><span>${icon("play")} ${esc(item.name)}</span></button>`:
      `<button type="button" ${action("nm-open-album", m.id+"|"+index)} aria-label="查看 ${esc(item.name)}"><img src="${esc(item.src)}" alt="${esc(item.name)}" loading="lazy"></button>`).join("");
    return `<div class="nm-album ${media.length>1?"nm-album-grid":""}">${content}</div>${caption}`;
  }

  function chatBanner(app) {
    const chat=app.route.id;
    const s=store(app);
    const chosen=selection.get(chat);
    const reply=replies.get(chat);
    const ids=s.pins[chat]||[];
    const last=ids.map(id=>getMessageById(app,id,chat)).filter(Boolean).at(-1);
    const selectedBar=chosen?`<div class="nm-banner nm-selection" aria-live="polite"><strong>已选 ${chosen.size} 条消息</strong>
      ${secret(app)?"":b("转发","nm-bulk-forward")}${b("删除","nm-bulk-delete","","danger")}${b("完成","nm-selection-done")}</div>`:"";
    return `${last?`<div class="nm-banner nm-pinned"><button type="button" ${action("nm-reveal",last.id)} class="nm-strip">${icon("pin")}<span><strong>置顶消息${ids.length>1?" · "+ids.length+" 条":""}</strong><small>${esc(textFor(last))}</small></span></button>${ib("more","查看所有置顶消息","nm-open-pins",chat,"plain")}</div>`:""}
      ${selectedBar}
      ${reply?`<div class="nm-banner nm-reply-banner"><button type="button" ${action("nm-reveal",reply.id)} class="nm-strip">${icon("message-circle")}<span><strong>回复 ${esc(reply.author)}</strong><small>${esc(reply.text)}</small></span></button>${ib("x","取消引用","nm-cancel-reply","","plain")}</div>`:""}`;
  }

  function composerAddon(app) {
    if(secret(app))return "";
    const count=(store(app).scheduled[app.route.id]||[]).length;
    return ib("calendar",count?`定时消息 · ${count} 条`:"定时发送与消息队列","nm-open-schedule",app.route.id,"nm-compose-icon");
  }

  function selectedIds(app) {
    return [...(selection.get(app.route.id)||[])];
  }

  function activateSelection(id,app) {
    const chosen=selection.get(app.route.id);
    if(!chosen)return false;
    if(chosen.has(id))chosen.delete(id);else chosen.add(id);
    app.render();
    return true;
  }

  function isSelected(id,app) {
    return Boolean(selection.get(app.route.id)?.has(id));
  }

  function reveal(app,id) {
    close(app);
    const bubble=document.getElementById("msg-"+id);
    if(!bubble){app.toast("原消息已删除或不在此会话中");return;}
    clearTimeout(flashTimer);
    document.querySelector(".nm-spotlight")?.classList.remove("nm-spotlight");
    bubble.classList.add("nm-spotlight");
    bubble.scrollIntoView({block:"center",behavior:"smooth"});
    flashTimer=setTimeout(()=>bubble.classList.remove("nm-spotlight"),1400);
  }

  function formSchedule(app,chat,asOverlay) {
    const draft=asOverlay?app.overlay?.text:app.state.chatDrafts[chat];
    const now=new Date();
    return `<label class="field">消息正文<textarea id="nm-schedule-text" rows="3" maxlength="1000" placeholder="输入要发送的消息">${esc(draft||"")}</textarea></label>
      <div class="nm-date-grid"><label class="field">发送日期<input id="nm-schedule-date" type="date" min="${localDate()}" value="${initialDay()}"></label>
      <label class="field">发送时间<input id="nm-schedule-time" type="time" value="${String(now.getHours()).padStart(2,"0")}:00"></label></div>
      <p class="subtle">原型打开时按本地时间发送。也可在队列中提前模拟发送。</p>
      <div class="actions">${b("保存定时消息","nm-queue",chat,"primary")}</div>`;
  }

  function formAttachment(info) {
    const photos=info.type==="照片"||info.type==="拍摄";
    const video=info.type==="视频";
    const samples=photos?samplePhotos:video?[sampleVideo]:[];
    const visiblePictures=photos&&info.selected.length>0;
    const mode=info.type==="拍摄"?'capture="environment"':"";
    return `<label class="field">${photos?"选择照片":video?"选择示例短片或本地视频":"选择文档"}<input type="file" id="nm-media-input" ${photos?'accept="image/*" multiple':video?'accept="video/mp4,video/webm"':""} ${mode}></label>
      ${info.loading?'<p role="status" class="subtle">正在生成本地预览…</p>':""}
      ${info.selected.length?`<div class="nm-picker-selected">${info.selected.map((item,i)=>`<div class="nm-picked">${photoDataValid(item.src)&&!item.video?`<img src="${esc(item.src)}" alt="">`:`<span>${icon(item.video?"video":"file-text")} ${esc(item.name)}</span>`}${ib("x","移除 "+item.name,"nm-media-remove",String(i))}</div>`).join("")}</div>`:""}
      ${samples.length?`<div class="section-title">可用示例</div><div class="nm-sample-grid">${samples.map((item,i)=>`<button type="button" ${action("nm-media-sample",String(i))} aria-pressed="${info.selected.some(x=>x.name===item.name)}">${item.video?icon("play"):`<img src="${item.src}" alt="">`}<span>${esc(item.name)}</span></button>`).join("")}</div>`:b("选择示例文件","nm-media-sample","0")}
      <label class="field">配文<textarea id="nm-media-caption" rows="2" maxlength="400" placeholder="可选">${esc(info.caption||"")}</textarea></label>
      ${visiblePictures&&info.selected.length>1?"<p class='subtle'>照片将作为一个相册发送。</p>":""}
      <div class="actions"><button class="primary" type="button" ${action("nm-media-send")} ${!info.selected.length||info.loading?"disabled":""}>${photos&&info.selected.length>1?"发送 "+info.selected.length+" 张照片":"发送附件"}</button></div>`;
  }

  function overlay(app,info) {
    const mode=info.mode;
    const m=info.id&&getMessageById(app,info.id);
    if(mode==="edit"&&m)return {title:m.album?"编辑配文":"编辑消息",markup:`<label class="field">${m.album?"配文":"消息正文"}<textarea id="nm-edit-text" rows="4" maxlength="1000">${esc(m.album?m.caption||"":m.text)}</textarea></label><div class="actions">${b("保存修改","nm-edit-save",m.id,"primary")}</div>`};
    if(mode==="delete")return {title:"删除消息",markup:`<p>删除所选的 ${info.ids.length} 条消息？</p>${chatById[app.route.id]?.type==="联系人"?'<label class="list-row"><input type="checkbox" id="nm-delete-all"> 同时为对方删除 · 演示</label>':""}<div class="actions">${b("取消","back")}${b("确认删除","nm-delete-confirm","","danger")}</div>`};
    if(mode==="attachment")return {title:info.type==="照片"?"附件预览 · 照片":`附件预览 · ${info.type}`,markup:formAttachment(info)};
    if(mode==="album"&&m) {
      const item=m.album[info.index];
      if(item)return {title:item.name,markup:`<div class="nm-viewer">${item.video&&videoDataValid(item.src)?`<video controls playsinline src="${esc(item.src)}"></video>`:photoDataValid(item.src)?`<img src="${esc(item.src)}" alt="${esc(item.name)}">`:""}</div>
        ${m.caption?`<p class="nm-caption">${esc(m.caption)}</p>`:""}
        <div class="actions">${info.index>0?b("上一项","nm-open-album",m.id+"|"+(info.index-1)):""}${info.index<m.album.length-1?b("下一项","nm-open-album",m.id+"|"+(info.index+1)):""}</div>`};
    }
    if(mode==="pin")return {title:"置顶消息",markup:(store(app).pins[app.route.id]||[]).map(id=>getMessageById(app,id)).filter(Boolean).map(item=>row(textFor(item),audioWord(item),"pin","nm-reveal",item.id)).join("")||empty("没有置顶消息","pin")};
    if(mode==="schedule-form")return {title:"定时发送",markup:formSchedule(app,info.chat,true)};
    return {title:"消息操作",markup:empty("没有找到该消息","message-circle")};
  }

  function schedulePage(route,app) {
    const chat=route.id;
    const all=store(app).scheduled[chat]||[];
    const list=all.map(job=>`<article class="panel nm-scheduled"><p>${esc(job.text)}</p><small>${esc(new Date(job.at).toLocaleString("zh-CN"))}</small>
      <div class="actions">${b("立即发送","nm-send-now",job.id)}${b("取消定时消息","nm-unqueue",job.id,"danger")}</div></article>`).join("");
    return head("定时消息")+ `<div class="page-pad nm-schedule-page"><p class="subtle">${esc(label(chat))} · ${all.length} 条待发送</p>${list||empty("还没有定时消息","calendar")}
      <div class="panel">${formSchedule(app,chat,false)}</div></div>`;
  }

  function render(route,app) {
    return route.name==="nativeMessageScheduled"?schedulePage(route,app):null;
  }

  function attachment(value,app) {
    if(!["照片","拍摄","文件","视频"].includes(value))return false;
    app.openOverlay("nativeMessage",{mode:"attachment",type:value,selected:[],caption:""});
    return true;
  }

  async function localPhoto(file) {
    if(file.size>14*1024*1024||!file.type.startsWith("image/"))return null;
    const bitmap=await createImageBitmap(file);
    try {
      const factor=Math.min(1,780/Math.max(bitmap.width,bitmap.height));
      const canvas=document.createElement("canvas");
      canvas.width=Math.max(1,Math.round(bitmap.width*factor));canvas.height=Math.max(1,Math.round(bitmap.height*factor));
      const ctx=canvas.getContext("2d");
      ctx.fillStyle="#fff";
      ctx.fillRect(0,0,canvas.width,canvas.height);
      ctx.drawImage(bitmap,0,0,canvas.width,canvas.height);
      return {name:file.name,src:canvas.toDataURL("image/jpeg",.74)};
    } finally { bitmap.close(); }
  }

  function readData(file) {
    return new Promise((resolve,reject)=>{
      const reader=new FileReader();
      reader.addEventListener("load",()=>resolve(reader.result),{once:true});
      reader.addEventListener("error",reject,{once:true});
      reader.readAsDataURL(file);
    });
  }

  function reshowAttachment(app, info) {
    if (app.overlay!==info) return;
    const caption=document.getElementById("nm-media-caption")?.value;
    app.openOverlay("nativeMessage",{...info,caption:caption??info.caption});
  }

  function hasDeleted(app,chat,id) {
    return (store(app).deleted[chat]||[]).includes(id);
  }

  function deleteMessages(app,ids) {
    const chat=app.route.id;
    const existing=new Set(ids);
    const core=store(app);
    const both=document.getElementById("nm-delete-all")?.checked;
    app.state.history[chat]=messages(app).filter(item=>!existing.has(item.id));
    app.state.saved=app.state.saved.filter(item=>!(item.chat===chat&&existing.has(item.id)));
    core.pins[chat]=(core.pins[chat]||[]).filter(id=>!existing.has(id));
    core.deleted[chat]=[...new Set([...(core.deleted[chat]||[]),...existing])];
    for(const id of existing)delete (core.reactions[chat]||{})[id];
    selection.delete(chat);
    if(existing.has(replies.get(chat)?.id))replies.delete(chat);
    closeThenRender(app);
    app.toast(both?"已为双方删除示例消息":"已删除选中的消息");
  }

  function submit(text,app) {
    const chat=app.route.id;
    const reply=replies.get(chat);
    if(!reply||!text)return false;
    replies.delete(chat);
    app.state.chatDrafts[chat]="";
    addMessage(chat,text,undefined,undefined,undefined,{replyTo:reply});
    return true;
  }

  function sendScheduled(app,chat,job) {
    app.state.history[chat]??=[];
    app.state.history[chat].push({id:job.id,text:job.text,out:true,time:localTime(),date:localDate(),status:"sent",scheduledAt:job.at,replyTo:job.replyTo,expiresAt:messageExpiry(chat)});
    store(app).scheduled[chat]=(store(app).scheduled[chat]||[]).filter(item=>item!==job);
  }

  function processDue(app) {
    let changed=false;
    const all=store(app).scheduled;
    if(!app.state.offline)for(const [chat,jobs] of Object.entries(all)) {
      for(const job of jobs) if(job.at<=Date.now()) {sendScheduled(app,chat,job);changed=true;}
    }
    if(changed)app.render();
    else armSchedule(app);
  }

  function armSchedule(app) {
    clearTimeout(nextTimer);
    if(app.state.offline)return;
    const pending=Object.values(store(app).scheduled).flat();
    if(!pending.length)return;
    const earliest=Math.min(...pending.map(job=>job.at));
    nextTimer=setTimeout(()=>processDue(app),Math.min(2_147_483_647,Math.max(0,earliest-Date.now())));
  }

  function afterRender(route,app) {
    armSchedule(app);
  }

  function queue(app,chat) {
    const text=document.getElementById("nm-schedule-text")?.value.trim();
    const date=document.getElementById("nm-schedule-date")?.value;
    const time=document.getElementById("nm-schedule-time")?.value;
    const at=Date.parse(`${date||""}T${time||""}`);
    if(!text||!Number.isFinite(at)||at<=Date.now()){app.toast("请输入消息和未来的发送时间");return;}
    const reply=replies.get(chat);
    (store(app).scheduled[chat]??=[]).push({id:"sched-"+Date.now().toString(36)+"-"+Math.random().toString(36).slice(2,7),text,at,replyTo:reply});
    if(reply)replies.delete(chat);
    const input=document.getElementById("chat-input");
    if(input&&input.value.trim()===text)input.value="";
    if(app.state.chatDrafts[chat]?.trim()===text)app.state.chatDrafts[chat]="";
    close(app);
    if(app.route.name!=="nativeMessageScheduled")app.go("nativeMessageScheduled",{id:chat});
    else app.render();
    app.toast("定时消息已保存");
  }

  function handle(act,value,app,element) {
    if(act==="shareTo"&&app.overlay?.kind==="share"&&app.overlay.extra?.bulkForward){
      const chat=value;
      const list=app.overlay.extra.bulkForward;
      if(!chatById[chat]||!list.length)return true;
      app.state.history[chat]??=[];
      for(const item of list.slice(0,-1)) {
        app.state.history[chat].push({
          ...item,id:"fwd-"+Date.now().toString(36)+"-"+Math.random().toString(36).slice(2,7),out:true,
          time:localTime(),date:localDate(),status:app.state.offline?"failed":"sent"
        });
      }
      const last=list.at(-1);
      addMessage(chat,last.text,last.kind,last.payment,last.discovery,last);
      app.toast("已转发 "+list.length+" 条消息");
      return true;
    }
    if(act==="forwardMessage"&&!secret(app)){
      const message=getMessageById(app,value);
      if(message?.album){
        app.share(message.text,message.caption||"",{bulkForward:[{
          text:message.text,caption:message.caption,album:message.album,kind:message.kind
        }]});return true;
      }
    }
    if(!act.startsWith("nm-"))return false;
    const chat=app.route.id;
    const s=store(app);
    const [id,indexText]=value.split("|");
    const m=getMessageById(app,id);
    switch(act) {
      case "nm-reveal":reveal(app,id);break;
      case "nm-open-pins":app.openOverlay("nativeMessage",{mode:"pin"});break;
      case "nm-reply":
        if(m) {
          preserveDraft();
          replies.set(chat,{id:m.id,text:textFor(m),author:audioWord(m)});
          app.state.voice[chat]=false;
          closeThenRender(app);
          document.getElementById("chat-input")?.focus();
        }break;
      case "nm-cancel-reply":
        preserveDraft();replies.delete(chat);app.render();break;
      case "nm-react":
        if(m&&reactionChoices[Number(indexText)]) {
          (s.reactions[chat]??={})[m.id]=reactionChoices[Number(indexText)];
          closeThenRender(app);
        }break;
      case "nm-remove-reaction":
        if(s.reactions[chat]){delete s.reactions[chat][id];app.render();}break;
      case "nm-edit":
        if(m?.out)app.openOverlay("nativeMessage",{mode:"edit",id:m.id});break;
      case "nm-edit-save": {
        const text=document.getElementById("nm-edit-text")?.value.trim();
        if(!m?.out||(!text&&!m.album)){app.toast("请输入消息正文");break;}
        if(m.album)m.caption=text||"";else m.text=text;
        const savedItem=app.state.saved.find(item=>item.chat===chat&&item.id===m.id);
        if(savedItem)savedItem.text=textFor(m);
        m.editedAt=Date.now();
        closeThenRender(app);
        break;
      }
      case "nm-delete":if(m)app.openOverlay("nativeMessage",{mode:"delete",ids:[m.id]});break;
      case "nm-delete-confirm":
        if(app.overlay?.mode==="delete")deleteMessages(app,app.overlay.ids);
        break;
      case "nm-pin":
        if(m) {
          const pins=s.pins[chat]??=[];
          if(pins.includes(m.id))s.pins[chat]=pins.filter(id=>id!==m.id);
          else pins.push(m.id);
          closeThenRender(app);
        }break;
      case "nm-select":
        if(m){selection.set(chat,new Set([m.id]));closeThenRender(app);}break;
      case "nm-toggle-selection":activateSelection(id,app);break;
      case "nm-selection-done":selection.delete(chat);app.render();break;
      case "nm-bulk-forward": {
        if(secret(app))break;
        const ids=new Set(selectedIds(app));
        const list=messages(app).filter(item=>ids.has(item.id));
        if(!list.length){app.toast("请先选中至少一条消息");break;}
        selection.delete(chat);
        app.share("转发 "+list.length+" 条消息",list.map(textFor).join("\n"),{bulkForward:list.map(({id,time,date,status,editedAt,replyTo,scheduledAt,expiresAt,...safe})=>safe)});
        break;
      }
      case "nm-bulk-delete": {
        const ids=selectedIds(app);
        if(ids.length)app.openOverlay("nativeMessage",{mode:"delete",ids});
        else app.toast("请先选中至少一条消息");
        break;
      }
      case "nm-open-schedule": {
        if(secret(app))break;
        const draft=document.getElementById("chat-input")?.value||app.state.chatDrafts[chat]||"";
        if(draft&&!s.scheduled[chat]?.length)app.openOverlay("nativeMessage",{mode:"schedule-form",text:draft,chat});
        else app.go("nativeMessageScheduled",{id:chat});
        break;
      }
      case "nm-queue":queue(app,chat);break;
      case "nm-unqueue":
        s.scheduled[chat]=(s.scheduled[chat]||[]).filter(item=>item.id!==id);
        app.render();app.toast("已取消定时发送");break;
      case "nm-send-now": {
        const job=(s.scheduled[chat]||[]).find(item=>item.id===id);
        if(!job)break;
        if(app.state.offline){app.toast("当前模拟离线，请恢复网络后再试");break;}
        sendScheduled(app,chat,job);app.render();app.toast("已模拟发送定时消息");break;
      }
      case "nm-media-sample": {
        const info=app.overlay;
        if(info?.mode!=="attachment")break;
        const samples=info.type==="视频"?[sampleVideo]:info.type==="文件"?[{name:"需求清单.pdf"}]:samplePhotos;
        const item=samples[Number(id)];
        if(!item)break;
        const found=info.selected.findIndex(x=>x.name===item.name);
        if(found>=0)info.selected.splice(found,1);
        else if(info.type==="视频"||info.type==="文件")info.selected=[item];
        else if(info.selected.length<fileLimit)info.selected.push(item);
        else {app.toast("一次最多选择 "+fileLimit+" 张照片");break;}
        reshowAttachment(app,info);break;
      }
      case "nm-media-remove": {
        const info=app.overlay;
        if(info?.mode==="attachment"){info.selected.splice(Number(id),1);reshowAttachment(app,info);}
        break;
      }
      case "nm-media-send": {
        const info=app.overlay;
        if(info?.mode!=="attachment"||!info.selected.length||info.loading)break;
        const caption=document.getElementById("nm-media-caption")?.value.trim()||"";
        const kind=info.type==="拍摄"?"照片":info.type;
        const text=info.selected.length>1?`相册 · ${info.selected.length} 张照片`:info.selected[0].name;
        const reply=replies.get(chat);
        if(reply)replies.delete(chat);
        addMessage(chat,text,kind,undefined,undefined,{album:info.selected,caption,replyTo:reply});break;
      }
      case "nm-open-album":
        if(m?.album?.[Number(indexText)])app.openOverlay("nativeMessage",{mode:"album",id:m.id,index:Number(indexText)});
        break;
      default:return false;
    }
    return true;
  }

  async function onField(event,app) {
    const info=app.overlay;
    if(event.target.id!=="nm-media-input"||!event.target.files?.length||info?.mode!=="attachment")return;
    const nativeFiles=[...event.target.files];
    const photos=info.type==="照片"||info.type==="拍摄";
    const available=photos?fileLimit-info.selected.length:1;
    if(available<=0){app.toast("一次最多选择 "+fileLimit+" 张照片");return;}
    const files=nativeFiles.slice(0,available);
    info.loading=true;reshowAttachment(app,info);
    const processing=app.overlay;
    try {
      const processed=await Promise.all(files.map(file=>{
        if(photos)return localPhoto(file).catch(()=>null);
        if(info.type==="视频")return file.type.startsWith("video/")&&file.size<=1_000_000 ? readData(file).then(src=>({name:file.name,src,video:true})).catch(()=>null) : null;
        return {name:file.name};
      }));
      if(app.overlay!==processing)return;
      const good=processed.filter(Boolean);
      if(photos)processing.selected.push(...good);
      else if(good.length)processing.selected=good;
      if(good.length<files.length)app.toast(info.type==="视频"?"请选择 1 MB 以内的视频，或使用示例短片":"部分图片无法预览");
      if(nativeFiles.length>available)app.toast("一次最多选择 "+fileLimit+" 张照片");
    } finally {
      if(app.overlay===processing){processing.loading=false;reshowAttachment(app,processing);}
    }
  }

  window.messagesNative={render,handle,context:nativeContext,messageBody,chatBanner,composerAddon,activateSelection,isSelected,overlay,attachment,submit,afterRender,onField,hasDeleted};
})();
