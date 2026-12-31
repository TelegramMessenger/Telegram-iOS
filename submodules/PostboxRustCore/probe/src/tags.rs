use postbox_core::global_tag_view::{GlobalTagKey, GlobalTagRow, GlobalTagView};
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::{flags, StoreMessage};
use postbox_core::message_lists::Start;
use postbox_core::message_views::LocalTagView;
use postbox_core::postbox::{Error, Transaction};
use postbox_core::rendered_message::Message;
use serde_json::{json, Value};

use crate::fixtures::{object, value};
use crate::{bytes, hex, int, list, long, text, unsupported, Probe};

pub fn custom_tag(attribute: &[u8]) -> Option<Vec<u8>> {
    let tag = value(attribute);
    tag.is_string().then(|| bytes(&tag))
}

fn row(index: MessageIndex) -> [i64; 3] {
    [index.id.peer.to_i64(), index.id.id.into(), index.timestamp.into()]
}

fn fields(message: &Message) -> Value {
    let stored = &message.stored;
    let custom: Vec<_> = stored.custom_tags.iter().map(|tag| hex(tag)).collect();
    let index = stored.index;
    json!([index.id.id, index.timestamp, stored.tags, stored.local_tags, stored.global_tags, custom, stored.thread])
}

fn ids(indices: Vec<MessageIndex>) -> Value {
    indices.iter().map(|index| index.id.id).collect()
}

fn step(tx: &mut Transaction, peer: PeerId, a: &[Value]) -> Option<Value> {
    let mask = |place: usize| long(&a[place]) as u32;
    let id = |place: usize| MessageId { peer, namespace: 0, id: int(&a[place]) };
    match text(&a[0]) {
        name @ ("add" | "edit") => {
            let mut message = StoreMessage::new(id(1), int(&a[2]));
            message.data.tags = mask(3);
            message.data.local_tags = mask(4);
            message.data.global_tags = mask(5);
            message.data.attributes = list(&a[6]).iter().map(object).collect();
            message.data.thread = a[7].as_i64();
            message.data.text = "tag".to_owned();
            if name == "add" {
                tx.add_messages(vec![message]);
            } else {
                tx.update_message(id(8), |_| Some(message));
            }
        }
        "delete" => tx.delete_messages(&[id(1)], |_| {}),
        "fill" => tx.replace_global_tag_hole(mask(1), MessageIndex::HIGHEST, None, Vec::new()),
        "purge" => tx.delete_messages_with_global_tags(),
        name => return Some(read(tx, peer, name, a)),
    }
    None
}

fn read(tx: &Transaction, peer: PeerId, name: &str, a: &[Value]) -> Value {
    let history = &tx.tables().history;
    let range = |low: usize| int(&a[low])..=int(&a[low + 1]);
    let limit = |place: usize| long(&a[place]) as usize;
    let mask = |place: usize| a[place].as_u64().map(|mask| mask as u32);
    let flag = |place: usize| a[place].as_bool().expect("flag");
    match name {
        "get" => {
            let message = tx.tables().message(MessageId { peer, namespace: 0, id: int(&a[1]) });
            message.as_ref().map_or(Value::Null, fields)
        }
        "local" => {
            let ids = history.local_tags.get(long(&a[1]) as u32);
            ids.iter().map(|id| json!([id.peer.to_i64(), id.id])).collect()
        }
        "regular" => ids(history.list(peer, 0, a[2].as_i64(), mask(1)).earlier(Start::EDGE, None, 1000)),
        "id-range" => json!(tx.message_ids_in_range(peer, int(&a[1]), &range(2), long(&a[4]), flag(5))),
        "thread-range" => {
            let list = history.list(peer, 0, a[1].as_i64(), mask(2));
            ids(history.list_in_id_range(&list, &range(3), flag(6), limit(5)))
        }
        "range" => {
            let list = history.list(peer, 0, None, mask(1));
            ids(history.list_in_id_range(&list, &range(2), flag(5), limit(4)))
        }
        "custom" => {
            let list = history.custom_list(peer, 0, a[2].as_i64(), &bytes(&a[1]), None);
            ids(list.earlier(Start::EDGE, None, limit(3)))
        }
        name => unsupported(&format!("tags {name}")),
    }
}

fn page_row(row: &GlobalTagRow) -> Value {
    let kind = match row {
        GlobalTagRow::Message(_) => "message",
        GlobalTagRow::Hole(_) => "hole",
    };
    json!([kind, row.index().id.id, row.index().timestamp])
}

fn page(view: &GlobalTagView) -> Value {
    let edge = |index: Option<MessageIndex>| index.map(|index| [index.id.id, index.timestamp]);
    let rows: Vec<_> = view.rows().iter().map(page_row).collect();
    json!([edge(view.earlier()), rows, edge(view.later())])
}

fn change_page(tx: &mut Transaction, a: &[Value]) {
    let id = |value: &Value| MessageId { peer: PeerId::from_i64(909), namespace: 0, id: int(value) };
    let index =
        |value: &Value| value.as_array().map(|pair| MessageIndex { id: id(&pair[0]), timestamp: int(&pair[1]) });
    match text(&a[0]) {
        "hole" => {
            let old = index(&a[2]).unwrap_or(MessageIndex::HIGHEST);
            tx.replace_global_tag_hole(long(&a[1]) as u32, old, index(&a[3]), Vec::new());
        }
        "add" => {
            let mut message = StoreMessage::new(id(&a[1]), int(&a[2]));
            message.data.global_tags = long(&a[3]) as u32;
            message.data.flags = if a[4] == json!(true) { flags::UNSENT } else { 0 };
            message.data.text = "tag".to_owned();
            tx.add_messages(vec![message]);
        }
        "offset" => tx.move_unsent_messages(id(&a[1]), &Default::default(), int(&a[2])),
        "delete" => tx.delete_messages(&list(&a[1]).iter().map(id).collect::<Vec<_>>(), |_| {}),
        name => unsupported(&format!("tagextra {name}")),
    }
}

impl Probe {
    pub fn tags(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let peer = PeerId::from_i64(long(&op[1]));
        let transact = |tx: &mut Transaction, actions: &[Value]| {
            actions.iter().filter_map(|a| step(tx, peer, list(a))).collect::<Vec<_>>()
        };
        match text(&op[2]) {
            "tx" => self.postbox.transaction(|tx| transact(tx, &op[3..])),
            "global" => {
                let key = GlobalTagKey { tag: long(&op[3]) as u32, position: MessageIndex::HIGHEST, count: 32 };
                let view = self.postbox.read(|tables| GlobalTagView::new(tables, key))?;
                let entry = |entry: &GlobalTagRow| match entry {
                    GlobalTagRow::Message(message) => json!(row(message.stored.index)),
                    GlobalTagRow::Hole(index) => json!(["hole", index.timestamp]),
                };
                Ok(view.rows().iter().map(entry).collect())
            }
            "watchLocal" => {
                let (id, samples) = self.sample(
                    |tables| LocalTagView::new(tables, long(&op[3]) as u32),
                    |view| {
                        let mut rows: Vec<_> =
                            view.messages().values().map(|message| row(message.stored.index)).collect();
                        rows.sort_unstable();
                        json!(rows)
                    },
                )?;
                for actions in &op[4..] {
                    self.postbox.transaction(|tx| transact(tx, list(actions)))?;
                }
                self.postbox.unwatch(id);
                Ok(samples.take())
            }
            name => unsupported(&format!("tags {name}")),
        }
    }

    pub fn tag_pages(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if text(&op[1]) != "view" {
            unsupported("tagextra of another process");
        }
        let write = |probe: &mut Self, actions: &Value| {
            probe.postbox.transaction(|tx| list(actions).iter().for_each(|a| change_page(tx, list(a))))
        };
        write(self, &op[5])?;
        let position = op[4].as_array().map_or(MessageIndex::HIGHEST, |pair| MessageIndex {
            id: MessageId { peer: PeerId::from_i64(909), namespace: 0, id: int(&pair[0]) },
            timestamp: int(&pair[1]),
        });
        let key = GlobalTagKey { tag: long(&op[2]) as u32, position, count: long(&op[3]) as usize };
        let (id, samples) = self.sample(|tables| GlobalTagView::new(tables, key), page)?;
        let mut output = vec![Value::Array(samples.take())];
        for actions in &op[6..] {
            write(self, actions)?;
            output.push(Value::Array(samples.take()));
        }
        self.postbox.unwatch(id);
        Ok(output)
    }
}
