(() => {
  "use strict";

  const dates = ["周六 10:00", "周六 15:00", "周日 10:00"];
  const people = ["周雨桐", "林一帆", "方悦", "陈小满"];
  const transcript = [
    "大家好，周六上午十点在地铁站汇合。",
    "记得带上水和相机，我们一起沿着滨江步道走。",
    "下雨的话，我们就改到附近的咖啡馆。"
  ];
  const sentenceStarts = [0, 4.820408, 10.661088];
  const audioFile = "assets/voice-meeting.mp3";
  const dateRange = {from:"2026-11-23", to:"2026-11-29"};
  const types = {文件:"file-text",照片:"image",链接:"link",语音:"mic",视频:"video"};
  const initialEvent = {id:"weekend", title:"周六去哪儿？", capacity:4, options:dates, votes:[["周雨桐"],["林一帆"],[]], joined:["周雨桐","林一帆"]};
  let audio;

  const data = (app) => app.state.extras ??= {events:{weekend:initialEvent}, bills:{}, nextEvent:1, nextBill:1};
  const money = (cents) => (cents / 100).toFixed(2);
  const ask = (id) => document.getElementById(id)?.value.trim() || "";
  const checked = (name) => [...document.querySelectorAll(`input[name="${name}"]:checked`)].map((input) => input.value);
  const formText = (id, label, value, options="") => `<label class="field">${label}<input id="${id}" value="${esc(value)}" ${options}></label>`;
  const tag = (label, tone="") => `<span class="ex-tag ${tone}">${esc(label)}</span>`;

  function materials(route, app) {
    const chat = chatById[route.id];
    if (!chat) return null;
    const range = route.range || "";
    const authors = [...new Set((app.state.history[route.id] || []).map(m=>m.author).filter(Boolean))];
    return `${head("群聊资料库")}<div class="page-pad ex-page"><div class="ex-title"><h2>${esc(chat.name)}</h2><p>从资料跳回原消息</p></div>
      ${searchBox("试试：上周方悦发的报价表",route.query,"materials-query")}
      <div class="ex-chips">${["全部","照片","文件","链接","语音","视频"].map(kind=>chip(kind,"ex-material-kind",(route.kind || "全部") === kind)).join("")}</div>
      <div class="ex-fields"><label class="field">发送者<select id="materials-author"><option value="">全部成员</option>${authors.map(name=>`<option ${route.author===name ? "selected" : ""}>${esc(name)}</option>`).join("")}</select></label>
      <label class="field">日期<select id="materials-date"><option value="">全部日期</option><option value="last" ${range==="last"?"selected":""}>上周</option><option value="today" ${range==="today"?"selected":""}>今天</option></select></label></div>
      <div id="materials-results" aria-live="polite">${materialResults(route,app)}</div></div>`;
  }

  function materialResults(route, app) {
    let query = (route.query || "").trim();
    let author = route.author;
    let range = route.range;
    let kind = route.kind;
    const history = app.state.history[route.id] || [];
    if (query.includes("上周")) {range ||= "last";query=query.replace("上周","");}
    if (query.includes("今天")) {range ||= "today";query=query.replace("今天","");}
    for (const name of [...new Set(history.map(m=>m.author).filter(Boolean))]) {
      if (query.includes(name)) {author ||= name;query=query.replace(name,"");break;}
    }
    query=query.replace(/^(发的|发过的|发送的|分享的)/,"").trim();
    if (types[query]) {kind ||= query;query="";}
    const found=history.filter(m=>types[m.kind]
      && (!kind || kind==="全部" || kind===m.kind)
      && (!author || m.author===author)
      && (!range || (range==="last" ? m.date>=dateRange.from && m.date<=dateRange.to : m.date==="2026-12-03"))
      && (!query || matches(m.text,query)));
    return `<div class="section-title">${found.length} 项资料${range || author ? ` · ${[range==="last"?"上周":range==="today"?"今天":"",author].filter(Boolean).map(esc).join(" · ")}` : ""}</div>` +
      (found.map(m=>row(m.text,[m.author,m.time,m.kind].filter(Boolean).join(" · "),types[m.kind],"jump",route.id+"|"+m.id)).join("") || empty("没有符合条件的资料","file-text"));
  }

  function meeting(route, app) {
    const id = route.id || "team|voice-meeting";
    return `${head("语音转文字")}<div class="page-pad ex-page">
      <div class="ex-title"><h2>周末活动安排</h2><p>方悦 · 产品讨论组</p></div>
      <div class="panel ex-player">
        <audio id="ex-meeting-audio" controls preload="metadata" src="${audioFile}" aria-label="周末活动安排示例录音"></audio>
        <p class="subtle">示例转写文本。点击任一句可跳到对应的音频位置。</p>
      </div>
      ${transcript.map((sentence,i)=>`<button class="ex-transcript" ${action("ex-seek",String(i))}><span data-ex-time="${i}">0:${String(Math.round(sentenceStarts[i])).padStart(2,"0")}</span><strong>${sentence}</strong></button>`).join("")}
      <div class="actions">${button("定位原语音","jump",id,"secondary","message-circle")}</div></div>`;
  }

  function setupAudio(route) {
    if (route.name !== "exTranscript") { audio?.pause(); audio=null; return; }
    const current=document.getElementById("ex-meeting-audio");
    audio=current;
    const refresh=()=>{
      for(const [index,start] of cueTimes().entries()) {
        const item=document.querySelector(`[data-ex-time="${index}"]`);
        if (item) item.textContent="0:"+String(Math.round(start)).padStart(2,"0");
      }
    };
    current.addEventListener("loadedmetadata",refresh);
    if(current.readyState) refresh();
    current.addEventListener("timeupdate",()=>{
      const active=cueTimes().findLastIndex(start=>current.currentTime+0.06>=start);
      document.querySelectorAll(".ex-transcript").forEach((el,i)=>el.classList.toggle("playing",i===active));
    });
  }

  function cueTimes() { return sentenceStarts; }

  function eventPage(route, app) {
    const event = data(app).events[route.id || "weekend"];
    if (!event) return head("活动已移除");
    const name="我";
    const joined=event.joined.includes(name);
    return `${head("活动协作")}<div class="page-pad ex-page">
      <div class="ex-title"><h2>${esc(event.title)}</h2><p>群内协作小程序 · 选择时间，再确认报名</p></div>
      <div class="panel"><h3>哪个时间方便？</h3>${event.options.map((option,index)=>{
        const votes=event.votes[index];
        const own=votes.includes(name);
        const total=event.votes.reduce((sum,list)=>sum+list.length,0);
        const share=total ? Math.round(votes.length*100/total) : 0;
        return `<button class="ex-vote ${own?"picked":""}" aria-pressed="${own}" ${action("ex-vote",String(index))}><i style="width:${share}%"></i><span>${esc(option)}</span><strong>${votes.length} 票</strong></button>`;
      }).join("")}</div>
      <div class="panel"><div class="ex-between"><h3>报名名单</h3>${tag(`${event.joined.length} / ${event.capacity}`)}</div><p class="subtle" style="margin:8px 0">${event.joined.map(esc).join("、") || "还没有人报名"}</p>
      <button type="button" class="${joined?"secondary":"primary"} block" ${action("ex-join")} ${!joined&&event.joined.length>=event.capacity?"disabled":""}>${joined?"取消报名":event.joined.length>=event.capacity?"名额已满":"确认报名"}</button>
      ${event.demoCollaboration && event.joined.length<event.capacity ? `<div class="actions">${button("模拟群友报名","ex-demo-join",event.id,"secondary")}</div>`:""}</div>
      <div class="actions">${button("分享到聊天","ex-event-share",event.id,"primary","share-2")}${button("新建活动","nav","exEventNew","secondary","plus")}</div>
      ${app.state.walletEnabled && event.joined.length>=2 ? `<div class="panel">${row("用报名名单草拟分账","进入分账页后填写金额","wallet","ex-event-split",event.id)}</div>`:""}</div>`;
  }

  function eventNew(route) {
    const draft=route.draft || {};
    return `${head("新建群活动")}<div class="page-pad ex-page"><div class="panel">
      ${formText("ex-event-title","活动名称",draft.title||"","maxlength=28 placeholder='例如 周末露营'")}
      ${formText("ex-event-a","时间选项一",draft.first||"","maxlength=20 placeholder='例如 周六 10:00'")}
      ${formText("ex-event-b","时间选项二",draft.second||"","maxlength=20 placeholder='例如 周日 10:00'")}
      ${formText("ex-event-capacity","人数上限","4","type=number min=1 max=99")}
      ${button("创建活动","ex-create-event","","primary block")}
      </div></div>`;
  }

  function splitNew(route) {
    const fromEvent=Boolean(route.eventTitle);
    const candidates=fromEvent ? route.members : people;
    return `${head("发起群分账")}<div class="page-pad ex-page"><div class="ex-title"><h2>群内分账</h2><p>USDT · TON 主网 · 仅演示</p></div><div class="panel">
      ${formText("ex-bill-title","分账名称",fromEvent?route.eventTitle:"周末聚餐","maxlength=30")}
      ${formText("ex-bill-amount","总金额（USDT）",fromEvent?"":"88.00","inputmode=decimal maxlength=10")}
      <h3 style="margin-top:14px">选择参与成员</h3>
      ${candidates.map((name,index)=>`<label class="list-row"><span class="row-body"><strong>${esc(name)}</strong></span><input type="checkbox" name="ex-bill-member" value="${esc(name)}" ${fromEvent||index<3?"checked":""}></label>`).join("")}
      ${button("生成分账单","ex-create-bill",route.chat||"team","primary block")}
      </div></div>`;
  }

  function billPage(route, app) {
    const bill = data(app).bills[route.id];
    if (!bill) return head("分账单已移除");
    const settled=bill.members.filter(m=>m.status==="confirmed").length;
    return `${head("分账详情")}<div class="page-pad ex-page">
      <div class="ex-title"><h2>${esc(bill.title)}</h2><p>USDT · TON 主网 · 仅演示</p></div>
      <div class="panel ex-bill-total"><div class="ex-between"><span>总金额</span><strong>${money(bill.total)} USDT</strong></div>
      <div class="ex-between"><span>已到账人数</span>${tag(`${settled} / ${bill.members.length}`,settled===bill.members.length?"success":"")}</div></div>
      <div class="panel">${bill.members.map((member,index)=>`<div class="list-row ex-split-row"><span class="row-body"><strong>${esc(member.name)}</strong><small>${money(member.cents)} USDT</small></span>
        ${member.status==="confirmed"?tag("已到账","success"):member.status==="pending"?button("确认中","ex-bill-payment",String(index),"secondary"):button("模拟付款","ex-bill-payment",String(index),"secondary")}</div>`).join("")}</div>
      ${button("分享到聊天","ex-bill-share",bill.id,"primary block","share-2")}</div>`;
  }

  function render(route, app) {
    switch(route.name) {
      case "exMaterials": return materials(route,app);
      case "exTranscript": return meeting(route,app);
      case "exEvent": return eventPage(route,app);
      case "exEventNew": return eventNew(route);
      case "splitNew": return splitNew(route);
      case "splitDetail": return billPage(route,app);
      default: return null;
    }
  }

  function paymentState(app, trade, status) {
    const item=trade.split;
    const bill=item && data(app).bills[item.id];
    const member=bill?.members[item.index];
    if (!member || member.status==="confirmed") return;
    member.status=status;
    member.transactionId=trade.id;
  }

  function handle(act,value,app) {
    if (!act.startsWith("ex-")) return false;
    const route=app.route, model=data(app);
    const event=model.events[route.id||"weekend"];
    switch(act) {
      case "ex-material-kind": route.kind=value; app.render(); break;
      case "ex-seek": {
        if (!audio) return true;
        audio.currentTime=cueTimes()[Number(value)] || 0;
        audio.play().catch(()=>app.toast("无法播放示例音频"));
        break;
      }
      case "ex-vote": {
        const name="我",index=Number(value);
        const selected=event.votes[index]?.includes(name);
        event.votes=event.votes.map((list,i)=>i===index&&!selected?[...list,name]:list.filter(voter=>voter!==name));
        app.render(); break;
      }
      case "ex-join": {
        const name="我";
        if(event.joined.includes(name)) event.joined=event.joined.filter(voter=>voter!==name);
        else if(event.joined.length<event.capacity) event.joined.push(name);
        app.render(); break;
      }
      case "ex-demo-join": {
        const guest=people.find(person=>!event.joined.includes(person)&&person!==app.state.profileName);
        if(guest && event.joined.length<event.capacity){event.joined.push(guest);app.render();}break;
      }
      case "ex-event-split": if(event?.joined.length>=2)app.go("splitNew",{chat:"team",eventTitle:event.title+"分账",members:event.joined});break;
      case "ex-event-share": app.share(event.title,"群内协作 · 查看投票和报名",{event:{id:event.id}}); break;
      case "ex-create-event": {
        const title=ask("ex-event-title"),first=ask("ex-event-a"),second=ask("ex-event-b"),capacity=Number(ask("ex-event-capacity"));
        if(!title||!first||!second||first===second||!Number.isInteger(capacity)||capacity<1||capacity>99) {app.toast("请填写名称、两个不同时间，以及 1–99 的人数上限");break;}
        const id="event"+model.nextEvent++;
        model.events[id]={id,title,capacity,options:[first,second],votes:[[],[]],joined:[],demoCollaboration:Boolean(route.draft)};
        app.go("exEvent",{id});break;
      }
      case "ex-create-bill": {
        const title=ask("ex-bill-title"), amount=ask("ex-bill-amount").normalize("NFKC").replace("。","."), members=checked("ex-bill-member");
        const total=Math.round(Number(amount)*100);
        if(!title||!/^\d{1,6}(?:\.\d{1,2})?$/.test(amount)||members.length<2||total<members.length) {app.toast("请填写名称和有效金额，并至少选两位成员");break;}
        const id="split"+model.nextBill++, equal=Math.floor(total/members.length), remainder=total%members.length;
        model.bills[id]={id,title,total,chat:value,members:members.map((name,index)=>({name,cents:equal+(index<remainder?1:0),status:"unpaid"}))};
        app.go("splitDetail",{id});break;
      }
      case "ex-bill-share": {
        const bill=model.bills[value]; if(bill)app.share(bill.title,"群分账 · "+money(bill.total)+" USDT",{split:{id:bill.id}});
        break;
      }
      case "ex-bill-payment": {
        const bill=model.bills[route.id],member=bill?.members[Number(value)];
        if(!member)break;
        if(member.status!=="unpaid") app.go("walletStatus",{id:member.transactionId});
        else app.go("walletPayment",{amount:money(member.cents),note:bill.title,recipient:"分账发起人 · "+app.state.profileName,split:{id:bill.id,index:Number(value)}});
        break;
      }
    }
    return true;
  }

  function handleField(el,app) {
    const props={"materials-query":"query","materials-author":"author","materials-date":"range"};
    if(app.route.name!=="exMaterials"||!props[el.id])return;
    app.route[props[el.id]]=el.value;
    document.getElementById("materials-results").innerHTML=materialResults(app.route,app);
  }

  window.extrasUI={render,handle,handleField,setupAudio,paymentState};
})();
