(() => {
  "use strict";

  const handlePattern = /^[A-Za-z][A-Za-z0-9_]{3,30}[A-Za-z0-9]$/;
  const audiences = ["所有人","我的联系人","没有人"];
  const channels = {"":"不展示","ton-guide":"链上说明","canal":"城市漫游"};
  const demoNumber="+8613800008000";
  const demoCode="246810";

  function currentAccount(app) {return app.state.nativeAccount?.current||"personal";}

  function writeRecord(app,person) {
    const account=currentAccount(app);
    if(account==="personal")app.state.personalProfile=person;
    else (app.state.otherProfiles??={})[account]=person;
    return person;
  }

  function record(app) {
    const account=currentAccount(app);
    const existing=account==="personal"?app.state.personalProfile:app.state.otherProfiles?.[account];
    if (existing) return existing;
    const original=app.state.profileName||"陈小满";
    return writeRecord(app,{
      given:original==="陈小满"?"小满":original,family:original==="陈小满"?"陈":"",
      username:account==="personal"?"xiaoman_chen":"",bio:"",avatar:"",month:"",day:"",year:"",
      birthdayAudience:"我的联系人",channel:"",phone:account==="personal"?demoNumber:""
    });
  }

  function name(person) {
    const {given,family}=person;
    if(!family)return given;
    if(/^\p{Script=Han}+$/u.test(given)&&/^\p{Script=Han}+$/u.test(family))return family+given;
    return given+" "+family;
  }

  function handleName(person) {
    return person.username?"@"+person.username:"未设置用户名";
  }

  function image(person, size="big") {
    return avatar({name:name(person),glyph:Array.from(person.given||"?")[0],tone:"#e5edff",photo:person.avatar},size);
  }

  function header(app) {
    const person=record(app);
    return `<div class="profile-card pe-header">
      ${image(person)}<div class="pe-identity"><h2>${esc(name(person))}</h2><p>${esc(handleName(person))}</p>
      ${person.bio?`<p class="pe-profile-bio">${esc(person.bio)}</p>`:""}</div>
      ${ib("user","编辑个人资料","nav","editProfile")}</div>`;
  }

  function draft(route,app) {
    return route.profileDraft ??= {...record(app)};
  }

  function inputField(key,label,value,attrs="") {
    return `<label class="field">${label}<input id="pe-${key}" data-pe-field="${key}" value="${esc(value)}" ${attrs}></label>`;
  }

  function selectField(key,label,value,options) {
    return `<label class="field">${label}<select id="pe-${key}" data-pe-field="${key}">${options.map(([id,title])=>`<option value="${esc(id)}" ${id===value?"selected":""}>${esc(title)}</option>`).join("")}</select></label>`;
  }

  function controls(person) {
    return `<div id="pe-avatar-preview">${image(person)}</div><div class="actions">
      ${button("更换头像","pe-avatar-pick","","secondary","image")}
      ${person.avatar?button("移除头像","pe-avatar-remove","","secondary"):""}
      <input id="pe-avatar-file" class="sr-only" type="file" accept="image/jpeg,image/png,image/webp,image/gif" aria-label="选择头像照片"></div>`;
  }

  function edit(route,app) {
    const person=draft(route,app);
    return `${head("编辑个人资料")}<div class="page-pad pe-page">
      <div class="panel pe-avatar-card" id="pe-avatar-controls">${controls(person)}</div>
      <div class="panel pe-panel"><h2>基本资料</h2>
        ${inputField("given","名（必填）",person.given,"maxlength=32 autocomplete=given-name")}
        ${inputField("family","姓",person.family,"maxlength=32 autocomplete=family-name")}
        ${inputField("username","用户名",person.username,"maxlength=33 autocomplete=off autocapitalize=none spellcheck=false")}
        <p class="subtle">可留空。使用 5–32 位字母、数字或下划线，以字母开头。</p>
        <label class="field">个人简介<textarea id="pe-bio" data-pe-field="bio" rows="3" maxlength="140" placeholder="写一句关于自己的介绍">${esc(person.bio)}</textarea></label>
        <p id="pe-bio-count" class="subtle" aria-live="polite">${person.bio.length} / 140</p>
      </div>
      <div class="panel pe-panel"><h2>资料展示</h2><div class="pe-birthday">
        ${inputField("month","出生月份",person.month,"type=number min=1 max=12 inputmode=numeric placeholder=月")}
        ${inputField("day","出生日",person.day,"type=number min=1 max=31 inputmode=numeric placeholder=日")}
        ${inputField("year","年份（选填）",person.year,"type=number min=1900 inputmode=numeric placeholder=年")}
      </div>
      ${selectField("birthdayAudience","生日可见范围",person.birthdayAudience,audiences.map(value=>[value,value]))}
      ${selectField("channel","个人频道",person.channel,Object.entries(channels))}</div>
      <div class="panel">${row("手机号",masked(person.phone)+" · 登录与安全","phone","nav","profilePhone")}${row("预览个人名片","查看保存后的展示方式","user","pe-preview")}</div>
      ${button("保存","pe-save","","primary block")}</div>`;
  }

  function masked(phone) {
    return !phone?"未设置":phone.length>7?phone.slice(0,3)+" ···· "+phone.slice(-4):"已设置手机号";
  }

  function birthday(person) {
    if(!person.month||!person.day)return "";
    return `${person.year?person.year+" 年 ":""}${person.month} 月 ${person.day} 日`;
  }

  function card(person, preview=false) {
    const handle=person.username?handleName(person):"";
    return `<div class="detail-center pe-card">${image(person)}<h2>${esc(name(person))}</h2>${handle?`<p>${esc(handle)}</p>`:""}${person.bio?`<p class="pe-card-bio">${esc(person.bio)}</p>`:""}</div>
    ${person.month&&person.day&&person.birthdayAudience==="所有人"?`<div class="panel"><div class="list-row"><span class="row-icon">${icon("calendar")}</span><span class="row-body"><strong>生日</strong><small>${esc(birthday(person))}</small></span></div></div>`:""}
    ${person.channel&&Object.hasOwn(channels,person.channel)?`<div class="panel">${row(channels[person.channel],"个人频道","compass","dc-channel",person.channel)}</div>`:""}
    ${preview&&person.month&&person.day&&person.birthdayAudience!=="所有人"?`<p class="subtle">生日可见范围：${esc(person.birthdayAudience)}。公开名片仅展示公开信息。</p>`:""}`;
  }

  function qrCard(app) {
    const person=record(app);
    let code="";
    if(person.username) {
      const qr=window.qrcode(0,"M");
      qr.addData("https://example.invalid/contact/"+person.username);
      qr.make();
      code=qr.createDataURL(5);
    }
    return `${head("我的二维码")}<div class="page-pad pe-page">${card(person)}
      ${code?`<div class="scan-preview"><img src="${code}" alt="示例个人名片二维码"></div><p class="subtle">二维码使用演示地址，关联当前用户名。</p>`:`<p class="subtle">设置用户名后可生成个人二维码。</p>`}
      <div class="actions">${person.username?button("复制用户名","pe-copy","","secondary","copy"):button("设置用户名","nav","editProfile","secondary")}${button("分享名片","pe-share","","primary","share")}</div></div>`;
  }

  function phonePage(route,app) {
    const person=record(app);
    const confirm=route.step==="verify";
    return `${head("手机号")}<div class="page-pad pe-page"><div class="panel pe-panel"><h2>${confirm?"确认更换号码":"手机号与隐私"}</h2>
      <p class="subtle">当前号码 ${esc(masked(person.phone))}</p>
      ${confirm?`<p class="subtle">新号码 ${esc(masked(route.pendingPhone))}。本地演示验证码：${demoCode}。</p>${inputField("phone-code","验证码","","maxlength=6 inputmode=numeric autocomplete=one-time-code")}${button("确认更换","pe-phone-confirm","","primary block")}`:
      `${inputField("new-phone","新手机号（含国家区号）",route.pendingPhone||"","type=tel autocomplete=off placeholder='+86'")}
      ${button("模拟验证新号码","pe-phone-review","","primary block")}`}</div>
      <p class="subtle">演示不会发送短信。手机号不会显示在公开名片上。</p>
      <div class="panel pe-phone-links">${row("手机号可见范围",app.state.privacy,"shield","nav","nativeSecurityPrivacy")}</div></div>`;
  }

  function validated(person,app) {
    const clean={...person,given:person.given.trim(),family:person.family.trim(),username:person.username.trim().replace(/^@/,""),bio:person.bio.trim()};
    if(!clean.given){app.toast("请输入名字");document.getElementById("pe-given")?.focus();return null;}
    if(clean.username&&!handlePattern.test(clean.username)){
      app.toast("用户名需为 5–32 位字母、数字或下划线，以字母开头、字母或数字结尾");
      document.getElementById("pe-username")?.focus();return null;
    }
    if(clean.month||clean.day||clean.year) {
      const month=Number(clean.month),day=Number(clean.day),year=Number(clean.year||2000);
      const date=new Date(year,month-1,day);
      if(year<1900||month<1||month>12||day<1||date.getDate()!==day||date.getMonth()!==month-1||(clean.year&&date>Date.now())){
        app.toast("请输入有效的生日。月份和日期需一起填写。");return null;
      }
      Object.assign(clean,{month:String(month),day:String(day),year:clean.year?String(year):""});
    }
    return clean;
  }

  async function processAvatar(file, route, app) {
    if(!file||!/^image\/(jpeg|png|webp|gif)$/.test(file.type)||file.size>12*1024*1024) {
      app.toast("请选择 12 MB 以内的 JPG、PNG、WebP 或 GIF 图片");
      return;
    }
    const url=URL.createObjectURL(file);
    const preview=new Image();
    try {
      preview.src=url;
      await preview.decode();
      if(app.route!==route)return;
      const size=Math.min(preview.naturalWidth,preview.naturalHeight);
      const canvas=document.createElement("canvas");
      canvas.width=canvas.height=256;
      const ctx=canvas.getContext("2d");
      ctx.fillStyle="#e5edff";
      ctx.fillRect(0,0,256,256);
      ctx.drawImage(preview,(preview.naturalWidth-size)/2,(preview.naturalHeight-size)/2,size,size,0,0,256,256);
      draft(route,app).avatar=canvas.toDataURL("image/jpeg",.85);
      document.getElementById("pe-avatar-controls").innerHTML=controls(draft(route,app));
    } catch {
      app.toast("无法读取这张图片，请换一张重试");
    } finally {
      URL.revokeObjectURL(url);
    }
  }

  function render(route,app) {
    if(route.name==="editProfile")return edit(route,app);
    if(route.name==="myQr")return qrCard(app);
    if(route.name==="profilePhone")return phonePage(route,app);
    if(route.name==="publicProfilePreview")return `${head("个人名片预览")}<div class="page-pad pe-page">${card(route.person,true)}</div>`;
    return null;
  }

  function onField(event,app) {
    const element=event.target;
    if(app.route.name!=="editProfile")return;
    const key=element.dataset.peField;
    if(key&&Object.hasOwn(draft(app.route,app),key)) {
      draft(app.route,app)[key]=element.value;
      if(key==="bio")document.getElementById("pe-bio-count").textContent=element.value.length+" / 140";
    }
    if(event.type==="change"&&element.id==="pe-avatar-file"&&element.files.length)void processAvatar(element.files[0],app.route,app);
  }

  function handle(act,value,app) {
    if(!act.startsWith("pe-"))return false;
    const route=app.route;
    switch(act) {
      case "pe-avatar-pick": document.getElementById("pe-avatar-file")?.click();break;
      case "pe-avatar-remove":
        if(route.name==="editProfile"){
          draft(route,app).avatar="";
          document.getElementById("pe-avatar-controls").innerHTML=controls(draft(route,app));
        }break;
      case "pe-preview": {
        const person=validated(draft(route,app),app);
        if(person)app.go("publicProfilePreview",{person});
        break;
      }
      case "pe-save": {
        const person=validated(draft(route,app),app);
        if(!person)break;
        person.phone=record(app).phone;
        writeRecord(app,person);
        app.state.profileName=name(person);
        app.back();app.toast("个人资料已保存");break;
      }
      case "pe-copy": if(record(app).username)copy(handleName(record(app)));break;
      case "pe-share": {
        const person=record(app);
        const info={name:name(person),username:person.username,bio:person.bio,channel:person.channel};
        app.share(info.name,[person.username?handleName(person):"",person.bio].filter(Boolean).join(" · "),{personalCard:info});
        break;
      }
      case "pe-card-open": {
        const stored=getMessage(value)?.personalCard;
        if(stored)app.go("publicProfilePreview",{person:{given:stored.name,family:"",username:stored.username,bio:stored.bio,channel:stored.channel}});
        break;
      }
      case "pe-phone-review": {
        const number=document.getElementById("pe-new-phone")?.value.replace(/[\s-]/g,"");
        if(!/^\+[1-9]\d{7,14}$/.test(number)){app.toast("请输入带国家区号的手机号");break;}
        if(number===record(app).phone){app.toast("这个号码已在使用");break;}
        app.go("profilePhone",{step:"verify",pendingPhone:number});break;
      }
      case "pe-phone-confirm": {
        if(route.step!=="verify"||document.getElementById("pe-phone-code")?.value.trim()!==demoCode){app.toast("演示验证码不正确");break;}
        record(app).phone=route.pendingPhone;
        app.save();app.back();app.toast("演示手机号已更新");break;
      }
      default:return false;
    }
    return true;
  }

  window.profileUI={render,header,handle,onField};
})();
