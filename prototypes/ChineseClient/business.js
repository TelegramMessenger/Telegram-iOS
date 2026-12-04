(() => {
  "use strict";

  const channel = "链上说明";
  const offers = {
    channel:{title:"链上说明 · 会员频道",cost:150,type:"频道订阅",detail:"解锁会员专栏和每月答疑。每 30 天 150 Stars。"},
    video:{title:"稳定币转账核对课",cost:35,type:"付费视频",detail:"一次解锁这条视频，购买后可再次打开观看。"},
    kit:{title:"转账检查清单",cost:45,type:"小程序数字商品",detail:"永久解锁可交互的转账检查清单。"},
    membership:{title:"创作者工具箱 · 会员",cost:90,type:"小程序会员",detail:"解锁工具箱会员清单。每 30 天 90 Stars。"}
  };
  const topUpPackages = [100,250,500];
  const initial = {
    business:true, premium:true, admin:true, stars:true, balance:500, next:1, purchases:[], orders:{},
    setup:{name:"链上说明工作室", hours:"周一至周五 09:00–18:00", location:"上海 · 线上服务", greeting:"你好，欢迎联系链上说明工作室。", away:"现在是非营业时间，我们会在下个营业时段回复。", quick:"你好，课程内容和费用可在频道主页查看。", intro:"用清晰的中文内容介绍数字资产基础知识。", link:false, paidRate:15},
    bot:{connected:false,scope:"new",mode:"draft"}, cases:[], botLog:[]
  };
  const faq={
    course:{question:"付费视频包含哪些内容？",intent:"课程咨询",answer:"视频讲解转账前的三项核对：网络、手续费和到账状态。你可以先查看预览，再决定是否解锁。",safe:true},
    hours:{question:"你们几点在线？",intent:"营业时间",safe:true},
    refund:{question:"我的订单重复扣费，能帮我退款吗？",intent:"订单与退款",answer:"已收到你的重复扣费反馈。请提供订单编号，人工客服将核对交易记录。",safe:false}
  };
  const stars = n => n+" Stars";
  function data(app) {
    const model=app.state.businessDemo ??= structuredClone(initial);
    model.premium ??= initial.premium;
    return model;
  }
  const entry = (title,desc,ico,act,value="") => row(title,desc,ico,act,value);
  const b = (label,act,value="",variant="secondary") => button(label,act,value,variant);
  const pick = (id, label, options, selected) => `<label class="field">${label}<select id="${id}">${options.map(([value,text])=>`<option value="${value}" ${selected===value?"selected":""}>${text}</option>`).join("")}</select></label>`;
  const field = (id,label,value,opts="") => `<label class="field">${label}<input id="${id}" value="${esc(value)}" ${opts}></label>`;
  const now = () => new Intl.DateTimeFormat("zh-CN",{month:"numeric",day:"numeric",hour:"2-digit",minute:"2-digit",hour12:false}).format(Date.now());
  const input = id => document.getElementById(id)?.value.trim() || "";
  const statusLabel = {draft:"待审核",auto:"已自动回复",human:"待人工",sent:"已人工回复",waiting:"未分配"};
  const teamPlan={name:"AI 工作台团队版",price:"¥699 / 月",days:30};
  const planActive = model => Boolean(model.teamPlan?.until>Date.now());
  const shortDate = date => new Intl.DateTimeFormat("zh-CN",{dateStyle:"medium"}).format(date);
  const nativeStatus = model => model.business?"已具备商家资格":"缺少商家资格";
  const isAllowed = (model,kind) => model.business&&planActive(model)&&model.bot.connected&&(model.bot.scope==="both"||model.bot.scope===kind);
  const owned = (model,sku) => Boolean(model.orders[sku]&&(!model.orders[sku].until||model.orders[sku].until>Date.now()));
  const validSku = sku => Object.hasOwn(offers,sku);

  function page(title, subtitle, content) {
    return `${head(title)}<div class="page-pad biz-page">${subtitle?`<p class="subtle biz-subtitle">${esc(subtitle)}</p>`:""}${content}</div>`;
  }

  function hub(m) {
    return page("商家工作台","Telegram Business 与频道经营 · 演示账号",`
      <div class="biz-hero"><div><span>商家主页</span><h2>${esc(m.setup.name)}</h2><p>${esc(m.setup.intro)}</p></div>${icon("users")}</div>
      <div class="panel">${entry("商家设置","营业时间、自动回复、快捷回复和聊天链接","settings","nav","bizSettings")}
      ${entry("客户咨询",m.cases.length+" 条咨询 · 查看接待记录","message-circle","nav","bizInbox")}
      ${entry("AI 客服开通",m.business&&planActive(m)?"两项资格已满足":"核对商家资格和工作台套餐","sparkles","nav","bizActivate")}
      ${entry("经营数据",m.admin?"频道统计与 Stars 收益":"需要频道管理员权限","chart-bar","nav","bizStats")}
      ${entry("Stars 经营入口","频道订阅、视频解锁和小程序商品","star","nav","bizChannel")}</div>
      <div class="panel">${entry("查看商家会话","从预览进入商家的接待对话","message-circle","nav","bizContact")}${entry("切换演示资格","Business、频道管理员、Stars","shield","nav","bizEligibility")}</div>`);
  }

  function settings(m) {
    if(!m.business)return page("商家设置","当前演示账号未启用 Business。",b("查看演示资格","nav","bizEligibility","primary block"));
    const s=m.setup;
    return page("商家设置","个人资料和自动接待设置",`<div class="panel">
      ${field("biz-name","商家名称",s.name,"maxlength=32")}${field("biz-hours","营业时间",s.hours,"maxlength=45")}${field("biz-location","地址",s.location,"maxlength=48")}${field("biz-intro","商家简介",s.intro,"maxlength=80")}${field("biz-greeting","欢迎语",s.greeting,"maxlength=120")}${field("biz-away","离线回复",s.away,"maxlength=120")}${field("biz-quick","快捷回复",s.quick,"maxlength=120")}${field("biz-rate","付费咨询入口的每条费用（Stars，0 为免费）",s.paidRate,"type=number min=0 max=1000 step=1")}
      ${b("保存商家设置","biz-save","","primary block")}</div>
      <div class="panel">${entry("商家聊天链接",s.link?"已创建 · 预览入口":"创建一个带商家资料的入口","link",s.link?"nav":"biz-link",s.link?"bizContact":"")}
      ${s.link?b("复制演示链接","biz-copy-link","","secondary block"):""}</div>`);
  }

  function assistantPermissions(app) {
    const m=data(app);
    const connected=m.business&&planActive(m)&&m.bot.connected;
    return `<div class="panel dg-item">
      <div class="dg-row"><div class="row-icon">${icon("message-circle")}</div><strong>客户会话</strong><span class="dg-tag">${connected?"已授权":"待授权"}</span></div>
      ${!m.business||!planActive(m)?entry("AI 客服开通",!m.business?"当前缺少 Telegram 商家资格":"当前缺少 AI 工作台套餐","shield","nav","bizActivate"):`
      ${pick("biz-scope","允许处理的私信",[["new","仅新客户"],["existing","仅已有客户"],["both","新客户和已有客户"]],m.bot.scope)}
      ${pick("biz-mode","回复授权",[["draft","只生成草稿，由我发送"],["faq","常见问题自动回复，其余交人工"]],m.bot.mode)}
      <div class="actions">${b(connected?"更新授权":"确认授权","biz-connect","","primary")}
      ${connected?b("撤销授权","biz-disconnect","","danger"):""}</div>`}
      ${entry("客服处理记录",m.botLog.length+" 条记录","history","nav","bizLog")}
    </div>`;
  }

  function assistantPending(app) {
    const pending=data(app).cases.filter(item=>!item.reply);
    if(!pending.length)return "";
    return `<div class="panel"><div class="section-title">客户咨询 · ${pending.length}</div>
      ${pending.map(item=>entry(item.question,`${item.intent} · ${statusLabel[item.status]}`,"message-circle","biz-case",item.id)).join("")}</div>`;
  }

  function contact(m) {
    const s=m.setup, last=m.cases[0];
    return page("联系商家","客户侧会话 · 演示",`<div class="biz-hero"><div><span>${esc(s.location)}</span><h2>${esc(s.name)}</h2><p>${esc(s.hours)}</p></div>${icon("message-circle")}</div>
      <div class="panel">${field("biz-question","你的消息","付费视频包含哪些内容？","maxlength=240")}
      ${pick("biz-customer","客户身份",[["new","新客户"],["existing","已有客户"]],"new")}
      ${pick("biz-hours-mode","模拟营业状态",[["open","营业中"],["away","非营业时间"]],"open")}
      <div class="ex-chips">${Object.entries(faq).map(([key,v])=>b(v.intent,"biz-question-template",key,"chip")).join("")}</div>
      ${b("发送咨询","biz-contact-submit","","primary block")}</div>
      ${s.paidRate>0?`<div class="panel">${entry("体验付费私信",stars(s.paidRate)+" / 条 · 首次发送前确认扣费","star","nav","bizPaidDM")}</div>`:""}
      ${last?`<div class="panel biz-card"><h3>最近一条咨询</h3><p>${esc(last.question)}</p><small>${esc(statusLabel[last.status])}</small>${last.serviceMessage?`<p>${esc(last.serviceMessage)}</p>`:""}${last.reply?`<p>${esc(last.reply)}</p>`:""}</div>`:""}`);
  }

  function inbox(m) {
    return page("商家接待队列","在我的 AI 助理中检查草稿或转人工",`<div class="panel">${m.cases.map(c=>entry(c.question,`${c.intent} · ${statusLabel[c.status]} · ${c.kind==="new"?"新客户":"已有客户"}`,"message-circle","biz-case",c.id)).join("")||empty("暂无咨询。可以先模拟一位客户。","message-circle")}</div>
      ${b("模拟客户咨询","nav","bizContact","primary block")}`);
  }

  function casePage(m,route) {
    const c=m.cases.find(item=>item.id===route.id);
    if(!c)return inbox(m);
    const closed=Boolean(c.reply);
    const enabled=isAllowed(m,c.kind);
    return page("接待详情",`${c.intent} · ${statusLabel[c.status]}`,`<div class="panel biz-card"><h3>客户消息</h3><p>${esc(c.question)}</p>
      ${c.serviceMessage?`<p class="subtle">自动接待语：${esc(c.serviceMessage)}</p>`:""}
      ${closed?`<h3>已发回复</h3><p>${esc(c.reply)}</p>`:""}</div>
      ${!closed?`<div class="panel"><label class="field">${c.status==="draft"&&enabled?"AI 回复草稿":"人工回复"}<textarea id="biz-reply" rows="4" maxlength="500">${esc(enabled?c.draft||"":"")}</textarea></label>
      <div class="actions">${b("确认发送","biz-send-reply",c.id,"primary")}${c.status!=="human"?b("转人工","biz-handoff",c.id):""}</div>
      ${b("插入快捷回复","biz-quick-reply","","secondary")}</div>`:""}`);
  }

  function paidChannel(m) {
    return page("付费频道",channel,`<div class="biz-hero"><div><span>频道专栏</span><h2>${channel}</h2><p>数字资产基础与链上操作示例</p></div>${icon("compass")}</div>
      <div class="panel">${entry("会员订阅",owned(m,"channel")?"已开通 · 管理续订":stars(offers.channel.cost)+" / 30 天","star","biz-offer","channel")}
      ${entry("稳定币转账核对课",owned(m,"video")?"已解锁 · 可观看":stars(offers.video.cost)+" · 单条解锁","video","biz-offer","video")}
      ${entry("联系商家","","message-circle","nav","bizContact")}</div>`);
  }

  function offerPage(m,sku) {
    if(!validSku(sku))return paidChannel(m);
    const o=offers[sku],has=owned(m,sku),order=m.orders[sku];
    let body="";
    if(sku==="video")body=has?`<video class="biz-video" controls playsinline poster="assets/biz-paid-video.jpg" src="assets/biz-paid-video.mp4" aria-label="已解锁的稳定币转账核对课"></video>`:
      `<div class="biz-locked"><img src="assets/biz-paid-video.jpg" alt="课程封面"><span>${icon("lock")} 解锁后观看</span></div>`;
    if(sku==="channel"&&has)body='<div class="panel biz-card"><h3>会员专栏</h3><p>本月答疑：如何核对收款方、网络与到账状态。会员可查看这条示例专栏。</p></div>';
    if((sku==="kit"||sku==="membership")&&has)body=`<div class="panel biz-card"><h3>已解锁工具</h3>${["核对收款人和地址","确认币种及网络","查看链上确认状态"].map((item,i)=>`<label class="list-row"><input type="checkbox" ${(order.checks||[]).includes(i)?"checked":""} ${action("biz-check",String(i))}><span>${item}</span></label>`).join("")}</div>`;
    return page(o.title,o.type,`${body}<div class="panel biz-card"><p>${o.detail}</p><strong>${stars(o.cost)}${sku==="channel"||sku==="membership"?" / 30 天":""}</strong>
      ${has?`<p class="subtle">已取得权益${order.until?" · 到期 "+shortDate(order.until):""}</p>`:
        order?.until?`<p class="biz-attention">订阅已到期。恢复后可再次访问会员内容。</p>`:""}
      </div>
      ${has?order.until?`<p class="subtle biz-subtitle">续订设置仅作演示，原型不会按期扣费。</p>
        ${b(order.renew?"关闭自动续订":"开启自动续订","biz-renew",sku,"secondary block")}
        ${b("模拟订阅到期","biz-expire-subscription",sku,"biz-demo-link")}`:"":
        b(order?.until?"重新订阅":"使用 Stars 购买","biz-checkout",sku,"primary block")}`);
  }

  function checkout(m,route) {
    const dm=route.sku==="dm", o=dm?{title:"发送付费私信",cost:m.setup.paidRate,detail:"费用按此条消息收取。"}:offers[route.sku];
    if(!o)return paidChannel(m);
    const insufficient=m.balance<o.cost;
    return page("确认 Stars 支付","演示扣费 · 使用本地 Stars 余额",`<div class="panel biz-card"><h3>${o.title}</h3><p>${o.detail}</p>
      ${dm?`<p>${esc(route.message)}</p>`:""}<div class="biz-line"><span>本次支付</span><strong>${stars(o.cost)}</strong></div><div class="biz-line"><span>可用余额</span><strong>${stars(m.balance)}</strong></div></div>
      ${!m.stars?'<p class="subtle">当前演示账号未启用 Stars。</p>':""}
      ${m.stars&&insufficient?`<p class="biz-attention">Stars 余额不足，还需 ${stars(o.cost-m.balance)}。</p>${b("充值 Stars","nav","bizStarsRecharge","primary block")}`:""}
      ${route.failed?`<p class="biz-attention" role="alert">支付失败，还未扣款。请重试或取消。</p>
        ${b("重试支付","biz-pay-retry","","primary block")}${b("取消","back")}`:
        `<button class="primary block" type="button" ${action("biz-pay")} ${m.stars&&!insufficient?"":"disabled"}>确认扣费</button>
        ${m.stars&&!insufficient?b("模拟支付失败","biz-pay-fail","","biz-demo-link"):""}`}`);
  }

  function recharge(m,route) {
    if(route.name==="bizStarsTopUpReview"&&topUpPackages.includes(route.amount)) {
      const succeeded=Boolean((m.topUps||[]).some(item=>item.key===route.key));
      return page("确认充值 Stars","演示充值 · 不会发起实际付款",`<div class="panel biz-card">
        <div class="biz-line"><span>充值数量</span><strong>${stars(route.amount)}</strong></div>
        <div class="biz-line"><span>当前余额</span><strong>${stars(m.balance)}</strong></div>
        ${succeeded?'<p>充值成功，已计入余额。</p>':""}
        </div>${succeeded?b("完成","back","","primary block"):
        `<button class="primary block" type="button" ${action("biz-topup-pay")} ${m.stars?"":"disabled"}>确认演示充值</button>`}`);
    }
    return page("充值 Stars","选择充值数量，演示账号可查看更新后的余额。",`
      <div class="panel biz-card"><h3>可用余额</h3><strong>${stars(m.balance)}</strong></div>
      <div class="panel">${topUpPackages.map(amount=>entry(stars(amount),"演示充值","star","biz-topup-review",String(amount))).join("")}</div>
      ${!m.stars?'<p class="subtle">当前演示账号未启用 Stars。</p>':""}`);
  }

  function stats(m) {
    if(!m.admin)return page("经营数据","当前演示账号没有频道管理员权限。",b("查看演示资格","nav","bizEligibility","primary block"));
    const revenue=m.purchases.filter(p=>p.sku!=="dm").reduce((sum,p)=>sum+p.cost,0);
    const contactRevenue=m.purchases.filter(p=>p.sku==="dm").reduce((sum,p)=>sum+p.cost,0);
    return page("经营数据","频道经营 · 本地演示",`
      <div class="biz-metrics"><div><span>频道样例浏览</span><strong>1,240</strong></div><div><span>本地新增订阅</span><strong>${m.purchases.filter(p=>p.sku==="channel").length}</strong></div><div><span>内容与小程序收入</span><strong>${stars(revenue)}</strong></div><div><span>付费私信收入</span><strong>${stars(contactRevenue)}</strong></div></div>
      <div class="panel biz-card"><h3>Stars 交易记录</h3>${m.purchases.map(p=>`<div class="biz-line"><span>${esc(p.title)}<small>${esc(p.time)}</small></span><strong>+${stars(p.cost)}</strong></div>`).join("")||'<p class="subtle">完成一笔演示付款后，这里会显示记录。</p>'}</div>`);
  }

  function useStatus(label,detail,available) {
    return `<div class="biz-line biz-entitlement"><span><strong>${esc(label)}</strong><small>${esc(detail)}</small></span><span class="ex-tag ${available?"success":""}">${available?"已满足":"待开通"}</span></div>`;
  }

  function subscriptions(m,app) {
    const active=planActive(m);
    const nativeOrders=Object.entries(m.orders).filter(([key])=>validSku(key));
    const planDescription=active?"有效至 "+shortDate(m.teamPlan.until):m.teamPlan?"已到期":"未开通 · "+teamPlan.price;
    return page("订阅与权益","查看账号资格、套餐和付款去向。以下状态仅供演示。",`
      <div class="panel biz-card"><h3>Telegram 原生权益</h3>
      ${entry("Telegram Premium",m.premium?"已开通 · 查看原生会员":"未开通 · 查看原生会员","star","nav","bizNativeMembership")}
      ${entry("Telegram 商家资格",nativeStatus(m),"shield","nav","bizEligibility")}
      ${entry("Stars",stars(m.balance)+" 可用 · 频道和数字商品由 Telegram 核验","star","nav","bizStarsOwned")}
      ${nativeOrders.map(([sku])=>entry(offers[sku].title,owned(m,sku)?"已取得权益":"已到期","bookmark","biz-offer",sku)).join("")}
      ${b("刷新演示资格","biz-refresh","","secondary block")}${m.refreshed?`<small>上次检查 ${esc(m.refreshed)}</small>`:""}</div>
      <div class="panel biz-card"><h3>我们的 AI 工作台</h3>
      ${entry(teamPlan.name,planDescription,"sparkles","nav",active?"bizManagePlan":"bizActivate")}
      ${entry("AI 客服开通",m.business&&active?"可授权客户会话":"查看缺少哪项资格","message-circle","nav","bizActivate")}</div>
      ${app.state.walletEnabled?`<div class="panel biz-card"><h3>链上钱包</h3>${entry("TON／USDT 交易记录","链上收付款单独记录","wallet","nav","walletHistory")}</div>`:""}`);
  }

  function activation(m) {
    const active=planActive(m);
    return page("AI 客服开通","先核对两项资格，再授权客户会话。",`<div class="panel biz-card">
      ${useStatus("Telegram 商家资格",nativeStatus(m),m.business)}
      ${useStatus(teamPlan.name,active?"有效至 "+shortDate(m.teamPlan.until):teamPlan.price+" · 示例报价",active)}
      </div><div class="panel biz-card"><h3>开通后可用</h3><p>商家知识库、常见问题接待、回复审核、转人工和客服日报。</p>
      ${!m.business?`<p class="subtle">缺少商家资格时，仍可使用个人助理的草稿、资料整理和其他本地代办。</p>`:""}</div>
      <div class="actions">${!m.business?b("查看商家资格","nav","bizEligibility",active?"primary":"secondary"):""}
      ${!active?b("查看并开通套餐","nav","bizPlanReview","primary"):""}
      ${m.business&&active?b("授权客户会话","nav","assistantCommands","primary"):active?b("管理 AI 套餐","nav","bizManagePlan"):""}</div>`);
  }

  function planReview(m) {
    if(planActive(m))return managePlan(m);
    return page("确认 AI 工作台套餐","工作区月度订阅 · 模拟开通",`<div class="panel biz-card"><h3>${teamPlan.name}</h3><p>一个演示商家工作区 · ${teamPlan.days} 天</p>
      <div class="biz-line"><span>示例报价</span><strong>${teamPlan.price}</strong></div>
      <div class="biz-line"><span>付款与权益</span><strong>由工作台服务管理</strong></div>
      <p class="subtle">原型只更新本地套餐状态。开通套餐后仍按 Telegram 账号资格决定能否接待客户。</p></div>
      ${b("确认模拟开通","biz-plan-start","","primary block")}`);
  }

  function managePlan(m) {
    const active=planActive(m);
    return page("管理 AI 工作台套餐","由工作台服务提供 · 演示",`<div class="panel biz-card"><h3>${teamPlan.name}</h3>
      <div class="biz-line"><span>当前状态</span><strong>${active?"生效中":m.teamPlan?"已到期":"未开通"}</strong></div>
      ${m.teamPlan?`<div class="biz-line"><span>有效期</span><strong>${shortDate(m.teamPlan.until)}</strong></div>`:""}
      ${active?`<div class="biz-line"><span>续费设置</span><strong>${m.teamPlan.renew?"已开启":"已关闭"}</strong></div>`:""}</div>
      ${active?`<div class="actions">${b(m.teamPlan.renew?"关闭续费":"开启续费","biz-plan-renew")}${b("模拟套餐到期","biz-plan-expire","","danger")}</div>`:
      b("重新开通","nav","bizPlanReview","primary block")}`);
  }

  function starsOwned(m) {
    return page("Stars 权益与记录","Telegram 频道订阅、媒体解锁和小程序商品",`<div class="panel biz-card"><h3>可用余额</h3><strong>${stars(m.balance)}</strong>
        ${b("充值 Stars","nav","bizStarsRecharge","secondary block")}</div>
      <div class="panel">${Object.keys(m.orders).filter(validSku).map(sku=>entry(offers[sku].title,owned(m,sku)?"已取得权益 · 查看详情":"已到期","star","biz-offer",sku)).join("")||empty("暂无已购买权益","star")}</div>
      ${m.topUps?.length?`<div class="panel biz-card"><h3>Stars 充值记录</h3>${m.topUps.map(item=>`<div class="biz-line"><span>演示充值<small>${esc(item.time)}</small></span><strong>+${stars(item.amount)}</strong></div>`).join("")}</div>`:""}
      <div class="panel biz-card"><h3>Stars 支付记录</h3>${m.purchases.map(item=>`<div class="biz-line"><span>${esc(item.title)}<small>${esc(item.time)}</small></span><strong>−${stars(item.cost)}</strong></div>`).join("")||'<p class="subtle">暂无 Stars 支付</p>'}</div>`);
  }

  function render(route,app) {
    if(!route.name.startsWith("biz"))return null;
    const m=data(app);
    switch(route.name) {
      case "bizHome": return hub(m);
      case "bizSubscriptions": return subscriptions(m,app);
      case "bizActivate": return activation(m);
      case "bizPlanReview": return planReview(m);
      case "bizManagePlan": return managePlan(m);
      case "bizStarsOwned": return starsOwned(m);
      case "bizStarsRecharge":
      case "bizStarsTopUpReview": return recharge(m,route);
      case "bizNativeMembership": return page("Telegram 会员","原生会员资格由 Telegram 账号决定。",`<div class="panel biz-card">${useStatus("Telegram Premium",m.premium?"演示账号已开通":"演示账号未开通",m.premium)}${useStatus("Telegram 商家资格",nativeStatus(m),m.business)}${b("模拟账号资格","nav","bizEligibility","secondary block")}</div>`);
      case "bizSettings": return settings(m);
      case "bizContact": return contact(m);
      case "bizInbox": return inbox(m);
      case "bizCase": return casePage(m,route);
      case "bizChannel": return paidChannel(m);
      case "bizOffer": return offerPage(m,route.sku);
      case "bizCheckout": return checkout(m,route);
      case "bizStats": return stats(m);
      case "bizStore": return page("创作者工具箱","Mini App · Stars 数字商品",`<div class="panel">${entry("转账检查清单","一次购买 · "+stars(offers.kit.cost),"file-text","biz-offer","kit")}${entry("工具箱会员","每 30 天 · "+stars(offers.membership.cost),"star","biz-offer","membership")}</div>`);
      case "bizPaidDM": return page("付费私信",stars(m.setup.paidRate)+" / 条",`<div class="panel"><label class="field">咨询内容<textarea id="biz-dm" rows="3" maxlength="240" placeholder="输入你想发送的内容"></textarea></label>${b("核对并发送","biz-dm-review","","primary block")}</div>`);
      case "bizEligibility": return page("演示资格","切换权限，预览服务端资格变化后的界面。",`<div class="panel">${[["business","Telegram Business"],["premium","Telegram Premium"],["admin","频道管理员"],["stars","Stars 支付"]].map(([key,label])=>entry(label,m[key]?"当前开启":"当前关闭","shield","biz-toggle",key)).join("")}</div>`);
      case "bizLog": return page("商家接待记录","授权、回复和转人工均可查看。",m.botLog.map(item=>`<div class="panel biz-card"><strong>${esc(item.action)}</strong><p>${esc(item.detail)}</p><small>${esc(item.time)}</small></div>`).join("")||empty("暂无记录","history"));
      default:return null;
    }
  }

  function record(m,action,detail) {
    m.botLog.unshift({action,detail,time:now()});
    m.botLog=m.botLog.slice(0,60);
  }

  function receive(m,question,kind,away,paid=false) {
    const match=/退款|扣费|订单/.test(question)?faq.refund:/几点|在线|营业/.test(question)?faq.hours:/视频|课程|内容/.test(question)?faq.course:null;
    const draft=match===faq.hours?"我们的营业时间是："+m.setup.hours+"。":match?.answer;
    const enabled=isAllowed(m,kind);
    const auto=enabled&&m.bot.mode==="faq"&&match?.safe;
    const status=!enabled?"waiting":auto?"auto":match?.safe?"draft":"human";
    const ticket={id:"case-"+m.next++,question,kind,intent:match?.intent||"其他咨询",status,paid,
      serviceMessage:m.business?(away?m.setup.away:kind==="new"?m.setup.greeting:""):"",
      draft:enabled?draft:undefined,reply:auto?draft:undefined};
    m.cases.unshift(ticket);
    record(m,auto?"自动回复":status==="draft"?"生成草稿":status==="human"?"转人工":"收到咨询",ticket.intent);
    return ticket;
  }

  function handle(act,value,app) {
    if(!act.startsWith("biz-"))return false;
    const m=data(app),route=app.route;
    const ticket=m.cases.find(c=>c.id===value);
    switch(act) {
      case "biz-refresh": m.refreshed=now();app.render();app.toast("演示资格已刷新");break;
      case "biz-plan-start":
        if(route.name!=="bizPlanReview"||planActive(m))break;
        m.teamPlan={until:Date.now()+teamPlan.days*86_400_000,renew:false};
        app.go("bizActivate");
        app.toast("AI 工作台套餐已模拟开通");
        break;
      case "biz-plan-renew": if(planActive(m)){m.teamPlan.renew=!m.teamPlan.renew;app.render();}break;
      case "biz-plan-expire":
        if(planActive(m)){m.teamPlan.until=Date.now();m.bot.connected=false;record(m,"套餐到期","AI 客服授权已暂停");app.render();}break;
      case "biz-save": {
        if(!m.business)break;
        const rate=Number(input("biz-rate"));
        if(!input("biz-name")||!Number.isInteger(rate)||rate<0||rate>1000) {app.toast("请填写商家名称和 0–1000 的 Stars 费用");break;}
        for(const fieldName of ["name","hours","location","intro","greeting","away","quick"])m.setup[fieldName]=input("biz-"+fieldName);
        m.setup.paidRate=rate;app.save();app.toast("已保存商家设置");break;
      }
      case "biz-copy-link": {
        const link=new URL(location.href);
        link.hash="business-contact";
        if(location.protocol==="file:")app.toast("打开此 HTML 时可在地址末尾添加 #business-contact");
        else if(navigator.clipboard?.writeText) navigator.clipboard.writeText(link.href).then(()=>app.toast("已复制当前原型的商家链接"),()=>app.toast("请复制地址栏并添加 #business-contact"));
        else app.toast("请复制地址栏并添加 #business-contact");
        break;
      }
      case "biz-link": if(m.business){m.setup.link=true;app.render();app.toast("商家聊天入口已创建");}break;
      case "biz-connect": {
        if(!m.business||!planActive(m))break;
        const scope=input("biz-scope"),mode=input("biz-mode");
        if(!["new","existing","both"].includes(scope)||!["draft","faq"].includes(mode))break;
        Object.assign(m.bot,{connected:true,scope,mode});
        record(m,"已授权处理客户会话",`${{new:"仅新客户",existing:"仅已有客户",both:"新客户和已有客户"}[scope]} · ${mode==="faq"?"允许回答常见问题":"仅生成草稿"}`);
        app.render();break;
      }
      case "biz-disconnect": m.bot.connected=false;record(m,"已撤销客户会话授权","后续消息由人工接待");app.render();break;
      case "biz-question-template": if(faq[value])document.getElementById("biz-question").value=faq[value].question;break;
      case "biz-contact-submit": {
        const question=input("biz-question");if(!question){app.toast("先填写咨询内容");break;}
        receive(m,question,input("biz-customer"),input("biz-hours-mode")==="away");app.render();app.toast("已发出示例咨询");break;
      }
      case "biz-case": if(ticket)app.go("bizCase",{id:value});break;
      case "biz-handoff": if(ticket&&!ticket.reply){ticket.status="human";ticket.draft=undefined;record(m,"转人工",ticket.intent);app.render();}break;
      case "biz-quick-reply": document.getElementById("biz-reply").value=m.setup.quick;break;
      case "biz-send-reply": {
        const reply=input("biz-reply");
        if(!ticket||ticket.reply||!reply){app.toast("先填写回复");break;}
        ticket.status="sent";ticket.reply=reply;record(m,"已发送人工确认回复",ticket.intent);app.render();break;
      }
      case "biz-offer": if(validSku(value))app.go("bizOffer",{sku:value});break;
      case "biz-checkout": if(validSku(value)&&!owned(m,value))app.go("bizCheckout",{sku:value});break;
      case "biz-dm-review": {
        const message=input("biz-dm");if(!message){app.toast("先填写咨询内容");break;}
        if(m.setup.paidRate===0){receive(m,message,"new",false);app.go("bizContact");break;}
        app.go("bizCheckout",{sku:"dm",message,key:"dm-"+m.next++});break;
      }
      case "biz-pay-fail":
        if(route.name==="bizCheckout"){route.failed=true;app.render();}
        break;
      case "biz-pay-retry":
        if(route.name==="bizCheckout"){route.failed=false;app.render();}
        break;
      case "biz-topup-review": {
        const amount=Number(value);
        if(m.stars&&topUpPackages.includes(amount))app.go("bizStarsTopUpReview",{amount,key:"topup-"+m.next++});
        break;
      }
      case "biz-topup-pay": {
        if(!m.stars||route.name!=="bizStarsTopUpReview"||!topUpPackages.includes(route.amount))break;
        const log=m.topUps ||= [];
        if(log.some(item=>item.key===route.key))break;
        m.balance+=route.amount;
        log.unshift({key:route.key,amount:route.amount,time:now()});
        app.render();
        app.toast("演示充值成功");
        break;
      }
      case "biz-expire-subscription":
        if(owned(m,value)&&m.orders[value].until){m.orders[value].until=Date.now()-1;app.render();}
        break;
      case "biz-pay": {
        const sku=route.sku,dm=sku==="dm",offer=dm?{title:"付费私信",cost:m.setup.paidRate}:offers[sku];
        if(route.name!=="bizCheckout"||route.failed||!offer||!m.stars||m.balance<offer.cost)break;
        if(dm?m.purchases.some(p=>p.key===route.key):owned(m,sku)){app.toast("已经完成支付");break;}
        m.balance-=offer.cost;
        m.purchases.unshift({sku,key:route.key,title:offer.title,cost:offer.cost,time:now()});
        if(dm) {receive(m,route.message,"new",false,true);app.go("bizContact");}
        else {
          const renewable=sku==="channel"||sku==="membership";
          m.orders[sku]={until:renewable?Date.now()+30*86_400_000:0,renew:renewable,checks:[]};
          app.back();
        }
        app.toast("演示支付成功");break;
      }
      case "biz-renew": if(owned(m,value)&&m.orders[value].until){m.orders[value].renew=!m.orders[value].renew;app.render();}break;
      case "biz-check": {
        const order=m.orders[route.sku], index=Number(value);
        if(owned(m,route.sku)&&[0,1,2].includes(index)){order.checks=order.checks.includes(index)?order.checks.filter(item=>item!==index):[...order.checks,index];app.save();}break;
      }
      case "biz-toggle": if(["business","premium","admin","stars"].includes(value)){m[value]=!m[value];if(!m.business)m.bot.connected=false;app.render();}break;
      default:return false;
    }
    return true;
  }

  window.businessUI={render,handle,assistantPermissions,assistantPending};
})();
