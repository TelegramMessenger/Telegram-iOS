(() => {
  "use strict";

  const workflows = {
    digest:{title:"群聊简报",icon:"message-circle",description:"汇总授权群聊的近期消息，附原消息链接，并生成可编辑回复草稿。",scopes:[["team","产品讨论组"],["photo","周末摄影小组"]]},
    filing:{title:"群文件归档",icon:"archive",description:"将授权群里的文件与链接自动加入本地收藏，重复内容只保存一次。",scopes:[["team","产品讨论组"],["photo","周末摄影小组"]]},
    media:{title:"频道追踪",icon:"video",description:"把指定订阅频道的新帖整理成带出处的待阅简报。",scopes:[["onchain","链上说明"],["city","城市慢镜头"],["field","周末自然课"]]},
    activity:{title:"活动跟进",icon:"calendar",description:"跟踪活动报名人数，准备可以编辑的群提醒。",scopes:[]},
    wallet:{title:"钱包状态监测",icon:"wallet",description:"读取模拟交易金额和状态，在确认结果变化时更新报告。",scopes:[["wallet","当前示例钱包 · 只读"]]}
  };
  const scopeModes={manual:"仅手动运行",auto:"有新变化时自动运行"};
  const byTime=new Intl.DateTimeFormat("zh-CN",{month:"numeric",day:"numeric",hour:"2-digit",minute:"2-digit",hour12:false});
  const model = app => app.state.delegation ??= {grants:{},reports:[],log:[],next:1};
  const stamp = value => byTime.format(new Date(value));
  const smallButton = (label,act,value="",color="secondary") => button(label,act,value,color);
  const reportLink = (title,description,iconName,act,value) => row(title,description,iconName,act,value);

  function choices(id,app) {
    if(id==="activity") {
      const seed=[["weekend","周六去哪儿？"]];
      const events=Object.values(app.state.extras?.events||{}).map(event=>[event.id,event.title]);
      return events.length?events:seed;
    }
    return workflows[id]?.scopes||[];
  }

  function scopeLabel(id,scope,app) {
    return choices(id,app).find(([value])=>value===scope)?.[1] || scope;
  }

  function authorized(id,grant,app) {
    return Boolean(grant&&!grant.revoked&&grant.expiry>Date.now()&&(id!=="wallet"||app.state.walletEnabled));
  }

  function historyLine(chat, message) {
    return {title:message.text, text:[message.author,message.kind,message.time].filter(Boolean).join(" · "),action:"jump",value:chat+"|"+message.id};
  }

  function capture(id,grant,app) {
    const scope=grant.scope;
    if(id==="digest"||id==="filing") {
      const scoped=app.state.history[scope]||[];
      const items=id==="filing"?scoped.filter(m=>m.kind==="文件"||m.kind==="链接"):scoped.slice(-6);
      const lines=items.map(message=>historyLine(scope,message));
      return {key:items.map(m=>m.id).join("|"),lines, items,draft:id==="digest"&&items.length?`我整理了群里最近的 ${items.length} 条消息。请确认后续事项，资料和讨论可以回到原消息查看。`:null,chat:scope};
    }
    if(id==="media") {
      const posts=window.discoverUI?.delegatedPosts(scope,app)||[];
      return {key:posts.map(p=>p.id).join("|"),lines:posts.map(p=>({title:p.title,text:p.name+" · "+p.time,action:"dc-source-post",value:p.id}))};
    }
    if(id==="activity") {
      const event=app.state.extras?.events?.[scope] || (scope==="weekend"?{id:"weekend",title:"周六去哪儿？",capacity:4,joined:["周雨桐","林一帆"]}:null);
      if(!event)return {key:"none",lines:[]};
      return {key:event.joined.join("|"),chat:"team",draft:`「${event.title}」目前 ${event.joined.length}/${event.capacity} 人已报名。想参加的群友可以打开活动卡报名。`,lines:[{title:event.title,text:`${event.joined.length} / ${event.capacity} 人已报名`,action:"eventCard",value:event.id}]};
    }
    const transactions=window.walletMini?.delegatedTransactions(app)||[];
    return {key:transactions.map(t=>t.id+":"+t.status).join("|"),lines:transactions.map(t=>({title:(t.incoming?"收款 ":"付款 ")+t.amount.toFixed(2)+" USDT",text:t.status==="pending"?"链上确认中":t.incoming?"已到账":"已确认",action:"ai-wallet-source",value:t.id}))};
  }

  function log(app, label, note) {
    const state=model(app);
    state.log.unshift({label,note,time:Date.now()});
    state.log=state.log.slice(0,60);
  }

  function execute(id,app,manual=false) {
    const state=model(app),grant=state.grants[id],workflow=workflows[id];
    if(!workflow||!authorized(id,grant,app)||grant.paused)return false;
    const result=capture(id,grant,app);
    if(result.key===grant.lastKey)return false;
    grant.lastKey=result.key;
    let filed=0;
    if(id==="filing")for(const message of result.items) {
      if(app.state.saved.some(item=>item.chat===grant.scope&&item.id===message.id))continue;
      app.state.saved.push({text:message.text,kind:message.kind,id:message.id,chat:grant.scope});
      filed++;
    }
    const source=scopeLabel(id,grant.scope,app);
    const note=id==="filing"?`新归档 ${filed} 项 · 检查 ${result.lines.length} 项`:`生成 ${result.lines.length} 条记录`;
    state.reports.unshift({id:"run"+state.next++,workflow:id,title:workflow.title,scope:grant.scope,source,time:Date.now(),note,lines:result.lines,draft:result.draft,chat:result.chat,done:false});
    state.reports=state.reports.slice(0,35);
    log(app,manual?"手动执行":"自动执行",workflow.title+" · "+source+" · "+note);
    return true;
  }

  function tick(app) {
    const state=app.state.delegation;
    if(!state)return;
    for(const [id,grant] of Object.entries(state.grants)) {
      if(grant.revoked)continue;
      if(grant.expiry<=Date.now()&&!grant.expiredLogged){
        grant.expiredLogged=true;log(app,"授权到期",workflows[id].title);continue;
      }
      if(grant.mode==="auto")execute(id,app);
    }
  }

  function navigation(active) {
    return `<div class="ex-chips">${[["commands","代办任务"],["inbox","待处理"],["audit","执行记录"]].map(([value,label])=>`<button class="chip" aria-pressed="${active===value}" ${action("delegate-tab",value)}>${label}</button>`).join("")}</div>`;
  }

  function commandCenter(route,app) {
    const state=model(app),tab=route.tab||"commands";
    let list="";
    if(tab==="audit"){
      list=state.log.map(item=>`<div class="panel dg-item"><strong>${esc(item.label)}</strong><p class="subtle">${esc(item.note)}</p><time class="subtle">${stamp(item.time)}</time></div>`).join("")||empty("暂无授权或执行记录","history");
    } else if(tab==="inbox"){
      list=state.reports.map(report=>`<div class="panel dg-item">${reportLink(report.title,`${report.source} · ${report.done?"已处理":"待查看"} · ${report.note}`,workflows[report.workflow].icon,"delegate-report",report.id)}</div>`).join("")||empty("授权并运行一个任务后，结果会出现在这里。","bookmark");
    } else {
      list=Object.entries(workflows).filter(([id])=>id!=="wallet"||app.state.walletEnabled).map(([id,workflow])=>{
        const grant=state.grants[id], active=authorized(id,grant,app);
        const status=active?(grant.paused?"已暂停":scopeModes[grant.mode]):grant?.revoked?"已撤销":grant?"已过期":"待授权";
        return `<div class="panel dg-item"><div class="dg-row"><div class="row-icon">${icon(workflow.icon)}</div><strong>${workflow.title}</strong><span class="dg-tag">${status}</span></div>
          <p class="subtle">${workflow.description}</p>
          ${active?`<p class="subtle">范围：${esc(scopeLabel(id,grant.scope,app))} · 到期 ${stamp(grant.expiry)}</p>`:""}
          <div class="actions">${smallButton(active?"管理授权":"配置授权","delegate-config",id,active?"secondary":"primary")}
          ${active&&!grant.paused?smallButton("立即运行","delegate-run",id):""}</div></div>`;
      }).join("");
    }
    const pending=state.reports.filter(report=>!report.done).length;
    return `${head("任务与授权")}<div class="page-pad ai-page dg-page"><h2>助理工作台</h2><p class="subtle">为每项代办选择范围和时限。当前原型仅使用本地示例。</p>
      ${navigation(tab)}${tab==="commands"?`<div class="dg-meta">${reportLink("待处理结果",pending+" 项待查看","bookmark","delegate-tab","inbox")}</div>${window.businessUI?.assistantPermissions(app)||""}`:""}${list}</div>`;
  }

  function config(route,app) {
    const id=route.id,workflow=workflows[id],grant=model(app).grants[id];
    if(!workflow)return commandCenter(route,app);
    const active=authorized(id,grant,app);
    return `${head("授权设置")}<div class="page-pad ai-page dg-page"><h2>${workflow.title}</h2><p class="subtle">${workflow.description}</p>
      <div class="panel dg-settings">
        <label class="field">允许访问的范围<select id="delegate-scope">${choices(id,app).map(([value,title])=>`<option value="${esc(value)}" ${grant?.scope===value?"selected":""}>${esc(title)}</option>`).join("")}</select></label>
        <label class="field">执行方式<select id="delegate-mode">${Object.entries(scopeModes).map(([value,label])=>`<option value="${value}" ${grant?.mode===value?"selected":""}>${label}</option>`).join("")}</select></label>
        <label class="field">授权时长<select id="delegate-duration"><option value="1">1 小时</option><option value="24">24 小时</option><option value="168">7 天</option></select></label>
        <p class="subtle">${id==="wallet"?"钱包授权只读取示例交易状态。":"执行结果保存在本机。需发送的内容会生成草稿。"} 自动任务随原型打开而运行。</p>
        ${smallButton(active?"更新授权":"确认授权","delegate-grant",id,"primary block")}
      </div>
      ${active?`<div class="actions">${smallButton(grant.paused?"恢复任务":"暂停任务","delegate-pause",id)}${smallButton("撤销授权","delegate-revoke",id,"danger")}</div>`:""}
      </div>`;
  }

  function reportPage(route,app) {
    const state=model(app),report=state.reports.find(item=>item.id===route.id);
    if(!report)return commandCenter({tab:"inbox"},app);
    const grant=state.grants[report.workflow], active=authorized(report.workflow,grant,app)&&grant.scope===report.scope;
    if(report.workflow==="wallet"&&!app.state.walletEnabled)return `${head("任务结果")}${empty("钱包入口已关闭","lock")}`;
    return `${head("任务结果")}<div class="page-pad ai-page dg-page"><h2>${esc(report.title)}</h2><p class="subtle">${esc(report.source)} · ${stamp(report.time)} · ${esc(report.note)}</p>
      <div class="panel dg-item">${report.lines.map(line=>reportLink(line.title,line.text,workflows[report.workflow].icon,line.action,line.value)).join("")||empty("本次没有可整理的内容","archive")}</div>
      ${report.draft?`<label class="field">回复草稿<textarea id="delegate-draft" rows="4" maxlength="500">${esc(report.draft)}</textarea></label>${active?smallButton("填入聊天输入框","delegate-draft",report.id,"primary block"):"<p class='subtle'>授权已结束，可以查看历史结果。</p>"}`:""}
      <div class="actions">${smallButton(report.done?"恢复待处理":"标为已处理","delegate-done",report.id)}${smallButton("删除结果","delegate-delete",report.id,"danger")}</div></div>`;
  }

  function render(route,app) {
    if(route.name==="assistantCommands")return commandCenter(route,app);
    if(route.name==="assistantGrant")return config(route,app);
    if(route.name==="assistantReport")return reportPage(route,app);
    return null;
  }

  function handle(act,value,app) {
    if(!act.startsWith("delegate-"))return false;
    const state=model(app), grant=state.grants[value];
    const report=state.reports.find(item=>item.id===value);
    const workflow=workflows[value];
    switch(act){
      case "delegate-tab": app.route.tab=value;app.render();break;
      case "delegate-config": if(workflow&&(value!=="wallet"||app.state.walletEnabled))app.go("assistantGrant",{id:value});break;
      case "delegate-grant": {
        const scope=document.querySelector("#delegate-scope")?.value;
        const mode=document.querySelector("#delegate-mode")?.value;
        const hours=Number(document.querySelector("#delegate-duration")?.value);
        if(!workflow||!choices(value,app).some(([option])=>option===scope)||!(mode in scopeModes)||![1,24,168].includes(hours))break;
        state.grants[value]={scope,mode,expiry:Date.now()+hours*3_600_000,lastKey:grant?.scope===scope?grant.lastKey:undefined};
        log(app,"已授权",workflow.title+" · "+scopeLabel(value,scope,app)+" · "+hours+" 小时");
        app.back();break;
      }
      case "delegate-run":
        if(execute(value,app,true)){app.route.tab="inbox";app.render();}
        else app.toast("当前没有新变化，已有结果可在待处理中查看");
        break;
      case "delegate-pause":
        if(authorized(value,grant,app)){
          grant.paused=!grant.paused;log(app,grant.paused?"已暂停":"已恢复",workflow.title);app.render();
        }break;
      case "delegate-revoke":
        if(authorized(value,grant,app)){grant.revoked=true;log(app,"已撤销授权",workflow.title);app.back();}
        break;
      case "delegate-report": if(report)app.go("assistantReport",{id:value});break;
      case "delegate-done": if(report){report.done=!report.done;app.render();}break;
      case "delegate-delete": if(report){state.reports=state.reports.filter(item=>item!==report);app.back();}break;
      case "delegate-draft": {
        if(!report||!authorized(report.workflow,state.grants[report.workflow],app)||state.grants[report.workflow].scope!==report.scope)break;
        const text=document.querySelector("#delegate-draft")?.value.trim();
        if(!text){app.toast("请填写草稿");break;}
        app.state.chatDrafts[report.chat]=text;
        app.state.voice[report.chat]=false;
        openChat(report.chat);
        document.querySelector("#chat-input")?.focus();
        app.toast("已填入草稿，请核对后发送");
        break;
      }
      default:return false;
    }
    return true;
  }

  window.delegationUI={render,handle,tick};
})();
