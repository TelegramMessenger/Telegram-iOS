use postbox_core::global_tag_view::{GlobalTagKey, GlobalTagRow, GlobalTagView};
use postbox_core::history_input::{HistoryLocation, Namespaces};
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistoryView};
use postbox_core::holes::HoleSpace;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::{flags, StoreMessage};
use postbox_core::message_lists::Start;
use postbox_core::message_views::LocalTagView;
use postbox_core::postbox::{Changes, Error, Postbox, Tables, Transaction};
use postbox_core::rendered_message::Message;
use postbox_core::tag_summaries::TagSummaryKey;
use postbox_core::tag_views::{CustomTagCountsView, TagSummaryView};
use postbox_core::view::View;
use serde_json::{json, Value};

use crate::audits::external_commits;
use crate::fixtures::{object, value};
use crate::{bytes, hex, int, list, long, sample, text, unsupported, Probe};

pub fn custom_tag(attribute: &[u8]) -> Option<Vec<u8>> {
    let tag = value(attribute);
    tag.is_string().then(|| bytes(&tag))
}

const SUMMARY_PEER: i64 = 713;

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

fn summary(tx: &Transaction, key: &TagSummaryKey) -> Value {
    let summary = tx.tables().history.summaries.get(key);
    summary.map_or(Value::Null, |summary| json!([summary.version, summary.count, summary.max_id]))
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
        name @ ("legacy-custom" | "repair-custom" | "inspect-custom") => {
            let (index, tag, thread) = (MessageIndex { id: id(1), timestamp: int(&a[2]) }, bytes(&a[3]), a[4].as_i64());
            if name == "legacy-custom" {
                tx.tables().history.custom_list(peer, 0, thread, &tag, None).add(index);
            } else if name == "repair-custom" {
                tx.index_custom_tag(peer, thread, &tag);
            }
            let history = &tx.tables().history;
            let is_listed = |regular| history.custom_list(peer, 0, thread, &tag, Some(regular)).contains(index);
            let is_reindexed = tx.custom_tag_is_reindexed(peer, thread, &tag);
            return Some(json!([is_reindexed, is_listed(1), is_listed(2), is_listed(4)]));
        }
        "delete" => tx.delete_messages(&[id(1)], |_| {}),
        "fill" => tx.replace_global_tag_hole(mask(1), MessageIndex::HIGHEST, None, Vec::new()),
        "purge" => tx.delete_messages_with_global_tags(),
        "replace" => {
            let key = TagSummaryKey { peer, namespace: 0, tag: mask(1), thread: None, custom_tag: None };
            tx.replace_tag_summary(&key, int(&a[2]), int(&a[3]));
        }
        "summary" => {
            let custom_tag = a[2].as_str().map(|_| bytes(&a[2]));
            let key = TagSummaryKey { peer, namespace: 0, tag: mask(1), thread: a[3].as_i64(), custom_tag };
            return Some(summary(tx, &key));
        }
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

fn counts(view: &CustomTagCountsView) -> Value {
    Value::Object(view.counts().iter().map(|(tag, count)| (hex(tag), json!(count))).collect())
}

pub fn page_row(row: &GlobalTagRow) -> Value {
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
            "counts" => {
                let view = |tables: &_| CustomTagCountsView::new(tables, peer, op[3].as_i64(), 0);
                Ok(vec![counts(&self.postbox.read(view)?)])
            }
            "history" => {
                let location = HistoryLocation::Chat { peer, thread: op[5].as_i64() };
                let tag = op[3].as_u64().map(|mask| mask as u32);
                let request = HistoryRequest {
                    space: match op[4].as_str() {
                        Some(_) => HoleSpace::Custom(bytes(&op[4]), tag),
                        None => HoleSpace::tag(tag),
                    },
                    namespaces: Namespaces::Only([0].into()),
                    clips_holes: false,
                    ..HistoryRequest::new(location, HistoryAnchor::Latest, 32)
                };
                let snapshot = self.postbox.read(|tables| HistoryView::new(tables, request).snapshot())?;
                Ok(snapshot.entries.iter().map(|entry| json!(entry.index().id.id)).collect())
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
        let write = |postbox: &mut Postbox, actions: &Value| {
            postbox.transaction(|tx| list(actions).iter().for_each(|a| change_page(tx, list(a))))
        };
        let position = op[4].as_array().map_or(MessageIndex::HIGHEST, |pair| MessageIndex {
            id: MessageId { peer: PeerId::from_i64(909), namespace: 0, id: int(&pair[0]) },
            timestamp: int(&pair[1]),
        });
        let key = GlobalTagKey { tag: long(&op[2]) as u32, position, count: long(&op[3]) as usize };
        if text(&op[1]) == "external" {
            let mut reader = self.open_client("tagextra-external")?;
            write(&mut reader, &op[5])?;
            let (_, samples) = sample(&mut reader, |tables| GlobalTagView::new(tables, key), page)?;
            let before = external_commits(&mut reader)?;
            let initial = samples.take();
            write(&mut self.open_client("tagextra-external")?, &op[6])?;
            let is_noticed = external_commits(&mut reader)? > before;
            let fresh = reader.read(|tables| page(&GlobalTagView::new(tables, key)))?;
            return Ok(vec![initial.into(), samples.take().into(), json!(is_noticed), fresh]);
        }
        write(&mut self.postbox, &op[5])?;
        let (id, samples) = self.sample(|tables| GlobalTagView::new(tables, key), page)?;
        let mut output = vec![Value::Array(samples.take())];
        for actions in &op[6..] {
            write(&mut self.postbox, actions)?;
            output.push(Value::Array(samples.take()));
        }
        self.postbox.unwatch(id);
        Ok(output)
    }

    pub fn tag_counts(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if text(&op[1]) != "summaries" {
            unsupported("taglast reverse");
        }
        let peer = PeerId::from_i64(SUMMARY_PEER);
        let single = TagSummaryKey { peer, namespace: 0, tag: 0, thread: None, custom_tag: Some(vec![0xaa]) };
        let (id, samples) = self.sample(
            |tables| {
                let counts = |thread| CustomTagCountsView::new(tables, peer, thread, 0);
                TagCounts { chat: counts(None), thread: counts(Some(7)), single: TagSummaryView::new(tables, single) }
            },
            |view| json!([counts(&view.chat), counts(&view.thread), view.single.count()]),
        )?;
        let mut output = vec![Value::from(samples.take())];
        for actions in list(&op[2]) {
            let reads: Vec<_> =
                self.postbox.transaction(|tx| list(actions).iter().filter_map(|a| count_step(tx, a)).collect())?;
            output.push(json!([reads, samples.take()]));
        }
        self.postbox.unwatch(id);
        Ok(output)
    }
}

struct TagCounts {
    chat: CustomTagCountsView,
    thread: CustomTagCountsView,
    single: TagSummaryView,
}

impl View for TagCounts {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        self.chat.replay(tables, changes) | self.thread.replay(tables, changes) | self.single.replay(changes)
    }
}

fn count_step(tx: &mut Transaction, a: &Value) -> Option<Value> {
    let key = TagSummaryKey {
        peer: PeerId::from_i64(long(&a[1])),
        namespace: int(&a[2]),
        thread: a[3].as_i64(),
        tag: long(&a[4]) as u32,
        custom_tag: a[5].as_str().map(|_| bytes(&a[5])),
    };
    match text(&a[0]) {
        "set" => {
            tx.replace_tag_summary(&key, int(&a[6]), int(&a[7]));
            None
        }
        "custom" => {
            let mut tags: Vec<_> = tx.tables().history.summaries.custom_tags(&key).iter().map(|tag| hex(tag)).collect();
            tags.sort();
            Some(json!(tags))
        }
        "summary" => Some(summary(tx, &key)),
        name => unsupported(&format!("tag counts {name}")),
    }
}
