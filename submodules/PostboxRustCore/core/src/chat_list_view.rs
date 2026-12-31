use std::collections::{BTreeMap, BTreeSet};

use crate::additional_chats::{AdditionalChatRow, AdditionalChats};
use crate::chat_filter::{ChatFilter, ThreadUnread};
use crate::chat_groups::{replay_groups, ChatGroupRow};
use crate::chat_list::{ChatBound, ChatEntry, ChatIndex, ChatOperation, GroupId, ROOT_GROUP};
use crate::chat_rows::{updated_chats, ChatRow, ChatRowParts};
use crate::host::Object;
use crate::ids::{MessageIndex, PeerId};
use crate::postbox::{Changes, Tables};
use crate::view::assign;

const SECRET_CHAT_NAMESPACE: i32 = 2;
const USER_NAMESPACE: i32 = 0;

#[derive(Clone)]
pub struct ChatListRequest {
    pub group: GroupId,
    pub filter: Option<ChatFilter>,
    pub around: ChatIndex,
    pub count: usize,
    pub parts: ChatRowParts,
    pub account: Option<PeerId>,
}

impl ChatListRequest {
    pub fn top(group: GroupId, count: usize) -> Self {
        Self { group, filter: None, around: ChatIndex::MAX, count, parts: ChatRowParts::default(), account: None }
    }

    fn groups(&self) -> BTreeSet<GroupId> {
        let others = self.filter.iter().flat_map(|filter| filter.groups.iter().copied());
        others.chain([self.group]).collect()
    }

    fn includes(&self, tables: &Tables, group: GroupId, entry: &ChatEntry) -> bool {
        let ChatEntry::Chat { index, .. } = entry else { return true };
        let filter = self.filter.as_ref();
        !tables.chat_list.is_hidden(index.peer())
            && filter.is_none_or(|filter| tables.filter_includes(filter, index.peer(), group, ThreadUnread::Unmuted))
    }

    fn is_affected_by(&self, tables: &Tables, changes: &Changes) -> bool {
        let groups = self.groups();
        let is_pinned = |entry: &ChatEntry| {
            let mut pinned = self.filter.iter().flat_map(|filter| &filter.pinned);
            matches!(entry, ChatEntry::Chat { .. }) && pinned.any(|peer| *peer == entry.index().peer())
        };
        changes.chats.operations.iter().any(|(group, operations)| {
            operations.iter().any(|operation| match operation {
                ChatOperation::Insert(entry) => {
                    is_pinned(entry) || groups.contains(group) && self.includes(tables, *group, entry)
                }
                ChatOperation::Remove(_) => false,
            })
        })
    }

    fn may_filter_differently(&self, changes: &Changes) -> bool {
        self.filter.is_some()
            && (!changes.peers.notifications.settings.is_empty()
                || !changes.threads.previous_summaries.is_empty()
                || !changes.peers.cached_data.is_empty()
                || !changes.messages.counters.stats.is_empty())
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Side {
    AtOrBelow,
    Above,
}

impl Side {
    fn has(self, anchor: ChatIndex, bound: ChatBound) -> bool {
        (bound > ChatBound::chat(anchor)) == (self == Self::Above)
    }

    fn sort(self, entries: &mut [(GroupId, ChatEntry)]) {
        entries.sort_by_key(|(_, entry)| entry.bound());
        if self == Self::AtOrBelow {
            entries.reverse();
        }
    }
}

type PlacedEntry = (GroupId, ChatEntry);

impl ChatListRequest {
    fn entries_between(&self, tables: &Tables, group: GroupId, pinned: bool, side: Side) -> Vec<PlacedEntry> {
        let (first, last) = match pinned {
            true => (ChatBound::chat(ChatIndex::PINNED_MIN), ChatBound::chat(ChatIndex::MAX)),
            false => (ChatBound::chat(ChatIndex::MIN), ChatBound::chat(ChatIndex::PINNED_MIN.predecessor())),
        };
        let anchor = ChatBound { index: self.around, is_hole: side == Side::AtOrBelow };
        let (from, to) = match side {
            Side::AtOrBelow if anchor > first => (anchor.min(last), first),
            Side::Above if anchor < last => (anchor.max(first), last),
            _ => return Vec::new(),
        };
        let includes = |entry: &ChatEntry| self.includes(tables, group, entry);
        let entries = tables.chat_list.between(group, &from, &to, self.count, includes);
        entries.into_iter().map(|entry| (group, entry)).collect()
    }

    fn pinned_entries(&self, tables: &Tables, group: GroupId) -> Vec<PlacedEntry> {
        let (from, to) = (ChatBound::chat(ChatIndex::PINNED_MIN), ChatBound::chat(ChatIndex::MAX));
        let includes = |entry: &ChatEntry| self.includes(tables, group, entry);
        let entries = tables.chat_list.between(group, &from, &to, self.count * 2, includes);
        entries.into_iter().map(|entry| (group, entry.with_pin(None))).collect()
    }

    fn side(&self, tables: &Tables, side: Side) -> Vec<PlacedEntry> {
        let mut entries = Vec::new();
        for group in self.groups() {
            entries.extend(self.entries_between(tables, group, false, side));
            if self.filter.is_some() {
                entries.extend(self.pinned_entries(tables, group));
            } else {
                entries.extend(self.entries_between(tables, group, true, side));
            }
        }
        let mut seen = BTreeSet::new();
        let pinned = (0..).zip(self.filter.iter().flat_map(|filter| &filter.pinned));
        for (pin, peer) in pinned.filter(|(_, peer)| seen.insert(**peer)) {
            entries.extend(tables.chat_list.entry(*peer).map(|(group, entry)| (group, entry.with_pin(Some(pin)))));
        }
        entries.retain(|(_, entry)| side.has(self.around, entry.bound()));
        side.sort(&mut entries);
        entries.truncate(self.count);
        entries
    }
}

#[derive(Default, PartialEq, Eq)]
struct Window {
    entries: Vec<ChatEntry>,
    earlier: Option<ChatEntry>,
    later: Option<ChatEntry>,
    hole: Option<(GroupId, MessageIndex)>,
}

impl Window {
    fn new(tables: &Tables, request: &ChatListRequest) -> Self {
        let mut entries = request.side(tables, Side::AtOrBelow);
        let has_earlier = entries.len() == request.count;
        let above = request.side(tables, Side::Above);
        let has_later = above.len() == request.count;
        entries.reverse();
        entries.extend(above);
        entries.dedup_by_key(|(_, entry)| entry.bound());
        let hole = entries.iter().find_map(|(group, entry)| match entry {
            ChatEntry::Hole(index) => Some((*group, *index)),
            ChatEntry::Chat { .. } => None,
        });
        let mut entries: Vec<_> = entries.into_iter().map(|(_, entry)| entry).collect();
        let later = if has_later { entries.pop() } else { None };
        let earlier = (has_earlier && !entries.is_empty()).then(|| entries.remove(0));
        Self { entries, earlier, later, hole }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ChatListItem<'a> {
    Chat(&'a ChatRow),
    Hole(MessageIndex),
}

pub struct ChatListView {
    request: ChatListRequest,
    window: Window,
    rows: BTreeMap<PeerId, ChatRow>,
    groups: Vec<ChatGroupRow>,
    additional: AdditionalChats,
    topics_preference: Option<Vec<u8>>,
    account: Option<Object>,
}

impl ChatListView {
    pub fn new(tables: &Tables, request: ChatListRequest) -> Self {
        let mut view = Self {
            window: Window::default(),
            rows: BTreeMap::new(),
            groups: Vec::new(),
            additional: AdditionalChats::default(),
            topics_preference: None,
            account: None,
            request,
        };
        view.refresh(tables);
        view
    }

    fn lists_groups(&self) -> bool {
        self.request.group == ROOT_GROUP && self.request.filter.is_none()
    }

    fn account(&self, tables: &Tables) -> Option<Object> {
        tables.peers.peers.get(self.request.account?)
    }

    pub fn refresh(&mut self, tables: &Tables) {
        self.rows.clear();
        self.window = Window::new(tables, &self.request);
        self.render(tables);
        if self.lists_groups() {
            self.groups = tables.chat_group_rows();
            self.additional = AdditionalChats::new(tables, &self.request.parts);
        }
        self.topics_preference = tables.topics_preference();
        self.account = self.account(tables);
    }

    fn render(&mut self, tables: &Tables) {
        let mut rows = std::mem::take(&mut self.rows);
        for entry in &self.window.entries {
            let ChatEntry::Chat { index, top } = *entry else { continue };
            let row = rows.remove(&index.peer()).filter(|row| (row.index, row.top) == (index, top));
            let row = row.unwrap_or_else(|| tables.render_chat(index, top, &self.request.parts));
            self.rows.insert(index.peer(), row);
        }
    }

    fn replay_entries(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let is_reset =
            !changes.chats.hidden.is_empty() || self.request.filter.is_some() && changes.unread.is_reindex_needed;
        if is_reset {
            self.rows.clear();
        }
        let mut is_updated = is_reset || self.request.is_affected_by(tables, changes);
        if is_reset || !changes.chats.operations.is_empty() || self.request.may_filter_differently(changes) {
            is_updated |= assign(&mut self.window, Window::new(tables, &self.request));
        }
        let chats = updated_chats(tables, changes);
        for row in self.rows.values_mut() {
            is_updated |= tables.refresh_chat(row, &self.request.parts, &chats, changes);
        }
        self.render(tables);
        is_updated
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let mut is_updated = self.replay_entries(tables, changes);
        if !changes.preferences.is_empty() {
            is_updated |= assign(&mut self.topics_preference, tables.topics_preference());
        }
        if self.request.account.is_some_and(|account| changes.peers.peers.contains_key(&account)) {
            let account = self.account(tables);
            is_updated |= assign(&mut self.account, account);
        }
        if self.lists_groups() {
            is_updated |= replay_groups(&mut self.groups, tables, changes);
            if self.additional.is_affected_by(changes) {
                self.additional = AdditionalChats::new(tables, &self.request.parts);
                is_updated = true;
            }
        }
        is_updated
    }

    pub fn items(&self) -> Vec<ChatListItem<'_>> {
        let mut items = Vec::new();
        for entry in &self.window.entries {
            match entry {
                ChatEntry::Hole(index) => items = vec![ChatListItem::Hole(*index)],
                ChatEntry::Chat { index, .. } => {
                    let row = &self.rows[&index.peer()];
                    let is_with_user = row.associated.is_some_and(|peer| peer.namespace == USER_NAMESPACE);
                    if row.id().namespace != SECRET_CHAT_NAMESPACE || !is_with_user {
                        items.push(ChatListItem::Chat(row));
                    }
                }
            }
        }
        items
    }

    pub fn earlier(&self) -> Option<ChatIndex> {
        self.window.earlier.map(|entry| entry.index())
    }

    pub fn later(&self) -> Option<ChatIndex> {
        self.window.later.map(|entry| entry.index())
    }

    pub fn hole(&self) -> Option<(GroupId, MessageIndex)> {
        self.window.hole
    }

    pub fn groups(&self) -> &[ChatGroupRow] {
        &self.groups
    }

    pub fn additional(&self) -> &[AdditionalChatRow] {
        &self.additional.rows
    }

    pub fn topics_preference(&self) -> Option<&[u8]> {
        self.topics_preference.as_deref()
    }

    pub fn account_peer(&self) -> Option<&Object> {
        self.account.as_ref()
    }
}
