(() => {
  "use strict";

  const modeLabels={voice:"语音通话",video:"视频通话",group:"群组通话",live:"频道直播"};
  const model=app=>app.state.nativeCalling??={log:[],next:1,secret:{}};
  const getChat=id=>chatById[id]||chatById.zhou;
  const active=app=>app.route.name==="nativeCall"?app.route.call:null;
  const ctl=(caption,act,value,variant="secondary",glyph="")=>button(caption,act,value,variant,glyph);
  let timer;

  function start(app,id,mode="voice",phase="outgoing") {
    const account=model(app);
    const call={id:"call-"+account.next++,peer:id,mode,phase,mic:true,camera:mode==="video",facing:"front",output:"听筒",sharing:false,raised:false,started:null};
    app.go("nativeCall",{call});
  }

  function contacts(app,mode) {
    return `${head(mode==="live"?"选择直播频道":mode==="group"?"选择群组":"联系谁？")}<div class="page-pad">
      ${availableChats().filter(c=>c.type===(mode==="live"?"频道":mode==="group"?"群组":"联系人")).map(c=>row(c.name,c.members||"@"+c.alias,"phone","nv-start",mode+"|"+c.id)).join("")||empty("没有可选择的会话","phone")}</div>`;
  }

  function history(app) {
    const entries=model(app).log;
    const old=[{peer:"zhou",mode:"voice",summary:"已结束 · 昨天"},{peer:"lin",mode:"voice",summary:"已结束 · 周一"}];
    return `${head("通话记录")}<div class="page-pad nv-page">
      <div class="panel">${row("发起语音通话","选择联系人","phone","nv-contacts","voice")}
      ${row("发起视频通话","选择联系人","video","nv-contacts","video")}
      ${row("群组通话","选择群聊","users","nv-contacts","group")}
      ${row("频道直播","选择频道","video","nv-contacts","live")}</div>
      <div class="panel">${row("模拟来电","体验接听、拒接和未接来电","phone","nv-incoming","zhou")}</div>
      <div class="section-title">最近通话</div><div class="panel">
      ${[...entries,...old].map(call=>row(getChat(call.peer).name,modeLabels[call.mode]+" · "+call.summary,call.mode==="video"?"video":"phone","nv-start",call.mode+"|"+call.peer)).join("")}</div></div>`;
  }

  function displayDuration(seconds) {
    return String(Math.floor(seconds/60)).padStart(2,"0")+":"+String(seconds%60).padStart(2,"0");
  }

  function callPage(call) {
    const chat=getChat(call.peer), connected=call.phase==="connected";
    const kind=modeLabels[call.mode], group=call.mode==="group", live=call.mode==="live";
    const status=connected?(live?"直播中":group?"群组通话中":"通话中"):call.phase==="incoming"?"语音来电":live?"准备开始直播":group?"准备加入群组通话":"等待对方接听";
    const names=[getChat("zhou"),getChat("lin"),getChat("fang")];
    const elapsed=call.started?Math.max(0,Math.floor((Date.now()-call.started)/1000)):0;
    return `<div class="full-screen nv-call"><header class="page-head">${ib("arrow-left","返回并结束","nv-end")}<h1>${kind}</h1><span class="spacer"></span></header>
      <div class="nv-body"><div class="nv-identity">${avatar(chat,"big")}<h2>${esc(chat.name)}</h2><p>${status}${connected?` · <span id="nv-elapsed">${displayDuration(elapsed)}</span>`:""}</p></div>
      ${connected&&(group||live)?`<div class="nv-people">${names.map((c,i)=>`<div>${avatar(c,"tiny")}<span>${esc(c.name)}</span><small>${i===0?"正在说话":"已静音"}</small></div>`).join("")}</div>`:""}
      ${connected&&call.camera?`<div class="nv-preview">${icon("video")}<span>${call.facing==="front"?"前置":"后置"}摄像头 · 模拟预览</span></div>`:""}
      ${connected&&call.sharing?`<div class="inline-status">正在共享屏幕 · 仅演示</div>`:""}
      <p class="subtle nv-note">演示通话 · 没有访问麦克风、摄像头或屏幕。</p></div>
      <div class="nv-controls">
      ${!connected?`<div class="actions">${ctl(call.phase==="incoming"?"拒接":"取消","nv-end","","danger","phone")}
      ${ctl(call.phase==="incoming"?"接听":live?"开始直播":group?"加入通话":"模拟对方接听","nv-connect","","primary","phone")}</div>`:
      `<div class="nv-control-grid">
      ${ctl(call.mic?"静音":"取消静音","nv-toggle","mic","secondary","mic")}
      ${ctl(call.camera?"关闭视频":"开启视频","nv-toggle","camera","secondary","video")}
      ${ctl(call.output,"nv-audio","","secondary","volume-2")}
      ${call.camera?ctl("切换摄像头","nv-flip","","secondary","camera"):""}
      ${group?ctl(call.raised?"放下手":"举手发言","nv-toggle","raised","secondary","user"):""}
      ${(group||live||call.mode==="video")?ctl(call.sharing?"停止分享":"共享屏幕",call.sharing?"nv-toggle":"nv-share-permission","sharing","secondary","share"):""}
      ${group||live?ctl("邀请成员","nv-invite","","secondary","user-plus"):""}
      </div>${ctl("结束通话","nv-end","","danger block","phone")}`}</div></div>`;
  }

  function devicePage(route) {
    const output=route.call.output;
    return `${head("音频输出")}<div class="page-pad"><div class="panel">
      ${["听筒","扬声器","蓝牙耳机"].map(v=>row(v,output===v?"当前选择":"模拟音频设备","volume-2","nv-output",v)).join("")}</div></div>`;
  }

  function sharePage() {
    return `${head("共享屏幕")}<div class="page-pad"><div class="panel nv-permission"><h2>开始共享屏幕？</h2><p>参会者可以看到正在共享的内容。本演示只显示共享状态。</p><div class="actions">${ctl("取消","back","","secondary")}${ctl("开始共享","nv-share-confirm","","primary","share")}</div></div></div>`;
  }

  function secretFor(id,app) {return app.state.nativeCalling?.secret[id];}
  function register(app) {
    for(const [id,secret] of Object.entries(app.state.nativeCalling?.secret||{})) {
      if(chatById[id])continue;
      const other=getChat(secret.peer);
      const chat={...other,id,type:"秘密聊天",text:"仅在当前设备演示",unread:0,muted:false,pinned:false};
      chats.push(chat);chatById[id]=chat;
    }
  }

  function secretIntro(route) {
    return `${head("新建秘密聊天")}<div class="page-pad"><div class="panel nv-permission"><h2>${esc(getChat(route.id).name)}</h2><p>演示原生秘密聊天的独立会话和自毁计时。HTML 消息仅保存在本地示例中。</p><div class="actions">${ctl("开始秘密聊天","nv-secret-create",route.id,"primary","lock")}</div></div></div>`;
  }

  function secretSettings(route,app) {
    const secret=secretFor(route.id,app);
    return `${head("秘密聊天设置")}<div class="page-pad">
      <div class="panel"><div class="section-title">新消息自毁计时</div>
      ${[0,5,10,30,60].map(seconds=>row(seconds?seconds+" 秒":"关闭",secret?.timeout===seconds?"当前选择":"从模拟已读开始计时","clock","nv-secret-time",String(seconds))).join("")}</div></div>`;
  }

  function chatInfo(chat,app) {
    const secret=secretFor(chat.id,app);
    if(secret)return `<div class="inline-status">秘密聊天演示 · ${secret.timeout?"自毁 "+secret.timeout+" 秒":"自毁计时关闭"} ${ctl("设置","nv-secret-settings",chat.id,"link-btn")}</div>`;
    return "";
  }

  function afterRender(route,app) {
    clearInterval(timer);
    const call=active(app);
    if(call?.phase==="connected"){
      timer=setInterval(()=>{
        if(app.route!==route){clearInterval(timer);return;}
        const label=document.getElementById("nv-elapsed");
        if(label)label.textContent=displayDuration(Math.max(0,Math.floor((Date.now()-call.started)/1000)));
      },1000);
    }else if(route.name==="chat"&&secretFor(route.id,app)){
      timer=setInterval(()=>{
        if(app.route!==route){clearInterval(timer);return;}
        const previous=app.state.history[route.id]||[];
        const now=Date.now(), remaining=previous.filter(message=>!message.expiresAt||message.expiresAt>now);
        if(remaining.length!==previous.length){app.state.history[route.id]=remaining;app.render();}
      },1000);
    }
  }

  function messageExpiry(id,app) {
    const timeout=secretFor(id,app)?.timeout;
    return timeout?Date.now()+timeout*1000:undefined;
  }

  function render(route,app){
    switch(route.name){
      case "calls":return history(app);
      case "nativeCallContacts":return contacts(app,route.mode);
      case "nativeCall":return callPage(route.call);
      case "nativeCallAudio":return devicePage(route);
      case "nativeCallShare":return sharePage();
      case "nativeSecretIntro":return secretIntro(route);
      case "nativeSecretSettings":return secretSettings(route,app);
      default:return null;
    }
  }

  function finish(app,call){
    const summary=call.phase==="connected"?"已结束 · "+displayDuration(Math.max(0,Math.floor((Date.now()-call.started)/1000))):call.phase==="incoming"?"已拒接":"已取消";
    model(app).log.unshift({peer:call.peer,mode:call.mode,summary});
    app.back();
  }

  function handle(act,value,app){
    if(!act.startsWith("nv-"))return false;
    const route=app.route, call=active(app);
    switch(act){
      case "nv-contacts":app.go("nativeCallContacts",{mode:value});break;
      case "nv-incoming":start(app,value,"voice","incoming");break;
      case "nv-start": {const [mode,id]=value.split("|");start(app,id,mode);break;}
      case "nv-connect":if(call){call.phase="connected";call.started=Date.now();if(call.mode==="group")call.mic=false;app.render();}break;
      case "nv-end":if(call)finish(app,call);break;
      case "nv-toggle":if(call&&["mic","camera","sharing","raised"].includes(value)){call[value]=!call[value];app.render();}break;
      case "nv-flip":if(call){call.facing=call.facing==="front"?"back":"front";app.render();}break;
      case "nv-audio":if(call)app.go("nativeCallAudio",{call});break;
      case "nv-output":if(route.call){route.call.output=value;app.back();}break;
      case "nv-share-permission":if(call)app.go("nativeCallShare",{call});break;
      case "nv-share-confirm":if(route.call){route.call.sharing=true;app.back();}break;
      case "nv-invite": {
        if(!call)break;
        app.share(modeLabels[call.mode]+"邀请","来自「"+getChat(call.peer).name+"」",{nativeCallInvite:{peer:call.peer,mode:call.mode}});
        break;
      }
      case "nv-accept-invite": {
        const message=getMessage(value), invite=message?.nativeCallInvite;
        if(invite)start(app,invite.peer,invite.mode);
        break;
      }
      case "nv-secret":app.go("nativeSecretIntro",{id:value});break;
      case "nv-secret-create": {
        const id="secret-"+value;
        model(app).secret[id]??={peer:value,timeout:0};
        app.state.history[id]??=[];
        register(app);openChat(id);break;
      }
      case "nv-secret-settings":app.go("nativeSecretSettings",{id:value});break;
      case "nv-secret-time": {const secret=secretFor(route.id,app);if(secret){secret.timeout=Number(value);app.back();}break;}
      default:return false;
    }
    return true;
  }

  window.callsNative={render,handle,afterRender,register,chatInfo,secretFor,messageExpiry,start};
})();
