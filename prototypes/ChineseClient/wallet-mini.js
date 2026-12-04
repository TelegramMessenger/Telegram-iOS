(() => {
    const demoAddress = "UQ_DEMO_TON_84mx2KqP7g3dA9HNw4E2iG6T8";
    const initialBalance = 1286.40;
    const fixedFee = 0.15;
    const miniApps = {
        bill: {
            title: "账单助手", detail: "在聊天里发起一笔收款请求，查看示例账单。", category: "日常工具",
            icon: "receipt", tone: "#4e5de5", background: "#eceeff", action: "发起收款"
        },
        poll: {
            title: "投票工具", detail: "用群投票收集意见，把投票邀请发到聊天。", category: "群组工具",
            icon: "chart-bar", tone: "#00958e", background: "#e4f7f4", action: "分享投票邀请"
        },
        notes: {
            title: "协作便签", detail: "在群里分享一条待办事项或重要提醒。", category: "效率工具",
            icon: "notebook-pen", tone: "#b45e18", background: "#fff2dd", action: "分享便签"
        }
    };
    const miniPermissions = {
        bill: {bot:"@bill_assistant_bot", purpose:"展示账单和示例收款工具", write:true},
        poll: {bot:"@group_vote_helper_bot", purpose:"创建投票并选择分享到哪个群", write:true},
        notes: {bot:"@travel_assistant_bot", purpose:"编辑提示后分享给指定聊天", contact:true}
    };
    const exampleHistory = [
        {id: "demo-128", title: "林晓", note: "周末晚餐", time: "今天 14:20", amount: 86.00, incoming: true, status: "confirmed"},
        {id: "demo-127", title: "陈子昂", note: "场地分摊", time: "昨天 19:42", amount: 38.50, incoming: false, status: "confirmed"},
        {id: "demo-126", title: "示例钱包", note: "地址收款", time: "11月28日 10:16", amount: 120.00, incoming: true, status: "confirmed"}
    ];
    const amountFormat = new Intl.NumberFormat("zh-CN", {minimumFractionDigits: 2, maximumFractionDigits: 2});

    function state(app) {
        return app.state.walletMini ??= {
            recent: ["bill", "notes"],
            pinned: ["bill"],
            connected: [],
            transactions: [],
            historyFilter: "all",
            nextTransaction: 1
        };
    }

    function formatAmount(value) {
        return amountFormat.format(value);
    }

    function escape(value) {
        return String(value ?? "").replace(/[&<>"']/g, character => ({
            "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
        })[character]);
    }

    function makeButton(label, action, value, className = "secondary", icon = "", app) {
        return `<button type="button" data-action="${action}" data-value="${escape(value)}" class="${className}">${icon ? app.icon(icon) : ""}${escape(label)}</button>`;
    }

    function pageHead(app, title, right = "") {
        return `<header class="page-head"><button type="button" class="icon-btn" data-action="back" aria-label="返回">${app.icon("chevron-left")}</button><h1>${escape(title)}</h1><span class="wm-head-actions">${right}</span></header>`;
    }

    function field(name, label, options = {}) {
        const {value = "", placeholder = "", unit = "", inputmode = "text", maxLength = 80, error = "", readonly = false} = options;
        return `<label class="wm-field field" for="${name}"><span>${label}</span><span class="wm-input"><input id="${name}" type="text" inputmode="${inputmode}" value="${escape(value)}" placeholder="${escape(placeholder)}" maxlength="${maxLength}" ${readonly ? "readonly" : ""} autocomplete="off"${error ? ` aria-invalid="true" aria-describedby="${name}-error"` : ""}>${unit ? `<span>${unit}</span>` : ""}</span>${error ? `<span class="wm-field-error" id="${name}-error" role="alert">${escape(error)}</span>` : ""}</label>`;
    }

    function transactionRow(app, transaction) {
        const tone = transaction.incoming ? "#087a67" : "#1766fa";
        const icon = transaction.incoming ? "arrow-down-left" : "arrow-up-right";
        const date = transaction.status === "pending" ? "链上确认中" : transaction.time;
        return `<button type="button" class="list-row wm-history-row" data-action="wm-history-detail" data-value="${escape(transaction.id)}"><span class="row-icon wm-tx-icon" style="--tone:${tone}">${app.icon(icon)}</span><span class="row-body"><strong>${escape(transaction.title)}</strong><small class="muted">${escape(transaction.note || date)}</small></span><span class="wm-tx-summary"><strong class="${transaction.incoming ? "wm-positive" : ""}">${transaction.incoming ? "+" : "−"}${formatAmount(transaction.amount)}</strong><small class="muted">${escape(date)}</small></span></button>`;
    }

    function walletHome(app) {
        const wallet = state(app);
        const recent = [...wallet.transactions, ...exampleHistory].slice(0, 3);
        const balance = initialBalance - wallet.transactions.reduce((used, transaction) => used + transaction.amount + transaction.fee, 0);
        return `${pageHead(app, "钱包", '<span class="wm-demo">演示</span>')}<div class="wm-wrap">
            <section class="wm-balance">
                <div class="wm-balance-meta"><span>可用余额</span><span class="wm-network-dot">TON 主网</span></div>
                <div class="wm-balance-amount"><strong>${formatAmount(balance)}</strong><span>USDT</span></div>
                <div class="wm-wallet-shortcuts">
                    ${makeButton("收款", "wm-go", "walletReceive", "wm-shortcut", "qr-code", app)}
                    ${makeButton("付款", "wm-go", "walletPayment", "wm-shortcut", "scan-line", app)}
                    ${makeButton("转账", "wm-go", "walletTransfer", "wm-shortcut", "arrow-up-right", app)}
                </div>
            </section>
            <div class="wm-section-head"><h2 class="section-title">交易记录</h2>${makeButton("查看全部", "wm-go", "walletHistory", "wm-text")}</div>
            <section class="panel wm-panel">${recent.map(transaction => transactionRow(app, transaction)).join("")}</section>
        </div>`;
    }

    function walletReceive(app,route) {
        return `${pageHead(app, "收款", '<span class="wm-demo">演示</span>')}<div class="wm-wrap">
            <section class="panel wm-panel wm-receive">
                <div class="wm-centered"><span class="wm-network">USDT · TON 主网</span><h2>我的收款地址</h2></div>
                ${demoQr()}
                <p class="muted wm-qr-label">示意二维码</p>
                <p class="wm-address">${demoAddress}</p>
                <div class="wm-compact-actions">
                    ${makeButton("复制地址", "wm-copy", "address", "secondary", "copy", app)}
                    ${makeButton("分享地址", "wm-share", "address", "secondary", "share-2", app)}
                </div>
            </section>
            <section class="panel wm-panel wm-form">
                <h2 class="section-title">发起定额收款</h2>
                ${field("wm-receive-amount", "收款金额", {placeholder: "0.00", unit: "USDT", inputmode: "decimal", maxLength: 12})}
                ${field("wm-receive-note", "备注", {placeholder: "如：晚餐分摊", value:route.note?.slice(0,30) || "", maxLength: 30})}
                ${makeButton("发送收款请求", "wm-share", "request", "primary")}
            </section>
        </div>`;
    }

    function demoQr() {
        const size = 25;
        let blocks = "";
        for (let y = 0; y < size; y++) {
            for (let x = 0; x < size; x++) {
                const corner = [[0, 0], [size - 7, 0], [0, size - 7]].find(([cx, cy]) => x >= cx && x < cx + 8 && y >= cy && y < cy + 8);
                let dark;
                if (corner) {
                    const dx = x - corner[0];
                    const dy = y - corner[1];
                    dark = dx === 0 || dy === 0 || (dx === 6 && dy < 7) || (dy === 6 && dx < 7) || (dx >= 2 && dx <= 4 && dy >= 2 && dy <= 4);
                } else {
                    dark = ((x * 107 + y * 59 + (x * y) * 13) % 31) > 14;
                }
                if (dark) blocks += `M${x} ${y}h1v1h-1z`;
            }
        }
        return `<svg class="wm-qr" viewBox="-2 -2 29 29" aria-hidden="true" shape-rendering="crispEdges"><path d="${blocks}" fill="currentColor"/></svg>`;
    }

    function transferForm(app, route) {
        const isPayment = route.name === "walletPayment";
        const populated = isPayment && route.amount !== undefined && Number(route.amount) > 0;
        const scanControls = isPayment && !populated
            ? `<section class="panel wm-panel wm-scan">${app.icon("scan-line")}<h2>扫描收款码</h2><p class="muted">体验扫码后核对收款信息的流程</p>${makeButton("扫描示例码", "wm-demo-scan", "", "secondary")}</section>` : "";
        return `${pageHead(app, isPayment ? "付款" : "转账")}<div class="wm-wrap">${scanControls}
            <section class="panel wm-panel wm-form">
                <h2 class="section-title">收款信息</h2>
                <div class="wm-form-network"><span>币种与网络</span><span class="wm-network">USDT · TON 主网</span></div>
                ${populated ? `<div class="wm-form-recipient"><span>收款人</span><strong>${escape(route.recipient || "示例收款人")}</strong></div>` : ""}
                ${field("wm-transfer-address", "收款地址", {value: route.address || (populated ? demoAddress : ""), placeholder: "输入或粘贴 TON 地址", readonly: Boolean(route.split)})}
                ${field("wm-transfer-amount", isPayment ? "付款金额" : "转账金额", {value: route.amount ?? "", unit: "USDT", inputmode: "decimal", maxLength: 12, placeholder: "0.00", readonly: Boolean(route.split)})}
                ${field("wm-transfer-note", "备注", {value: route.note, placeholder: "选填", maxLength: 30})}
                ${!populated ? makeButton("填入示例地址", "wm-demo-address", "", "wm-text") : ""}
                ${makeButton("下一步", "wm-review", "", "primary")}
            </section>
        </div>`;
    }

    function transferReview(app, route) {
        const trade = route.trade;
        if (!trade) return walletHome(app);
        return `${pageHead(app, trade.isPayment ? "确认付款" : "确认转账")}<div class="wm-wrap">
            <section class="panel wm-panel wm-review">
                <div class="wm-centered"><span class="wm-network">TON 主网</span><p>收款方收到</p><h2>${formatAmount(trade.amount)} <small>USDT</small></h2></div>
                <dl class="wm-detail-list">
                    <div><dt>收款人</dt><dd>${escape(trade.title)}</dd></div>
                    <div><dt>收款地址</dt><dd class="wm-break">${escape(trade.address)}</dd></div>
                    ${trade.note ? `<div><dt>备注</dt><dd class="wm-break">${escape(trade.note)}</dd></div>` : ""}
                    <div><dt>预计手续费</dt><dd>${formatAmount(trade.fee)} USDT</dd></div>
                    <div class="wm-total"><dt>预计总支出</dt><dd>${formatAmount(trade.amount + trade.fee)} USDT</dd></div>
                </dl>
            </section>
            <div class="wm-info">${app.icon("info")}<span>本次为演示，确认后会生成一条模拟交易记录。</span></div>
            ${makeButton(trade.isPayment ? "确认付款" : "确认转账", "wm-confirm", "", "primary", "lock-keyhole", app)}
        </div>`;
    }

    function transactionStatus(app, route) {
        const trade = getTransaction(app, route.id);
        if (!trade) return walletHome(app);
        const pending = trade.status === "pending";
        const title = pending ? "链上确认中" : trade.incoming ? "已到账" : "已确认";
        return `${pageHead(app, "交易详情")}<div class="wm-wrap">
            <section class="panel wm-panel wm-status">
                <div class="wm-centered">
                    <span class="wm-state-icon ${pending ? "wm-state-pending" : ""}">${app.icon(pending ? "clock-3" : "check")}</span>
                    <h2>${title}</h2><div class="wm-status-amount">${trade.incoming ? "+" : "−"}${formatAmount(trade.amount)} <small>USDT</small></div>
                    <p class="muted">${pending ? "交易已提交，等待链上确认。" : "这笔示例交易已完成。"}</p>
                </div>
                <dl class="wm-detail-list">
                    <div><dt>${trade.incoming ? "付款方" : "收款方"}</dt><dd>${escape(trade.title)}</dd></div>
                    <div><dt>网络</dt><dd>TON 主网</dd></div>
                    <div><dt>手续费</dt><dd>${formatAmount(trade.fee ?? (trade.incoming ? 0 : fixedFee))} USDT</dd></div>
                    ${trade.note ? `<div><dt>备注</dt><dd class="wm-break">${escape(trade.note)}</dd></div>` : ""}
                    <div><dt>交易时间</dt><dd>${escape(trade.time)}</dd></div>
                </dl>
            </section>
            ${pending ? makeButton("模拟链上确认", "wm-resolve", trade.id, "primary") : ""}
            ${makeButton("解释这笔交易","wm-ai-trade",trade.id,"secondary","sparkles",app)}
            ${trade.split ? makeButton("返回分账详情","splitCard",trade.split.id,"secondary") : ""}
            ${makeButton("查看交易记录", "wm-go", "walletHistory", "secondary")}
        </div>`;
    }

    function getTransaction(app, id) {
        return [...state(app).transactions, ...exampleHistory].find(transaction => transaction.id === id);
    }

    function transactionHistory(app) {
        const wallet = state(app);
        const filters = {all: "全部", in: "收入", out: "支出"};
        const transactions = [...wallet.transactions, ...exampleHistory].filter(transaction => {
            if (wallet.historyFilter === "all") return true;
            return transaction.incoming === (wallet.historyFilter === "in");
        });
        return `${pageHead(app, "交易记录")}<div class="wm-wrap">
            <div class="wm-segment" aria-label="筛选交易">${Object.entries(filters).map(([value, label]) =>
                `<button type="button" data-action="wm-history-filter" data-value="${value}" aria-pressed="${wallet.historyFilter === value}">${label}</button>`
            ).join("")}</div>
            <section class="panel wm-panel">${transactions.length ? transactions.map(transaction => transactionRow(app, transaction)).join("") : '<p class="wm-empty muted">暂无交易</p>'}</section>
        </div>`;
    }

    function miniIcon(app, mini) {
        return `<span class="row-icon wm-mini-icon" style="--tone:${mini.tone};--wm-icon-bg:${mini.background}">${app.icon(mini.icon)}</span>`;
    }

    function miniRow(app, id) {
        const mini = miniApps[id];
        return `<button type="button" class="list-row wm-mini-row" data-action="wm-mini-open" data-value="${id}">${miniIcon(app, mini)}<span class="row-body"><strong>${mini.title}</strong><small class="muted">${mini.category}</small></span><span class="wm-row-arrow">${app.icon("chevron-right")}</span></button>`;
    }

    function miniHome(app) {
        const mini = state(app);
        return `${pageHead(app, "小程序")}<div class="wm-wrap">
            <h2 class="section-title">已固定</h2>
            <section class="panel wm-panel">
                ${mini.pinned.length ? mini.pinned.map(id => miniRow(app, id)).join("") : '<p class="wm-empty muted">打开小程序后即可固定</p>'}
            </section>
            <h2 class="section-title wm-space-heading">最近使用</h2>
            <section class="panel wm-panel">${mini.recent.map(id => miniRow(app, id)).join("")}</section>
            <h2 class="section-title wm-space-heading">全部示例</h2>
            <section class="panel wm-panel">${Object.keys(miniApps).map(id => miniRow(app, id)).join("")}${row("活动协作","时间投票、报名和名额管理","calendar","nav","exEvent")}${row("创作者工具箱","用 Stars 购买数字商品或会员","star","nav","bizStore")}</section>
        </div>`;
    }

    function miniDetail(app, route) {
        const mini = miniApps[route.id];
        if (!mini) return miniHome(app);
        const wallet = state(app);
        const pinned = wallet.pinned.includes(route.id);
        const connected = wallet.connected.includes(route.id);
        return `${pageHead(app, mini.title, `<button type="button" class="icon-btn" data-action="wm-mini-pin" data-value="${route.id}" aria-label="${pinned ? "取消固定" : "固定小程序"}" aria-pressed="${pinned}">${app.icon("pin")}</button>`)}
            <div class="wm-wrap">
                <section class="panel wm-panel wm-mini-hero wm-centered">${miniIcon(app, mini)}<h2>${mini.title}</h2><p class="muted">${mini.detail}</p>${makeButton("打开小程序", "wm-mini-launch", route.id, "primary")}</section>
                <section class="panel wm-panel">${row("小程序权限", "查看或撤销已允许的权限", "shield", "wm-mini-permissions", route.id)}</section>
                ${route.id === "bill" && app.state.walletEnabled !== false ? `<section class="panel wm-panel"><button type="button" class="list-row wm-mini-row" data-action="wm-mini-connect" data-value="${route.id}"><span class="row-icon wm-mini-icon" style="--wm-icon-bg:#eaf2ff;--tone:#1766fa">${app.icon("wallet")}</span><span class="row-body"><strong>${connected ? "已连接演示钱包" : "连接 TON 钱包"}</strong><small class="muted">${connected ? "通过 TON Connect 连接" : "TON Connect"}</small></span><span class="wm-row-arrow">${app.icon("chevron-right")}</span></button></section>` : ""}
                ${makeButton("分享小程序", "wm-mini-share", route.id, "secondary", "share-2", app)}
            </div>`;
    }

    function miniGrant(app,id) {
        return (state(app).miniGrants ||= {})[id];
    }

    function permissionPage(app, route, managing=false) {
        const mini = miniApps[route.id];
        if (!mini) return miniHome(app);
        const spec = miniPermissions[route.id];
        const grant = miniGrant(app,route.id);
        const checkbox = (key,title,description) => `<label class="list-row wm-mini-permission">
            <input type="checkbox" name="wm-mini-permission" value="${key}" ${grant?.[key]?"checked":""}>
            <span class="row-body"><strong>${title}</strong><small>${description}</small></span></label>`;
        return `${pageHead(app, managing ? "小程序权限" : "打开小程序")}<div class="wm-wrap">
            <section class="panel wm-panel wm-mini-hero wm-centered">
                ${miniIcon(app,mini)}<h2>${mini.title}</h2><p>${spec.bot}</p><p class="muted">${spec.purpose}</p>
            </section>
            <section class="panel wm-panel">
                <p>打开时，小程序可获得演示 Telegram 用户的基本资料。</p>
                ${spec.write ? checkbox("write","允许向我发送消息","此项可选。你可以在小程序权限页撤销。") : ""}
                ${spec.contact ? checkbox("contact","共享模拟联系方式","此项可选。只展示原型里的示例资料。") : ""}
            </section>
            ${makeButton(managing?"保存权限":"同意并打开", managing?"wm-mini-save-grant":"wm-mini-confirm-open",route.id,"primary")}
            ${makeButton(managing&&grant?"撤销许可":"取消",managing&&grant?"wm-mini-revoke":"back",route.id,"secondary")}
        </div>`;
    }

    function miniWebPage(app,route) {
        const mini=miniApps[route.id];
        if(!mini)return miniHome(app);
        const spec=miniPermissions[route.id];
        const grant=miniGrant(app,route.id);
        if(!grant?.opened)return permissionPage(app,route);
        return `${pageHead(app, mini.title,`<button type="button" class="icon-btn" data-action="wm-mini-permissions" data-value="${route.id}" aria-label="查看小程序权限">${app.icon("shield")}</button>`)}
        <div class="wm-wrap">
            <section class="panel wm-panel wm-mini-hero wm-centered">${miniIcon(app,mini)}<h2>${mini.title}</h2><p class="muted">Telegram Mini App · 演示预览</p><p>${spec.purpose}</p></section>
            <section class="panel wm-panel">
              <label class="field" for="wm-mini-entry">${route.id==="notes"?"便签":route.id==="poll"?"投票主题":"账单备注"}
                <input id="wm-mini-entry" maxlength="80" placeholder="${route.id==="notes"?"写一条便签":route.id==="poll"?"例如：周六聚餐时间":"例如：周末聚餐"}"></label>
              <p class="subtle">消息权限：${grant.write?"已允许":"未允许"}${spec.contact?` · 联系方式：${grant.contact?"已允许":"未允许"}`:""}</p>
            </section>
            ${makeButton(mini.action, "wm-mini-action",route.id,"primary")}
            ${makeButton("返回聊天", "wm-mini-close",route.id,"secondary")}
        </div>`;
    }

    function miniConnect(app, route) {
        const mini = miniApps[route.id];
        if (!mini) return miniHome(app);
        const connected = state(app).connected.includes(route.id);
        return `${pageHead(app, "TON Connect", '<span class="wm-demo">演示</span>')}<div class="wm-wrap">
            <section class="panel wm-panel wm-review">
                <div class="wm-centered">${miniIcon(app, mini)}<h2>${connected ? "已连接演示钱包" : "连接演示钱包"}</h2><p>${mini.title}请求读取你的公开钱包地址</p></div>
                <dl class="wm-detail-list">
                    <div><dt>网络</dt><dd>TON 主网</dd></div>
                    <div><dt>权限</dt><dd>读取公开钱包地址</dd></div>
                    <div><dt>交易授权</dt><dd>逐笔确认</dd></div>
                </dl>
            </section>
            ${makeButton(connected ? "断开连接" : "允许连接", "wm-mini-connection-choice", route.id, connected ? "secondary" : "primary")}
        </div>`;
    }

    function render(route, app) {
        switch (route.name) {
            case "wallet": return walletHome(app);
            case "walletReceive": return walletReceive(app,route);
            case "walletTransfer":
            case "walletPayment": return transferForm(app, route);
            case "walletReview": return transferReview(app, route);
            case "walletStatus": return transactionStatus(app, route);
            case "walletHistory": return transactionHistory(app);
            case "mini": return miniHome(app);
            case "miniDetail": return miniDetail(app, route);
            case "miniConnect": return miniConnect(app, route);
            case "miniLaunch": return permissionPage(app,route);
            case "miniPermissions": return permissionPage(app,route,true);
            case "miniWeb": return miniWebPage(app,route);
            default: return null;
        }
    }

    function read(name) {
        return document.getElementById(name)?.value.trim() ?? "";
    }

    function readAmount(name) {
        const value = read(name).replace(/[０-９]/g, digit => String(digit.charCodeAt(0) - 0xFF10)).replace("。", ".");
        return /^\d{1,8}(\.\d{1,2})?$/.test(value) ? Number(value) : 0;
    }

    function showInputError(app, name, message) {
        const input = document.getElementById(name);
        input?.setAttribute("aria-invalid", "true");
        input?.focus();
        app.toast(message);
    }

    function share(app, value) {
        if (value === "address") {
            app.share("收款地址", `USDT · TON 主网｜示例地址 ${demoAddress}`);
        } else {
            const amount = readAmount("wm-receive-amount");
            if (amount <= 0) {
                showInputError(app, "wm-receive-amount", "请输入大于 0 的金额，最多两位小数");
                return;
            }
            const note = read("wm-receive-note");
            app.share("USDT 收款请求", `${formatAmount(amount)} USDT · TON 主网${note ? " · " + note : ""}`, {
                payment: {amount, note, recipient: "我", address: demoAddress}
            });
        }
    }

    function currentRoute(app) {
        return app.route || app.state.route || {};
    }

    function handle(action, value, app, el) {
        if (!action.startsWith("wm-")) return false;
        const wallet = state(app);
        const route = currentRoute(app);
        switch (action) {
            case "wm-go":
                app.go(value);
                return true;
            case "wm-copy":
                if (navigator.clipboard?.writeText) {
                    navigator.clipboard.writeText(demoAddress).then(
                        () => app.toast("示例地址已复制"),
                        () => app.toast("请长按收款地址进行复制")
                    );
                } else {
                    app.toast("请长按收款地址进行复制");
                }
                return true;
            case "wm-share":
                share(app, value);
                return true;
            case "wm-demo-scan":
                app.go("walletPayment", {amount: 25, address: demoAddress, note: "晚餐分摊", recipient: "林晓"});
                return true;
            case "wm-demo-address": {
                const target = document.getElementById("wm-transfer-address");
                if (target) target.value = demoAddress;
                document.getElementById("wm-transfer-amount")?.focus();
                return true;
            }
            case "wm-review": {
                const address = read("wm-transfer-address");
                const amount = readAmount("wm-transfer-amount");
                const committed = wallet.transactions.reduce((used, trade) => used + trade.amount + trade.fee, 0);
                if (address !== demoAddress && !/^(?:[UEk0]Q[A-Za-z0-9_-]{46}|(?:0|-1):[a-f\d]{64})$/i.test(address)) {
                    showInputError(app, "wm-transfer-address", "请填写 TON 地址或使用示例地址");
                } else if (amount <= 0) {
                    showInputError(app, "wm-transfer-amount", "请输入大于 0 的金额，最多两位小数");
                } else if (Math.round((committed + amount + fixedFee) * 100) > Math.round(initialBalance * 100)) {
                    showInputError(app, "wm-transfer-amount", "可用余额不足，请调整金额");
                } else {
                    app.go("walletReview", {trade: {
                        id: "wallet-" + wallet.nextTransaction++, amount, address, fee: fixedFee,
                        title: route.recipient || "TON 钱包地址", note: read("wm-transfer-note"),
                        isPayment: route.name === "walletPayment", split: route.split
                    }});
                }
                return true;
            }
            case "wm-confirm": {
                const trade = route.trade;
                if (!trade) return true;
                if (trade.split) {
                    const stored = wallet.transactions.find(item => item.split?.id === trade.split.id && item.split.index === trade.split.index);
                    if (stored) { app.go("walletStatus", {id: stored.id}); return true; }
                }
                if (!getTransaction(app, trade.id)) {
                    const time = new Date().toLocaleTimeString("zh-CN", {hour: "2-digit", minute: "2-digit", hour12: false});
                    wallet.transactions.unshift({...trade, time: "今天 " + time, status: "pending", incoming: false});
                    window.extrasUI?.paymentState(app, trade, "pending");
                }
                app.go("walletStatus", {id: trade.id});
                return true;
            }
            case "wm-resolve": {
                const trade = getTransaction(app, value);
                if (trade?.status === "pending") {
                    trade.status = "confirmed";
                    window.extrasUI?.paymentState(app, trade, "confirmed");
                }
                app.render();
                return true;
            }
            case "wm-ai-trade": {
                const trade=getTransaction(app,value);
                if(trade && app.state.walletEnabled) window.assistantUI?.open(app,{kind:"wallet",question:"解释这笔交易的金额、费用和状态",trade:{
                    id:trade.id,amount:trade.amount,fee:trade.fee ?? (trade.incoming ? 0 : fixedFee),incoming:trade.incoming,status:trade.status
                }});
                return true;
            }
            case "wm-history-detail":
                app.go("walletStatus", {id: value});
                return true;
            case "wm-history-filter":
                wallet.historyFilter = value;
                app.render();
                return true;
            case "wm-mini-open":
                wallet.recent = [value, ...wallet.recent.filter(id => id !== value)].slice(0, 3);
                app.go("miniDetail", {id: value});
                return true;
            case "wm-mini-launch":
                if (!miniApps[value]) return true;
                wallet.recent = [value,...wallet.recent.filter(id=>id!==value)].slice(0,3);
                app.go(miniGrant(app,value)?.opened?"miniWeb":"miniLaunch",{id:value});
                return true;
            case "wm-mini-permissions":
                if (miniApps[value]) app.go("miniPermissions",{id:value});
                return true;
            case "wm-mini-save-grant":
            case "wm-mini-confirm-open": {
                if (!miniApps[value]) return true;
                const flags = Array.from(document.querySelectorAll('[name="wm-mini-permission"]:checked'), input=>input.value);
                const grants = wallet.miniGrants ||= {};
                const spec = miniPermissions[value];
                grants[value] = {opened: action==="wm-mini-confirm-open" || Boolean(grants[value]?.opened),
                    write:spec.write && flags.includes("write"), contact:spec.contact && flags.includes("contact")};
                app.back();
                if (action==="wm-mini-confirm-open") app.go("miniWeb",{id:value});
                else app.toast("小程序权限已保存");
                return true;
            }
            case "wm-mini-revoke":
                if (wallet.miniGrants?.[value]) {
                    delete wallet.miniGrants[value];
                    app.back();
                    app.toast("小程序权限已撤销");
                }
                return true;
            case "wm-mini-close":
                app.back();
                return true;
            case "wm-mini-pin": {
                const pinned = wallet.pinned.includes(value);
                wallet.pinned = pinned ? wallet.pinned.filter(id => id !== value) : [value, ...wallet.pinned];
                app.render();
                app.toast(pinned ? "已取消固定" : "已固定到小程序页");
                return true;
            }
            case "wm-mini-connect":
                app.go("miniConnect", {id: value});
                return true;
            case "wm-mini-connection-choice": {
                const connected = wallet.connected.includes(value);
                wallet.connected = connected ? wallet.connected.filter(id => id !== value) : [...wallet.connected, value];
                app.back();
                app.toast(connected ? "已断开连接" : "已连接演示钱包");
                return true;
            }
            case "wm-mini-action": {
                if (!miniGrant(app,value)?.opened) return true;
                const entry = read("wm-mini-entry");
                if (value === "bill") {
                    app.go("walletReceive",{note:entry});
                } else if (value === "poll") {
                    app.share("群投票邀请", entry || "周六聚餐，选一个大家方便的时间。");
                } else if (value === "notes") {
                    app.share("协作便签", entry || "请在周五下班前更新这周的待办。");
                }
                return true;
            }
            case "wm-mini-share":
                if (miniApps[value]) app.share(miniApps[value].title, miniApps[value].detail);
                return true;
            default:
                return false;
        }
    }

    function delegatedTransactions(app) {
        return [...state(app).transactions, ...exampleHistory].slice(0,12).map(({id,amount,incoming,status})=>({id,amount,incoming,status}));
    }

    window.walletMini = {render, handle, delegatedTransactions};
})();
