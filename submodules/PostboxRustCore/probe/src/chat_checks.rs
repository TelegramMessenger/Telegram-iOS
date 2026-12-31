use std::rc::Rc;

use postbox_core::chat_filter::ChatFilter;
use postbox_core::chat_list::{ChatInclusion, ROOT_GROUP};
use postbox_core::chat_list_view::{ChatListItem, ChatListRequest, ChatListView};
use postbox_core::chat_rows::ChatRow;
use postbox_core::counters::MENTION;
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::message::flags;
use postbox_core::postbox::{Error, Postbox, Tables, Transaction};
use postbox_core::read_states::{unread_count, ReadPosition, ReadState};
use postbox_core::seed::Seed;
use postbox_core::threads::ThreadInfo;
use postbox_core::view::View;
use serde_json::{json, Value};

use crate::fixtures::{cached_data, text_message, title, topics_preference};
use crate::objects::PEER;
use crate::pages::inclusion_fields;
use crate::{damaged_rows, hex, int, key, long, open_own, text, unsupported, Fixtures, Probe};

const ACCOUNT: i64 = 90;
const REGULAR: i64 = 99;

pub struct ChatChecks {
    postbox: Postbox,
    held: Option<ChatListView>,
}

fn included(group: i32) -> ChatInclusion {
    ChatInclusion::Included { group, pin: None, minimum: None }
}

fn chats(view: &ChatListView) -> impl Iterator<Item = &ChatRow> {
    view.items().into_iter().filter_map(|item| if let ChatListItem::Chat(row) = item { Some(row) } else { None })
}

fn moves(a: &Value) -> [Value; 5] {
    let (group, pin, minimum) = (int(&a[1]), int(&a[2]) as u16, Some(int(&a[3])));
    let (excluded, included) =
        (ChatInclusion::Excluded, ChatInclusion::Included { group: ROOT_GROUP, pin: Some(pin), minimum });
    let results = [
        excluded.unpinned(),
        excluded.moved(group),
        excluded.pinned(group, pin),
        included.moved(group),
        included.unpinned(),
    ];
    results.map(inclusion_fields)
}

fn recount(tables: &Tables) -> Value {
    let (totals, _) = tables.counted_unread();
    let total = totals.get(&ROOT_GROUP).and_then(|totals| totals.all.get(&1)).copied().unwrap_or_default();
    let summary = tables.counted_group_summary(ROOT_GROUP).get(&0).copied().unwrap_or_default();
    json!([total.messages, summary.messages, summary.chats])
}

fn total(tables: &Tables) -> i32 {
    tables.unread.totals(ROOT_GROUP).all.get(&1).copied().unwrap_or_default().messages
}

fn everyone() -> ChatFilter {
    ChatFilter {
        included: Default::default(),
        excluded: Default::default(),
        pinned: Vec::new(),
        groups: Vec::new(),
        counter_kind: Some(MENTION),
        includes: Rc::new(|_| true),
    }
}

fn unread_chats(tables: &Tables) -> Value {
    let filter = ChatFilter { includes: Rc::new(|facts| facts.is_unread), ..everyone() };
    let view =
        ChatListView::new(tables, ChatListRequest { filter: Some(filter), ..ChatListRequest::top(ROOT_GROUP, 20) });
    let row = |row: &ChatRow| {
        json!([row.id().to_i64(), row.read_state.as_ref().map_or(-1, |state| unread_count(&state.states))])
    };
    json!([total(tables), chats(&view).map(row).collect::<Vec<_>>()])
}

fn held_fields(view: &ChatListView) -> Value {
    let group = |chats: &[_]| -> Value {
        let chat = |chat: &postbox_core::chat_groups::ChatGroupPeer| json!([chat.id.to_i64(), chat.is_unread]);
        chats.iter().map(chat).collect()
    };
    let groups: Vec<_> = view.groups().iter().map(|row| group(&row.chats)).collect();
    json!([title(view.account_peer()), view.topics_preference().map(hex), groups])
}

fn step(tx: &mut Transaction, held: &mut Option<ChatListView>, a: &Value) -> Option<Value> {
    let peer = || PeerId::from_i64(long(&a[1]));
    let store_peer = |tx: &mut Transaction, id: i64, title: &str, associated: &Value, is_forum: bool| {
        let fixture = PEER.object(&json!([id, title, null, associated, associated.is_i64(), is_forum]));
        tx.update_peer(PeerId::from_i64(id), |_| Some(fixture));
    };
    let send = |tx: &mut Transaction, id: i32, timestamp: i32, thread: Option<i64>, is_failed: bool| {
        let mut message = text_message(MessageId { peer: peer(), namespace: 0, id }, timestamp, "message");
        message.data.thread = thread;
        message.data.flags = if is_failed { flags::FAILED } else { 0 };
        tx.add_messages(vec![message]);
    };
    let show_as_regular = |tx: &mut Transaction, is_regular: bool| {
        let peers: &[i64] = if is_regular { &[REGULAR] } else { &[] };
        tx.update_cached_peer_data(peer(), |_| Some(cached_data(json!(peers), None)));
    };
    match text(&a[0]) {
        "peer" => store_peer(tx, long(&a[1]), text(&a[2]), &a[4], a[3] == true),
        "seed" => {
            let is_forum = a[3] == true;
            let associated = a.get(4).map_or(Value::Null, |_| json!(ACCOUNT));
            let fixture = PEER.object(&json!([a[1], "peer", null, associated, false, is_forum]));
            tx.update_peer(peer(), |_| Some(fixture));
            tx.set_chat_inclusion(peer(), included(int(&a[2])));
            send(tx, 10, int(&a[1]), is_forum.then_some(1), false);
        }
        "account" => {
            store_peer(tx, ACCOUNT, text(&a[1]), &Value::Null, false);
            tx.set_preferences_entry(topics_preference(), Some(key(&a[2]).to_vec()));
        }
        "message" => send(tx, 10, 500, a[2].as_i64(), false),
        "later" => send(tx, 12, 600, None, false),
        "failed" => send(tx, 11, 550, None, true),
        "remove-failure" => tx.delete_messages(&[MessageId { peer: peer(), namespace: 0, id: 11 }], |_| {}),
        "include" => tx.set_chat_inclusion(peer(), included(ROOT_GROUP)),
        "read" => {
            let count = int(&a[2]);
            let position = ReadPosition::Ids { incoming: 10 - count, outgoing: 0, known: 10 };
            let state = ReadState { position, count, is_marked_unread: false };
            tx.reset_read_states(&[(peer(), [(0, state)].into())].into());
        }
        "topic" => {
            let info = ThreadInfo { data: vec![1], unread: int(&a[2]), ..ThreadInfo::default() };
            tx.set_thread_info(peer(), 1, Some(info));
        }
        "cache" => show_as_regular(tx, true),
        "threadMode" => show_as_regular(tx, false),
        "regular" => show_as_regular(tx, a[2] == true),
        "clear" => tx.remove_chats(ROOT_GROUP, 1),
        "lookup" => {
            let entry = tx.tables().chat_list.entry(peer());
            let timestamp = entry.map(|(_, entry)| entry.index().message.timestamp);
            let is_in_root = entry.is_some_and(|(group, _)| group == ROOT_GROUP);
            return Some(json!([timestamp.filter(|_| is_in_root), timestamp]));
        }
        "reindex" => tx.reindex_unread_counters(),
        "recount" => return Some(recount(tx.tables())),
        "raw" => return Some(json!(total(tx.tables()))),
        "fresh-status" => {
            let view = ChatListView::new(tx.tables(), ChatListRequest::top(ROOT_GROUP, 10));
            let row = chats(&view).find(|row| row.id() == peer()).expect("the chat is listed");
            return Some(json!([row.index.message.id.id, row.has_failed_messages]));
        }
        "filtered" => return Some(unread_chats(tx.tables())),
        "hold" => {
            let request =
                ChatListRequest { account: Some(PeerId::from_i64(ACCOUNT)), ..ChatListRequest::top(ROOT_GROUP, 20) };
            *held = Some(ChatListView::new(tx.tables(), request));
        }
        "query" => {
            let found = tx.tables().search_peers(text(&a[1]), Some(&everyone())).into_iter();
            return Some(found.map(|(id, _)| id.to_i64()).collect());
        }
        "unindexPeer" => {}
        "refresh" => return Some(json!(View::refresh(held.as_mut().expect("a held view"), tx.tables()))),
        "snapshot" => return Some(held_fields(held.as_ref().expect("a held view"))),
        name => unsupported(&format!("chat check {name}")),
    }
    None
}

impl Probe {
    pub fn check_chats(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let name = text(&op[0]);
        if text(&op[1][0]) == "move" {
            return Ok(moves(&op[1]).to_vec());
        }
        if !self.chat_checks.contains_key(name) {
            let host =
                Fixtures { counter_tags: 1, regular_marker: Some(PeerId::from_i64(REGULAR)), ..Fixtures::default() };
            let seed = Seed {
                chat_namespaces: [0].into(),
                validated_summary_namespaces: [0].into_iter().filter(|_| name == "chataudit").collect(),
                topics_preference: topics_preference(),
                ..Seed::default()
            };
            let postbox = open_own(&self.directory, name, host, seed)?;
            self.chat_checks.insert(name.to_owned(), ChatChecks { postbox, held: None });
        }
        let ChatChecks { postbox, held } = self.chat_checks.get_mut(name).expect("the database is open");
        let mut reads = Vec::new();
        for actions in op[1..].split_inclusive(|a| a[0] == "unindexPeer") {
            reads.extend(
                postbox.transaction(|tx| actions.iter().filter_map(|a| step(tx, held, a)).collect::<Vec<_>>())?,
            );
            if let Some(a) = actions.last().filter(|a| a[0] == "unindexPeer") {
                let peer = PeerId::from_i64(long(&a[1]));
                damaged_rows::forget_peer(&format!("{}/{name}", self.directory), peer);
                reads.push(json!(postbox.read(|tables| tables.peers.peer(peer).is_none())?));
            }
        }
        Ok(reads)
    }
}
