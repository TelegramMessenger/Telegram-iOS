use postbox_core::global_tag_view::{GlobalTagKey, GlobalTagRow, GlobalTagView};
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::{flags, StoreMessage};
use postbox_core::message_views::TagPresenceView;
use postbox_core::postbox::{Error, Transaction, ViewId};
use postbox_core::tag_summaries::{InvalidatedSummary, TagSummaryKey};
use postbox_core::tag_views::{InvalidTagSummaries, InvalidTagSummariesView, TagSummaryView};
use postbox_core::unread_views::InvalidSummariesView;
use serde_json::{json, Value};

use crate::{bytes, hex, int, list, long, text, unsupported, Probe, Samples};

const PEER: i64 = 901;
const TAG: u32 = 8;

fn id(value: i32) -> MessageId {
    MessageId { peer: PeerId::from_i64(PEER), namespace: 0, id: value }
}

fn ids<T: FromIterator<MessageId>>(value: &Value) -> T {
    list(value).iter().map(|value| id(int(value))).collect()
}

fn index(value: &Value) -> Option<MessageIndex> {
    value.as_array().map(|pair| MessageIndex { id: id(int(&pair[0])), timestamp: int(&pair[1]) })
}

fn page(view: &GlobalTagView) -> Value {
    let row = |row: &GlobalTagRow| match row {
        GlobalTagRow::Message(message) => [message.stored.index.id.id, message.stored.index.timestamp],
        GlobalTagRow::Hole(index) => [-1, index.timestamp],
    };
    let id = |index: Option<MessageIndex>| index.map(|index| index.id.id);
    json!([id(view.earlier()), view.rows().iter().map(row).collect::<Vec<_>>(), id(view.later())])
}

pub fn invalid_fields(view: &InvalidTagSummariesView) -> Vec<(TagSummaryKey, i32)> {
    let mut entries = view.entries().to_vec();
    let nil_last = |entry: &InvalidatedSummary| {
        let TagSummaryKey { peer, thread, custom_tag, .. } = entry.key.clone();
        (peer, thread.is_none(), thread, custom_tag.is_none(), custom_tag)
    };
    entries.sort_by_key(nil_last);
    entries.into_iter().map(|InvalidatedSummary { key, version }| (key, version)).collect()
}

fn invalid(view: &InvalidTagSummariesView) -> Value {
    let row = |(key, version): (TagSummaryKey, i32)| {
        json!([key.peer.to_i64(), key.thread, key.custom_tag.as_deref().map(hex), version])
    };
    invalid_fields(view).into_iter().map(row).collect()
}

fn step(tx: &mut Transaction, a: &[Value]) {
    let key = || TagSummaryKey {
        peer: PeerId::from_i64(long(&a[1])),
        namespace: 0,
        thread: a[2].as_i64(),
        tag: long(&a[3]) as u32,
        custom_tag: a[4].as_str().map(|_| bytes(&a[4])),
    };
    match text(&a[0]) {
        "mark" => tx.mark_group_summary(int(&a[1]), int(&a[2]), true),
        "confirm" => tx.mark_group_summary(int(&a[1]), int(&a[2]), false),
        "invalidate" => tx.invalidate_tag_summary(&key()),
        "resolve" => tx.confirm_tag_summary(&InvalidatedSummary { key: key(), version: int(&a[5]) }),
        "clear" => tx.confirm_custom_tag_summaries(&key()),
        "hole" => {
            tx.replace_global_tag_hole(1, index(&a[1]).unwrap_or(MessageIndex::HIGHEST), index(&a[2]), Vec::new())
        }
        "delete" => tx.delete_messages(&ids::<Vec<_>>(&a[1]), |_| {}),
        "offset" => tx.move_unsent_messages(id(int(&a[1])), &ids(&a[2]), int(&a[3])),
        name @ ("add" | "pending" | "edit") => {
            let id = id(int(&a[1]));
            let mut message = StoreMessage::new(id, int(&a[2]));
            message.data.flags = if name == "pending" { flags::UNSENT } else { 0 };
            message.data.tags = long(&a[3]) as u32;
            message.data.global_tags = long(&a[4]) as u32;
            message.data.text = "global".to_owned();
            if name == "edit" {
                tx.update_message(id, |_| Some(message));
            } else {
                tx.add_messages(vec![message]);
            }
        }
        name => unsupported(&format!("global {name}")),
    }
}

impl Probe {
    fn sample_global(&mut self, selector: &[Value]) -> Result<(ViewId, Samples), Error> {
        let peer = PeerId::from_i64(PEER);
        match text(&selector[0]) {
            "page" => {
                let position = index(&selector[2]).unwrap_or(MessageIndex::HIGHEST);
                let key = GlobalTagKey { tag: 1, position, count: long(&selector[1]) as usize };
                self.sample(|tables| GlobalTagView::new(tables, key), page)
            }
            "groups" => self.sample(InvalidSummariesView::new, |view| json!(view.summaries())),
            "empty" => self.sample(|tables| TagPresenceView::new(tables, peer, TAG), |view| json!(view.is_empty())),
            "count" => {
                let key = TagSummaryKey { peer, namespace: 0, tag: TAG, thread: None, custom_tag: None };
                self.sample(|tables| TagSummaryView::new(tables, key), |view| json!(view.count()))
            }
            "invalid" => {
                let peer = selector[1].as_i64().map(|peer| (PeerId::from_i64(peer), selector[2].as_i64()));
                let source = InvalidTagSummaries { tag: TAG, namespace: 0, peer };
                self.sample(|tables| InvalidTagSummariesView::new(tables, source), invalid)
            }
            name => unsupported(&format!("global {name}")),
        }
    }

    pub fn global(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let (id, samples) = self.sample_global(list(&op[1]))?;
        for actions in &op[2..] {
            self.postbox.transaction(|tx| list(actions).iter().for_each(|a| step(tx, list(a))))?;
        }
        self.postbox.unwatch(id);
        Ok(samples.take())
    }
}
