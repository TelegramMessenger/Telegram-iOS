(() => {
  'use strict';

  const types = ['联系人', '群组', '频道', '机器人'];
  const memberSeeds = [
    { id: 'owner', name: '我', role: '创建者' },
    { id: 'fang', name: '方悦', role: '管理员' },
    { id: 'lin', name: '林一帆', role: '成员' },
    { id: 'zhou', name: '周雨桐', role: '成员' }
  ];
  const demoInvite = 'https://t.me/+tg-demo-studio';

  function stateOf(app) {
    return app.state.nativeCommunity ||= {
      folders: [
        { id: 'work', name: '工作', types: ['群组'], include: ['fang'], exclude: ['photo'], skipMuted: false, skipRead: false }
      ],
      selected: 'all',
      sync: true,
      created: {},
      communities: {},
      invites: {},
      joined: {},
      topics: {},
      posts: {}
    };
  }

  function groupState(id, app) {
    const state = stateOf(app);
    return state.communities[id] ||= {
      members: (id === 'team' ? memberSeeds : [memberSeeds[0]]).map(member => ({ ...member })),
      requests: id === 'team' ? [{ id: 'xu', name: '许知夏' }] : [],
      permissions: { messages: true, invitations: true, approval: false, topics: id === 'team' },
      description: '',
      access: 'private'
    };
  }

  function seedMembers(id, memberIds, app) {
    const community = groupState(id,app);
    for (const memberId of memberIds) {
      const contact = chatById[memberId];
      if (contact && !community.members.some(member => member.id === memberId)) {
        community.members.push({ id: memberId, name: contact.name, role: '成员' });
      }
    }
  }

  function sampleChats(app) {
    return [...chats, ...(app.state.added && !chats.includes(chatById.xu) ? [chatById.xu] : [])];
  }

  function register(app) {
    const state = stateOf(app);
    for (const record of Object.values(state.created)) {
      if (!chatById[record.id]) {
        chatById[record.id] = { ...record };
        chats.push(chatById[record.id]);
      } else {
        Object.assign(chatById[record.id],record);
      }
      app.state.chats[record.id] ||= { unread: 0, pinned: false, muted: false };
      app.state.history[record.id] ||= [];
    }
    state.invites[demoInvite] ||= { kind: 'group', id: 'team', approval: true, active: true };
  }

  function identifier(prefix) {
    return `${prefix}-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
  }

  function folderMatches(chat, folder, app) {
    const status = app.state.chats[chat.id] || {};
    if (folder.exclude.includes(chat.id)) return false;
    if (folder.include.includes(chat.id)) return true;
    if (!folder.types.includes(chat.type)) return false;
    if (folder.skipMuted && status.muted) return false;
    return !folder.skipRead || Boolean(status.unread);
  }

  function matchesFolder(chat, app) {
    const state = stateOf(app);
    if (state.selected === 'unread') return Boolean(app.state.chats[chat.id]?.unread);
    if (state.selected === 'groups') return chat.type === '群组';
    if (state.selected === 'channels') return chat.type === '频道';
    const folder = state.folders.find(item => item.id === state.selected);
    if (folder) return folderMatches(chat, folder, app);
    if (!app.state.filter || app.state.filter === '全部') return true;
    if (app.state.filter === '未读') return Boolean(app.state.chats[chat.id]?.unread);
    return chat.type === app.state.filter;
  }

  function folderChips(app) {
    const state = stateOf(app);
    return `<div class="chips nc-chips" role="group" aria-label="会话文件夹">${[
      ['all', '全部'], ['unread', '未读'], ['groups', '群组'], ['channels', '频道'], ...state.folders.map(folder => [folder.id, folder.name])
    ].map(([id, label]) => `<button type="button" class="chip" ${action('nc-folder-pick', id)} aria-pressed="${state.selected === id}">${esc(label)}</button>`).join('')}
      <button type="button" class="chip nc-folder-tool" ${action('nc-open','nativeCommunityFolders')}>管理文件夹</button></div>`;
  }

  function newMenu() {
    return tile('新建频道', 'compass', 'nc-open', 'nativeCommunityCreateChannel')
      + tile('通过邀请加入', 'link', 'nc-open', 'nativeCommunityJoin');
  }

  function contactsPanel(app) {
    return `<div class="panel">${row('同步联系人', stateOf(app).sync ? '已开启 · 演示' : '已关闭', 'phone', 'nc-open', 'nativeCommunitySync')}
      ${row('邀请好友', '生成邀请链接', 'share-2', 'nc-open', 'nativeCommunityInviteFriend')}
      ${row('通过邀请加入', '', 'link', 'nc-open', 'nativeCommunityJoin')}</div>`;
  }

  function details(chat, app) {
    if (!chat) return '';
    if (chat.type === '群组') {
      return `<div class="panel">${row('成员与权限', '管理员、群权限和话题', 'users', 'nc-group', chat.id)}
        ${row('邀请链接', '创建链接和审批入群', 'link', 'nc-invites', chat.id)}</div>`;
    }
    if (chat.type === '频道') {
      return `<div class="panel">${row('频道管理', '发布消息、访问权限和邀请链接', 'settings', 'nc-channel', chat.id)}</div>`;
    }
    return '';
  }

  function page(title, content, end = '') {
    return `${head(title, end)}<div class="page-pad nc-page">${content}</div>`;
  }

  function blank(text) {
    return `<p class="nc-note">${esc(text)}</p>`;
  }

  function footer(text, actionName, value = '') {
    return `<div class="actions nc-footer">${button(text, actionName, value, 'primary block')}</div>`;
  }

  function settingsPage(app) {
    const state = stateOf(app);
    return page('会话文件夹', `
      <div class="panel">${state.folders.map(folder => {
        const count = sampleChats(app).filter(chat => folderMatches(chat, folder, app)).length;
        return row(folder.name, `${count} 个会话`, 'archive', 'nc-folder-open', folder.id);
      }).join('') || blank('还没有自定义文件夹')}</div>
      ${footer('新建文件夹', 'nc-open', 'nativeCommunityFolderEdit')}`);
  }

  function toggledField(name, checked, label, value = '', note = '') {
    return `<label class="nc-check"><span><strong>${esc(label)}</strong>${note ? `<small>${esc(note)}</small>` : ''}</span><input type="checkbox" name="${name}" value="${esc(value)}" ${checked ? 'checked' : ''}></label>`;
  }

  function selectField(label, name, options, selected) {
    return `<label class="field">${esc(label)}<select name="${name}">${options.map(([value, text]) => `<option value="${esc(value)}"${selected === value ? ' selected' : ''}>${esc(text)}</option>`).join('')}</select></label>`;
  }

  function textField(label, name, value = '', placeholder = '', attrs = '') {
    return `<label class="field">${esc(label)}<input name="${name}" value="${esc(value)}" placeholder="${esc(placeholder)}" ${attrs}></label>`;
  }

  function textArea(label, name, value = '', placeholder = '') {
    return `<label class="field">${esc(label)}<textarea rows="4" maxlength="600" name="${name}" placeholder="${esc(placeholder)}">${esc(value)}</textarea></label>`;
  }

  function section(title, markup) {
    return `<section class="nc-section"><h2 class="section-title">${esc(title)}</h2><div class="panel">${markup}</div></section>`;
  }

  function folderEditor(route, app) {
    const state = stateOf(app);
    const folder = state.folders.find(item => item.id === route.id);
    const choices = sampleChats(app);
    return page(folder ? '编辑会话文件夹' : '新建会话文件夹', `
      ${textField('文件夹名称', 'nc-name', folder?.name ?? '', '例如 学习', 'maxlength="16"')}
      ${section('按会话类型加入', types.map(type => toggledField('nc-type', folder?.types.includes(type), type, type)).join(''))}
      ${section('始终显示的会话', choices.map(chat => toggledField('nc-include', folder?.include.includes(chat.id), chat.name, chat.id)).join(''))}
      ${section('始终排除的会话', choices.map(chat => toggledField('nc-exclude', folder?.exclude.includes(chat.id), chat.name, chat.id)).join(''))}
      ${section('过滤规则', toggledField('nc-skip-muted', folder?.skipMuted, '隐藏已静音的会话') + toggledField('nc-skip-read', folder?.skipRead, '隐藏已读的会话'))}
      ${footer('保存文件夹', 'nc-folder-save', folder?.id ?? '')}`);
  }

  function folderDetail(route, app) {
    const folder = stateOf(app).folders.find(item => item.id === route.id);
    if (!folder) return settingsPage(app);
    const included = sampleChats(app).filter(chat => folderMatches(chat, folder, app));
    const links = Object.entries(stateOf(app).invites).filter(([, invite]) => invite.kind === 'folder' && invite.id === folder.id && invite.active);
    return page(folder.name, `
      ${section('会话', included.map(chat => row(chat.name, chat.type, 'message-circle','chat',chat.id)).join('') || blank('此文件夹没有符合条件的会话'))}
      ${section('加入链接', links.map(([url]) => row('文件夹邀请', url, 'link', 'nc-preview-link', url)).join('') || blank('还没有邀请链接'))}
      <div class="actions"><button class="secondary" ${action('nc-folder-edit', folder.id)}>编辑</button><button class="primary" ${action('nc-make-folder-link', folder.id)}>创建邀请链接</button></div>`,
      ib('x','删除文件夹','nc-folder-delete-check',folder.id,'plain'));
  }

  function folderDelete(route, app) {
    const folder = stateOf(app).folders.find(item => item.id === route.id);
    return page('删除文件夹', `${blank(`删除「${folder?.name ?? ''}」后，原有会话会保留。`)}
      ${footer('确认删除', 'nc-folder-delete', route.id)}`);
  }

  function invitePage(route, app) {
    const state = stateOf(app);
    const chat = chatById[route.id];
    const links = Object.entries(state.invites).filter(([, invite]) => invite.id === route.id && invite.kind === 'group');
    return page('邀请链接', `
      ${section(chat?.name ?? '邀请链接', links.map(([url, invite]) => `<div class="nc-invite">
        ${row(invite.active ? '可使用的邀请' : '已撤销的邀请', url, 'link', 'nc-preview-link', url)}
        ${invite.active ? `<div class="actions">${button('撤销','nc-revoke-link',url,'secondary')}</div>` : ''}
      </div>`).join('') || blank('暂时没有邀请链接'))}
      ${footer('创建邀请链接','nc-make-chat-link',route.id)}`);
  }

  function invitePreview(route, app) {
    const state = stateOf(app);
    const invite = state.invites[route.url];
    const folder = invite?.kind === 'folder' ? state.folders.find(item => item.id === invite.id) : null;
    const chat = invite?.kind === 'group' ? chatById[invite.id] : null;
    const inviteChats = invite?.chatIds?.map(id => chatById[id]).filter(Boolean) || [];
    const consumed = state.joined[route.url];
    const joinedFolderId = invite?.acceptedFolder;
    const joinedChatId = chat && consumed === '已加入会话' ? chat.id : '';
    return page('邀请预览', `
      <div class="nc-invite-card"><span class="row-icon">${icon(invite?.kind === 'folder' ? 'archive' : 'link')}</span>
        <h2>${esc(invite?.kind === 'friend' ? 'Telegram 好友邀请' : folder?.name ?? chat?.name ?? '邀请链接')}</h2>
        <p>${esc(route.url)}</p>
      </div>
      ${!invite?.active ? blank('链接无效或已被撤销。') : invite.kind === 'folder'
        ? section('可加入的会话', inviteChats.map(item => toggledField('nc-join-chat', true, item.name, item.id, item.type)).join('') || blank('此邀请没有可加入的公开会话。'))
        : blank(invite.approval ? '管理员批准后可以加入。' : '这是原型示例邀请。')}
      ${invite?.active ? `<div class="actions">${button('复制链接','nc-copy',route.url,'secondary','copy')}${button('分享到聊天','nc-share-invite',route.url,'secondary','share-2')}</div>` : ''}
      ${invite?.active && invite.kind !== 'friend' && !consumed ? footer(invite.kind === 'folder' ? '加入文件夹' : invite.approval ? '申请加入' : '加入会话', 'nc-join-link', route.url) : ''}
      ${consumed ? `<p class="nc-success" role="status">${esc(consumed)}</p>` : ''}
      ${joinedFolderId ? footer('打开共享文件夹','nc-folder-open',joinedFolderId) : ''}
      ${joinedChatId ? footer('打开会话','chat',joinedChatId) : ''}`);
  }

  function joinPage() {
    return page('通过邀请加入', `
      ${textField('邀请链接','nc-join-url','','https://t.me/+…','type="url" autocomplete="off"')}
      ${footer('预览邀请','nc-check-invite')}
      ${section('示例链接', row('产品讨论组','演示需审批的邀请','users','nc-preview-link',demoInvite))}`);
  }

  function syncPage(app) {
    const state = stateOf(app);
    return page('同步联系人', `
      ${blank('同步后可以用手机通讯录查找已使用 Telegram 的联系人。此原型只保存开关状态。')}
      ${section('通讯录', row('同步手机通讯录',state.sync ? '已开启' : '已关闭','phone','nc-sync-toggle','') + row('邀请好友','可把邀请链接发送到聊天','share-2','nc-open','nativeCommunityInviteFriend'))}
      ${state.sync ? footer('清除同步记录','nc-sync-clear') : ''}`);
  }

  function inviteFriend(app) {
    const state = stateOf(app);
    const url = 'https://t.me/+tg-demo-friend';
    state.invites[url] ||= { kind: 'friend', active: true };
    return invitePreview({ url }, app);
  }

  function groupPage(route, app) {
    const chat = chatById[route.id];
    const info = groupState(route.id, app);
    return page(chat?.name ?? '群组管理', `
      ${section('成员管理',
        row('成员',`${info.members.length} 人 · 角色管理`,'users','nc-members',route.id)
        + row('加入请求',`${info.requests.length} 条待处理`,'user-plus','nc-requests',route.id)
        + row('邀请链接','管理群组邀请','link','nc-invites',route.id))}
      ${section('群组设置',
        row('群权限','发送、邀请权限和加入审批','shield','nc-permissions',route.id)
        + row('话题',info.permissions.topics ? '已开启' : '已关闭','layout-grid','nc-topics',route.id))}`);
  }

  function groupMembers(route, app) {
    const chat = chatById[route.id];
    const info = groupState(route.id, app);
    return page('群成员', `
      ${section(chat?.name ?? '群成员', info.members.map(member => member.id === 'owner'
        ? `<div class="nc-static-row"><span>${esc(member.name)}</span><small>${esc(member.role)}</small></div>`
        : row(member.name,member.role,'user','nc-role',`${route.id}|${member.id}`)).join(''))}
      ${section('从联系人添加', sampleChats(app).filter(item => item.type === '联系人' && !info.members.some(member => member.id === item.id))
        .map(item => row(item.name,'','user-plus','nc-member-add',`${route.id}|${item.id}`)).join('') || blank('没有可添加的示例联系人'))}`);
  }

  function groupRole(route, app) {
    const member = groupState(route.id, app).members.find(item => item.id === route.member);
    if (!member) return groupMembers(route, app);
    return page('成员角色', `
      ${blank(member.name)}
      ${selectField('角色','nc-role',[['成员','成员'],['管理员','管理员']],member.role)}
      ${footer('保存角色','nc-role-save',`${route.id}|${member.id}`)}
      <div class="actions">${button('移出群组','nc-member-remove',`${route.id}|${member.id}`,'danger')}</div>`);
  }

  function groupRequests(route, app) {
    const info = groupState(route.id,app);
    return page('加入请求', `<div class="panel">${info.requests.map(request => `<div class="nc-request">
      <strong>${esc(request.name)}</strong><p>通过邀请链接申请加入</p>
      <div class="actions">${button('拒绝','nc-request-decline',`${route.id}|${request.id}`,'secondary')}
        ${button('批准','nc-request-approve',`${route.id}|${request.id}`,'primary')}</div></div>`).join('') || blank('暂无待处理的加入请求')}</div>`);
  }

  function groupPermissions(route, app) {
    const current = groupState(route.id,app).permissions;
    return page('群权限', `
      ${section('成员权限', toggledField('nc-perm-messages',current.messages,'发送消息') + toggledField('nc-perm-invitations',current.invitations,'邀请新成员'))}
      ${section('加入与话题', toggledField('nc-perm-approval',current.approval,'开启加入审批') + toggledField('nc-perm-topics',current.topics,'开启话题'))}
      ${footer('保存群权限','nc-permission-save',route.id)}`);
  }

  function groupTopics(route, app) {
    const info = groupState(route.id, app);
    const state = stateOf(app);
    const topics = state.topics[route.id] ||= route.id === 'team'
      ? [{ id: 'general', name: '综合讨论' }, { id: 'files', name: '资料共享' }] : [{ id: 'general', name: '综合讨论' }];
    return page('群话题', `
      ${info.permissions.topics
        ? section('话题列表',topics.map(topic => row(topic.name,'','message-circle','nc-topic-open',`${route.id}|${topic.id}`)).join(''))
        : blank('此群的话题尚未开启。')}
      ${info.permissions.topics ? footer('新建话题','nc-topic-create',route.id) : footer('开启话题','nc-topic-enable',route.id)}`);
  }

  function groupTopic(route, app) {
    const topic = stateOf(app).topics[route.id]?.find(item => item.id === route.topic);
    if (!topic) return groupTopics(route,app);
    return page(topic.name, `
      ${section('话题消息',topic.messages?.map(message => `<div class="nc-request"><strong>我</strong><p>${esc(message)}</p></div>`).join('') || blank('暂时没有消息'))}
      ${textField('发送到话题','nc-topic-message','','写消息')}
      ${footer('发送','nc-topic-send',`${route.id}|${route.topic}`)}`);
  }

  function createChannel() {
    return page('新建频道', `
      ${textField('频道名称','nc-channel-name','','输入名称','maxlength="30"')}
      ${textArea('频道简介','nc-description','','告诉订阅者这个频道分享什么')}
      ${selectField('访问类型','nc-access',[['private','私有频道 · 通过邀请访问'],['public','公开频道 · 可通过用户名查找']],'private')}
      ${footer('创建频道','nc-channel-create')}`);
  }

  function channelPage(route, app) {
    const channel = chatById[route.id];
    const info = groupState(route.id,app);
    const posts = stateOf(app).posts[route.id] || [];
    return page(channel?.name ?? '频道管理', `
      ${section('频道设置',
        row('编辑资料', info.access === 'public' ? '公开频道' : '私有频道', 'settings','nc-channel-edit',route.id)
        + row('邀请链接','管理频道邀请','link','nc-invites',route.id))}
      ${section('已发布消息',posts.map(post => row(post.text,'点按查看或编辑','message-circle','nc-post-view',`${route.id}|${post.id}`)).join('') || blank('暂时没有新增的示例消息'))}
      ${footer('发布消息','nc-post-compose',route.id)}`);
  }

  function channelEdit(route, app) {
    const channel = chatById[route.id];
    const info = groupState(route.id,app);
    return page('编辑频道资料', `${textField('频道名称','nc-channel-name',channel?.name ?? '', '输入名称','maxlength="30"')}
      ${textArea('频道简介','nc-description',info.description)}
      ${selectField('访问类型','nc-access',[['private','私有频道'],['public','公开频道']],info.access)}
      ${footer('保存频道资料','nc-channel-save',route.id)}`);
  }

  function channelPost(route, app, viewing = false) {
    const channel = chatById[route.id];
    const existing = stateOf(app).posts[route.id]?.find(item => item.id === route.post);
    return page(viewing ? '已发布消息' : existing ? '编辑消息' : '发布频道消息', viewing && existing
      ? `<article class="nc-post-view"><strong>${esc(channel?.name)}</strong><p>${esc(existing.text)}</p></article>
        <div class="actions">${button('分享到聊天','nc-post-share',`${route.id}|${existing.id}`,'secondary')}
          ${button('编辑消息','nc-post-edit',`${route.id}|${existing.id}`,'primary')}</div>
        <div class="actions">${button('删除消息','nc-post-delete-check',`${route.id}|${existing.id}`,'danger')}</div>`
      : `${textArea('消息内容','nc-post-text',existing?.text ?? '', '向订阅者发布一条消息')}
        ${footer(existing ? '保存修改' : '发布到频道','nc-post-send',`${route.id}|${existing?.id ?? ''}`)}`);
  }

  function render(route, app) {
    if (!route.name.startsWith('nativeCommunity')) return null;
    register(app);
    switch (route.name) {
      case 'nativeCommunityFolders': return settingsPage(app);
      case 'nativeCommunityFolderEdit': return folderEditor(route,app);
      case 'nativeCommunityFolder': return folderDetail(route,app);
      case 'nativeCommunityFolderDelete': return folderDelete(route,app);
      case 'nativeCommunitySync': return syncPage(app);
      case 'nativeCommunityInviteFriend': return inviteFriend(app);
      case 'nativeCommunityJoin': return joinPage();
      case 'nativeCommunityInvites': return invitePage(route,app);
      case 'nativeCommunityInvite': return invitePreview(route,app);
      case 'nativeCommunityGroup': return groupPage(route,app);
      case 'nativeCommunityMembers': return groupMembers(route,app);
      case 'nativeCommunityRole': return groupRole(route,app);
      case 'nativeCommunityRequests': return groupRequests(route,app);
      case 'nativeCommunityPermissions': return groupPermissions(route,app);
      case 'nativeCommunityTopics': return groupTopics(route,app);
      case 'nativeCommunityTopic': return groupTopic(route,app);
      case 'nativeCommunityTopicCreate': return page('新建群话题', `${textField('话题名称','nc-topic-name','','例：每周更新','maxlength="25"')}${footer('创建话题','nc-topic-save',route.id)}`);
      case 'nativeCommunityCreateChannel': return createChannel();
      case 'nativeCommunityChannel': return channelPage(route,app);
      case 'nativeCommunityChannelEdit': return channelEdit(route,app);
      case 'nativeCommunityPostCompose': return channelPost(route,app);
      case 'nativeCommunityPost': return channelPost(route,app,true);
      case 'nativeCommunityPostDelete': return page('删除频道消息', `${blank('删除后该消息将从频道记录中移除。')}${footer('确认删除','nc-post-delete',`${route.id}|${route.post}`)}`);
      default: return null;
    }
  }

  const field = name => document.querySelector(`[name="${name}"]`);
  const valueOf = name => field(name)?.value.trim() || '';
  const checked = name => Boolean(field(name)?.checked);
  const checks = name => Array.from(document.querySelectorAll(`[name="${name}"]:checked`), input => input.value);

  function copyText(text, app) {
    if (navigator.clipboard?.writeText) navigator.clipboard.writeText(text).then(() => app.toast('已复制链接'), () => app.toast(text));
    else app.toast(text);
  }

  function createInvite(kind, id, app) {
    const state = stateOf(app);
    const url = 'https://t.me/+' + identifier('tg-demo');
    const folder = state.folders.find(item => item.id === id);
    const chatIds = folder ? sampleChats(app).filter(chat => ['群组','频道'].includes(chat.type) && folderMatches(chat,folder,app)).map(chat => chat.id) : [];
    if (kind === 'folder' && chatIds.length === 0) {
      app.toast('先加入至少一个群组或频道');
      return;
    }
    state.invites[url] = { id, kind, active: true, chatIds, approval: kind === 'group' && groupState(id,app).permissions.approval };
    app.go('nativeCommunityInvite',{ url });
  }

  function saveFolder(id, app) {
    const state = stateOf(app);
    const name = valueOf('nc-name');
    const types = checks('nc-type');
    const include = checks('nc-include');
    const exclude = checks('nc-exclude');
    if (!name) return app.toast('请输入文件夹名称');
    if (['全部','未读'].includes(name) || state.folders.some(item => item.name === name && item.id !== id)) return app.toast('该文件夹名称已存在');
    if (!types.length && !include.length) return app.toast('请选择至少一个会话或类型');
    if (include.some(item => exclude.includes(item))) return app.toast('同一会话不能同时加入和排除');
    const folder = { id: id || identifier('folder'), name, types, include, exclude, skipMuted: checked('nc-skip-muted'), skipRead: checked('nc-skip-read') };
    if (id) state.folders = state.folders.map(item => item.id === id ? folder : item);
    else state.folders.push(folder);
    app.back();
    app.toast('会话文件夹已保存');
  }

  function joinInvite(url, app) {
    const state = stateOf(app);
    const invite = state.invites[url];
    if (!invite?.active || state.joined[url]) return app.toast('此链接无法再次加入');
    if (invite.kind === 'folder') {
      const include = checks('nc-join-chat').filter(id => invite.chatIds.includes(id));
      if (!include.length) return app.toast('请选择要加入的会话');
      const source = state.folders.find(item => item.id === invite.id);
      const name = source ? source.name + '（共享）' : '共享会话';
      const newFolder = { id: identifier('folder'), name, types: [], include, exclude: [], skipMuted: false, skipRead: false };
      state.folders.push(newFolder);
      invite.acceptedFolder = newFolder.id;
      state.joined[url] = '已加入共享文件夹';
    } else if (invite.approval) {
      const info = groupState(invite.id,app);
      info.requests.push({ id: identifier('visitor'), name: '邀请访客', url });
      state.joined[url] = '等待管理员批准';
    } else {
      state.joined[url] = '已加入会话';
    }
    app.render();
  }

  function updateMember(actionName, id, member, app) {
    const info = groupState(id,app);
    const item = info.members.find(record => record.id === member);
    if (actionName === 'nc-member-add') {
      if (!item && chatById[member]) info.members.push({ id: member, name: chatById[member].name, role: '成员' });
      app.render(); app.toast('已添加群成员');
    } else if (!item || member === 'owner') return;
    else if (actionName === 'nc-role-save') {
      item.role = valueOf('nc-role') === '管理员' ? '管理员' : '成员';
      app.back(); app.toast('已更新群成员角色');
    } else {
      info.members = info.members.filter(record => record.id !== member);
      app.back(); app.toast('已移出群组');
    }
  }

  function changeChannel(id, app) {
    const name = valueOf('nc-channel-name');
    if (!name) return app.toast('请输入频道名称');
    const state = stateOf(app);
    const recordId = id || identifier('channel');
    const info = groupState(recordId, app);
    info.description = valueOf('nc-description');
    info.access = valueOf('nc-access') === 'public' ? 'public' : 'private';
    if (!id) state.created[recordId] = {
      id: recordId, name, alias: recordId.replaceAll('-','_'), type: '频道',
      glyph: 'compass', tone: '#e5edff', ink: '#215bd3', text: '频道已创建', time: '刚刚', unread: 0
    };
    else {
      if (chatById[id]) chatById[id].name = name;
      if (state.created[id]) state.created[id].name = name;
      else state.created[id] = { ...chatById[id] };
    }
    register(app);
    app.back();
    if (!id) app.go('nativeCommunityChannel',{id:recordId});
    app.toast(id ? '频道资料已保存' : '频道已创建');
  }

  function postAction(actionName, id, postId, app) {
    const posts = stateOf(app).posts[id] ||= [];
    const existing = posts.find(post => post.id === postId);
    const log = app.state.history[id] ||= [];
    if (actionName === 'nc-post-send') {
      const text = valueOf('nc-post-text');
      if (!text) return app.toast('请输入消息内容');
      if (existing) {
        existing.text = text;
        const old = log.find(message => message.id === existing.id);
        if (old) old.text = text;
        app.back();
      } else {
        const post = { id: identifier('post'), text };
        posts.unshift(post);
        log.push({ id: post.id, text, out: true, time: '刚刚', status: 'sent' });
        app.back();
        app.go('nativeCommunityPost',{id,post:post.id});
      }
      app.toast(existing ? '消息已更新' : '频道消息已发布');
    } else if (!existing) return;
    else if (actionName === 'nc-post-share') app.share(chatById[id]?.name ?? '频道消息',existing.text);
    else {
      stateOf(app).posts[id] = posts.filter(post => post.id !== postId);
      app.state.history[id] = log.filter(message => message.id !== postId);
      app.back();
      app.back();
      app.toast('频道消息已删除');
    }
  }

  function handle(actionName, value, app) {
    if (!actionName.startsWith('nc-')) return false;
    const state = stateOf(app);
    const [id, secondary] = String(value ?? '').split('|');
    const to = (name, params = { id }) => app.go('nativeCommunity' + name, params);
    switch (actionName) {
      case 'nc-open': app.go(value); break;
      case 'nc-folder-pick': state.selected = id; app.state.filter = '全部'; app.render(); break;
      case 'nc-folder-open': to('Folder'); break;
      case 'nc-folder-edit': to('FolderEdit'); break;
      case 'nc-folder-save': saveFolder(id,app); break;
      case 'nc-folder-delete-check': to('FolderDelete'); break;
      case 'nc-folder-delete':
        state.folders = state.folders.filter(folder => folder.id !== id);
        if (state.selected === id) state.selected = 'all';
        for (const item of Object.values(state.invites)) if (item.kind === 'folder' && item.id === id) item.active = false;
        app.back(); app.back(); app.toast('文件夹已删除'); break;
      case 'nc-preview-link': to('Invite',{ url: value }); break;
      case 'nc-make-folder-link': createInvite('folder',id,app); break;
      case 'nc-make-chat-link': createInvite('group',id,app); break;
      case 'nc-revoke-link':
        if (state.invites[value]) state.invites[value].active = false;
        app.render(); app.toast('邀请已撤销'); break;
      case 'nc-check-invite': {
        const url = valueOf('nc-join-url');
        if (!url) app.toast('请粘贴邀请链接');
        else to('Invite',{ url });
        break;
      }
      case 'nc-copy': copyText(value,app); break;
      case 'nc-share-invite': app.share('Telegram 邀请链接',value); break;
      case 'nc-join-link': joinInvite(value,app); break;
      case 'nc-sync-toggle': state.sync = !state.sync; app.render(); break;
      case 'nc-sync-clear': app.toast('已清除示例同步记录'); break;
      case 'nc-group': to('Group'); break;
      case 'nc-members': to('Members'); break;
      case 'nc-role': to('Role',{ id, member: secondary }); break;
      case 'nc-member-add':
      case 'nc-role-save':
      case 'nc-member-remove': updateMember(actionName,id,secondary,app); break;
      case 'nc-requests': to('Requests'); break;
      case 'nc-request-approve':
      case 'nc-request-decline': {
        const info = groupState(id,app);
        const request = info.requests.find(item => item.id === secondary);
        if (!request) break;
        const approved = actionName === 'nc-request-approve';
        if (approved && !info.members.some(item => item.id === secondary)) info.members.push({ id: request.id, name: request.name, role: '成员' });
        if (request.url) state.joined[request.url] = approved ? '已加入会话' : '加入申请已拒绝';
        info.requests = info.requests.filter(item => item.id !== secondary);
        app.render(); app.toast(approved ? '已同意加入' : '已拒绝申请'); break;
      }
      case 'nc-permissions': to('Permissions'); break;
      case 'nc-permission-save':
        groupState(id,app).permissions = {
          messages: checked('nc-perm-messages'), invitations: checked('nc-perm-invitations'),
          approval: checked('nc-perm-approval'), topics: checked('nc-perm-topics')
        };
        app.back(); app.toast('群权限已保存'); break;
      case 'nc-topics': to('Topics'); break;
      case 'nc-topic-enable': groupState(id,app).permissions.topics = true; app.render(); break;
      case 'nc-topic-create': to('TopicCreate'); break;
      case 'nc-topic-open': to('Topic',{ id, topic: secondary }); break;
      case 'nc-topic-save': {
        const name = valueOf('nc-topic-name');
        if (!name) { app.toast('请输入话题名称'); break; }
        const topic = { id: identifier('topic'), name };
        (state.topics[id] ||= []).push(topic);
        app.back(); app.toast('群话题已创建'); break;
      }
      case 'nc-topic-send': {
        const topic = state.topics[id]?.find(item => item.id === secondary);
        const message = valueOf('nc-topic-message');
        if (topic && message) { (topic.messages ||= []).push(message); app.render(); }
        else app.toast('请输入消息内容');
        break;
      }
      case 'nc-invites': to('Invites'); break;
      case 'nc-channel': to('Channel'); break;
      case 'nc-channel-edit': to('ChannelEdit'); break;
      case 'nc-channel-create':
      case 'nc-channel-save': changeChannel(id,app); break;
      case 'nc-post-compose': to('PostCompose'); break;
      case 'nc-post-view': to('Post',{ id, post: secondary }); break;
      case 'nc-post-edit': to('PostCompose',{ id, post: secondary }); break;
      case 'nc-post-delete-check': to('PostDelete',{ id, post: secondary }); break;
      case 'nc-post-send':
      case 'nc-post-delete':
      case 'nc-post-share': postAction(actionName,id,secondary,app); break;
      default: return false;
    }
    return true;
  }

  window.communityNative = { render, handle, details, folderChips, matchesFolder, newMenu, contactsPanel, register, seedMembers };
})();
