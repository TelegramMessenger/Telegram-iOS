use std::cell::Cell;
use std::rc::Rc;

use postbox_core::chat_filter::{ChatFacts, ChatFilter};
use postbox_core::chat_list::{ChatEntry, ChatInclusion, ChatIndex};
use postbox_core::chat_list_view::{ChatListItem, ChatListRequest, ChatListView};
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::{flags, StoreMessage};
use postbox_core::postbox::{Error, Transaction};
use serde_json::{json, Value};

use crate::fixtures::{self, object};
use crate::{int, list, long, text, unsupported, Probe, Watch};

#[derive(Default)]
pub struct Chats {
    watch: Watch,
    hidden: Rc<Cell<Option<PeerId>>>,
}

fn peer(value: &Value) -> PeerId {
    PeerId { namespace: 0, id: long(value) }
}

fn peers(value: &Value) -> Vec<PeerId> {
    list(value).iter().map(peer).collect()
}

fn encoded(peers: Vec<PeerId>) -> Value {
    peers.into_iter().map(PeerId::to_i64).collect()
}

fn index_row(index: ChatIndex) -> Vec<i64> {
    let MessageIndex { id, timestamp } = index.message;
    vec![id.peer.to_i64(), id.id.into(), timestamp.into(), index.pin.map_or(-1, i64::from)]
}

fn rows(view: &ChatListView) -> Value {
    let row = |item: &ChatListItem| match item {
        ChatListItem::Hole(index) => json!(["hole", index.timestamp]),
        ChatListItem::Chat(row) => {
            let mut fields = index_row(row.index);
            fields.push(row.messages.first().map_or(-1, |message| message.id().id.into()));
            json!(fields)
        }
    };
    view.items().iter().map(row).collect()
}

fn step(tx: &mut Transaction, a: &Value, hidden: &Cell<Option<PeerId>>) -> Option<Value> {
    let index = |place: usize| MessageIndex {
        id: MessageId { peer: peer(&a[place]), namespace: 0, id: int(&a[place + 1]) },
        timestamp: int(&a[place + 2]),
    };
    match text(&a[0]) {
        "peer" => {
            let id = peer(&a[1]);
            let fixture = object(&json!([id.to_i64(), a[2], null, null, false, null]));
            tx.update_peer(id, |_| Some(fixture));
        }
        "include" => {
            let inclusion =
                ChatInclusion::Included { group: int(&a[2]), pin: None, minimum: a[3].as_i64().map(|_| int(&a[3])) };
            tx.set_chat_inclusion(peer(&a[1]), inclusion);
        }
        "exclude" => tx.set_chat_inclusion(peer(&a[1]), ChatInclusion::Excluded),
        "message" => {
            let index = index(1);
            let mut message = StoreMessage::new(index.id, index.timestamp);
            message.data.flags = flags::INCOMING;
            message.data.text = text(&a[4]).to_owned();
            tx.add_messages(vec![message]);
        }
        "delete" => tx.delete_messages(&[MessageId { peer: peer(&a[1]), namespace: 0, id: int(&a[2]) }], |_| {}),
        "allow" => {
            hidden.set(None);
            tx.update_cached_peer_data(peer(&a[1]), |_| Some(object(&json!([[]]))));
        }
        "pin" => tx.set_pinned_chats(int(&a[1]), &peers(&a[2])),
        "pins" => return Some(encoded(tx.pinned_chats(int(&a[1])))),
        "index" => {
            return Some(
                tx.tables()
                    .chat_list
                    .listed(peer(&a[1]))
                    .map_or(Value::Null, |(group, index)| json!([vec![i64::from(group)], index_row(index)].concat())),
            );
        }
        "page" => {
            let entries = tx.top_chats(int(&a[1]), int(&a[2]) as usize);
            let chats: Vec<_> =
                entries.iter().filter(|entry| matches!(entry, ChatEntry::Chat { .. })).map(ChatEntry::index).collect();
            let mut resolved: Vec<_> = chats.iter().map(ChatIndex::peer).collect();
            resolved.retain(|peer| tx.tables().peers.peers.get(*peer).is_some());
            let has_hole = chats.len() < entries.len();
            let chats: Vec<_> = chats.into_iter().map(index_row).collect();
            return Some(json!([chats, has_hole, encoded(resolved)]));
        }
        "hole" => tx.add_chat_list_hole(int(&a[1]), index(2)),
        "removeHole" => tx.replace_chat_list_hole(int(&a[1]), index(2), None),
        "noteFolder" => tx.tables().chat_list.marks.note_folder_change(peer(&a[1])),
        "notePins" => tx.tables().chat_list.marks.note_server_pins(int(&a[1]), peers(&a[2])),
        "marks" => {
            let marks = &tx.tables().chat_list.marks;
            return Some(json!([marks.folder_mark(), marks.server_pins_mark()]));
        }
        "folderSince" => {
            return Some(json!(tx.tables().chat_list.marks.is_folder_changed_since(peer(&a[1]), long(&a[2]))));
        }
        "pinsSince" => {
            let pins = tx.tables().chat_list.marks.server_pins_since(int(&a[1]), long(&a[2]));
            return Some(pins.map_or(Value::Null, encoded));
        }
        name => unsupported(&format!("chats {name}")),
    }
    None
}

impl Probe {
    fn watch_chats(&mut self, op: &[Value]) -> Result<(), Error> {
        let mut request = ChatListRequest::top(int(&op[2]), 30);
        if op.len() > 3 {
            let hidden = self.chats.hidden.clone();
            hidden.set(op[3].as_i64().map(|_| peer(&op[3])));
            let includes = move |facts: &ChatFacts| hidden.get() != Some(fixtures::peer(&facts.peer).id);
            request.filter = Some(ChatFilter {
                included: peers(&op[4]).into_iter().collect(),
                excluded: peers(&op[5]).into_iter().collect(),
                pinned: peers(&op[6]),
                groups: list(&op[7]).iter().map(int).collect(),
                counter_kind: None,
                includes: Rc::new(includes),
            });
        }
        let samples = self.chats.watch.samples.clone();
        let view = |tables: &_| ChatListView::new(tables, request);
        self.chats.watch.id = Some(self.postbox.watch(view, move |view| samples.push(rows(view)))?);
        Ok(())
    }

    pub fn chats(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let action = text(&op[1]);
        if action == "tx" {
            let hidden = self.chats.hidden.clone();
            return self.postbox.transaction(|tx| op[2..].iter().filter_map(|a| step(tx, a, &hidden)).collect());
        }
        if matches!(action, "watch" | "stop") {
            if let Some(id) = self.chats.watch.id.take() {
                self.postbox.unwatch(id);
            }
        }
        if action == "watch" {
            self.watch_chats(op)?;
        }
        Ok(self.chats.watch.samples.take())
    }
}
