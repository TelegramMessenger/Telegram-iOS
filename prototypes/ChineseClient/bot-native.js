(() => {
    "use strict";

    const bots = {
        travel: {name:"旅行备忘", username:"travel_assistant_bot", icon:"map-pin", app:"notes",
            intro:"保存行程、查集合地点，或打开协作便签。",
            commands:[["start","开始使用"],["help","查看帮助"],["itinerary","查看已保存的杭州行程"],["app","打开协作便签"]]},
        tools: {name:"群组投票", username:"group_vote_helper_bot", icon:"check", app:"poll",
            intro:"通过命令或按钮打开一个演示群投票。",
            commands:[["start","开始使用"],["help","查看帮助"],["poll","创建投票示例"],["app","打开投票工具"]]}
    };
    const initial = {travel:{messages:[{text:"你的杭州行程已保存。",kind:"itinerary"}]},tools:{messages:[]}};

    function model(app,id) {
        const all=app.state.nativeBotChats ||= {};
        return all[id] ||= {...initial[id],messages:initial[id].messages.map(message=>({...message})),menu:false,replyKeyboard:false};
    }

    function heading(title, label, bot) {
        return `${head(title)}<div class="panel bn-profile"><span class="row-icon">${icon(bot.icon)}</span>
            <div class="row-body"><strong>${esc(label)}</strong><small>@${esc(bot.username)} · 机器人</small></div></div>`;
    }

    function markup(id,message) {
        const bot = bots[id];
        const inline = message.kind === "welcome"
            ? `${button("查看命令","bn-menu",id,"secondary")}${button("打开小程序","wm-mini-launch",bot.app,"secondary","external-link")}`
            : message.kind === "itinerary"
                ? `${button("查看集合地点","bn-callback","location","secondary")}${button("打开协作便签","wm-mini-launch","notes","secondary")}`
                : message.kind === "poll"
                    ? `${button("打开投票工具","wm-mini-launch","poll","secondary")}`
                    : message.kind === "app"
                        ? `${button("打开小程序","wm-mini-launch",bot.app,"secondary","external-link")}`
                        : "";
        return `<div class="bubble ${message.out?"out":""}"><span>${esc(message.text)}</span>${inline?`<div class="bn-inline">${inline}</div>`:""}</div>`;
    }

    function conversation(id,app) {
        const bot=bots[id];
        if(!bot)return directory();
        const state=model(app,id);
        return `<div class="full-screen bn-chat">${heading(bot.name,bot.name,bot)}
            <div class="chat-log bn-log" id="bn-log" aria-live="polite">${state.messages.length?state.messages.map(message=>markup(id,message)).join(""):`
                <div class="bn-empty">${icon("message-circle")}<p>${esc(bot.intro)}</p>${button("开始","bn-command","start","primary")}</div>`}</div>
            ${state.menu?`<div class="bn-keyboard" role="group" aria-label="机器人命令">
                ${bot.commands.map(([name,title])=>row("/"+name,title,"terminal","bn-command",name)).join("")}</div>`:""}
            ${state.replyKeyboard?`<div class="bn-replies" role="group" aria-label="回复键盘">
                ${button("集合地点","bn-callback","location","secondary")}${button("行程时间","bn-callback","time","secondary")}
                ${button("收起键盘","bn-hide-keys",id,"secondary")}</div>`:""}
            <form class="composer bn-composer" id="bn-compose">
                ${button(state.menu?"收起":"命令","bn-menu",id,"secondary")}<input id="bn-message" name="message" maxlength="240" placeholder="输入消息或 /命令" aria-label="机器人消息">
                <button type="submit" class="primary" aria-label="发送给机器人">${icon("send")}</button></form></div>`;
    }

    function directory() {
        return `${head("机器人与小程序")}<div class="page-pad bn-page"><div class="panel">
            ${Object.entries(bots).map(([id,bot])=>row(bot.name,"@"+bot.username,bot.icon,"bn-open",id)).join("")}
            ${row("我的小程序","最近使用和已固定","layout-grid","nav","mini")}</div></div>`;
    }

    function send(app,id,message) {
        const bot=bots[id];
        const state=model(app,id);
        const command=message.trim().split(/\s+/,1)[0].replace(/^\//,"").replace(/@.*$/,"").toLowerCase();
        state.menu=false;
        state.messages.push({text:message,out:true});
        switch(command) {
        case "start": state.messages.push({kind:"welcome",text:bot.intro});break;
        case "help": state.messages.push({kind:"welcome",text:bot.commands.map(([name,title])=>"/"+name+" · "+title).join("　")});break;
        case "itinerary":
            if(id==="travel"){
                state.messages.push({kind:"itinerary",text:"杭州周末行程：周六上午出发，下午到西湖。"});
                state.replyKeyboard=true;
            } else state.messages.push({text:"此机器人不提供行程。输入 /help 查看命令。"});
            break;
        case "poll":
            state.messages.push(id==="tools"?{kind:"poll",text:"试试从 Bot 内打开群组投票工具。"}:{text:"此机器人不提供群组投票。输入 /help 查看命令。"});
            break;
        case "app": state.messages.push({kind:"app",text:"已为你准备小程序。打开时可查看它请求的权限。"});break;
        default: state.messages.push({text:"未匹配到示例命令。输入 /help 或从命令菜单选择。"});
        }
        app.render();
        document.getElementById("bn-message")?.focus();
    }

    function render(route,app) {
        if(route.name==="nativeBots")return directory();
        if(route.name==="nativeBot")return conversation(route.id,app);
        return null;
    }

    function afterRender(route,app) {
        if(route.name!=="nativeBot"||!bots[route.id])return;
        const log=document.getElementById("bn-log");
        if(log)log.scrollTop=log.scrollHeight;
        document.getElementById("bn-compose")?.addEventListener("submit",event=>{
            event.preventDefault();
            const message=document.getElementById("bn-message")?.value.trim();
            if(message)send(app,route.id,message);
        });
    }

    function handle(action,value,app) {
        if(!action.startsWith("bn-"))return false;
        if(action==="bn-open"){
            if(bots[value])app.go("nativeBot",{id:value});
            return true;
        }
        const id=app.route.id;
        if(app.route.name!=="nativeBot"||!bots[id])return true;
        const state=model(app,id);
        switch(action) {
        case "bn-menu": state.menu=!state.menu;state.replyKeyboard=false;app.render();break;
        case "bn-hide-keys": state.replyKeyboard=false;app.render();break;
        case "bn-command":
            if (bots[id].commands.some(([name])=>name===value))send(app,id,"/"+value);
            break;
        case "bn-callback":
            if(id!=="travel"||!["location","time"].includes(value))break;
            state.messages.push({text:value==="location"?"集合地点：龙翔桥站 B 口。":"集合时间：周六上午 10:00。"});
            state.replyKeyboard=false;app.render();
            break;
        }
        return true;
    }

    window.botNative={render,handle,afterRender};
})();
