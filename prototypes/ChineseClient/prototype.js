"use strict";
const $ = (id) => document.getElementById(id);
const icons = {
  send:'<path d="M22 2 7 17m15-15-5 20-5-9-9-5z"/>', 'message-circle':'<path d="M21 11.5a8.4 8.4 0 0 1-9 8.5 10 10 0 0 1-3.1-.6L4 21l1.5-4.5A8 8 0 0 1 3 11.5 8.5 8.5 0 0 1 12 3a8.5 8.5 0 0 1 9 8.5Z"/>', users:'<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2m20 0v-2a4 4 0 0 0-3-3.9M15 3.1a4 4 0 0 1 0 7.8"/><circle cx="9" cy="7" r="4"/>', compass:'<circle cx="12" cy="12" r="9"/><path d="m15.5 8.5-2 5-5 2 2-5z"/>', user:'<circle cx="12" cy="8" r="4"/><path d="M4 21v-2a5 5 0 0 1 5-5h6a5 5 0 0 1 5 5v2"/>', search:'<circle cx="10.8" cy="10.8" r="6.5"/><path d="m16 16 4 4"/>', plus:'<path d="M12 5v14M5 12h14"/>', 'arrow-left':'<path d="m12 19-7-7 7-7m-7 7h14"/>', 'arrow-right':'<path d="M5 12h14m-7-7 7 7-7 7"/>', 'chevron-right':'<path d="m9 18 6-6-6-6"/>', 'chevron-up':'<path d="m6 15 6-6 6 6"/>', 'chevron-down':'<path d="m6 9 6 6 6-6"/>', x:'<path d="m6 6 12 12M6 18 18 6"/>', wallet:'<rect x="3" y="5" width="18" height="15" rx="3"/><path d="M3 8V6l14-3v2m4 5h-5a2.5 2.5 0 0 0 0 5h5m-5-2.5h.1"/>', 'layout-grid':'<rect x="3" y="3" width="7" height="7" rx="1.5"/><rect x="14" y="3" width="7" height="7" rx="1.5"/><rect x="3" y="14" width="7" height="7" rx="1.5"/><rect x="14" y="14" width="7" height="7" rx="1.5"/>', 'scan-line':'<path d="M4 8V4h4m8 0h4v4m0 8v4h-4m-8 0H4v-4m0-4h16"/>', 'qr-code':'<path d="M3 3h6v6H3zM15 3h6v6h-6zM3 15h6v6H3zM15 15h3v3h3v3h-6zM12 3v2m0 3v4h4M3 12h4m5 4v5m8-8v2"/>', 'user-plus':'<path d="M15 20H3v-2a4 4 0 0 1 4-4h4a4 4 0 0 1 4 4v2m4-13v6m-3-3h6"/><circle cx="9" cy="7" r="4"/>', mic:'<rect x="9" y="2" width="6" height="13" rx="3"/><path d="M5 10v2a7 7 0 0 0 14 0v-2m-7 9v3m-3 0h6"/>', keyboard:'<rect x="2" y="5" width="20" height="14" rx="2"/><path d="M6 9h.1m4 0h.1m4 0h.1m4 0h.1M6 13h.1m4 0h.1m4 0h.1m4 0h.1M8 16h8"/>', smile:'<circle cx="12" cy="12" r="9"/><path d="M8 14a5 5 0 0 0 8 0m-7-4h.1m6 0h.1"/>', image:'<rect x="3" y="3" width="18" height="18" rx="3"/><circle cx="8.5" cy="8.5" r="1.4"/><path d="m3 18 5-5 3 3 4-6 6 6"/>', camera:'<path d="M3 7h4l2-3h6l2 3h4v13H3z"/><circle cx="12" cy="13" r="3"/>', 'file-text':'<path d="M6 3h8l4 4v14H6zM14 3v5h4M9 12h6m-6 4h6"/>', 'map-pin':'<path d="M20 10c0 5-8 11-8 11S4 15 4 10a8 8 0 1 1 16 0z"/><circle cx="12" cy="10" r="2.5"/>', pin:'<path d="m15 5 4 4-3 2-1 4-4 1-5-5 1-4 4-1 2-3m-3 12-6 6"/>', 'bell-off':'<path d="M3 3l18 18m-3-8V9a6 6 0 0 0-9-5m-3 4v5l-2 3h12m-6 4a2 2 0 0 0 4 0"/>', bell:'<path d="M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9m-8 12a2 2 0 0 0 4 0"/>', archive:'<rect x="3" y="3" width="18" height="5" rx="1"/><path d="M5 8v12h14V8m-9 4h4"/>', bookmark:'<path d="M6 4h12v17l-6-4-6 4z"/>', phone:'<path d="M21 16.5v3a2 2 0 0 1-2.2 2A18.6 18.6 0 0 1 3 5.2 2 2 0 0 1 5 3h3l1.5 5L7 10.2a13 13 0 0 0 6.8 6.8l2.2-2.5z"/>', video:'<rect x="3" y="6" width="12" height="12" rx="2"/><path d="m15 10 6-4v12l-6-4"/>', settings:'<circle cx="12" cy="12" r="3"/><path d="m10 3-1 3-3 1-3 3 2 2-1 4 3 2h3l2 3 3-2 1-2 4-1 1-4-3-2-1-3-3-1-2-3z"/>', shield:'<path d="M12 22c4-2 8-5 8-12V5l-8-3-8 3v5c0 7 4 10 8 12zM9 12l2 2 4-4"/>', globe:'<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a15 15 0 0 1 0 18 15 15 0 0 1 0-18z"/>', moon:'<path d="M20 15a8.5 8.5 0 0 1-11-11 9 9 0 1 0 11 11z"/>', more:'<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/>', 'more-horizontal':'<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/>', check:'<path d="m5 12 4 4L19 6"/>', 'check-check':'<path d="m2 12 4 4L16 6m-4 10 10-10"/>', clock:'<circle cx="12" cy="12" r="9"/><path d="M12 7v6l4 2"/>', history:'<path d="M3 12a9 9 0 1 1 3 6m-3-2v-4h4m5-5v6l4 2"/>', link:'<path d="m10 13 4-4m-7 6-2 2a3 3 0 0 0 4 4l5-5a3 3 0 0 0 0-4m3-3 2-2a3 3 0 1 0-4-4l-5 5a3 3 0 0 0 0 4"/>', copy:'<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V4H4v12h4"/>', share:'<path d="M12 15V3m-4 4 4-4 4 4M6 11H4v10h16V11h-2"/>', 'share-2':'<circle cx="6" cy="12" r="2"/><circle cx="18" cy="5" r="2"/><circle cx="18" cy="19" r="2"/><path d="m8 11 8-5m-8 7 8 5"/>', play:'<path d="m8 5 12 7-12 7z"/>', pause:'<path d="M9 5v14m6-14v14"/>', 'volume-2':'<path d="M4 9h4l5-4v14l-5-4H4zm13 0a4 4 0 0 1 0 6m2-9a8 8 0 0 1 0 12"/>', 'volume-x':'<path d="M4 9h4l5-4v14l-5-4H4zm13 1 4 4m0-4-4 4"/>', heart:'<path d="M12 21 3.8 13A5 5 0 0 1 12 7a5 5 0 0 1 8.2 6z"/>', 'arrow-up-right':'<path d="M7 17 17 7M7 7h10v10"/>','arrow-down-left':'<path d="M17 7 7 17m0-10v10h10"/>', 'arrow-down':'<path d="M12 5v14m-6-6 6 6 6-6"/>', 'arrow-up':'<path d="M12 19V5m-6 6 6-6 6 6"/>', 'circle-check':'<circle cx="12" cy="12" r="9"/><path d="m8 12 3 3 5-6"/>', 'circle-alert':'<circle cx="12" cy="12" r="9"/><path d="M12 7v5m0 4h.1"/>', 'external-link':'<path d="M13 4h7v7m0-7-9 9m6 1v6H4V7h6"/>', wifi:'<path d="M3 9a14 14 0 0 1 18 0m-15 3a9 9 0 0 1 12 0m-9 3a4 4 0 0 1 6 0m-3 3h.1"/>', signal:'<path d="M4 18v-3m5 3v-6m5 6V9m5 9V5"/>', battery:'<rect x="2" y="7" width="18" height="10" rx="2"/><path d="M22 10v4M5 10h12v4H5z"/>', flag:'<path d="M5 22V4c5-4 9 4 14 0v11c-5 4-9-4-14 0"/>', calendar:'<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M7 3v5m10-5v5M3 10h18"/>', download:'<path d="M12 3v12m-5-5 5 5 5-5M4 16v5h16v-5"/>', filter:'<path d="M3 6h18m-15 6h12m-9 6h6"/>', info:'<circle cx="12" cy="12" r="9"/><path d="M12 11v5m0-8h.1"/>', lock:'<rect x="5" y="10" width="14" height="11" rx="2"/><path d="M8 10V7a4 4 0 1 1 8 0v3m-4 4v3"/>', grid:'<rect x="3" y="3" width="18" height="18" rx="3"/><path d="M3 12h18M12 3v18"/>', star:'<path d="m12 3 2.8 5.6 6.2.9-4.5 4.4 1.1 6.1-5.6-3-5.6 3 1.1-6.1L3 9.5l6.2-.9z"/>'};
icons.sparkles='<path d="M12 3l1.7 5.3L19 10l-5.3 1.7L12 17l-1.7-5.3L5 10l5.3-1.7zM20 2v4m-2-2h4M5 16v5m-2-2.5h4"/>';
icons["chevron-left"] = '<path d="m15 18-6-6 6-6"/>';
const aliases = { "clock-3":"clock","lock-keyhole":"lock", message:"message-circle", chat:"message-circle", scan:"scan-line", qr:"qr-code", userPlus:"user-plus", receive:"arrow-down-left", transfer:"arrow-up-right", chevron:"chevron-right", back:"arrow-left", close:"x", apps:"layout-grid" };
const esc = (value) => String(value ?? "").replace(/[&<>"']/g, (char) => ({ "&":"&amp;", "<":"&lt;", ">":"&gt;", '"':"&quot;", "'":"&#39;" })[char]);
function icon(name) { return `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${icons[name] ?? icons[aliases[name]] ?? icons.info}</svg>`; }
const action = (name, value = "") => `data-action="${esc(name)}" data-value="${esc(value)}"`;
const ib = (name,label,act,value,variant="") => `<button class="icon-btn ${variant}" type="button" aria-label="${esc(label)}" title="${esc(label)}" ${action(act,value)}>${icon(name)}</button>`;
const button = (label,act,value,variant="primary",name="") => `<button class="${variant}" type="button" ${action(act,value)}>${name ? icon(name) : ""}${esc(label)}</button>`;
const head = (title, end="") => `<header class="page-head">${ib("arrow-left","返回","back","","plain")}<h1>${esc(title)}</h1>${end || '<span class="spacer"></span>'}</header>`;
const rootHead = (title, end="") => `<header class="root-head"><h1>${esc(title)}</h1><div class="head-actions">${end}${ib("layout-grid","交互路径","review","","mobile-review")}</div></header>`;
const rootTabs = [["messages","消息","message-circle"],["contacts","通讯录","users"],["discover","发现","compass"],["profile","我","user"]];
const workflows = [["scan","扫码添加联系人","scan-line"],["voice","发送语音并重试","mic"],["file","查找群里的文件","file-text"],["watch","浏览并分享视频","video"],["apps","打开并固定小程序","layout-grid"],["ton","体验 TON 转账","wallet"],["materials","群聊资料库","file-text"],["sourcePost","视频 → 原帖 → 讨论","video"],["event","群内活动与报名","layout-grid"],["transcript","语音转写与定位","mic"],["collections","频道合集","archive"],["split","群内分账","wallet"],["assistant","AI 助理 · 解读到协作","sparkles"],["delegate","AI 助理 · 授权和代办","shield"],["business","商家工作台 · 企业功能","users"],["bizPaid","Stars 付费频道和视频","star"],["entitlements","订阅与权益 · AI 客服","shield"],["nativeLogin","登录与账号切换","user"],["nativeDevices","设备与隐私安全","shield"],["nativeFolders","聊天文件夹","archive"],["nativeGroups","群组与论坛管理","users"],["nativeChannel","频道发布与管理","compass"],["nativeCalls","视频、群组通话与直播","video"],["nativeBots","机器人与小程序","layout-grid"],["nativeMessages","消息操作与定时队列","message-circle"]];
const chats = [
  {id:"zhou",name:"周雨桐",alias:"yutong_zhou",pinyin:"zhouyutong zyt",type:"联系人",glyph:"雨",tone:"#e4f2fb",ink:"#2f6590",text:"周末的照片我整理好了 ☀️",time:"09:32",unread:2,pinned:true},
  {id:"team",name:"产品讨论组",alias:"design_studio",type:"群组",glyph:"users",tone:"#e5edff",ink:"#215bd3",text:"方悦：[文件] 12 月需求清单.pdf",time:"09:18",unread:5,pinned:true,members:"18 位成员"},
  {id:"city",name:"城市漫游",alias:"citywalk_notes",type:"频道",glyph:"compass",tone:"#e3f5ee",ink:"#19745c",text:"新的漫游路线，从安福路出发",time:"08:45",unread:0,muted:true,photo:"assets/discover-canal.jpg"},
  {id:"lin",name:"林一帆",alias:"yifan_lin",pinyin:"linyifan lyf",type:"联系人",glyph:"帆",tone:"#f0eaff",ink:"#67459c",text:"好，下午见！",time:"昨天",unread:0},
  {id:"photo",name:"周末摄影小组",alias:"weekend_shoot",type:"群组",glyph:"camera",tone:"#fff1e1",ink:"#9b550d",text:"小北：[图片]",time:"昨天",unread:3,muted:true,members:"34 位成员"},
  {id:"saved",name:"收藏",alias:"saved",type:"收藏",glyph:"bookmark",tone:"#e6f1ff",ink:"#2165d0",text:"上次保存了 2 条消息",time:"昨天",unread:0},
  {id:"fang",name:"方悦",alias:"fangyue_design",pinyin:"fangyue fy",type:"联系人",glyph:"悦",tone:"#ffe9ed",ink:"#9d3b5c",text:"链接已经发到群里了",time:"周一",unread:0},
  {id:"assistant",name:"旅行备忘",alias:"travel_assistant_bot",type:"机器人",glyph:"layout-grid",tone:"#e5efff",ink:"#295daf",text:"你的杭州行程已保存",time:"周一",unread:0}
];
const chatById = Object.fromEntries(chats.map((chat) => [chat.id,chat]));
chatById.xu = {id:"xu",name:"许知夏",alias:"zhixia_xu",pinyin:"xuzhixia xzx",type:"联系人",glyph:"夏",tone:"#ffede1",ink:"#a15332",text:"你们已成为联系人",time:"刚刚",unread:0};
const initialHistory = {
  zhou:[{id:"z1",text:"周末去滨江走走吗？",time:"09:27"},{id:"z2",text:"可以呀，天气好的话我们坐地铁过去。",time:"09:30",out:true},{id:"z3",text:"周末的照片我整理好了 ☀️",time:"09:32"}],
  team:[{id:"t1",text:"方悦：先把上周整理的文件补在群里。",time:"11 月 26 日",date:"2026-11-26"},{id:"t2",text:"12 月需求清单.pdf",kind:"文件",author:"方悦",time:"11 月 26 日",date:"2026-11-26"},{id:"t3",text:"https://example.com/design-review",kind:"链接",author:"林一帆",time:"昨天",date:"2026-12-02"},{id:"t4",text:"今天先讨论首屏和搜索。",out:true,time:"09:18",date:"2026-12-03"}],
  lin:[{id:"l1",text:"下午一起喝咖啡吗？",time:"昨天",out:true},{id:"l2",text:"好，下午见！",time:"昨天"}],
  photo:[{id:"p1",text:"滨江夜景.jpg",kind:"照片",time:"昨天",author:"小北"}],
  city:[{id:"c1",text:"新的漫游路线，从安福路出发",time:"08:45"}],
  fang:[{id:"f1",text:"链接已经发到群里了",time:"周一"}],
  assistant:[{id:"a1",text:"你的杭州行程已保存",time:"周一"}],
  xu:[{id:"xu1",text:"你们已成为联系人",time:"刚刚"}]
};
function readStored() { try { return JSON.parse(localStorage.getItem("telegram-ui-review-v1") || "{}"); } catch { return {}; } }
const state = Object.assign({
  filter:"全部", offline:false, walletEnabled:true, dark:false, saved:[{text:"12 月需求清单.pdf",kind:"文件",id:"t2",chat:"team"},{text:"城市漫游 · 安福路路线",kind:"链接",id:"c1",chat:"city"}],
  history:JSON.parse(JSON.stringify(initialHistory)), chats:Object.fromEntries(chats.map((c) => [c.id,{unread:c.unread,pinned:!!c.pinned,muted:!!c.muted}])), added:false, contactNames:{},
  chatDrafts:{}, voice:{}, notifications:true, privacy:"我的联系人", language:"简体中文", profileName:"陈小满"
}, readStored());
const teamSamples = [
  {id:"team-quote",text:"滨江活动报价表.xlsx",kind:"文件",time:"11 月 27 日",author:"方悦",date:"2026-11-27"},
  {id:"team-photo",text:"滨江步道参考图.jpg",kind:"照片",time:"11 月 27 日",author:"方悦",date:"2026-11-27"},
  {id:"team-video",text:"一段流水",kind:"视频",time:"昨天",author:"林一帆",date:"2026-12-02",discovery:{id:"water",video:true,title:"把水声存下来"}},
  {id:"voice-meeting",text:"周末活动安排 · 语音",kind:"语音",time:"09:27",author:"方悦",date:"2026-12-03",transcript:true}
];
for (const sample of teamSamples) {
  if (!(state.nativeMessages?.deleted?.team||[]).includes(sample.id) && !state.history.team.some(message=>message.id===sample.id)) state.history.team.push(sample);
}
const assistant = () => window.assistantUI;
const business = () => window.businessUI;
const delegation = () => window.delegationUI;
const extras = () => window.extrasUI;
const accountNative = () => window.accountNative;
const communityNative = () => window.communityNative;
const messagesNative = () => window.messagesNative;
const callsNative = () => window.callsNative;
const botNative = () => window.botNative;
const wallet = () => window.walletMini;
const discovery = () => window.discoverUI;
let route = {name:location.hash==="#business-contact"?"bizContact":"messages"}, stack = [], overlay = null, toastTimer, voiceTimer, recordingAt = 0, pressY, dragged = false, menuTimer;
function save() { try { localStorage.setItem("telegram-ui-review-v1",JSON.stringify(state)); } catch {} }
function toast(text) { $("notice").textContent = text; $("notice").classList.add("show"); clearTimeout(toastTimer); toastTimer = setTimeout(() => $("notice").classList.remove("show"),2200); }
function go(name, params={}) {
  if ((name.startsWith("wallet") || name.startsWith("split") || name==="miniConnect") && !state.walletEnabled) { toast("钱包入口已关闭，可在「我」中启用原型预览");return; }
  if (route.name === "chat") {
    const input = $("chat-input");
    if (input) state.chatDrafts[route.id] = input.value;
  }
  stack.push(route); route = {name,...params}; overlay = null; render();
}
function setRoot(name) { if (route.name === "chat" && $("chat-input")) state.chatDrafts[route.id] = $("chat-input").value; route = {name}; stack = []; overlay = null; render(); }
function back() { if (overlay) { overlay = null; drawOverlay(); return; } route = stack.pop() || {name:"messages"}; render(); }
function openOverlay(kind, params={}) { overlay = {kind,...params}; drawOverlay(); }
function share(title,body,extra={}) { openOverlay("share",{title,body,extra}); }
const app = {state,esc,icon,go,setRoot,back,render,toast,share,save,openOverlay,get route(){return route;},get overlay(){return overlay;}};
function avatar(chat, variant="") {
  const glyph = chat.glyph || (chat.name || "?")[0];
  const picture = chat.photo ? `<img src="${esc(chat.photo)}" alt="" onerror="this.remove()">` : (icons[glyph] ? icon(glyph) : esc(glyph));
  return `<span class="avatar ${variant}" style="--avatar:${chat.tone??"#e7efff"};--avatar-text:${chat.ink??"#2459b8"}">${picture}</span>`;
}
const row = (title,desc,name,act,value,tone) => `<button class="list-row" ${action(act,value)}><span class="row-icon" ${tone ? `style="--tone:${tone}"` : ""}>${icon(name)}</span><span class="row-body"><strong>${esc(title)}</strong>${desc ? `<small>${esc(desc)}</small>` : ""}</span>${icon("chevron-right").replace("<svg","<svg class='chevron'")}</button>`;
const empty = (text,name="search") => `<div class="empty">${icon(name)}${esc(text)}</div>`;
function searchBox(placeholder, value="", id="query") { return `<label class="search">${icon("search")}<span class="sr-only">${esc(placeholder)}</span><input id="${id}" type="search" placeholder="${esc(placeholder)}" value="${esc(value)}" autocomplete="off"></label>`; }
function chip(label,act,active) { return `<button class="chip ${active?"active":""}" aria-pressed="${!!active}" ${action(act,label)}>${esc(label)}</button>`; }
function chatRow(c, contact=false) {
  const s = state.chats[c.id] || {};
  const last = state.history[c.id]?.at(-1);
  const snippet = (last?.out && last?.status === "failed" ? "发送失败 · " : "") + (last?.out ? last.text : c.text);
  return `<button class="chat-row" ${action(contact ? "contactCard" : "chat", c.id)} data-conversation="${c.id}">${avatar(c)}<span class="row-body"><strong>${esc(c.name)} ${s.pinned && !contact ? icon("pin").replace("<svg","<svg class='pin'") : ""}${s.muted && !contact ? icon("bell-off").replace("<svg","<svg class='pin'") : ""}</strong><small>${esc(contact ? "@"+c.alias : snippet)}</small></span>${contact ? icon("chevron-right").replace("<svg","<svg class='chevron'") : `<span class="row-meta"><span>${esc(last?.out ? last.time : c.time)}</span>${s.unread ? `<span class="badge ${s.muted?"quiet-badge":""}">${s.unread}</span>` : ""}</span>`}</button>`;
}
function matches(text,q) { return text.toLowerCase().includes(q.trim().toLowerCase()); }
function availableChats() { return state.added ? [...chats,chatById.xu] : chats; }
function messages() {
  const list = availableChats().filter((c) => {
    const s = state.chats[c.id] || {}; if (s.archived) return false;
    return communityNative()?.matchesFolder(c,app) ?? (state.filter === "全部" || (state.filter === "未读" ? !!s.unread : c.type === state.filter));
  }).sort((a,b) => Number(!!state.chats[b.id]?.pinned) - Number(!!state.chats[a.id]?.pinned));
  return `${rootHead("消息",ib("more","已归档会话","archived")+ib("plus","新建或扫一扫","newMenu","","primary-icon"))}${state.offline ? '<div class="inline-status">当前模拟离线 · 消息会进入发送失败状态</div>':""}<div class="search-wrap"><button class="search" ${action("nav","search")}>${icon("search")}搜索联系人、群组或消息</button></div>${communityNative()?.folderChips(app) ?? `<div class="chips">${["全部","未读","群组","频道"].map((f)=>chip(f,"filter",state.filter===f)).join("")}</div>`}<div class="list-section">${list.map((c)=>chatRow(c)).join("") || empty("没有符合条件的会话")}</div>`;
}
function globalSearch() {
  return `${head("搜索")}<div class="search-wrap">${searchBox("姓名、拼音、频道或消息",route.query)}</div><div class="list-section" id="results">${globalResults(route.query||"")}</div>`;
}
function globalResults(q) {
  if (!q.trim()) return `<div class="section-title">最近搜索</div>${row("产品讨论组","群组","users","chat","team")}${row("周雨桐","联系人","user","chat","zhou")}`;
  let html=""; const all=availableChats();
  for (const type of ["联系人","群组","频道","机器人"]) {
    const found=all.filter((c)=>c.type===type && matches([c.name,c.alias,c.pinyin || ""].join(" "),q));
    if (found.length) html+=`<div class="section-title">${type}</div>`+found.map((c)=>chatRow(c)).join("");
  }
  const msgs=all.flatMap((c)=>(state.history[c.id]||[]).filter((m)=>matches(m.text,q)).map((m)=>({c,m})));
  if(msgs.length) html+=`<div class="section-title">聊天记录</div>` + msgs.map(({c,m})=>row(m.text,c.name+" · "+m.time,"message-circle","jump",c.id+"|"+m.id)).join("");
  return html || empty("没有找到相关结果");
}
function contacts() {
  return `${rootHead("通讯录",ib("user-plus","添加联系人","nav","addContact","",""))}<div class="search-wrap">${searchBox("搜索姓名、拼音或用户名",route.query,"people-query")}</div><div class="panel">${row("新的联系人","","user-plus","nav","addContact")}${row("扫一扫","","scan-line","nav","scan")}${row("我的二维码","","qr-code","nav","myQr")}</div>${communityNative()?.contactsPanel(app)||""}<div class="list-section" id="people-list">${peopleResults(route.query || "")}</div>`;
}
function peopleResults(q) {
  const found=availableChats().filter(c=>c.type==="联系人" && matches([c.name,c.alias,c.pinyin].join(" "),q)).sort((a,b)=>a.alias.localeCompare(b.alias));
  return found.length ? `<div class="section-title">联系人 · ${found.length}</div>`+found.map(c=>chatRow(c,true)).join("") : empty("未找到匹配的联系人");
}
function contactCard() {
  const c=chatById[route.id]||chatById.xu;
  return `${head("联系人")}<div class="page-pad"><div class="detail-center">${avatar(c,"big")}<h2>${esc(c.name)}</h2><p>@${esc(c.alias)}</p></div><div class="actions">${c.id==="xu"&&!state.added ? button("添加联系人","confirmAdd",c.id) : button("发消息","chat",c.id,"primary","message-circle")}${c.id==="xu"&&!state.added ? "" : button("语音通话","call",c.id,"secondary","phone")}</div><div class="panel">${row("分享联系人","发送给其他会话","share-2","shareContact",c.id)}</div></div>`;
}
function addContact() {
  return `${head("添加联系人")}<div class="page-pad"><label class="field">Telegram 用户名或手机号<input id="contact-username" autocomplete="off" placeholder="例如 @zhixia_xu"></label>${button("搜索联系人","lookupContact","","primary block","search")}<div class="actions">${button("扫一扫","nav","scan","secondary","scan-line")}</div><div id="new-contact-result"></div></div>`;
}
function profile() {
  return `${rootHead("我",ib("qr-code","我的二维码","nav","myQr"))}${window.profileUI.header(app)}<div class="panel">${row("我的 AI 助理","个人代办、客户咨询和我的记忆","sparkles","nav","assistant")}${row("商家工作台","Telegram Business 与 Stars 经营","users","nav","bizHome")}${row("订阅与权益","Telegram 原生权益和 AI 套餐","shield","nav","bizSubscriptions")}${row("收藏","照片、文件和链接","bookmark","nav","saved")}${row("通话记录","","phone","nav","calls")}${row("小程序","最近使用与已固定","layout-grid","nav","mini")}${row("频道合集","分类浏览订阅内容","archive","nav","discoverCollections")}${state.walletEnabled?row("钱包","USDT · TON 主网 · 演示","wallet","nav","wallet","#058266"):""}</div><div class="panel">${row("账号与登录","添加账号、切换账号和登录设备","user","nav","nativeAccount")}${row("通知与声音","","bell","nav","nativeSecurityNotifications")}${row("隐私与安全","","shield","nav","nativeSecurity")}${row("数据与存储","下载与缓存管理","archive","nav","nativeStorage")}${row("机器人与小程序","命令、交互键盘和小程序","layout-grid","nav","nativeBots")}${row("语言与外观",state.language+" · "+(state.dark?"深色":"浅色"),"settings","nav","appearance")}</div><div class="panel">${row("原型评审","场景与演示设置","flag","review","")}</div>`;
}
function messageBubble(m) {
  let body=esc(m.text);
  if (m.kind==="语音") body=`<button class="media-chip" ${action("playVoice",m.id)} aria-label="播放示范语音">${icon(state.playing===m.id?"pause":"play")}<span><b>${esc(m.text)}</b>▂▃▆▅▂▅▇▃▄</span></button>`;
  if (m.transcript) body=`<div class="media-chip">${icon("mic")}<span><b>${esc(m.text)}</b><button ${action("transcript",m.id)}>查看转写 ${icon("chevron-right")}</button></span></div>`;
  if (m.personalCard) body=`<button class="media-chip" ${action("pe-card-open",m.id)}>${icon("user")}<span><b>${esc(m.personalCard.name)}</b>${m.personalCard.username?"@"+esc(m.personalCard.username):"个人名片"}</span></button>`;
  if (m.aiCard) body=`<div><button class="media-chip" ${action("dc-source-post",m.aiCard.id)}>${icon("sparkles")}<b>${esc(m.text)}</b></button><p class="ai-card-text">${esc(m.aiCard.summary)}</p><p class="ai-card-source">${esc(m.aiCard.source)} · 点击标题打开原帖</p>${chatById[route.id]?.type==="群组"?`<button class="link-btn" ${action("ai-open","chat")}>用群消息生成活动</button>`:""}</div>`;
  if (m.event) body=`<button class="media-chip" ${action("eventCard",m.event.id)}>${icon("layout-grid")}<span><b>${esc(m.text)}</b>投票 · 报名</span></button>`;
  if (m.split) {
    const bill=state.extras?.bills[m.split.id];
    const paid=bill?.members.filter(member=>member.status==="confirmed").length || 0;
    body=`<button class="media-chip" ${action("splitCard",m.split.id)}>${icon("wallet")}<span><b>${esc(m.text)}</b>${paid} / ${bill?.members.length||0} 人已到账</span></button>`;
  }
  if (m.kind==="文件" || m.kind==="照片" || m.kind==="链接" || m.kind==="位置") body=`<button class="media-chip" ${action("openMessage",m.id)}>${icon(({文件:"file-text",照片:"image",链接:"link",位置:"map-pin"})[m.kind])}<span><b>${esc(m.text)}</b></span></button>`;
  if (m.payment) body=`<button class="media-chip" ${action("payCard",m.id)}>${icon("wallet")}<span><b>${esc(m.text)}</b>${esc(m.payment.amount)} USDT · TON</span></button>`;
  if (m.discovery) body=`<button class="media-chip" ${action(m.discovery.target==="post"?"dc-source-post":m.discovery.video?"dc-open-video":"dc-story",m.discovery.id)}>${icon(m.discovery.video?"video":"image")}<span><b>${esc(m.discovery.title)}</b>${m.discovery.target==="post"?"查看频道原帖":esc(m.text.split(" · ")[0])}</span></button>`;
  if(m.nativeCallInvite)body=`<button class="media-chip" ${action("nv-accept-invite",m.id)}>${icon("phone")}<b>${esc(m.text)}</b></button>`;
  body=messagesNative()?.messageBody(m,app,body)??body;
  const times=m.status==="failed" ? `<button ${action("retry",m.id)}>发送失败 · 重试</button>` : esc(m.time || "") + (m.out ? " ✓✓" : "");
  return `<div class="bubble anchor-target ${m.out?"out":""} ${m.status==="failed"?"failed":""} ${route.highlight===m.id?"highlight":""}${messagesNative()?.isSelected?.(m.id,app)?" nm-selected":""}" id="msg-${esc(m.id)}" data-message="${esc(m.id)}">${body}<small>${times}</small></div>`;
}
function chatPage() {
  const c=chatById[route.id] || chatById.zhou;
  const list=(state.history[c.id]||[]).filter(m=>!m.expiresAt||m.expiresAt>Date.now());
  const voice=state.voice[c.id];
  return `<div class="chat-page full-screen"><header class="page-head">${ib("arrow-left","返回","back","","plain")}<button class="chat-title" ${action("details",c.id)}>${avatar(c,"tiny")}<span><strong>${esc(c.name)}</strong><span class="muted">${esc(c.members|| (c.type==="频道" ? "已订阅 · 频道" : "@"+c.alias))}</span></span></button>${!callsNative()?.secretFor(c.id,app)?ib("sparkles","问助理","ai-open","chat"):""}${ib("more","会话详情","details",c.id)}</header>${state.offline?'<div class="inline-status">模拟离线</div>':""}${callsNative()?.chatInfo(c,app)||""}${messagesNative()?.chatBanner(app)||""}<div id="chat-log" class="chat-log"><div class="day">聊天记录</div>${list.map(messageBubble).join("")}</div><form id="chat-composer" class="composer">${ib(voice?"keyboard":"mic",voice?"切换文字":"切换语音","voiceMode",c.id)}${voice?`<button id="voice-record" class="voice-button" type="button" ${action("voiceDemo",c.id)}>按住说话 · 点击录音</button>`:`<input id="chat-input" name="message" placeholder="输入消息" aria-label="输入消息" value="${esc(state.chatDrafts[c.id]||"")}" autocomplete="off">`}${ib("smile","表情","emoji",c.id)}${ib("plus","附件","attachments",c.id)}${messagesNative()?.composerAddon(app)||""}<button class="icon-btn primary-icon" type="submit" aria-label="发送消息">${icon("send")}</button></form></div>`;
}
function details() {
  const c=chatById[route.id]||chatById.team,s=state.chats[c.id]||{};
  return `${head("会话详情")}<div class="page-pad"><div class="detail-center">${avatar(c,"big")}<h2>${esc(c.name)}</h2><p>${esc(c.members||"@"+c.alias)}</p></div><div class="panel">${row("查找聊天记录","按日期、发送者和内容类型","search","chatSearch",c.id)}${row("定时消息","管理待发送队列","calendar","nm-open-schedule",c.id)}${c.type==="群组" ? row("群聊资料库","照片、文件、链接、语音与视频","archive","materials",c.id)+row("活动协作","投票、报名和名额管理","layout-grid","nav","exEvent") : row("媒体、文件和链接","定位原消息","file-text","chatMedia",c.id)}${c.type==="联系人" ? row("语音通话","","phone","call",c.id)+row("视频通话","","video","nv-start","video|"+c.id)+row("开始秘密聊天","","lock","nv-secret",c.id) : ""}
  ${c.type==="群组"?row("加入群组通话","","phone","nv-start","group|"+c.id):""}
  ${c.type==="频道"?row("频道直播","","video","nv-start","live|"+c.id):""}
  ${callsNative()?.secretFor(c.id,app)?row("自毁计时","","clock","nv-secret-settings",c.id):""}</div>${communityNative()?.details(c,app)||""}<div class="panel">${row(s.pinned?"取消置顶":"置顶会话","","pin","pinChat",c.id)}${row(s.muted?"开启通知":"消息免打扰","","bell-off","muteChat",c.id)}${row(s.archived?"移出归档":"归档会话","","archive","archiveChat",c.id)}</div></div>`;
}
function chatSearch() {
  const c=chatById[route.id]||chatById.team;
  return `${head("查找聊天记录")}<div class="search-wrap">${searchBox("在"+c.name+"中搜索",route.query,"message-query")}</div><div class="chips">${["全部","文件","照片","链接","语音"].map(f=>chip(f,"chatFilter",f===(route.kind||"全部"))).join("")}</div><div class="page-pad"><div class="actions"><label class="field">日期<input type="date" id="message-date" value="${esc(route.date||"")}"></label><label class="field">发送者<select id="message-author">${["全部","方悦","林一帆","小北"].map((a)=>`<option ${a===(route.author||"全部")?"selected":""}>${a}</option>`).join("")}</select></label></div><div id="message-results">${messageResults()}</div></div>`;
}
function messageResults() {
  const q=route.query||"";
  const found=(state.history[route.id]||[]).filter((m)=>(!q||matches(m.text,q))&&(!route.kind||route.kind==="全部"||m.kind===route.kind)&&(!route.date||m.date===route.date)&&(!route.author||route.author==="全部"||m.author===route.author));
  return found.length ? `<div class="section-title">${found.length} 条结果</div>`+found.map((m)=>row(m.text,[m.author,m.kind,m.time].filter(Boolean).join(" · "),m.kind==="文件"?"file-text":"message-circle","jump",route.id+"|"+m.id)).join("") : empty("没有找到相关聊天记录");
}
function saved() {
  const list = [...state.saved,...(discovery()?.savedItems?.(app)||[])];
  const kind = route.kind || "全部";
  return `${head("收藏")}<div class="chips">${["全部","文件","照片","链接","视频"].map(f=>chip(f,"savedFilter",f===kind)).join("")}</div><div class="list-section">${list.filter(m=>kind==="全部"||kind===m.kind).map((m)=>row(m.text||m.title,m.kind||"已收藏","bookmark",m.chat?"jump":m.action||"nav",m.chat?m.chat+"|"+m.id:m.action?m.id:"discover")).join("")||empty("此分类暂无收藏","bookmark")}</div>`;
}
function preferences() {
  if(route.name==="calls") return `${head("通话记录")}<div class="list-section">${row("周雨桐","昨天 · 语音通话","phone","call","zhou")}${row("林一帆","周一 · 语音通话","phone","call","lin")}</div>`;
  if(route.name==="notifications") return `${head("通知与声音")}<div class="panel">${row("消息通知",state.notifications?"已开启":"已关闭","bell","toggleNotifications")}${row("通知样式","显示发送者和消息预览","message-circle","previewNotification")}</div>`;
  if(route.name==="privacy") return `${head("隐私与安全")}<div class="panel">${row("手机号可见范围",state.privacy,"lock","privacyOptions")}${row("登录设备","当前原型会话","shield","sessionInfo")}</div>`;
  return `${head("语言与外观")}<div class="panel">${row("语言",state.language,"globe","languageOptions")}${row("外观",state.dark?"深色":"浅色","moon","toggleTheme")}</div>`;
}
function newGroup() {
  return `${head("发起群聊")}<div class="page-pad"><label class="field">群组名称<input id="group-name" placeholder="为群聊取个名字" maxlength="24"></label><div class="section-title">选择成员</div>${availableChats().filter(c=>c.type==="联系人").map(c=>`<label class="list-row">${avatar(c,"tiny")}<span class="row-body"><strong>${esc(c.name)}</strong></span><input type="checkbox" name="group-member" value="${c.id}"></label>`).join("")}<div class="actions">${button("创建群聊","createGroup","","primary")}</div></div>`;
}
function page() {
  const modulePage = discovery()?.render(route,app) ?? wallet()?.render(route,app) ?? extras()?.render(route,app) ?? assistant()?.render(route,app) ?? delegation()?.render(route,app) ?? business()?.render(route,app) ?? window.profileUI?.render(route,app) ?? accountNative()?.render(route,app) ?? communityNative()?.render(route,app) ?? messagesNative()?.render(route,app) ?? callsNative()?.render(route,app) ?? botNative()?.render(route,app);
  if(modulePage != null) return modulePage;
  const pages={messages,contacts,profile,search:globalSearch,contactCard,addContact,chat:chatPage,details,chatSearch,saved,newGroup};
  if(pages[route.name]) return pages[route.name]();
  if(route.name==="scan") return `${head("扫一扫")}<div class="page-pad"><div class="scan-preview">${icon("scan-line")}</div><p class="subtle">原型使用示例二维码，可以演示扫码加人。</p><div class="actions">${button("模拟扫描联系人码","contactCard","xu")}</div></div>`;
  if(route.name==="archived") return `${head("已归档会话")}<div class="list-section">${availableChats().filter(c=>state.chats[c.id]?.archived).map(c=>chatRow(c)).join("")||empty("没有已归档的会话","archive")}</div>`;
  if(route.name==="call") { const c=chatById[route.id]||chatById.zhou; return `${head("语音通话")}<div class="page-pad"><div class="detail-center">${avatar(c,"big")}<h2>${esc(c.name)}</h2><p>${state.callMuted?"已静音":"通话模拟 · 未呼叫真实联系人"}</p></div><div class="actions">${button(state.callMuted?"取消静音":"静音","toggleCallMute","","secondary","mic")}${button("结束通话","back","","danger","phone")}</div></div>`; }
  if(["calls","notifications","privacy","appearance"].includes(route.name)) return preferences();
  return `${head("返回消息")}${empty("该页面无法打开")}`;
}
function rail(target,label,name,act="root",active=false) { return `<button class="rail-link ${active?"active":""}" ${action(act,target)}>${icon(name)}<span>${esc(label)}</span></button>`; }
function render() {
  if(state.nativeAccount?.current===null&&route.name!=="nativeAccountLogin"){
    route={name:"nativeAccountLogin"};stack=[];overlay=null;
  }
  if(state.nativeAccount?.current!==null&&state.nativeAccount?.locked&&(route.name!=="nativeSecurityAppLock"||route.step!=="unlock")){
    route={name:"nativeSecurityAppLock",step:"unlock"};overlay=null;
  }
  expireMessages();
  communityNative()?.register?.(app);
  callsNative()?.register(app);
  delegation()?.tick(app);
  save();
  document.body.classList.toggle("dark", state.dark);
  const activeRoot = rootTabs.some(([name])=>name===route.name);
  $("sidebar").innerHTML=`<button class="brand" ${action("root","messages")}><span class="brand-icon">${icon("send")}</span><span><b>Telegram</b><small>iOS 中文交互原型</small></span></button><div class="rail-group"><div class="rail-title">主页面</div>${rootTabs.map(([key,label,name])=>rail(key,label,name,"root",key===route.name)).join("")}</div><div class="rail-group"><div class="rail-title">功能入口</div>${rail("mini","小程序","layout-grid","nav",route.name.startsWith("mini"))}${state.walletEnabled?rail("wallet","TON 钱包","wallet","nav",route.name.startsWith("wallet")):""}${rail("saved","收藏","bookmark","nav",route.name==="saved")}</div><div class="rail-footer">${rail("","演示设置","settings","review")}<p>本地示例数据 · 交互评审</p></div>`;
  $("review").innerHTML=`<div><h2>交互路径</h2><p style="margin-top:8px">选择场景，直接进入手机界面体验。</p></div><div class="review-section">${workflows.filter(([id])=>!["ton","split"].includes(id)||state.walletEnabled).map(([key,label,name])=>rail(key,label,name,"scenario")).join("")}</div><div class="review-section"><h3>演示环境</h3>${rail("offline",state.offline?"网络：模拟离线":"网络：正常","wifi","toggle")}${rail("walletEnabled",state.walletEnabled?"钱包入口：开启":"钱包入口：关闭","wallet","toggle")}</div>`;
  $("tabs").hidden=!activeRoot;
  $("tabs").innerHTML=rootTabs.map(([key,label,name])=>`<button class="tab" aria-current="${route.name===key}" ${action("root",key)}>${icon(name)}<span>${label}</span></button>`).join("");
  $("status-icons").innerHTML=icon("signal")+icon("wifi")+icon("battery");
  $("content").innerHTML=page(); $("content").scrollTop=0;
  drawOverlay();
  if (route.name==="chat") {
    const log=$("chat-log");
    if (route.highlight && $("msg-"+route.highlight)) $("msg-"+route.highlight).scrollIntoView({block:"center"});
    else if(log) log.scrollTop=log.scrollHeight;
  }
  discovery()?.afterRender?.(route,app); wallet()?.afterRender?.(route,app); extras()?.setupAudio(route);
  messagesNative()?.afterRender?.(route,app); callsNative()?.afterRender(route,app); botNative()?.afterRender?.(route,app);
}
function tile(label,i,act,value,tone="#1766fa") {
  return `<button class="tile" ${action(act,value)}><span class="row-icon" style="--tone:${tone}">${icon(i)}</span><span>${esc(label)}</span></button>`;
}
function drawOverlay() {
  const host=$("overlay");
  const o=overlay;
  if(!o) { host.innerHTML=""; return; }
  let title="",markup="";
  switch (o.kind) {
    case "assistant": title="问助理"; markup=assistant()?.overlay(app,o.spec)||"";break;
    case "new":
      title="新建";
      markup=`<div class="tile-grid">${tile("发消息","message-circle","nav","contacts")}${tile("添加联系人","user-plus","nav","addContact")}${tile("扫一扫","scan-line","nav","scan")}${tile("发起群聊","users","nav","newGroup")}${communityNative()?.newMenu(app)||""}</div>`; break;
    case "attachments":
      title="发送附件";
      markup=`<div class="tile-grid">${tile("照片","image","attachPick","照片")}${tile("拍摄","camera","attachPick","拍摄")}${tile("视频","video","attachPick","视频")}${tile("文件","file-text","attachPick","文件")}${tile("位置","map-pin","attachPick","位置")}${tile("联系人","user","attachPick","联系人")}${tile("小程序","layout-grid","nav","mini")}${chatById[o.id]?.type==="群组"?tile("发起活动","calendar","nav","exEventNew"):""}${state.walletEnabled?tile("发起收款","wallet","nav","walletReceive","#047457"):""}${state.walletEnabled&&chatById[o.id]?.type==="群组"?tile("群内分账","users","startSplit",o.id,"#047457"):""}</div>`; break;
    case "pick":
      title=o.type;
      markup=o.type==="照片" || o.type==="拍摄"
        ? `<p class="subtle">选择本地图片，或使用示例素材。</p><label class="field">从设备选择<input id="attachment-input" type="file" accept="image/*" capture="${o.type==="拍摄"?"environment":""}"></label>${button("发送示例照片","sendAttachment","照片","primary block")}`
        : o.type==="文件"
        ? `<label class="field">从设备选择<input id="attachment-input" type="file"></label>${button("发送示例文件","sendAttachment","文件","primary block")}`
        : o.type==="位置"
        ? `<div class="scan-preview">${icon("map-pin")}</div>${row("滨江步道","示例位置","map-pin","sendAttachment","位置")}`
        : availableChats().filter(c=>c.type==="联系人").map(c=>row(c.name,"@"+c.alias,"user","sendAttachment","联系人|"+c.id)).join("");
      break;
    case "emoji":
      title="表情";
      markup=`<div class="tile-grid">${["😀","😂","🥹","👍","❤️","🎉","🙏","👀","☀️","🎈","🤝","☕"].map(e=>`<button class="tile" style="font-size:24px;min-height:42px" ${action("insertEmoji",e)}>${e}</button>`).join("")}</div>`; break;
    case "voice":
      title="录音";
      markup=`<p class="subtle">播放预置语音，或发送示例录音体验弱网状态。</p><div class="actions">${button("播放示例","sampleVoice","","secondary","play")}${button("发送语音","sendVoice","","primary","send")}</div>`;break;
    case "share":
      title="转发到聊天";
      markup=`<p class="subtle">${esc(o.title)}</p><div class="list-section">${availableChats().filter(c=>["联系人","群组"].includes(c.type)).map(c=>row(c.name,c.type,"message-circle","shareTo",c.id)).join("")}</div>`;break;
    case "menu": {
      const c=chatById[o.id], s=state.chats[o.id]||{};
      title=c.name; markup=row(s.pinned?"取消置顶":"置顶会话","","pin","pinChat",o.id)+row(s.muted?"开启通知":"消息免打扰","","bell-off","muteChat",o.id)+row(s.archived?"移出归档":"归档会话","","archive","archiveChat",o.id);break;
    }
    case "nativeMessage": {
      const details=messagesNative()?.overlay(app,o);
      title=details?.title||"消息设置";markup=details?.markup||"";break;
    }
    case "message": {
      const m=getMessage(o.id);
      title=m?.kind || "消息";
      const secret=callsNative()?.secretFor(route.id,app);
      markup=`<p style="overflow-wrap:anywhere;padding:6px 0 12px">${esc(m?.text)}</p>`+(messagesNative()?.context(m,app)||"");
      if(!secret)markup+=row("收藏这条消息","","bookmark","saveMessage",o.id)+row("转发消息","","share","forwardMessage",o.id)+row("问助理","仅使用这条消息","sparkles","ai-open",o.id);
      if(m?.kind==="照片") markup+=`<img src="assets/discover-canal.jpg" alt="示例城市照片" style="border-radius:12px;margin-top:8px;width:100%;max-height:160px;object-fit:cover">`;
      break;
    }
    case "review":
      title="原型评审";
      markup=`<p class="subtle">示例数据保存在当前浏览器。扫码、电话、支付和钱包连接均为演示。</p>${workflows.filter(([id])=>!["ton","split"].includes(id)||state.walletEnabled).map(([key,label,i])=>row(label,"",i,"scenario",key)).join("")}${row(state.offline?"恢复网络":"模拟离线","","wifi","toggle","offline")}${row(state.walletEnabled?"关闭钱包入口":"开启钱包入口","","wallet","toggle","walletEnabled")}`;break;
    case "options":
      title=o.title; markup=o.items.map(v=>row(v,v===state[o.field]?"当前选择":"","check","changeOption",v)).join("");break;
  }
  host.innerHTML=`<div class="sheet-layer" data-dismiss="true"><section class="sheet" role="dialog" aria-modal="true" aria-label="${esc(title)}"><div class="sheet-grip"></div><div class="sheet-head"><h2>${esc(title)}</h2>${ib("x","关闭","closeOverlay","","plain")}</div>${markup}</section></div>`;
  host.querySelector(".sheet-head button")?.focus({preventScroll:true});
}
function getMessage(id) { return (state.history[route.id]||[]).find(m=>m.id===id); }
function openChat(id,highlight) {
  if(id==="assistant"&&botNative()){go("nativeBot",{id:"travel"});return;}
  if(id==="saved") {go("saved");return;}
  if(!chatById[id]) return;
  if(!state.chats[id]) state.chats[id]={};
  state.chats[id].unread=0;
  go("chat",{id,highlight});
}
function expireMessages() {
  const now=Date.now();
  for(const [id,list] of Object.entries(state.history)) {
    if(!list.some(message=>message.expiresAt&&message.expiresAt<=now))continue;
    state.history[id]=list.filter(message=>!message.expiresAt||message.expiresAt>now);
    state.saved=state.saved.filter(item=>item.chat!==id||state.history[id].some(message=>message.id===item.id));
  }
}
function messageExpiry(chat) {
  const secret=callsNative()?.messageExpiry(chat,app);
  const timeout=state.chats[chat]?.autoDeleteSeconds;
  return secret??(timeout?Date.now()+timeout*1000:undefined);
}
function addMessage(chat,text,kind,payment,discoveryItem,extra={}) {
  if(!state.history[chat]) state.history[chat]=[];
  const m={id:"m"+Date.now().toString(36)+Math.random().toString(36).slice(2,5),text,kind,payment,discovery:discoveryItem,event:extra.event,split:extra.split,aiCard:extra.aiCard,personalCard:extra.personalCard,nativeCallInvite:extra.nativeCallInvite,replyTo:extra.replyTo,album:extra.album,caption:extra.caption,scheduledAt:extra.scheduledAt,expiresAt:messageExpiry(chat),out:true,time:new Date().toLocaleTimeString("zh-CN",{hour:"2-digit",minute:"2-digit",hour12:false}),date:new Date().toISOString().slice(0,10),status:state.offline?"failed":"sent"};
  state.history[chat].push(m);
  overlay=null;
  if(route.name==="chat"&&route.id===chat) { delete route.highlight; render(); } else openChat(chat);
}
function preserveDraft() { if(route.name==="chat" && $("chat-input")) state.chatDrafts[route.id]=$("chat-input").value; }
function playSample() {
  const audio = new Audio("assets/sample-voice.wav");
  audio.play().catch(()=>toast("示例音频无法播放"));
  return audio;
}
function copy(value) {
  if(navigator.clipboard?.writeText) navigator.clipboard.writeText(value).then(()=>toast("已复制"),()=>toast(value));
  else toast(value);
}
function scenario(id) {
  switch(id) {
    case "scan":setRoot("contacts");go("scan");break;
    case "voice":state.offline=true;state.voice.zhou=true;setRoot("messages");openChat("zhou");break;
    case "file":setRoot("messages");openChat("team");go("chatSearch",{id:"team",kind:"文件"});break;
    case "watch":setRoot("discover");discovery()?.handle("dc-mode","video",app);break;
    case "apps":setRoot("profile");go("mini");break;
    case "ton":setRoot("profile");go("wallet");break;
    case "materials":setRoot("messages");openChat("team");go("exMaterials",{id:"team"});break;
    case "sourcePost":setRoot("discover");discovery()?.handle("dc-mode","video",app);break;
    case "event":setRoot("messages");openChat("team");go("exEvent",{id:"weekend"});break;
    case "transcript":setRoot("messages");openChat("team","voice-meeting");go("exTranscript",{id:"team|voice-meeting"});break;
    case "collections":setRoot("discover");go("discoverCollections");break;
    case "nativeLogin":setRoot("profile");go("nativeAccountLogin");break;
    case "nativeDevices":setRoot("profile");go("nativeAccountDevices");break;
    case "nativeFolders":setRoot("messages");go("nativeCommunityFolders");break;
    case "nativeGroups":setRoot("messages");go("nativeCommunityGroup",{id:"team"});break;
    case "nativeChannel":setRoot("discover");go("nativeCommunityChannel",{id:"city"});break;
    case "nativeCalls":setRoot("profile");go("calls");break;
    case "nativeBots":setRoot("profile");go("nativeBots");break;
    case "nativeMessages":setRoot("messages");openChat("team");break;
    case "entitlements":setRoot("profile");go("bizSubscriptions");break;
    case "business":setRoot("profile");go("bizHome");break;
    case "bizPaid":setRoot("discover");go("bizChannel");break;
    case "delegate":setRoot("profile");go("assistantCommands");break;
    case "assistant":setRoot("profile");go("assistant");assistant()?.handle("ai-guide","",app);break;
    case "split":setRoot("messages");openChat("team");go("splitNew",{chat:"team"});break;
  }
}
function dispatch(act,value,el) {
  if(!state.walletEnabled && (act.startsWith("wm-") || act==="payCard") && (value.includes("wallet")||value==="miniConnect"||act==="wm-mini-connect"||act==="payCard")) { toast("钱包入口已关闭"); return; }
  if(act==="nm-bulk-forward"&&callsNative()?.secretFor(route.id,app)){toast("秘密聊天示例不允许转发");return;}
  if(discovery()?.handle(act,value,app,el) || wallet()?.handle(act,value,app,el) || extras()?.handle(act,value,app,el) || assistant()?.handle(act,value,app,el) || delegation()?.handle(act,value,app,el) || business()?.handle(act,value,app,el) || window.profileUI?.handle(act,value,app) || accountNative()?.handle(act,value,app,el) || communityNative()?.handle(act,value,app,el) || messagesNative()?.handle(act,value,app,el) || callsNative()?.handle(act,value,app,el) || botNative()?.handle(act,value,app,el)) return;
  switch(act) {
    case "root":setRoot(value);break;
    case "nav":go(value);break;
    case "back":back();break;
    case "closeOverlay":overlay=null;drawOverlay();break;
    case "filter":state.filter=value;render();break;
    case "newMenu":openOverlay("new");break;
    case "review":openOverlay("review");break;
    case "scenario":scenario(value);break;
    case "archived":go("archived");break;
    case "chat":openChat(value);break;
    case "details":go("details",{id:value});break;
    case "contactCard":go("contactCard",{id:value});break;
    case "call":callsNative()?.start(app,value);break;
    case "toggleCallMute":state.callMuted=!state.callMuted;render();break;
    case "confirmAdd":state.added=true;state.chats.xu={unread:0};render();toast("已添加许知夏");break;
    case "lookupContact": {
      const q=$("contact-username")?.value.trim().replace(/^@/,"")||"";
      const found=q ? [chatById.xu,...availableChats()].find(c=>c.type==="联系人"&&matches([c.name,c.alias,c.pinyin].join(" "),q)) : null;
      $("new-contact-result").innerHTML=found ? row(found.name,"@"+found.alias,"user","contactCard",found.id) : empty(q?"找不到此示例联系人":"请输入用户名或手机号");
      break;
    }
    case "shareContact":share(chatById[value].name,"@"+chatById[value].alias);break;
    case "jump": {const [chat,id]=value.split("|");openChat(chat,id);break;}
    case "materials":go("exMaterials",{id:value});break;
    case "transcript":go("exTranscript",{id:route.id+"|"+value});break;
    case "eventCard":go("exEvent",{id:value});break;
    case "splitCard":go("splitDetail",{id:value});break;
    case "startSplit":go("splitNew",{chat:value});break;
    case "chatSearch":go("chatSearch",{id:value});break;
    case "chatMedia":go("chatSearch",{id:value,kind:"文件"});break;
    case "chatFilter":route.kind=value;render();break;
    case "savedFilter":route.kind=value;render();break;
    case "pinChat":
    case "muteChat":
    case "archiveChat": {
      if(!state.chats[value]) state.chats[value]={};
      const key=({pinChat:"pinned",muteChat:"muted",archiveChat:"archived"})[act];
      const scene=state.chats[value]; scene[key]=!scene[key]; overlay=null; render();
      toast(({pinned:scene.pinned?"会话已置顶":"已取消置顶",muted:scene.muted?"已开启免打扰":"通知已恢复",archived:scene.archived?"会话已归档":"会话已移出归档"})[key]);
      break;
    }
    case "voiceMode":preserveDraft();state.voice[value]=!state.voice[value];render();break;
    case "voiceDemo":if(!dragged) openOverlay("voice");break;
    case "sampleVoice":playSample();break;
    case "sendVoice":addMessage(route.id,"语音消息 · 0:03","语音");break;
    case "playVoice":
      if(state.playing===value && app.sampleAudio) { app.sampleAudio.pause(); state.playing=null; render(); }
      else { app.sampleAudio?.pause(); state.playing=value; app.sampleAudio=playSample(); app.sampleAudio.addEventListener("ended",()=>{state.playing=null;if(route.name==="chat")render();}); render(); }
      break;
    case "retry": {
      if(state.offline) {toast("仍处于模拟离线状态，请先恢复网络");break;}
      const m=getMessage(value);if(m) {m.status="sent";render();toast("已重新发送");}
      break;
    }
    case "attachments":preserveDraft();openOverlay("attachments",{id:route.id});break;
    case "attachPick":if(!messagesNative()?.attachment(value,app))openOverlay("pick",{type:value});break;
    case "sendAttachment": {
      const [kind,id]=value.split("|");const file=$("attachment-input")?.files?.[0];
      const label=file?.name||({照片:"滨江夜景.jpg",拍摄:"拍摄照片.jpg",文件:"需求清单.pdf",位置:"滨江步道",联系人:chatById[id]?.name})[kind]||kind;
      addMessage(route.id,label,kind==="拍摄"?"照片":kind);
      break;
    }
    case "emoji":openOverlay("emoji");break;
    case "insertEmoji": {
      const draft=$("chat-input"); if(draft) {draft.value+=value;overlay=null;drawOverlay();draft.focus();}
      else {state.voice[route.id]=false;state.chatDrafts[route.id]=(state.chatDrafts[route.id]||"")+value;overlay=null;render();$("chat-input")?.focus();}
      break;
    }
    case "openMessage":openOverlay("message",{id:value});break;
    case "saveMessage": {
      const m=getMessage(value);if(m&&!state.saved.some(i=>i.id===m.id)){state.saved.push({text:m.text,kind:m.kind||"消息",id:m.id,chat:route.id});save();}
      overlay=null;drawOverlay();toast("已保存到收藏");break;
    }
    case "forwardMessage": {if(callsNative()?.secretFor(route.id,app))break;const m=getMessage(value);if(m)share(m.text,m.kind||"",{payment:m.payment,discovery:m.discovery,event:m.event,split:m.split,aiCard:m.aiCard,personalCard:m.personalCard,nativeCallInvite:m.nativeCallInvite});break;}
    case "shareTo": {
      const o=overlay;if (!o || o.kind!=="share") break;
      addMessage(value,[o.title,(o.extra?.payment||o.extra?.event||o.extra?.split||o.extra?.aiCard)?"":o.body].filter(Boolean).join(" · "),o.extra?.payment?"收款请求":undefined,o.extra?.payment,o.extra?.discovery,o.extra);
      toast("已分享到"+chatById[value].name);break;
    }
    case "payCard": {const m=getMessage(value); if(m?.payment)go("walletPayment",m.payment);break;}
    case "toggle": {
      preserveDraft();state[value]=!state[value];
      if(value==="walletEnabled"&&!state.walletEnabled&&(route.name.startsWith("wallet")||route.name.startsWith("split")||route.name==="miniConnect")){setRoot("profile");}
      else {overlay=null;render();}
      toast(value==="offline"?(state.offline?"已模拟离线":"已恢复网络"):(state.walletEnabled?"已开启钱包演示":"已关闭钱包入口"));
      break;
    }
    case "toggleTheme":state.dark=!state.dark;render();break;
    case "toggleNotifications":state.notifications=!state.notifications;render();break;
    case "previewNotification":toast("周雨桐 · 周末的照片我整理好了");break;
    case "sessionInfo":toast("本地原型会话");break;
    case "languageOptions":openOverlay("options",{title:"语言",field:"language",items:["简体中文","跟随系统（简体中文）"]});break;
    case "privacyOptions":openOverlay("options",{title:"手机号可见范围",field:"privacy",items:["我的联系人","没有人"]});break;
    case "changeOption":if(overlay?.field){state[overlay.field]=value;overlay=null;render();}break;
    case "createGroup": {
      const name=$("group-name")?.value.trim();
      const members=[...document.querySelectorAll('[name="group-member"]:checked')];
      if(!name||!members.length){toast("请输入群组名称并选择成员");break;}
      const id="group"+Date.now().toString(36);
      const group={id,name,alias:"",type:"群组",glyph:"users",time:"刚刚",text:"群聊已创建",members:(members.length+1)+" 位成员"};
      chatById[id]=group;chats.unshift(group);
      state.customGroups=[...(state.customGroups||[]),group];
      state.chats[id]={unread:0,autoDeleteSeconds:accountNative()?.defaultTimeout(app)||0};state.history[id]=[{id:id+"-created",text:"群聊已创建",time:"刚刚"}];communityNative()?.seedMembers?.(id,members.map(input=>input.value),app);setRoot("messages");openChat(id);break;
    }
  }
}
for(const group of state.customGroups||[]){chats.unshift(group);chatById[group.id]=group;}
document.addEventListener("click",(event)=>{
  if(event.target.matches("[data-dismiss]")){overlay=null;drawOverlay();return;}
  const el=event.target.closest("[data-action]");
  if(!el) {
    const item=event.target.closest("[data-message]");
    if(item && route.name==="chat" && !dragged && !messagesNative()?.activateSelection(item.dataset.message,app)) openOverlay("message",{id:item.dataset.message});
    return;
  }
  if(dragged && (el.matches("[data-conversation]")||el.id==="voice-record"||el.closest("[data-message]"))) { dragged=false;return; }
  dispatch(el.dataset.action,el.dataset.value||"",el);
});
document.addEventListener("input",(event)=>{
  const el=event.target;
  extras()?.handleField(el,app);
  window.profileUI?.onField(event,app);
  if(el.id==="query") { route.query=el.value;$("results").innerHTML=globalResults(el.value); }
  if(el.id==="people-query") {route.query=el.value;$("people-list").innerHTML=peopleResults(el.value);}
  if(el.id==="message-query") {route.query=el.value;$("message-results").innerHTML=messageResults();}
  if(el.id==="chat-input") {state.chatDrafts[route.id]=el.value;save();}
});
document.addEventListener("change",(event)=>{
  messagesNative()?.onField?.(event,app);
  window.profileUI?.onField(event,app);
  if(event.target.tagName==="SELECT") extras()?.handleField(event.target,app);
  if(event.target.id==="ai-range") assistant()?.handle("ai-range",event.target.value,app);
  if(event.target.id==="message-date") {route.date=event.target.value;$("message-results").innerHTML=messageResults();}
  if(event.target.id==="message-author") {route.author=event.target.value;$("message-results").innerHTML=messageResults();}
  if(event.target.id==="attachment-input"&&event.target.files.length) {
    const kind=overlay?.type || "文件"; const file=event.target.files[0];
    const container=event.target.closest(".sheet");
    container.querySelector(".primary").textContent="发送 "+file.name;
    container.querySelector(".primary").dataset.value=kind;
  }
});
document.addEventListener("submit",(event)=>{
  if(event.target.id!=="chat-composer") return;
  event.preventDefault();
  const text=$("chat-input")?.value.trim();
  if(messagesNative()?.submit(text,app))return;
  if(text){state.chatDrafts[route.id]="";addMessage(route.id,text);}
});
document.addEventListener("keydown",(event)=>{
  if(event.key==="Escape"&&(overlay||stack.length)){event.preventDefault();back();}
  if(event.key==="Enter"&&event.target.id==="contact-username"){event.preventDefault();dispatch("lookupContact","",event.target);}
});
document.addEventListener("contextmenu",(event)=>{
  const el=event.target.closest("[data-conversation]");
  if(el && route.name==="messages"){event.preventDefault();openOverlay("menu",{id:el.dataset.conversation});}
  const message=event.target.closest("[data-message]");
  if(message && route.name==="chat"){event.preventDefault();openOverlay("message",{id:message.dataset.message});}
});
document.addEventListener("pointerdown",(event)=>{
  dragged=false;
  const element=event.target.closest("[data-conversation],#voice-record,[data-message]");
  if(!element) return;
  pressY=event.clientY;
  if(element.id==="voice-record") {
    recordingAt=0;
    voiceTimer=setTimeout(()=>{ recordingAt=Date.now();element.textContent="正在录音 · 上滑取消"; },220);
  } else if(route.name==="messages") menuTimer=setTimeout(()=>{dragged=true;openOverlay("menu",{id:element.dataset.conversation});},540);
  else if(route.name==="chat"&&element.dataset.message)menuTimer=setTimeout(()=>{dragged=true;openOverlay("message",{id:element.dataset.message});},540);
});
document.addEventListener("pointermove",(event)=>{
  if(Math.abs(event.clientY-pressY)>16) clearTimeout(menuTimer);
  if(recordingAt && $("voice-record")) $("voice-record").textContent=pressY-event.clientY>45?"松开取消":"正在录音 · 上滑取消";
});
document.addEventListener("pointerup",(event)=>{
  clearTimeout(menuTimer);clearTimeout(voiceTimer);
  if(!recordingAt) return;
  const id=route.id;const elapsed=Math.max(1,Math.floor((Date.now()-recordingAt)/1000));recordingAt=0;dragged=true;
  if(pressY-event.clientY>45) {render();toast("已取消录音");}
  else addMessage(id,"语音消息 · 0:"+String(elapsed).padStart(2,"0"),"语音");
});
document.addEventListener("pointercancel",()=>{clearTimeout(menuTimer);clearTimeout(voiceTimer);recordingAt=0;});
document.addEventListener("visibilitychange",()=>accountNative()?.handleVisibility?.(app));
window.addEventListener("hashchange",()=>{if(location.hash==="#business-contact"&&route.name!=="bizContact")go("bizContact");});
render();
