(() => {
  "use strict";

  const guide = [
    {time:0,title:"核对币种和网络",text:"发送前确认双方使用 TON 主网，收款信息标明 USDT。"},
    {time:4,title:"看实际费用",text:"网络费用和代付条件以钱包确认页为准。示例费率不会自动应用到每笔交易。"},
    {time:8,title:"等待链上确认",text:"提交交易后先显示「确认中」。确认后再更新交易状态。"}
  ];
  const helper = (app) => app.state.assistant ??= {later:[], memory:[], next:1};
  const btn = (label,act,value="",variant="secondary") => button(label,act,value,variant);
  const contentTitle = (title,subtitle) => `<div class="ai-title"><span class="ai-mark">${icon("sparkles")}</span><div><h2>${esc(title)}</h2><p>${esc(subtitle)}</p></div></div>`;

  function context(app, spec) {
    if (spec.kind==="chat") {
      const history=app.state.history[spec.chat]||[];
      const messages=spec.messages ?? history.slice(Math.max(0,history.length-(spec.count||3)));
      return {title:spec.label||"聊天消息",source:(spec.count||3)===3?"最近 3 条消息":"最近 6 条消息",messages};
    }
    if (spec.kind==="message") {
      const selected=(app.state.history[spec.chat]||[]).find(m=>m.id===spec.id);
      return {title:"当前消息",source:"仅这一条消息",messages:spec.messages ?? (selected?[selected]:[])};
    }
    if (spec.kind==="media") return {title:spec.post.title,source:`${spec.post.name} · ${spec.post.time}`};
    if (spec.kind==="wallet") return {title:"交易解读",source:"仅这笔交易的金额、费用和状态"};
    return {title:"问一问",source:"仅发送你输入的问题"};
  }

  function overlay(app, spec) {
    const data=context(app,spec);
    const options=spec.kind==="chat" ? `<label class="field">聊天范围<select id="ai-range"><option value="3" ${spec.count!==6?"selected":""}>最近 3 条消息</option><option value="6" ${spec.count===6?"selected":""}>最近 6 条消息</option></select></label>` : "";
    return `${contentTitle(data.title,"仅自己可见 · 本地演示")}
      <div class="ai-scope">${icon("shield")}<span>${esc(data.source)}</span></div>
      ${options}
      ${data.messages?.length ? `<details class="ai-context"><summary>查看包含的消息 · ${data.messages.length} 条</summary><ul>${data.messages.map(m=>`<li>${esc(m.text)}</li>`).join("")}</ul></details>`:""}
      <label class="field">向助理提问<textarea id="ai-question" rows="2" maxlength="240" placeholder="输入一个问题">${esc(spec.question||"")}</textarea></label>
      ${btn("生成示例回答","ai-answer","","primary block")}`;
  }

  function answer(app,spec) {
    const question=(spec.question||"").trim();
    const source=context(app,spec);
    if(spec.kind==="media"&&spec.post.id==="ton-guide") {
      return {heading:"USDT 转账前核对三件事",intro:"这是一条原型内的教学短片。以下要点来自视频画面。",lines:guide.map(c=>({...c,act:"ai-video-clip",value:String(c.time)})),share:true,original:true};
    }
    if(spec.kind==="media") {
      return {heading:"频道内容摘要",intro:spec.post.body,lines:[{title:"频道原帖",text:source.source,act:"dc-source-post",value:spec.post.id}],share:true,original:true};
    }
    if(spec.kind==="wallet") {
      const t=spec.trade;
      const amount=new Intl.NumberFormat("zh-CN",{minimumFractionDigits:2,maximumFractionDigits:2});
      return {heading:"这笔交易发生了什么",intro:`方向：${t.incoming?"收款":"付款"} · 状态：${t.status==="pending"?"链上确认中":t.incoming?"已到账":"已确认"}`,
        lines:[{title:"交易金额",text:amount.format(t.amount)+" USDT · TON 主网"},{title:"手续费",text:amount.format(t.fee)+" USDT"},{title:"交易详情",text:"查看原钱包记录",act:"ai-wallet-source",value:t.id}]};
    }
    if(spec.kind==="chat"||spec.kind==="message") {
      const selected=source.messages;
      const hasVoice=selected.some(m=>m.transcript);
      const lines=selected.map(m=>({title:m.author||"聊天消息",text:m.transcript?"周六上午十点在地铁站汇合；下雨改到附近咖啡馆。":m.text,act:"jump",value:spec.chat+"|"+m.id}));
      return {heading:"聊天要点",intro:lines.length?`已整理你选定的 ${lines.length} 条内容，点击任一条即可回到原消息。`:"这个范围暂无可引用的消息。",lines,draft:hasVoice?"收到，周六上午十点地铁站见。下雨的话改到附近咖啡馆。":"收到，我先看一下，有进展再跟大家同步。",event:hasVoice};
    }
    if(/找.*文件|报价表|资料库/.test(question)) return {heading:"打开群聊资料库",intro:"可以按日期、发送者和文件类型组合查找。",lines:[{title:"产品讨论组",text:"定位你需要的原消息",act:"materials",value:"team"}]};
    if(/USDT|TON|手续费/i.test(question)) return {heading:"先核对网络和费用",intro:"USDT 的币种标签和 TON 主网标签要一起核对，交易费用以签名前的钱包页面为准。",lines:[{title:"教学短片",text:"USDT 转账前核对三件事",act:"dc-source-post",value:"ton-guide"}]};
    return {heading:"这个问题暂无本地示例",intro:"可以试试「帮我找群里的报价表」或「TON 转账需要核对什么？」。",lines:[]};
  }

  function answerPage(app,route) {
    const spec=route.spec;
    if(!spec)return home(app);
    const result=answer(app,spec);
    return `${head("AI 助理")}<div class="page-pad ai-page">
      ${contentTitle(result.heading,"示例回答 · 仅自己可见")}
      <div class="panel ai-answer">
        <p>${esc(result.intro)}</p>
        ${result.lines.map(line=>line.act?row(line.title,line.text,line.time!=null?"play":"link",line.act,line.value):`<div class="ai-answer-line"><strong>${esc(line.title)}</strong><p>${esc(line.text)}</p></div>`).join("")}
      </div>
      <div class="actions">${spec.kind!=="wallet"?btn("稍后处理","ai-save"):""}${result.share?btn("分享解读卡","ai-share","","primary"):""}${result.original?btn("查看原帖","dc-source-post",spec.post.id):""}</div>
      ${result.draft?`<label class="field">回复草稿<textarea id="ai-reply" rows="3" maxlength="500">${esc(result.draft)}</textarea></label>${btn("填入聊天输入框","ai-draft","","primary block")}`:""}
      ${result.event?`<div class="panel ai-next">${row("生成活动草稿","将语音里的安排填入活动小程序","calendar","ai-event")}</div>`:""}
      ${spec.kind==="media"&&spec.post.id==="ton-guide"?`<div class="panel ai-next">${row("打开群聊示例","从语音安排生成报名活动","message-circle","ai-group-demo")}</div>`:""}
      </div>`;
  }

  function home(app, tab="ask") {
    const model=helper(app);
    const options=[["ask","问一问"],["later","稍后处理"],["memory","我的记忆"]];
    const tabs=`<div class="ex-chips">${options.map(([value,label])=>`<button class="chip" aria-pressed="${tab===value}" ${action("ai-tab",value)}>${label}</button>`).join("")}</div>`;
    let section="";
    if(tab==="ask") {
      section=`<div class="panel ai-start">${row("问一问","找资料、了解术语","message-circle","ai-open","personal")}${row("解读频道视频","看摘要、出处和视频时间点","video","ai-guide")}${row("整理最近的群消息","先确认读取范围","users","ai-group-demo")}</div>`;
    } else if(tab==="later") {
      const customers=window.businessUI?.assistantPending(app)||"";
      const items=model.later.map(item=>{
        const result=answer(app,item.spec);
        return `<div class="panel ai-item">${row(result.heading,item.done?"已完成":"待处理","bookmark","ai-later-open",item.id)}<div class="actions">${btn(item.done?"恢复待处理":"标为完成","ai-later-toggle",item.id)}${btn("移除","ai-later-delete",item.id)}</div></div>`;
      }).join("");
      section=customers+items || empty("没有待处理内容。可以从示例回答保存。","bookmark");
    } else {
      section=`<div class="panel ai-memory"><p class="subtle">只记住你主动添加的内容。记忆仅保存在本浏览器。</p><label class="field">想记住什么？<textarea id="ai-memory-text" maxlength="180" rows="2" placeholder="例如：周末活动时间用 24 小时制"></textarea></label>${btn("同意并记住","ai-memory-add","","primary block")}</div>` +
        model.memory.map(item=>`<div class="panel ai-item"><p>${esc(item.text)}</p><div class="actions">${btn("删除这条记忆","ai-memory-delete",item.id,"danger")}</div></div>`).join("");
    }
    return `${head("我的 AI 助理")}<div class="page-pad ai-page">${contentTitle("我的 AI 助理","整理聊天、解读内容、起草下一步")}<div class="panel">${row("任务与授权","设置自动代办、访问范围和有效期","shield","nav","assistantCommands")}</div>${tabs}${section}</div>`;
  }

  function render(route,app) {
    if (route.name==="assistant") return home(app,route.tab);
    if (route.name==="assistantAnswer") return answerPage(app,route);
    return null;
  }

  function open(app,spec) {
    app.openOverlay("assistant",{spec});
  }

  function handle(act,value,app) {
    if(!act.startsWith("ai-"))return false;
    const route=app.route,model=helper(app);
    const spec=route.spec;
    switch(act) {
      case "ai-open":
        open(app,value==="personal"?{kind:"personal"}:value==="chat"?{kind:"chat",chat:route.id,label:chatById[route.id]?.name,question:"帮我整理聊天要点"}:{kind:"message",chat:route.id,id:value,question:"这条消息讲了什么？"});break;
      case "ai-guide": window.discoverUI?.handle("dc-ai","ton-guide",app);break;
      case "ai-group-demo":
        openChat("team");open(app,{kind:"chat",chat:"team",label:"产品讨论组",question:"帮我整理群聊要点"});break;
      case "ai-range": {
        const current=app.overlay?.spec;if(!current)break;
        open(app,{...current,count:Number(value),question:document.getElementById("ai-question")?.value});break;
      }
      case "ai-answer": {
        const current=app.overlay?.spec, question=document.getElementById("ai-question")?.value.trim();
        if(!current||!question){app.toast("先输入一个问题");break;}
        app.go("assistantAnswer",{spec:{...current,question,messages:context(app,current).messages}});break;
      }
      case "ai-tab": route.tab=value;app.render();break;
      case "ai-video-clip": window.discoverUI?.openClip(spec.post.id,Number(value),app);break;
      case "ai-wallet-source": app.go("walletStatus",{id:value});break;
      case "ai-share": {
        const result=answer(app,spec);
        app.share("AI 解读 · "+spec.post.title,[result.heading,...result.lines.map(line=>line.title+"："+line.text)].join("\n"),{
          aiCard:{source:context(app,spec).source,id:spec.post.id,summary:result.lines.map(line=>line.title+"："+line.text).join("\n")}
        });
        break;
      }
      case "ai-save": {
        const key=[spec.kind,spec.post?.id,spec.chat,spec.id,spec.question].join("|");
        if(!model.later.some(item=>item.key===key)) model.later.unshift({id:"todo-"+model.next++,key,spec});
        app.save();app.toast("已加入稍后处理");break;
      }
      case "ai-later-open": {const item=model.later.find(i=>i.id===value);if(item)app.go("assistantAnswer",{spec:item.spec});break;}
      case "ai-later-toggle": {const item=model.later.find(i=>i.id===value);if(item){item.done=!item.done;app.render();}break;}
      case "ai-later-delete": model.later=model.later.filter(i=>i.id!==value);app.render();break;
      case "ai-memory-add": {
        const text=document.getElementById("ai-memory-text")?.value.trim();
        if(!text){app.toast("请输入要保存的记忆");break;}
        model.memory.unshift({id:"memory-"+model.next++,text});app.render();app.toast("已保存在当前浏览器");break;
      }
      case "ai-memory-delete": model.memory=model.memory.filter(i=>i.id!==value);app.render();break;
      case "ai-draft": {
        const text=document.getElementById("ai-reply")?.value.trim();
        if(!text){app.toast("请先填写草稿");break;}
        app.state.chatDrafts[spec.chat]=text;
        app.state.voice[spec.chat]=false;
        openChat(spec.chat);document.getElementById("chat-input")?.focus();
        app.toast("草稿已填入，可编辑后发送");break;
      }
      case "ai-event": app.go("exEventNew",{draft:{title:"滨江周末活动",first:"周六 10:00 · 地铁站",second:"下雨备选 · 附近咖啡馆"}});break;
      default:return false;
    }
    return true;
  }

  window.assistantUI={render,overlay,open,handle};
})();
