(() => {
  'use strict';

  const posts = [
    {
      id: 'canal', channel: 'city', name: '城市慢镜头', handle: '@citywalk',
      title: '平江路的清晨', body: '赶在街巷热闹前出门。沿河走一段，听橹声划过水面。',
      time: '今天 09:32', place: '江苏 · 苏州', initials: '城', color: 'teal',
      image: 'assets/discover-canal.jpg', views: '6.2 万'
    },
    {
      id: 'flower', channel: 'field', name: '周末自然课', handle: '@fieldnotes',
      title: '花丛里的访客', body: '停下来等一会儿，紫色花丛里就有了动静。',
      time: '今天 08:15', place: '自然观察', initials: '野', color: 'violet',
      image: 'assets/discover-flower.jpg', video: 'assets/discover-flower.mp4',
      views: '1.8 万'
    },
    {
      id: 'water', channel: 'sound', name: '日常声音档案', storyName: '声音档案', handle: '@soundnotes',
      title: '把水声存下来', body: '午休前的三秒钟。戴上耳机，听一小段流水。',
      time: '昨天 20:08', place: '声音采集', initials: '声', color: 'blue',
      image: 'assets/discover-water.jpg', video: 'assets/discover-water.mp4',
      views: '6800'
    },
    {
      id:'ton-guide', channel:'onchain', name:'链上说明', handle:'@onchain_explained',
      title:'USDT 转账前核对三件事', body:'先核对 TON 网络，再看费用，最后等待链上确认。', time:'今天 07:30',
      place:'数字资产 · 教学示例', initials:'链', color:'blue',
      image:'assets/ai-ton-guide.jpg', video:'assets/ai-ton-guide.mp4', views:'示例内容'
    }
  ];
  const videos = posts.filter(post => post.video);
  const storyPosts = [posts[0], posts[1], posts[2]];
  let lastWheelNavigation = 0;
  const sampleComments = [
    { name: '林可', text: '这种安静的记录刚刚好。' },
    { name: '落雨', text: '收藏了，下次有空再看。' }
  ];

  function state(app) {
    return app.state.discover ||= {
      mode: 'subscriptions', videoIndex: 0, muted: true, paused: false,
      saved: [], liked: [], unfollowed: [], seen: [], playback: {}, comments: {}
    };
  }

  function getPost(id, app) {
    if (id === 'own-story' && app) return state(app).ownStory || posts[0];
    return posts.find(post => post.id === id) || posts[0];
  }

  function activeStory(app) {
    const own = state(app).ownStory;
    return own && (!own.expiresAt || own.expiresAt > Date.now()) ? own : null;
  }

  function stories(app) {
    const own = activeStory(app);
    return own ? [own, ...storyPosts] : storyPosts;
  }

  function savedItems(app) {
    return state(app).saved.map(id => {
      const post = getPost(id);
      return { ...post, kind: post.video ? '视频' : '照片', action: post.video ? 'dc-open-video' : 'dc-story' };
    });
  }

  function flip(list, value) {
    const index = list.indexOf(value);
    if (index === -1) {
      list.push(value);
      return true;
    }
    list.splice(index, 1);
    return false;
  }

  function button(app, action, label, icon, value = '', extraClass = '', pressed) {
    const pressedAttr = typeof pressed === 'boolean' ? ` aria-pressed="${pressed}"` : '';
    return `<button type="button" class="dc-icon ${extraClass}" data-action="${action}" data-value="${value}" aria-label="${label}" title="${label}"${pressedAttr}>${app.icon(icon)}</button>`;
  }

  function avatar(post, extraClass = '') {
    return `<span class="dc-avatar dc-${post.color} ${extraClass}" aria-hidden="true">${post.initials}</span>`;
  }

  function head(app, title, trailing = '', subtitle = '') {
    return `<header class="dc-head">${button(app, 'back', '返回', 'arrow-left')}
      <div class="dc-head-label"><h2>${title}</h2>${subtitle ? `<small>${subtitle}</small>` : ''}</div>
      ${trailing || '<span class="dc-head-space"></span>'}</header>`;
  }

  function tabs(app, mode) {
    return `<div class="dc-tabs" role="group" aria-label="发现内容类型">
      ${[['subscriptions', '订阅'], ['video', '视频']].map(([value, title]) => `
        <button type="button" data-action="dc-mode" data-value="${value}" aria-pressed="${mode === value}">${title}</button>`
      ).join('')}
    </div>`;
  }

  function postCard(post, app, detail = false) {
    const active = state(app);
    const saved = active.saved.includes(post.id);
    const liked = active.liked.includes(post.id);
    return `<article class="dc-post">
      ${detail ? '' : `<button type="button" class="dc-byline" data-action="dc-channel" data-value="${post.id}">
        ${avatar(post)}<span><strong>${post.name}</strong><small>${post.time} · ${post.place}</small></span>${app.icon('chevron-right')}
      </button>`}
      <div class="dc-post-copy"><h3>${post.title}</h3><p>${post.body}</p></div>
      <button type="button" class="dc-cover" data-action="${post.video ? 'dc-open-video' : 'dc-story'}" data-value="${post.id}" aria-label="${post.video ? '播放' : '查看大图'}：${post.title}">
        <img src="${post.image}" alt="${post.title}" ${detail ? '' : 'loading="lazy"'}>
        ${post.video ? `<span class="dc-play-cover">${app.icon('play')}</span>` : ''}
      </button>
      <div class="dc-post-actions">
        <span class="dc-views"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><path d="M2 12s3.7-6 10-6 10 6 10 6-3.7 6-10 6-10-6-10-6Z"/><circle cx="12" cy="12" r="2.6"/></svg>${post.views}</span>
        ${button(app, 'dc-like', liked ? '取消赞' : '赞', 'heart', post.id, liked ? 'dc-active' : '', liked)}
        ${button(app, 'dc-save', saved ? '取消收藏' : '收藏', 'bookmark', post.id, saved ? 'dc-active' : '', saved)}
        ${button(app, 'dc-share', '分享到聊天', 'share-2', post.id)}
      </div>
    </article>`;
  }

  function subscriptions(app) {
    const active = state(app);
    const displayed = posts.filter(post => !active.unfollowed.includes(post.channel));
    return `<div class="full-screen dc-page dc-subs">
      <header class="dc-root-head"><h1>发现</h1><div class="head-actions">${button(app, 'dc-collections', '频道合集', 'archive')}${button(app, 'dc-search', '搜索频道', 'search')}</div></header>
      ${tabs(app, 'subscriptions')}
      <div class="dc-scroll">
        <div class="dc-section-head"><h2>故事</h2>${state(app).ownStory && !activeStory(app)
          ? `<button class="link-btn" data-action="dc-story" data-value="own-story">查看已过期故事</button>` : ''}</div>
        <div class="dc-stories" aria-label="故事">
          ${activeStory(app) ? '' : `
            <button type="button" class="dc-story-button" data-action="dc-compose-story">
              <i class="dc-story-ring dc-add-story">${app.icon('plus')}</i><span>发布故事</span>
            </button>`}
          ${stories(app).map(post => `
            <button type="button" class="dc-story-button" data-action="dc-story" data-value="${post.id}" aria-label="${post.id === 'own-story' ? '查看我的故事' : `查看${post.name}的故事`}">
              <i class="dc-story-ring ${active.seen.includes(post.id) ? 'dc-seen' : ''}"><img src="${post.image}" alt=""></i>
              <span>${post.storyName || post.name}</span>
            </button>
          `).join('')}
        </div>
        <div class="dc-section-head dc-feed-title"><h2>订阅动态</h2><span>按时间排序</span></div>
        <div class="dc-posts">${displayed.map(post => postCard(post, app)).join('') || `
          <div class="dc-empty">${app.icon('compass')}<p>这里还没有订阅动态</p><button class="primary" data-action="dc-search">查找频道</button></div>`}</div>
      </div>
    </div>`;
  }

  function videoPage(app) {
    const active = state(app);
    const post = videos[active.videoIndex];
    const saved = active.saved.includes(post.id);
    const liked = active.liked.includes(post.id);
    return `<div class="full-screen dc-page dc-video">
      <header class="dc-root-head">${app.route.assistantClip ? `<div class="head-actions">${button(app,"back","返回解读","arrow-left")}<h1>视频片段</h1></div>` : '<h1>发现</h1>'}<div class="head-actions">${button(app, 'dc-collections', '频道合集', 'archive')}${button(app, 'dc-search', '搜索频道', 'search')}</div></header>
      ${tabs(app, 'video')}
      <section class="dc-stage" aria-label="短视频浏览">
        <video class="dc-player" playsinline loop preload="metadata" muted poster="${post.image}" src="${post.video}" aria-label="${post.title}"></video>
        <div class="dc-video-scrim"></div>
        <button class="dc-video-surface" data-action="dc-video-play" type="button" aria-label="${active.paused ? '播放视频' : '暂停视频'}"></button>
        ${button(app, 'dc-video-play', '播放视频', 'play', '', 'dc-video-resume')}
        <div class="dc-video-top">
          <span>${active.videoIndex + 1} / ${videos.length}</span>
          ${button(app, 'dc-video-mute', active.muted ? '开启声音' : '静音', active.muted ? 'volume-x' : 'volume-2', '', 'dc-mute', active.muted)}
        </div>
        <nav class="dc-video-nav" aria-label="切换视频">
          ${button(app, 'dc-prev-video', '上一条视频', 'chevron-up')}
          ${button(app, 'dc-next-video', '下一条视频', 'chevron-down')}
        </nav>
        <div class="dc-video-quick">
          <div>${button(app, 'dc-like', liked ? '取消赞' : '赞', 'heart', post.id, liked ? 'dc-active' : '', liked)}<span>赞</span></div>
          <div>${button(app, 'dc-comments', '评论', 'message-circle', post.id)}<span>评论</span></div>
          <div>${button(app, 'dc-save', saved ? '取消收藏' : '收藏', 'bookmark', post.id, saved ? 'dc-active' : '', saved)}<span>收藏</span></div>
          <div>${button(app, 'dc-share', '分享到聊天', 'share-2', post.id)}<span>分享</span></div>
        </div>
        <div class="dc-video-copy">
          <button type="button" class="dc-author" data-action="dc-channel" data-value="${post.id}">${avatar(post)}<strong>${post.name}</strong>${app.icon('chevron-right')}</button>
          <h2>${post.title}</h2>
          <p>${post.body}</p>
          <small>${post.time} · ${post.place}</small>
          <button type="button" class="dc-source-link dc-ai-link" data-action="dc-ai" data-value="${post.id}">${app.icon('sparkles')} 助理解读</button>
          <button type="button" class="dc-source-link" data-action="dc-source-post" data-value="${post.id}">查看频道原帖 ${app.icon('chevron-right')}</button>
        </div>
        <input class="dc-video-seek" type="range" min="0" max="1000" value="0" step="1" aria-label="视频播放进度">
      </section>
    </div>`;
  }

  function channelPage(app, id) {
    const post = getPost(id);
    const subscribed = !state(app).unfollowed.includes(post.channel);
    return `<div class="full-screen dc-page">
      ${head(app, '频道', button(app, 'dc-share', '分享频道', 'share-2', post.id))}
      <div class="dc-scroll">
        <div class="dc-channel-hero">
          ${avatar(post, 'dc-avatar-lg')}<h2>${post.name}</h2><small>${post.handle}</small>
          <button type="button" class="${subscribed ? 'secondary' : 'primary'}" data-action="dc-follow" data-value="${post.id}">${subscribed ? '已订阅' : '订阅频道'}</button>
        </div>
        ${post.channel==="onchain"?`<div class="panel">${row("付费订阅和视频","Stars 会员与单条内容解锁","star","nav","bizChannel")}${row("联系商家","进入商家会话","message-circle","nav","bizContact")}</div>`:""}
        ${postCard(post, app, true)}
      </div>
    </div>`;
  }

  function storyMedia(post, style = '') {
    const image = `<img class="dc-story-photo ${style}" src="${post.image}" alt="${appEscape(post.title)}">`;
    if (post.mediaType !== 'video' || !post.video) return image;
    return `<video class="dc-story-photo ${style}" src="${post.video}" poster="${post.image}" controls playsinline
      aria-label="${appEscape(post.title)}"></video>`;
  }

  function appEscape(value) {
    return String(value ?? '').replace(/[&<>"']/g, char => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));
  }

  function storyPage(app, id) {
    const post = getPost(id, app);
    const available = stories(app);
    const index = available.indexOf(post);
    const owner = post.id === 'own-story';
    const expired = owner && post.expiresAt && post.expiresAt <= Date.now();
    return `<section class="full-screen dc-page dc-story-view" aria-label="${post.name}的故事">
      ${head(app, post.name, owner
        ? button(app, 'dc-edit-story', '编辑故事', 'pencil')
        : button(app, 'dc-share', '分享到聊天', 'share-2', post.id),
        post.audience ? `${post.time} · ${post.audience}${expired ? ' · 已过期' : ''}` : post.time)}
      <div class="dc-story-stage">
        ${storyMedia(post, post.filter === 'mono' ? 'dc-story-mono' : post.filter === 'warm' ? 'dc-story-warm' : '')}
        ${post.mediaType !== 'video' ? '<div class="dc-story-shade"></div>' : ''}
        <div class="dc-story-bars">${available.map((_, i) => `<i class="${i <= index ? 'dc-passed' : ''}"></i>`).join('')}</div>
        <div class="dc-story-copy ${post.mediaType === 'video' ? 'dc-story-copy-video' : ''}">
          ${post.sticker ? `<span class="dc-story-sticker">${app.esc(post.sticker)}</span>` : ''}
          <h2>${app.esc(post.title)}</h2><p>${app.esc(post.body)}</p>
        </div>
        ${!expired ? `<div class="dc-story-nav">
          ${button(app, 'dc-story-prev', '上一个故事', 'arrow-left', post.id)}
          ${button(app, 'dc-story-next', '下一个故事', 'chevron-right', post.id)}
        </div>` : ''}
      </div>
      ${owner ? `<div class="dc-story-manage">
          ${storyButton('dc-story-viewers', '观看记录 · ' + (post.viewers?.length || 0))}
          ${storyButton('dc-story-delete', '删除故事')}
        </div>` : ''}
    </section>`;
  }

  function storyButton(action, label, className = 'secondary') {
    return `<button type="button" class="${className}" data-action="${action}">${label}</button>`;
  }

  function storyComposer(app, editing) {
    const post = editing ? state(app).ownStory : null;
    const mediaId = post?.mediaId || storyPosts.find(item => item.image === post?.image)?.id || storyPosts[0].id;
    const mediaType = post?.mediaType || 'image';
    const pick = (label, name, items, selected) => `<label class="field">${label}
      <select name="${name}">${items.map(([key,title]) => `<option value="${key}" ${key === selected ? 'selected' : ''}>${title}</option>`).join('')}</select></label>`;
    return `<div class="full-screen dc-page">
      ${head(app, editing ? '编辑故事' : '发布故事')}
      <div class="dc-scroll dc-story-compose">
        ${!editing ? `<fieldset><legend>选择素材</legend><div class="dc-story-choices">
          ${storyPosts.map(item => `<label><input type="radio" name="discover-story-media" value="${item.id}" ${item.id === mediaId ? 'checked' : ''}>
            <img src="${item.image}" alt=""><span>${item.title}</span></label>`).join('')}
        </div></fieldset>${pick('内容格式', 'discover-story-type', [['image','照片'],['video','视频（支持的视频素材）']], mediaType)}` : ''}
        <label class="field">文字说明 <textarea name="discover-story-caption" maxlength="120" rows="3" placeholder="为故事添加文字">${app.esc(post?.body || '')}</textarea></label>
        <div class="dc-story-fields">
          ${pick('贴纸', 'discover-story-sticker', [['','无'],['☀️','☀️ 阳光'],['📍','📍 这里'],['✨','✨ 闪亮'],['❤️','❤️ 喜欢']],post?.sticker || '')}
          ${pick('滤镜', 'discover-story-filter', [['normal','原图'],['warm','暖色'],['mono','黑白']], post?.filter || 'normal')}
        </div>
        <label class="field">谁可以看 <select name="discover-story-audience">${['我的联系人','公开','亲密好友','仅自己'].map(audience => `<option ${audience === post?.audience ? 'selected' : ''}>${audience}</option>`).join('')}</select></label>
        ${!editing ? pick('展示时长', 'discover-story-duration', [['6','6 小时'],['12','12 小时'],['24','24 小时'],['48','48 小时']], '24') : ''}
      </div>
      <div class="dc-comment-box dc-publish">${storyButton(editing ? 'dc-save-story' : 'dc-publish-story', editing ? '保存修改' : '发布故事','primary')}</div>
    </div>`;
  }

  function storyViewers(app) {
    const post = state(app).ownStory;
    const viewers = post?.viewers || [];
    return `<div class="dc-page">${head(app,'观看记录')}<div class="page-pad ex-page">
      <div class="section-title">${viewers.length} 位观看者 · ${app.esc(post?.audience || '我的联系人')}</div>
      <div class="panel">${viewers.map(viewer => `<div class="list-row"><span class="row-icon">${app.icon('user')}</span>
        <span class="row-body"><strong>${app.esc(viewer.name)}</strong><small>${app.esc(viewer.time)}</small></span></div>`).join('') || empty('还没有观看记录','user')}</div>
      ${post && post.audience !== '仅自己' && (!post.expiresAt || post.expiresAt > Date.now()) ? storyButton('dc-simulate-story-view','模拟一位联系人观看') : ''}
      </div></div>`;
  }

  function storyDeletion(app) {
    return `<div class="dc-page">${head(app,'删除故事')}<div class="page-pad ex-page"><div class="panel">
      <p>删除后，此故事和它的演示观看记录将被移除。</p></div>
      <div class="actions">${storyButton('dc-confirm-story-delete','确认删除','danger')}${storyButton('back','取消')}</div></div></div>`;
  }

  function searchPage(app) {
    return `<div class="full-screen dc-page">
      ${head(app, '搜索频道')}
      <label class="dc-search">${app.icon('search')}<input type="search" name="discover-search" placeholder="搜频道名称或用户名" aria-label="搜索频道"></label>
      <div class="dc-scroll dc-search-results" aria-live="polite">${searchResults(app, '')}</div>
    </div>`;
  }

  function searchResults(app, query) {
    const matches = posts.filter(post => `${post.name} ${post.handle}`.toLowerCase().includes(query.trim().toLowerCase()));
    return matches.map(post => `<button type="button" class="dc-search-row" data-action="dc-channel" data-value="${post.id}">
      ${avatar(post)}<span><strong>${post.name}</strong><small>${post.handle}</small></span>${app.icon('chevron-right')}
    </button>`).join('') || '<p class="dc-empty">没有找到相关频道</p>';
  }

  function commentsPage(app, id, linked=false) {
    const post = getPost(id);
    const comments = [...sampleComments, ...(state(app).comments[post.id] || [])];
    return `<div class="full-screen dc-page">
      ${head(app, linked?'频道讨论组':'评论', linked?button(app,'dc-source-share','分享原帖','share-2',post.id):'', post.title)}
      <div class="dc-scroll dc-comments">
        ${comments.map(comment => `<article><i class="dc-avatar dc-blue">${app.esc(comment.name.slice(0, 1))}</i><div>
          <strong>${app.esc(comment.name)}</strong><p>${app.esc(comment.text)}</p>
        </div></article>`).join('')}
      </div>
      <div class="dc-comment-box">
        <input type="text" name="discover-comment" aria-label="写评论" placeholder="写评论…" maxlength="200">
        <button type="button" class="primary" data-action="dc-comment-send" data-value="${post.id}">发送</button>
      </div>
    </div>`;
  }

  function collections(app) {
    return state(app).collections ||= [
      {id:'city-picks', name:'城市与风物', channels:['city','field']},
      {id:'sound-picks', name:'声音与自然', channels:['sound','field']}
    ];
  }

  function collectionPage(route, app) {
    const current=collections(app).find(c=>c.id===route.id);
    if (route.name==='discoverCollections') {
      return `<div class="dc-page">${head(app,'频道合集',button(app,'dc-collection-edit','新建合集','plus'))}
        <div class="page-pad ex-page"><div class="ex-title"><h2>我的频道合集</h2><p>把订阅频道按主题收在一起</p></div>
        <div class="panel">${collections(app).map(c=>row(c.name,c.channels.length+' 个频道','archive','dc-collection',c.id)).join('') || empty('还没有合集','archive')}</div>
        ${buttonCollection('新建合集','dc-collection-edit')}</div></div>`;
    }
    if (route.name==='discoverCollectionEdit') {
      const subscribed=posts.filter(post=>!state(app).unfollowed.includes(post.channel));
      return `<div class="dc-page">${head(app,current?'编辑合集':'新建合集')}<div class="page-pad ex-page">
        <label class="field">合集名称<input id="dc-collection-name" maxlength="24" value="${app.esc(current?.name||'')}" placeholder="例如 周末灵感"></label>
        <div class="section-title">选择订阅频道</div><div class="panel">${subscribed.map(post=>`<label class="list-row">${avatar(post)}<span class="row-body"><strong>${post.name}</strong><small>${post.handle}</small></span><input name="dc-collection-channel" type="checkbox" value="${post.channel}" ${current?.channels.includes(post.channel)?'checked':''}></label>`).join('')||empty('请先订阅频道','compass')}</div>
        ${buttonCollection('保存合集','dc-collection-save',current?.id||'')}</div></div>`;
    }
    if (!current) return `<div class="dc-page">${head(app,'合集已移除')}</div>`;
    const mode=route.mode||'posts';
    const all=posts.filter(post=>current.channels.includes(post.channel)&&!state(app).unfollowed.includes(post.channel));
    const shown=mode==='videos'?all.filter(post=>post.video):all;
    return `<div class="dc-page">${head(app,app.esc(current.name),button(app,'dc-collection-edit','编辑合集','settings',current.id))}
      <div class="page-pad ex-page"><div class="ex-chips">${[['posts','帖子'],['videos','视频']].map(([value,label])=>`<button class="chip" aria-pressed="${value===mode}" data-action="dc-collection-mode" data-value="${value}">${label}</button>`).join('')}</div>
      <div class="section-title">${shown.length} 条内容 · 按时间排序</div>
      ${shown.map(post=>postCard(post,app)).join('')||empty(mode==='videos'?'这个合集暂无视频':'这个合集暂无帖子','compass')}</div></div>`;
  }

  function buttonCollection(label, action, value='') {
    return `<button type="button" class="primary block" data-action="${action}" data-value="${value}">${label}</button>`;
  }

  function sourcePost(route,app) {
    const post=getPost(route.id,app);
    const count=sampleComments.length+(state(app).comments[post.id]?.length||0);
    return `<div class="dc-page">${head(app,'频道原帖',button(app,'dc-source-share','分享原帖','share-2',post.id))}
      <div class="page-pad ex-page"><div class="actions">${globalThis.assistantUI ? `<button class="secondary block" data-action="dc-ai" data-value="${post.id}">${app.icon('sparkles')} 让助理解读</button>` : ''}</div>${postCard(post,app)}
      <div class="panel">${row('进入讨论组',count+' 条讨论 · 与这条频道帖子关联','message-circle','dc-discussion',post.id)}</div></div></div>`;
  }

  function render(route, app) {
    switch (route.name) {
      case 'discoverCollections':
      case 'discoverCollection':
      case 'discoverCollectionEdit': return collectionPage(route,app);
      case 'discoverPost': return sourcePost(route,app);
      case 'discoverDiscussion': return commentsPage(app, route.id, true);
      case 'discover': return state(app).mode === 'video' ? videoPage(app) : subscriptions(app);
      case 'discoverChannel': return channelPage(app, route.id);
      case 'discoverStory': return storyPage(app, route.id);
      case 'discoverStoryCompose': return storyComposer(app, false);
      case 'discoverStoryEdit': return storyComposer(app, true);
      case 'discoverStoryViewers': return storyViewers(app);
      case 'discoverStoryDelete': return storyDeletion(app);
      case 'discoverSearch': return searchPage(app);
      case 'discoverComments': return commentsPage(app, route.id);
      default: return null;
    }
  }

  function updateVideoPlayButton(player, app) {
    if (!player.isConnected) return;
    const stage = player.closest('.dc-stage');
    stage.classList.toggle('dc-paused', player.paused);
    stage.querySelector('.dc-video-surface').setAttribute('aria-label', player.paused ? '播放视频' : '暂停视频');
    state(app).paused = player.paused;
  }

  function stopVideo(app) {
    const player = document.querySelector('.dc-player');
    if (!player) return;
    if (app) {
      const active = state(app);
      active.playback[videos[active.videoIndex].id] = player.currentTime;
      active.paused = true;
    }
    player.pause();
  }

  function afterRender(route, app) {
    if (route.name === 'discoverSearch') {
      const search = document.querySelector('[name=discover-search]');
      search?.addEventListener('input', () => {
        document.querySelector('.dc-search-results').innerHTML = searchResults(app, search.value);
      });
    }

    if (route.name === 'discoverComments') {
      const comment = document.querySelector('[name=discover-comment]');
      comment?.addEventListener('keydown', event => {
        if (event.key === 'Enter' && !event.isComposing) handle('dc-comment-send', route.id, app);
      });
    }

    const player = document.querySelector('.dc-player');
    if (!player) return;
    const active = state(app);
    const post = videos[active.videoIndex];
    const stage = player.closest('.dc-stage');
    const seek = stage.querySelector('.dc-video-seek');
    const restoreTime = active.playback[post.id] || 0;
    player.muted = active.muted;
    player.addEventListener('loadedmetadata', () => {
      player.currentTime = Math.min(restoreTime, player.duration);
      seek.value = String(Math.round(1000 * player.currentTime / player.duration));
    });
    player.addEventListener('timeupdate', () => {
      active.playback[post.id] = player.currentTime;
      if (Number.isFinite(player.duration) && player.duration > 0) {
        seek.value = String(Math.round(1000 * player.currentTime / player.duration));
      }
    });
    seek.addEventListener('input', () => {
      if (Number.isFinite(player.duration)) player.currentTime = player.duration * Number(seek.value) / 1000;
    });
    player.addEventListener('play', () => updateVideoPlayButton(player, app));
    player.addEventListener('pause', () => updateVideoPlayButton(player, app));
    if (!active.paused) player.play().catch(() => updateVideoPlayButton(player, app));
    else updateVideoPlayButton(player, app);

    let gestureY;
    stage.addEventListener('touchstart', event => {
      if (event.target === seek) return;
      gestureY = event.changedTouches[0].clientY;
    }, { passive: true });
    stage.addEventListener('touchend', event => {
      if (!Number.isFinite(gestureY)) return;
      const delta = gestureY - event.changedTouches[0].clientY;
      gestureY = undefined;
      if (Math.abs(delta) > 42) changeVideo(delta > 0 ? 1 : -1, app);
    }, { passive: true });
    stage.addEventListener('wheel', event => {
      event.preventDefault();
      if (Math.abs(event.deltaY) < 12 || Date.now() - lastWheelNavigation < 320) return;
      lastWheelNavigation = Date.now();
      changeVideo(event.deltaY > 0 ? 1 : -1, app);
    }, { passive: false });
    stage.addEventListener('keydown', event => {
      if (event.target === seek) return;
      if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
        event.preventDefault();
        changeVideo(event.key === 'ArrowDown' ? 1 : -1, app);
      }
    });
  }

  function changeVideo(offset, app) {
    const active = state(app);
    const next = active.videoIndex + offset;
    if (next < 0 || next >= videos.length) {
      app.toast(next < 0 ? '已是第一条视频' : '已是最后一条视频');
      return;
    }
    const player = document.querySelector('.dc-player');
    if (player) {
      active.playback[videos[active.videoIndex].id] = player.currentTime;
      player.pause();
    }
    active.videoIndex = next;
    active.paused = false;
    app.render();
  }

  function toggleSave(id, app) {
    const saved = flip(state(app).saved, id);
    app.toast(saved ? '已保存到收藏' : '已取消收藏');
    app.save?.();
    return saved;
  }

  function handle(action, value, app, el) {
    if (!action.startsWith('dc-')) return false;
    const active = state(app);
    const post = getPost(value, app);
    switch (action) {
      case 'dc-ai':
        stopVideo(app);
        window.assistantUI?.open(app,{kind:'media',post:{id:post.id,title:post.title,name:post.name,time:post.time,body:post.body},question:'总结这条内容，并标出来源'});break;
      case 'dc-collections': stopVideo(app); app.go('discoverCollections'); break;
      case 'dc-collection': app.go('discoverCollection',{id:value}); break;
      case 'dc-collection-edit': app.go('discoverCollectionEdit',{id:value}); break;
      case 'dc-collection-mode': app.route.mode=value; app.render(); break;
      case 'dc-collection-save': {
        const name=document.getElementById('dc-collection-name').value.trim();
        const channels=[...document.querySelectorAll('[name=dc-collection-channel]:checked')].map(el=>el.value);
        if (!name || !channels.length) {app.toast('请填写合集名称并选择至少一个频道');break;}
        const current=collections(app).find(c=>c.id===value);
        if (current) {current.name=name;current.channels=channels;app.back();}
        else {const id='collection-'+Date.now().toString(36);collections(app).push({id,name,channels});app.back();app.go('discoverCollection',{id});}
        break;
      }
      case 'dc-source-post': stopVideo(app); app.go('discoverPost',{id:post.id}); break;
      case 'dc-discussion': app.go('discoverDiscussion',{id:post.id}); break;
      case 'dc-source-share':
        app.share(post.title,post.name+' · 频道原帖',{discovery:{id:post.id,video:Boolean(post.video),target:'post',title:post.title}});
        break;
      case 'dc-mode':
        if (value !== active.mode) {
          stopVideo(app);
          active.mode = value;
          active.paused = false;
          app.render();
        }
        break;
      case 'dc-search':
        stopVideo(app);
        app.go('discoverSearch');
        break;
      case 'dc-channel':
        stopVideo(app);
        app.go('discoverChannel', { id: post.id });
        break;
      case 'dc-story':
        if (!active.seen.includes(post.id)) active.seen.push(post.id);
        app.go('discoverStory', { id: post.id });
        break;
      case 'dc-compose-story':
        app.go('discoverStoryCompose');
        break;
      case 'dc-edit-story':
        if (active.ownStory) app.go('discoverStoryEdit');
        break;
      case 'dc-story-viewers':
        if (active.ownStory) app.go('discoverStoryViewers');
        break;
      case 'dc-story-delete':
        if (active.ownStory) app.go('discoverStoryDelete');
        break;
      case 'dc-confirm-story-delete':
        if (active.ownStory) {
          active.ownStory = null;
          app.back();
          app.back();
          app.toast('已删除故事');
        }
        break;
      case 'dc-simulate-story-view': {
        const story = activeStory(app);
        if (!story || story.audience === '仅自己') break;
        const viewers = story.viewers ||= [];
        const choices = story.audience === '亲密好友' ? ['林一帆','周雨桐'] : ['周雨桐','林一帆','许知夏'];
        const name = choices.find(choice => !viewers.some(viewer => viewer.name === choice));
        if (name) {
          viewers.push({name,time:'刚刚 · 演示观看'});
          app.render();
        } else app.toast('演示联系人都已看过');
        break;
      }
      case 'dc-publish-story':
      case 'dc-save-story': {
        const editing = action === 'dc-save-story';
        if (editing && !active.ownStory) break;
        const read = name => document.querySelector(`[name=discover-story-${name}]`)?.value;
        const mediaId = document.querySelector('[name=discover-story-media]:checked')?.value;
        const media = getPost(mediaId);
        const mediaType = read('type');
        if (!editing && mediaType === 'video' && !media.video) {
          app.toast('请为视频故事选择带视频的素材');
          break;
        }
        const body = read('caption')?.trim() || '';
        const audience = read('audience');
        const sticker = read('sticker') || '';
        const filter = read('filter') || 'normal';
        if (editing) {
          Object.assign(active.ownStory, {body,audience,sticker,filter});
        } else {
          const hours = Number(read('duration')) || 24;
          active.ownStory = {...media,id:'own-story',name:'我的故事',mediaId,mediaType,body,audience,sticker,filter,
            time:'刚刚',viewers:[],expiresAt:Date.now() + hours * 3_600_000};
        }
        app.back();
        app.toast(editing ? '已保存故事修改' : '已发布示例故事');
        break;
      }
      case 'dc-story-next':
      case 'dc-story-prev': {
        const available = stories(app);
        const index = available.indexOf(post) + (action === 'dc-story-next' ? 1 : -1);
        if (index < 0) break;
        if (index === available.length) {
          app.back();
          break;
        }
        const selected = available[index];
        if (!active.seen.includes(selected.id)) active.seen.push(selected.id);
        app.back();
        app.go('discoverStory', { id: selected.id });
        break;
      }
      case 'dc-open-video': {
        const index = videos.indexOf(post);
        if (index < 0) break;
        active.mode = 'video';
        active.videoIndex = index;
        active.paused = false;
        if (el?.closest('.dc-video,.dc-subs')) app.render();
        else app.go('discover');
        break;
      }
      case 'dc-video-play': {
        const player = document.querySelector('.dc-player');
        if (!player) break;
        if (player.paused) player.play().catch(() => app.toast('暂时无法播放示例视频'));
        else player.pause();
        break;
      }
      case 'dc-prev-video':
        changeVideo(-1, app);
        break;
      case 'dc-next-video':
        changeVideo(1, app);
        break;
      case 'dc-video-mute': {
        const player = document.querySelector('.dc-player');
        if (!player) break;
        active.muted = !active.muted;
        player.muted = active.muted;
        app.save?.();
        const label = active.muted ? '开启声音' : '静音';
        el.setAttribute('aria-label', label);
        el.setAttribute('aria-pressed', String(active.muted));
        el.title = label;
        el.innerHTML = app.icon(active.muted ? 'volume-x' : 'volume-2');
        break;
      }
      case 'dc-follow': {
        const unfollowed = flip(active.unfollowed, post.channel);
        app.toast(unfollowed ? '已取消订阅' : '已订阅频道');
        app.render();
        break;
      }
      case 'dc-like':
      case 'dc-save': {
        const saved = action === 'dc-save';
        const selected = saved ? toggleSave(post.id, app) : flip(active.liked, post.id);
        const label = selected ? saved ? '取消收藏' : '取消赞' : saved ? '收藏' : '赞';
        el.setAttribute('aria-pressed', String(selected));
        el.setAttribute('aria-label', label);
        el.title = label;
        el.classList.toggle('dc-active', selected);
        if (!saved) app.save?.();
        break;
      }
      case 'dc-comments':
        stopVideo(app);
        app.go('discoverComments', { id: post.id });
        break;
      case 'dc-comment-send': {
        const field = document.querySelector('[name=discover-comment]');
        const text = field?.value.trim();
        if (!text) break;
        (active.comments[post.id] ||= []).push({ name: '我', text });
        app.render();
        document.querySelector('.dc-comments')?.lastElementChild?.scrollIntoView({ block: 'nearest' });
        break;
      }
      case 'dc-share':
        if(app.route.name==='discoverPost') return handle('dc-source-share',value,app,el);
        stopVideo(app);
        app.share(`分享自「${post.name}」`, `${post.title}\n${post.body}`, {discovery: {id: post.id, video: Boolean(post.video), title: post.title}});
        break;
      default: return false;
    }
    return true;
  }

  document.addEventListener('visibilitychange', () => {
    if (document.hidden) stopVideo();
  });

  function openClip(id,time,app) {
    const active=state(app);
    const index=videos.findIndex(post=>post.id===id);
    if(index<0)return;
    active.mode='video';
    active.videoIndex=index;
    active.playback[id]=time;
    active.paused=false;
    app.go('discover',{assistantClip:true});
  }

  function delegatedPosts(channel,app) {
    if(state(app).unfollowed.includes(channel))return [];
    return posts.filter(post=>post.channel===channel).map(({id,title,name,time})=>({id,title,name,time}));
  }

  window.discoverUI = { render, afterRender, handle, savedItems, toggleSave, openClip, delegatedPosts };
})();
