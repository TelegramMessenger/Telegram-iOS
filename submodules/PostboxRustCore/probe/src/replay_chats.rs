use std::collections::BTreeSet;
use std::rc::Rc;

use postbox_core::chat_filter::{ChatFacts, ChatFilter};
use postbox_core::chat_list::ChatInclusion;
use postbox_core::chat_list_view::{ChatListItem, ChatListRequest, ChatListView};
use postbox_core::chat_rows::{ChatRow, ChatThread};
use postbox_core::counters::MENTION;
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::postbox::{Error, Transaction};
use postbox_core::read_states::unread_count;
use postbox_core::seed::Seed;
use postbox_core::threads::ThreadInfo;
use postbox_core::unread_counters::UnreadCount;
use serde_json::{json, Value};

use crate::fixtures::{cached_data, cached_peer_data, text_message, title, topics_preference};
use crate::objects::{value, PEER};
use crate::{bytes, hex, int, list, long, open_own, text, unsupported, Fixtures, Probe, Samples, Watch};

const ACCOUNT: i64 = 90;
const LEGACY: PeerId = PeerId { namespace: 0, id: 20 };
const FORUM: PeerId = PeerId { namespace: 0, id: 21 };

fn peers(value: &Value) -> Vec<PeerId> {
    list(value).iter().map(|peer| PeerId::from_i64(long(peer))).collect()
}

fn topic(row: &ChatRow) -> Option<String> {
    row.top_thread.as_ref().map(|ChatThread { info, .. }| hex(&info.data))
}

fn row_fields(row: &ChatRow, field: &str) -> Value {
    let id = row.id().to_i64();
    let presence = || row.presence.as_deref().map(value);
    let cached = || row.cached_data.as_ref().map(|data| serde_json::from_slice::<Value>(data).expect("peer list"));
    match field {
        "titles" => {
            let associated = row.associated.and_then(|peer| row.peers.get(&peer));
            let author = row.messages.first().and_then(|message| message.peers.get(&message.stored.author?));
            json!([id, title(row.peer()), title(associated), title(author), presence()])
        }
        "extra" => {
            let unread = row.read_state.as_ref().map(|state| unread_count(&state.states));
            json!([id, title(row.peer()), row.is_contact, presence(), cached(), unread, topic(row)])
        }
        "badges" => {
            let stats = row
                .stories
                .map(|stats| json!([stats.total, stats.unseen, stats.has_unseen_close_friends, stats.has_live_items]));
            json!([id, cached(), stats])
        }
        "mute" => json!([id, row.is_silenced]),
        _ => json!([id, row.index.pin, row.messages.first().map(|message| message.id().id)]),
    }
}

fn snapshot(view: &ChatListView, field: &str) -> Value {
    match field {
        "account" => json!([title(view.account_peer()), view.topics_preference().map(hex)]),
        "archive" => {
            let groups = view.groups().iter().map(|row| {
                let count = row.unread.get(&0).copied().unwrap_or_default();
                let chats: Vec<_> = row.chats.iter().map(|chat| json!([chat.id.to_i64(), chat.is_unread])).collect();
                json!([row.group, count.messages, count.chats, chats])
            });
            groups.collect()
        }
        "extra" => view.additional().iter().map(|extra| row_fields(&extra.row, field)).collect(),
        _ => {
            let row = |item: &ChatListItem| match item {
                ChatListItem::Chat(row) => row_fields(row, field),
                ChatListItem::Hole(index) => json!(["hole", index.timestamp]),
            };
            view.items().iter().map(row).collect()
        }
    }
}

fn step(tx: &mut Transaction, a: &Value) {
    match text(&a[0]) {
        "message" => {
            let id = MessageId { peer: PeerId::from_i64(long(&a[1])), namespace: 0, id: int(&a[2]) };
            let mut message = text_message(id, int(&a[3]), text(&a[4]));
            message.data.author = a[5].as_i64().map(PeerId::from_i64);
            tx.add_messages(vec![message]);
        }
        "topics" => tx.set_preferences_entry(topics_preference(), a[1].as_str().map(|_| bytes(&a[1]))),
        "global" => tx.note_global_notification_change(),
        "summary" => tx.set_group_summary(int(&a[1]), 0, UnreadCount { messages: int(&a[2]), chats: int(&a[3]) }),
        name => unsupported(&format!("replaychats {name}")),
    }
}

fn migration_rows(view: &ChatListView) -> Value {
    let row = |item: &ChatListItem| {
        let ChatListItem::Chat(row) = item else { return None };
        let message = row.messages.first();
        Some(json!([
            row.id().to_i64(),
            message.map(|message| message.id().peer.to_i64()),
            message.map(|message| &message.stored.text),
            topic(row),
            row.message_timeout
        ]))
    };
    view.items().iter().filter_map(row).collect()
}

fn migrate(tx: &mut Transaction, a: &Value, external: &mut Option<ChatListView>, samples: &Samples) {
    match text(&a[0]) {
        "start" => {
            for (id, title, is_forum) in [(LEGACY, "Legacy", false), (FORUM, "Forum", true)] {
                let peer = PEER.object(&json!([id.to_i64(), title, null, null, false, is_forum]));
                tx.update_peer(id, |_| Some(peer));
            }
            tx.set_chat_inclusion(FORUM, ChatInclusion::Included { group: 0, pin: None, minimum: None });
            let message = |peer, id, timestamp, text: &str, thread| {
                let mut message = text_message(MessageId { peer, namespace: 0, id }, timestamp, text);
                message.data.thread = thread;
                message
            };
            let messages = vec![
                message(LEGACY, 5, 500, text(&a[1]), None),
                message(LEGACY, 6, 600, "upgrade", None),
                message(FORUM, 1, 700, "upgrade", Some(1)),
            ];
            tx.add_messages(messages);
        }
        "topic" => tx.set_thread_info(FORUM, 1, Some(ThreadInfo { data: bytes(&a[1]), ..ThreadInfo::default() })),
        "cache" => {
            let data = cached_data(json!([a[1]]), Some(MessageId { peer: LEGACY, namespace: 0, id: 6 }));
            tx.update_cached_peer_data(FORUM, |_| Some(data));
        }
        "capture" => *external = Some(ChatListView::new(tx.tables(), ChatListRequest::top(0, 12))),
        "refresh" => {
            let view = external.as_mut().expect("captured view");
            view.refresh(tx.tables());
            samples.push(migration_rows(view));
        }
        name => unsupported(&format!("migration {name}")),
    }
}

impl Probe {
    fn migration(&self, actions: &[Value]) -> Result<Vec<Value>, Error> {
        let seed = Seed { chat_namespaces: [0].into(), topics_preference: topics_preference(), ..Seed::default() };
        let host = Fixtures { has_upgrades: true, ..Fixtures::default() };
        let mut postbox = open_own(&self.directory, "migration", host, seed)?;
        let (samples, mut external) = (Samples::default(), None);
        for a in actions {
            if text(&a[0]) == "watch" {
                let taken = samples.clone();
                let view = |tables: &_| ChatListView::new(tables, ChatListRequest::top(0, 12));
                postbox.watch(view, move |view| taken.push(migration_rows(view)))?;
            } else {
                postbox.transaction(|tx| migrate(tx, a, &mut external, &samples))?;
            }
        }
        Ok(samples.take())
    }

    fn watch_replayed(&mut self, op: &[Value]) -> Result<Watch, Error> {
        let mut request = ChatListRequest::top(0, 24);
        request.account = Some(PeerId::from_i64(ACCOUNT));
        request.parts.cached_data = Some(Rc::new(|data| {
            let peers: Vec<_> = cached_peer_data(data).peers.into_iter().map(PeerId::to_i64).collect();
            Some(json!(peers).to_string().into_bytes())
        }));
        request.filter = op.get(3).map(|pinned| ChatFilter {
            included: BTreeSet::new(),
            excluded: peers(&op[4]).into_iter().collect(),
            pinned: peers(pinned),
            groups: vec![1],
            counter_kind: Some(MENTION),
            includes: Rc::new(|facts: &ChatFacts| !facts.is_silenced),
        });
        let field = text(&op[2]).to_owned();
        let (id, samples) =
            self.sample(|tables| ChatListView::new(tables, request), move |view| snapshot(view, &field))?;
        Ok(Watch { id: Some(id), samples })
    }

    pub fn replay_chats(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "migration" => return self.migration(&op[2..]),
            "holes" => {
                let holes = self.postbox.wanted_holes().chats;
                return Ok(holes.into_iter().map(|(group, hole)| json!([group, hole.timestamp])).collect());
            }
            "compare" => {
                let request = ChatListRequest::top(0, 24);
                let next = self.postbox.read(|tables| ChatListView::new(tables, request).additional().to_vec())?;
                let is_same = self.additional_chats.as_ref().map(|previous| *previous == next);
                self.additional_chats = Some(next);
                return Ok(vec![json!(is_same)]);
            }
            "tx" => {
                self.postbox.transaction(|tx| op[2..].iter().for_each(|a| step(tx, a)))?;
                return Ok(Vec::new());
            }
            "watch" => {
                self.replayed.stop(&mut self.postbox);
                self.replayed = self.watch_replayed(op)?;
            }
            "stop" => self.replayed.stop(&mut self.postbox),
            "drain" => {}
            name => unsupported(&format!("replaychats {name}")),
        }
        Ok(self.replayed.samples.take())
    }
}
