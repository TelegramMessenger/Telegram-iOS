use std::collections::BTreeMap;
use std::rc::Rc;

use postbox_core::chat_filter::ChatFilter;
use postbox_core::chat_list::{ChatInclusion, ChatIndex};
use postbox_core::chat_list_view::{ChatListItem, ChatListRequest, ChatListView};
use postbox_core::chat_queries::NamespaceEntry;
use postbox_core::chat_views::{ChatPlaceView, ListedChatView};
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::interface_states::InterfaceState;
use postbox_core::message::StoreMessage;
use postbox_core::postbox::{Error, Postbox, Transaction};
use postbox_core::seed::Seed;
use serde_json::{json, Value};

use crate::fixtures::object;
use crate::{int, list, long, main_options, text, unsupported, Fixtures, Probe, Watch};

fn peer(value: &Value) -> PeerId {
    PeerId::from_i64(long(value))
}

fn index_fields(index: ChatIndex) -> Value {
    let MessageIndex { id, timestamp } = index.message;
    json!([id.peer.to_i64(), id.id, timestamp, index.pin.map_or(-1, i64::from)])
}

fn inclusion_fields(inclusion: ChatInclusion) -> Value {
    match inclusion {
        ChatInclusion::Excluded => Value::Null,
        ChatInclusion::Included { group, pin, minimum } => json!([group, pin, minimum]),
    }
}

fn peers(value: &Value) -> Vec<PeerId> {
    list(value).iter().map(peer).collect()
}

fn anchor(value: &Value) -> ChatIndex {
    match value {
        Value::Null => ChatIndex::MIN,
        Value::String(_) => ChatIndex::MAX,
        _ => ChatIndex {
            pin: long(&value[3]).try_into().ok(),
            message: MessageIndex {
                id: MessageId { peer: peer(&value[0]), namespace: 0, id: int(&value[1]) },
                timestamp: int(&value[2]),
            },
        },
    }
}

fn page(view: &ChatListView) -> Value {
    let row = |item: &ChatListItem| match item {
        ChatListItem::Chat(row) => index_fields(row.index),
        ChatListItem::Hole(index) => json!(["hole", index.timestamp]),
    };
    let items: Vec<_> = view.items().iter().map(row).collect();
    json!([view.earlier().map(index_fields), items, view.later().map(index_fields)])
}

fn filter(op: &[Value]) -> ChatFilter {
    ChatFilter {
        included: Default::default(),
        excluded: peers(&op[1]).into_iter().collect(),
        pinned: peers(&op[2]),
        groups: list(&op[0]).iter().map(int).collect(),
        counter_kind: None,
        includes: Rc::new(|_| true),
    }
}

type HiddenChats = BTreeMap<String, PeerId>;

#[derive(Default)]
pub struct Pages {
    watch: Watch,
    hidden: HiddenChats,
}

fn step(tx: &mut Transaction, a: &Value, hidden: &mut HiddenChats, reads: &mut Vec<Value>) {
    match text(&a[0]) {
        "seed" => {
            let id = peer(&a[1]);
            let fixture = object(&json!([a[1], format!("peer-{}", id.to_i64()), null, null, false, null]));
            tx.update_peer(id, |_| Some(fixture));
            tx.set_chat_inclusion(id, ChatInclusion::Included { group: int(&a[4]), pin: None, minimum: None });
            let mut message = StoreMessage::new(MessageId { peer: id, namespace: 0, id: int(&a[2]) }, int(&a[3]));
            message.data.text = format!("m{}", int(&a[2]));
            tx.add_messages(vec![message]);
        }
        "hide" => {
            tx.hide_chats(&[peer(&a[1])]);
            hidden.insert(text(&a[2]).to_owned(), peer(&a[1]));
        }
        "show" => tx.show_chats(&[hidden.remove(text(&a[1])).expect("hidden chat")]),
        "draft" => {
            let state = a[2].as_i64().map(|_| InterfaceState {
                override_timestamp: Some(int(&a[2])),
                data: Some(vec![1]),
                ..InterfaceState::default()
            });
            tx.set_interface_state(peer(&a[1]), None, state.as_ref());
        }
        "clear" => tx.remove_chats(int(&a[1]), int(&a[2])),
        "namespace" => {
            let chats = tx.tables().namespace_chats(int(&a[1]), int(&a[2]), None);
            let row = |chat: &NamespaceEntry| match chat {
                NamespaceEntry::Hole(index) => json!(["hole", index.timestamp]),
                NamespaceEntry::Chat(chat) => index_fields(chat.index),
            };
            reads.push(chats.iter().map(row).collect());
        }
        name => unsupported(&format!("pages {name}")),
    }
}

fn chat_step(tx: &mut Transaction, a: &Value, reads: &mut Vec<Value>) {
    let hole = |id: &Value| {
        let id = MessageId { peer: PeerId::from_i64(80), namespace: 0, id: int(id) };
        MessageIndex { id, timestamp: id.id }
    };
    match text(&a[0]) {
        "init" => {
            let entries = tx.top_chats(int(&a[1]), 0);
            reads.push(entries.iter().map(|entry| entry.index().message.timestamp).collect());
        }
        "remove" => tx.replace_chat_list_hole(int(&a[1]), hole(&a[2]), None),
        name => unsupported(&format!("chatlast {name}")),
    }
}

impl Probe {
    fn watch_page(&mut self, op: &[Value]) -> Result<Watch, Error> {
        let (id, samples) = match text(&op[1]) {
            "included" => {
                self.sample(|tables| ListedChatView::new(tables, peer(&op[2])), |view| json!(view.is_listed()))?
            }
            "index" => self.sample(
                |tables| ChatPlaceView::new(tables, peer(&op[2])),
                |view| json!([inclusion_fields(view.inclusion()), view.index().map(index_fields)]),
            )?,
            "groups" => unsupported("pages groups"),
            _ => {
                let request = ChatListRequest {
                    around: anchor(&op[3]),
                    filter: op.get(5..).filter(|options| !options.is_empty()).map(filter),
                    ..ChatListRequest::top(int(&op[2]), long(&op[4]) as usize)
                };
                self.sample(|tables| ChatListView::new(tables, request), page)?
            }
        };
        Ok(Watch { id: Some(id), samples })
    }

    pub fn pages(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let action = text(&op[1]);
        if action == "tx" {
            let hidden = &mut self.pages.hidden;
            return self.postbox.transaction(|tx| {
                let mut reads = Vec::new();
                op[2..].iter().for_each(|a| step(tx, a, hidden, &mut reads));
                reads
            });
        }
        if action != "drain" {
            if let Some(id) = self.pages.watch.id.take() {
                self.postbox.unwatch(id);
            }
        }
        if !matches!(action, "drain" | "stop") {
            self.pages.watch = self.watch_page(op)?;
        }
        Ok(self.pages.watch.samples.take())
    }

    pub fn chat_gaps(&mut self, op: &[Value]) -> Vec<Value> {
        let a = &op[1];
        if text(&a[0]) != "move" {
            unsupported(&format!("chatgaps {}", a[0]));
        }
        let (group, pin, minimum) = (int(&a[1]), int(&a[2]) as u16, Some(int(&a[3])));
        let (excluded, included) =
            (ChatInclusion::Excluded, ChatInclusion::Included { group: 0, pin: Some(pin), minimum });
        let results = [
            excluded.unpinned(),
            excluded.moved(group),
            excluded.pinned(group, pin),
            included.moved(group),
            included.unpinned(),
        ];
        results.map(inclusion_fields).to_vec()
    }

    pub fn last_chats(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if text(&op[1]) != "tx" {
            unsupported(&format!("chatlast {}", op[1]));
        }
        if self.last_chats.is_none() {
            let id = MessageId { peer: PeerId::from_i64(80), namespace: 0, id: 5 };
            let seed = Seed { chat_group_hole: Some(MessageIndex { id, timestamp: 5 }), ..Seed::default() };
            let path = format!("{}/chatlast", self.directory);
            self.last_chats = Some(Postbox::open(&path, main_options(true), Rc::<Fixtures>::default(), seed)?);
        }
        self.last_chats.as_mut().expect("the database is open").transaction(|tx| {
            let mut reads = Vec::new();
            op[2..].iter().for_each(|a| chat_step(tx, a, &mut reads));
            reads
        })
    }
}
