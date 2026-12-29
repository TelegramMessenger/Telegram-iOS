use std::rc::Rc;

use postbox_core::additional_chats::AdditionalChatsView;
use postbox_core::chat_filter::ChatFilter;
use postbox_core::chat_list::{ChatInclusion, ROOT_GROUP};
use postbox_core::chat_list_view::{ChatListItem, ChatListRequest, ChatListView};
use postbox_core::chat_queries::NamespaceEntry;
use postbox_core::chat_rows::ChatRow;
use postbox_core::chat_views::ChatPlaceView;
use postbox_core::counters::MENTION;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::flags;
use postbox_core::postbox::{Error, Postbox, Transaction};
use postbox_core::read_states::{ReadPosition, ReadState};
use postbox_core::seed::Seed;
use postbox_core::tag_summaries::TagSummaryKey;
use postbox_core::threads::ThreadInfo;
use postbox_core::view::View;
use serde_json::{json, Value};

use crate::fixtures::{cached_data, text_message, topics_preference};
use crate::objects::{value, PEER, PRESENCE};
use crate::{int, list, long, open_own, text, unsupported, Fixtures, Probe, Watch};

const TAG: u32 = 8;

#[derive(Default)]
pub struct LastChats {
    postbox: Option<Postbox>,
    watch: Watch,
}

fn hole(id: i32) -> MessageIndex {
    MessageIndex { id: MessageId { peer: PeerId::from_i64(80), namespace: 0, id }, timestamp: id }
}

fn row_fields(row: &ChatRow) -> Value {
    let message = row.messages.first();
    json!([
        row.id().to_i64(),
        message.map(|message| message.id().id),
        message.map(|message| flags::is_failed(message.stored.flags)),
        row.presence.as_deref().map(value),
        row.index.pin,
        row.top_thread.as_ref().map(|thread| thread.info.unread)
    ])
}

fn rows(view: &ChatListView) -> Value {
    let row = |item: &ChatListItem| match item {
        ChatListItem::Hole(index) => json!(["hole", index.timestamp]),
        ChatListItem::Chat(row) => row_fields(row),
    };
    view.items().iter().map(row).collect()
}

fn step(tx: &mut Transaction, a: &Value) -> Option<Value> {
    let peer = || PeerId::from_i64(long(&a[1]));
    let id = || MessageId { peer: peer(), namespace: int(&a[2]), id: int(&a[3]) };
    match text(&a[0]) {
        "init" => {
            let entries = tx.top_chats(int(&a[1]), 0);
            return Some(entries.iter().map(|entry| entry.index().message.timestamp).collect());
        }
        "remove" => tx.replace_chat_list_hole(int(&a[1]), hole(int(&a[2])), None),
        "hole" => tx.add_chat_list_hole(ROOT_GROUP, hole(int(&a[1]))),
        "peer" => {
            tx.update_peer(peer(), |_| Some(PEER.object(&json!([a[1], "chat", null, null, false, a[2]]))));
            tx.set_chat_inclusion(peer(), ChatInclusion::Included { group: ROOT_GROUP, pin: None, minimum: None });
        }
        "send" => {
            let mut message = text_message(id(), int(&a[4]), "send");
            message.data.flags = if a[5] == true { flags::FAILED } else { 0 };
            message.data.thread = a[6].as_i64();
            tx.add_messages(vec![message]);
        }
        "delete" => tx.delete_messages(&[id()], |_| {}),
        "topic" => {
            let info = ThreadInfo { data: vec![1], unread: int(&a[2]), ..ThreadInfo::default() };
            tx.set_thread_info(peer(), 1, Some(info));
        }
        "cache" => tx.update_cached_peer_data(peer(), |_| Some(cached_data(json!([a[2]]), None))),
        "presence" => tx.set_presence(peer(), PRESENCE.object(&a[2])),
        "pin" => {
            let peers: Vec<_> = list(&a[1]).iter().map(|peer| PeerId::from_i64(long(peer))).collect();
            tx.set_pinned_chats(ROOT_GROUP, &peers);
        }
        "read" => {
            let state = |pair: &Value| {
                let count = int(&pair[1]);
                let position = ReadPosition::Ids { incoming: 10 - count, outgoing: 0, known: 10 };
                (int(&pair[0]), ReadState { position, count, is_marked_unread: false })
            };
            tx.reset_read_states(&[(peer(), list(&a[2]).iter().map(state).collect())].into());
        }
        "summary" => {
            let key = TagSummaryKey { peer: peer(), namespace: int(&a[2]), tag: TAG, thread: None, custom_tag: None };
            tx.replace_tag_summary(&key, int(&a[3]), 10);
        }
        "namespace" => {
            let row = |chat: &NamespaceEntry| match chat {
                NamespaceEntry::Hole(index) => json!(["hole", index.timestamp]),
                NamespaceEntry::Chat(chat) => {
                    let MessageIndex { id, timestamp } = chat.index.message;
                    let unread = chat.read_state.as_ref().map(|state| state.count);
                    let tagged = chat.tag_summary.as_ref().map(|summary| summary.count);
                    json!([id.peer.to_i64(), id.id, timestamp, chat.index.pin, unread, tagged])
                }
            };
            return Some(tx.tables().namespace_chats(ROOT_GROUP, int(&a[1]), Some(TAG)).iter().map(row).collect());
        }
        "relative" => {
            let next = |skips_silenced| tx.tables().next_unread_chat(ROOT_GROUP, None, false, skips_silenced);
            return Some([true, false].map(next).map(|next| next.map(|index| index.peer().to_i64())).as_slice().into());
        }
        "refresh" => {
            let mut place = ChatPlaceView::new(tx.tables(), peer());
            let mut items = AdditionalChatsView::new(&tx.tables().additional_chats);
            return Some(json!([
                View::refresh(&mut place, tx.tables()),
                View::refresh(&mut items, tx.tables()),
                place.index().map(|index| index.message.timestamp),
                items.items().len()
            ]));
        }
        name => unsupported(&format!("chatlast {name}")),
    }
    None
}

impl Probe {
    pub fn last_chats(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let LastChats { postbox, watch } = &mut self.last_chats;
        if postbox.is_none() {
            let host = Fixtures {
                counter_tags: 1,
                contact_tags: Some(2),
                uncounted: Some(PeerId::from_i64(2)),
                ..Fixtures::default()
            };
            let seed = Seed {
                summary_tags: TAG,
                chat_namespaces: [0, 1].into(),
                chat_group_hole: Some(hole(5)),
                topics_preference: topics_preference(),
                ..Seed::default()
            };
            *postbox = Some(open_own(&self.directory, "chatlast", host, seed)?);
        }
        let postbox = postbox.as_mut().expect("the database is open");
        match text(&op[1]) {
            "tx" => return postbox.transaction(|tx| op[2..].iter().filter_map(|a| step(tx, a)).collect()),
            "watch" => {
                let mut request = ChatListRequest::top(ROOT_GROUP, 16);
                request.around = postbox_core::chat_list::ChatIndex::MIN;
                request.filter = Some(ChatFilter {
                    included: Default::default(),
                    excluded: Default::default(),
                    pinned: list(&op[2]).iter().map(|peer| PeerId::from_i64(long(peer))).collect(),
                    groups: Vec::new(),
                    counter_kind: Some(MENTION),
                    includes: Rc::new(|_| true),
                });
                let samples = watch.samples.clone();
                let view = |tables: &_| ChatListView::new(tables, request);
                watch.id = Some(postbox.watch(view, move |view| samples.push(rows(view)))?);
            }
            "stop" => watch.stop(postbox),
            _ => {}
        }
        Ok(watch.samples.take())
    }
}
