(() => {
    const devices = [
        ["current", "iPhone · 此设备", "当前会话"],
        ["mac", "MacBook · Telegram Desktop", "今天 10:12"],
        ["web", "浏览器 · Telegram Web", "昨天 19:40"]
    ];
    const areas = {phone:"手机号码", seen:"最后上线时间", photo:"个人头像", calls:"通话", groups:"群组与频道"};
    const privacyModes = ["所有人", "我的联系人", "无人"];
    const expiryModes = ["关闭", "1 天", "1 周", "1 个月"];
    const expirySeconds = {"关闭":0,"1 天":86400,"1 周":604800,"1 个月":2592000};
    const lockSeconds = {"立即":0,"1 分钟":60,"5 分钟":300,"1 小时":3600};
    let inactiveAt=null;
    const lockModes = ["立即", "1 分钟", "5 分钟", "1 小时"];
    const channels = {direct:"私聊", groups:"群组", channels:"频道", preview:"显示消息预览"};
    const networks = {mobile:"蜂窝网络", wifi:"Wi-Fi", roaming:"漫游"};
    const mediaTypes = {photos:"照片", videos:"视频", files:"文件"};
    const blockedExamples = ["林一帆", "方悦", "示例机器人"];

    function accountState(app) {
        return app.state.nativeAccount ??= {
            accounts: [
                {id:"personal", name: app.state.profileName || "陈小满", phone:"+86 •••• 3800"},
                {id:"work", name:"设计工作号", phone:"+86 •••• 5120"}
            ],
            current:"personal", sessions:{}, blocked:["活动推广账号"], autoDelete:"关闭",
            privacy:{phone:"无人", seen:"我的联系人", photo:"所有人", calls:"我的联系人", groups:"我的联系人"},
            alerts:{direct:true, groups:true, channels:true, preview:true}, lock:false, lockDelay:"1 分钟",
            cache:{photos:184, videos:486, files:132},
            downloads:{
                mobile:{photos:true,videos:false,files:false}, wifi:{photos:true,videos:true,files:true},
                roaming:{photos:false,videos:false,files:false}
            }
        };
    }

    const panel = (body, style = "") => `<section class="panel na-panel ${style}">${body}</section>`;
    const text = (body) => `<p class="muted na-caption">${body}</p>`;
    const controls = (app, title, action, value = "", style = "primary") =>
        `<button type="button" class="${style}" data-action="${action}" data-value="${app.esc(value)}">${app.esc(title)}</button>`;
    const listRow = (app, name, subtitle, action, value, icon = "settings", badge = "") =>
        `<button type="button" class="list-row na-row" data-action="${action}" data-value="${app.esc(value)}"><span class="row-icon">${app.icon(icon)}</span><span class="row-body"><strong>${app.esc(name)}</strong>${subtitle ? `<small class="muted">${app.esc(subtitle)}</small>` : ""}</span><span class="na-tail">${badge ? app.esc(badge) : app.icon("chevron-right")}</span></button>`;
    const navRow = (app, name, subtitle, route, icon) => listRow(app, name, subtitle, "na-go", route, icon);
    const toggle = (app, name, action, value, enabled) =>
        `<button type="button" role="switch" aria-checked="${enabled}" class="list-row na-row" data-action="${action}" data-value="${app.esc(value)}"><span class="row-body"><strong>${app.esc(name)}</strong></span><span class="na-toggle" aria-hidden="true"></span></button>`;
    const picker = (app, items, selected, action) => panel(items.map(item =>
        `<button type="button" class="list-row na-row" data-action="${action}" data-value="${app.esc(item)}" aria-pressed="${item === selected}"><span class="row-body"><strong>${app.esc(item)}</strong></span>${item === selected ? `<span class="na-tail">${app.icon("check")}</span>` : ""}</button>`
    ).join(""));
    const field = (label, id, placeholder, inputmode = "text", type = "text", max = 40) =>
        `<label class="field">${label}<input id="${id}" type="${type}" inputmode="${inputmode}" placeholder="${placeholder}" maxlength="${max}" autocomplete="off"></label>`;

    function page(app, title, contents, demo = false) {
        return `<header class="page-head"><button type="button" class="icon-btn plain" data-action="back" aria-label="返回">${app.icon("arrow-left")}</button><h1>${app.esc(title)}</h1>${demo ? '<span class="na-demo">演示</span>' : '<span class="spacer"></span>'}</header><div class="na-wrap">${contents}</div>`;
    }

    function dashboard(app, model) {
        const accounts = model.accounts.map(account => listRow(app,
            account.id === model.current ? app.state.profileName : account.name,
            account.phone, "na-switch", account.id, "user", account.id === model.current ? "使用中" : "")).join("");
        return page(app, "账号管理",
            panel(accounts || text("暂无已登录账号。")) +
            panel(navRow(app, "添加账号", "使用手机号登录或注册", "nativeAccountLogin", "user-plus")) +
            (model.current ? panel(navRow(app, "设备与会话", "管理已登录的设备", "nativeAccountDevices", "phone")) +
                controls(app, "退出当前账号", "na-go", "nativeAccountLogout", "danger") : ""), true);
    }

    function auth(app, route) {
        const step = route.step || "phone";
        switch (step) {
            case "code": return page(app, "验证手机号", panel(
                text(`正在验证 ${app.esc(route.phone)}，演示验证码为 <strong>12345</strong>。`) +
                field("验证码", "na-code", "5 位验证码", "numeric", "text", 5) +
                controls(app, "继续", "na-code-next") + controls(app, "重新发送验证码", "na-resend", "", "secondary"), "na-form"), true);
            case "password": return page(app, "两步验证", panel(
                field("两步验证密码", "na-password", "输入演示密码", "text", "password") +
                text("演示密码为 <strong>demo2026</strong>。") +
                controls(app, "登录", "na-password-next") + controls(app, "忘记密码", "na-recover", "", "secondary"), "na-form"), true);
            case "recovery": return page(app, "恢复账号", panel(text("已向示例邮箱 x•••@example.com 生成恢复验证码。") +
                field("恢复验证码", "na-recovery", "6 位验证码", "numeric", "text", 6) +
                text("演示恢复码为 <strong>654321</strong>。") + controls(app, "验证并登录", "na-recovery-next"), "na-form"), true);
            case "profile": return page(app, "创建账号", panel(
                field("昵称", "na-profile", "你希望别人怎么称呼你？", "text", "text", 24) +
                controls(app, "创建演示账号", "na-profile-next"), "na-form"), true);
            default: return page(app, "登录 Telegram", panel(
                `<label class="field">国家或地区<select id="na-country"><option value="+86">中国大陆 +86</option><option value="+852">中国香港 +852</option><option value="+1">美国 +1</option></select></label>` +
                field("手机号", "na-phone", "输入演示手机号", "tel", "text", 20) +
                text("仅使用示例号码。账号列表只保存掩码后的号码。") +
                controls(app, "获取验证码", "na-request-code", "login") +
                controls(app, "创建新账号", "na-request-code", "signup", "secondary"), "na-form"), true);
        }
    }

    function confirm(app, heading, body, label, action, value = "") {
        return page(app, heading, panel(text(app.esc(body))) + controls(app, label, action, value, "danger") +
            controls(app, "取消", "back", "", "secondary"), true);
    }

    function sessions(model) {
        return model.sessions[model.current] ?? devices;
    }

    function deviceList(app, model) {
        const rows = sessions(model);
        const body = rows.map(([id, title, subtitle]) => id === "current"
            ? `<div class="list-row na-row"><span class="row-icon">${app.icon("phone")}</span><span class="row-body"><strong>${title}</strong><small class="muted">${subtitle}</small></span></div>`
            : listRow(app, title, subtitle, "na-device-review", id, "monitor")).join("");
        return page(app, "设备与会话", panel(body) +
            (rows.length > 1 ? controls(app, "结束其他会话", "na-device-review", "all", "danger") :
                text("目前只有此设备保持登录。")), true);
    }

    function security(app, model) {
        return page(app, "隐私与安全", panel(
            navRow(app, "隐私权限", "手机号、头像、上线状态与邀请", "nativeSecurityPrivacy", "shield") +
            navRow(app, "已屏蔽用户", `${model.blocked.length} 人`, "nativeSecurityBlocklist", "user") +
            navRow(app, "应用锁", model.lock ? "已开启" : "关闭", "nativeSecurityAppLock", "lock") +
            navRow(app, "自动删除消息", model.autoDelete, "nativeSecurityAutoDelete", "clock") +
            navRow(app, "设备与会话", "", "nativeAccountDevices", "phone")));
    }

    function blocklist(app, model, route) {
        const adding = route.step === "add";
        const names = adding ? blockedExamples.filter(name => !model.blocked.includes(name)) : model.blocked;
        const rows = names.map(name => listRow(app, name, adding ? "示例账号" : "已屏蔽", adding ? "na-block" : "na-unblock", name, "user", adding ? "" : "解除")).join("");
        return page(app, adding ? "屏蔽用户" : "已屏蔽用户", panel(rows || text("暂无用户。")) +
            (adding ? "" : controls(app, "添加屏蔽用户", "na-add-block", "", "secondary")));
    }

    function appLock(app, model, route) {
        if (route.step === "setup" || route.step === "unlock") {
            const setup = route.step === "setup";
            return page(app, setup ? "设置应用锁" : "解锁应用", panel(
                field("应用密码", "na-pin", "4 位数字", "numeric", "password", 4) +
                text("演示密码为 <strong>2468</strong>。") +
                controls(app, setup ? "启用应用锁" : "解锁", "na-pin-next"), "na-form"), true);
        }
        return page(app, "应用锁", panel(toggle(app, "使用应用密码", "na-lock-toggle", "", model.lock)) +
            (model.lock ? text("自动锁定时间") + picker(app, lockModes, model.lockDelay, "na-lock-delay") +
                controls(app, "模拟锁屏", "na-try-lock", "", "secondary") : ""), true);
    }

    function downloadDescription(options) {
        const names = Object.entries(mediaTypes).filter(([id]) => options[id]).map(([, name]) => name);
        return names.join("、") || "关闭自动下载";
    }

    function storage(app, model) {
        const total = Object.values(model.cache).reduce((sum, amount) => sum + amount, 0);
        const chart = Object.entries(model.cache).map(([id, size]) => `<span class="na-chart-${id}" style="flex-grow:${size}"></span>`).join("");
        return page(app, "数据与存储", panel(
            `<div class="na-cache-total"><span>本机缓存</span><strong>${total} <small>MB</small></strong></div><div class="na-chart" aria-hidden="true">${chart}</div>` +
            controls(app, "管理缓存", "na-go", "nativeStorageCache", "secondary"), "na-form") +
            panel(Object.entries(networks).map(([id, name]) => listRow(app, name, downloadDescription(model.downloads[id]), "na-network", id, "wifi")).join("")), true);
    }

    function cache(app, model) {
        const total = Object.values(model.cache).reduce((sum, amount) => sum + amount, 0);
        const rows = Object.entries(model.cache).map(([id, size]) =>
            `<label class="list-row na-row na-cache-row"><input type="checkbox" id="na-cache-${id}" ${size ? "checked" : "disabled"}><span class="row-body"><strong>${mediaTypes[id]}</strong></span><span class="na-tail">${size} MB</span></label>`
        ).join("");
        return page(app, "管理缓存", panel(rows) + text("清理会释放本地缓存，聊天里的消息仍会保留。") +
            (total ? controls(app, "清理所选缓存", "na-clear-cache", "", "danger") : text("缓存已清理。")), true);
    }

    function render(route, app) {
        if (!/^(nativeAccount|nativeSecurity|nativeStorage)/.test(route.name)) return null;
        const model = accountState(app);
        switch (route.name) {
            case "nativeAccount": return dashboard(app, model);
            case "nativeAccountLogin": return auth(app, route);
            case "nativeAccountLogout":
                return confirm(app, "退出账号", "当前演示会话将退出，你可以添加或切换其他账号。", "退出当前账号", "na-logout");
            case "nativeAccountDevices": return deviceList(app, model);
            case "nativeAccountDeviceReview": {
                const device = sessions(model).find(([id]) => id === route.id && id !== "current");
                if (!device && route.id !== "all") return deviceList(app, model);
                const body = device ? `将结束 ${device[1]} 上的示例会话。` : "将结束此设备以外的所有示例会话。";
                return confirm(app, "结束会话", body, "结束会话", "na-device-revoke", route.id);
            }
            case "nativeSecurity": return security(app, model);
            case "nativeSecurityPrivacy":
                return areas[route.id]
                    ? page(app, areas[route.id], picker(app, privacyModes, model.privacy[route.id], "na-set-privacy"))
                    : page(app, "隐私权限", panel(Object.entries(areas).map(([id, name]) =>
                        listRow(app, name, model.privacy[id], "na-privacy-area", id, "shield")).join("")));
            case "nativeSecurityNotifications": {
                const enabled = app.state.notifications !== false;
                return page(app, "通知与声音", panel(toggle(app, "允许消息通知", "na-notification", "all", enabled)) +
                    (enabled ? panel(Object.entries(channels).map(([id, name]) =>
                        toggle(app, name, "na-notification", id, model.alerts[id])).join("")) : ""));
            }
            case "nativeSecurityBlocklist": return blocklist(app, model, route);
            case "nativeSecurityAppLock": return appLock(app, model, route);
            case "nativeSecurityAutoDelete":
                return page(app, "自动删除消息", text("为新建聊天设置默认的自动删除时间。") +
                    picker(app, expiryModes, model.autoDelete, "na-auto-delete"));
            case "nativeStorage": return storage(app, model);
            case "nativeStorageCache": return cache(app, model);
            case "nativeStorageDownload": {
                const settings = model.downloads[route.id];
                if (!settings) return storage(app, model);
                return page(app, `${networks[route.id]}自动下载`, panel(Object.entries(mediaTypes).map(([id, name]) =>
                    toggle(app, name, "na-download", id, settings[id])).join("")) + text("关闭自动下载后，仍可在聊天中点按下载。"));
            }
            default: return null;
        }
    }

    const read = (id) => document.getElementById(id)?.value?.trim() ?? "";
    const digits = (value) => value.normalize("NFKC").replace(/[\s()-]/g, "");

    function invalid(app, id, message) {
        document.getElementById(id)?.setAttribute("aria-invalid", "true");
        document.getElementById(id)?.focus();
        app.toast(message);
    }

    function switchAccount(app, model, id) {
        const account = model.accounts.find(account => account.id === id);
        if (!account) return;
        const previous = model.accounts.find(account => account.id === model.current);
        if (previous && app.state.profileName) previous.name = app.state.profileName;
        model.current = id;
        app.state.profileName = account.name;
    }

    function login(app, model, route, name = "Telegram 演示账号") {
        let account = model.accounts.find(account => account.phone === route.phone);
        if (!account) {
            account = {id:`account-${Date.now()}-${model.accounts.length}`, name, phone:route.phone};
            model.accounts.push(account);
        }
        switchAccount(app, model, account.id);
        if (app.setRoot) app.setRoot("profile");
        app.go("nativeAccount");
        app.toast(route.mode === "signup" ? "已创建演示账号" : "已登录演示账号");
    }

    function handle(action, value, app) {
        if (!action.startsWith("na-")) return false;
        const model = accountState(app);
        const route = app.route;
        switch (action) {
            case "na-go": app.go(value); break;
            case "na-switch":
                switchAccount(app, model, value);
                app.render();
                app.toast("已切换账号");
                break;
            case "na-request-code": {
                const country = read("na-country");
                const phone = digits(read("na-phone"));
                if (!/^\d{6,15}$/.test(phone) || (country === "+86" && !/^1\d{10}$/.test(phone))) {
                    invalid(app, "na-phone", country === "+86" ? "请输入 11 位示例手机号" : "请输入示例手机号");
                    break;
                }
                app.go("nativeAccountLogin", {step:"code", phone:`${country} •••• ${phone.slice(-4)}`, mode:value});
                break;
            }
            case "na-code-next":
                if (digits(read("na-code")) !== "12345") invalid(app, "na-code", "请使用演示验证码 12345");
                else app.go("nativeAccountLogin", {step:route.mode === "signup" ? "profile" : "password", phone:route.phone, mode:route.mode});
                break;
            case "na-resend": app.toast("已重新生成演示验证码 12345"); break;
            case "na-recover": app.go("nativeAccountLogin", {step:"recovery", phone:route.phone, mode:route.mode}); break;
            case "na-password-next":
                if (read("na-password") !== "demo2026") invalid(app, "na-password", "请使用演示密码 demo2026");
                else login(app, model, route);
                break;
            case "na-recovery-next":
                if (digits(read("na-recovery")) !== "654321") invalid(app, "na-recovery", "请使用演示恢复码 654321");
                else login(app, model, route);
                break;
            case "na-profile-next":
                if (!read("na-profile")) invalid(app, "na-profile", "请输入昵称");
                else login(app, model, route, read("na-profile"));
                break;
            case "na-logout": {
                model.accounts = model.accounts.filter(account => account.id !== model.current);
                delete model.sessions[model.current];
                model.current = null;
                const next = model.accounts[0];
                if (next) {
                    switchAccount(app, model, next.id);
                    app.back();
                } else {
                    app.state.profileName = "未登录";
                    if (app.setRoot) app.setRoot("profile");
                    app.go("nativeAccountLogin");
                }
                app.toast("已退出当前账号");
                break;
            }
            case "na-device-review": app.go("nativeAccountDeviceReview", {id:value}); break;
            case "na-device-revoke":
                if (model.current) model.sessions[model.current] = sessions(model).filter(([id]) => id === "current" || (value !== "all" && value !== id));
                app.back();
                app.toast("已结束示例会话");
                break;
            case "na-privacy-area":
                if (Object.hasOwn(areas, value)) app.go("nativeSecurityPrivacy", {id:value});
                break;
            case "na-set-privacy":
                if (Object.hasOwn(areas, route.id) && privacyModes.includes(value)) {
                    model.privacy[route.id] = value;
                    if (route.id === "phone") app.state.privacy = value;
                    app.back();
                }
                break;
            case "na-notification":
                if (value === "all") app.state.notifications = app.state.notifications === false;
                else if (Object.hasOwn(channels, value)) model.alerts[value] = !model.alerts[value];
                app.render();
                break;
            case "na-add-block": app.go("nativeSecurityBlocklist", {step:"add"}); break;
            case "na-block":
                if (blockedExamples.includes(value) && !model.blocked.includes(value)) model.blocked.push(value);
                app.back();
                app.toast("已屏蔽用户");
                break;
            case "na-unblock":
                model.blocked = model.blocked.filter(name => name !== value);
                app.render();
                app.toast("已解除屏蔽");
                break;
            case "na-lock-toggle":
                if (model.lock) {
                    model.lock = false;
                    model.locked = false;
                    app.render();
                } else {
                    app.go("nativeSecurityAppLock", {step:"setup"});
                }
                break;
            case "na-pin-next":
                if (digits(read("na-pin")) !== "2468") {
                    invalid(app, "na-pin", "请使用演示密码 2468");
                } else {
                    model.lock = true;
                    model.locked = false;
                    app.back();
                    app.toast(route.step === "setup" ? "已开启应用锁" : "已解锁");
                }
                break;
            case "na-try-lock":
                if (model.lock) {model.locked=true;app.go("nativeSecurityAppLock", {step:"unlock"});}
                break;
            case "na-lock-delay":
                if (lockModes.includes(value)) model.lockDelay = value;
                app.render();
                break;
            case "na-auto-delete":
                if (expiryModes.includes(value)) model.autoDelete = value;
                app.render();
                app.toast("已更新默认时长");
                break;
            case "na-network":
                if (Object.hasOwn(networks, value)) app.go("nativeStorageDownload", {id:value});
                break;
            case "na-download":
                if (model.downloads[route.id] && Object.hasOwn(mediaTypes, value)) {
                    const options = model.downloads[route.id];
                    options[value] = !options[value];
                }
                app.render();
                break;
            case "na-clear-cache": {
                const marked = Object.keys(mediaTypes).filter(id => document.getElementById("na-cache-" + id)?.checked);
                const freed = marked.reduce((total, id) => total + model.cache[id], 0);
                if (!freed) {
                    app.toast("请选择要清理的缓存");
                } else {
                    marked.forEach(id => model.cache[id] = 0);
                    app.render();
                    app.toast(`已释放 ${freed} MB`);
                }
                break;
            }
            default: return false;
        }
        return true;
    }

    function handleVisibility(app) {
        const model=app.state.nativeAccount;
        if(document.hidden){inactiveAt=Date.now();return;}
        if(model?.lock&&inactiveAt!==null&&Date.now()-inactiveAt>=1000*(lockSeconds[model.lockDelay]??60)) {
            model.locked=true;
            app.go("nativeSecurityAppLock",{step:"unlock"});
        }
        inactiveAt=null;
    }

    const defaultTimeout = app => expirySeconds[app.state.nativeAccount?.autoDelete] || 0;

    window.accountNative = {render, handle, handleVisibility, defaultTimeout};
})();
