use postbox_core::global_tag_view::{GlobalTagKey, GlobalTagView};
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::StoreMessage;
use postbox_core::message_lists::{MessageList, Start};
use postbox_core::message_tags::GlobalTagEntry;
use postbox_core::postbox::{Error, Transaction};
use postbox_core::seed::Seed;
use postbox_core::tag_summaries::{InvalidatedSummary, TagSummaryKey};
use serde_json::{json, Value};

use crate::fixtures::text_message;
use crate::objects::TAG;
use crate::{bytes, hex, int, list, long, open_own, text, unsupported, Fixtures, Probe};

const FIRST_PEER: i64 = 17;
const FIRST_TAG: u32 = 2;

fn index(value: &Value) -> MessageIndex {
    let id = MessageId { peer: PeerId::from_i64(long(&value[0])), namespace: int(&value[1]), id: int(&value[2]) };
    MessageIndex { id, timestamp: int(&value[3]) }
}

fn fields(index: MessageIndex) -> [i64; 4] {
    [index.id.peer.to_i64(), index.id.namespace.into(), index.id.id.into(), index.timestamp.into()]
}

fn rows(indices: Vec<MessageIndex>) -> Value {
    indices.into_iter().map(fields).collect()
}

fn index_in(scope: &TagSummaryKey, value: &Value) -> Option<MessageIndex> {
    let id = |id| MessageId { peer: scope.peer, namespace: scope.namespace, id };
    value.as_array().map(|pair| MessageIndex { id: id(int(&pair[0])), timestamp: int(&pair[1]) })
}

fn scope(value: &Value) -> TagSummaryKey {
    TagSummaryKey {
        peer: PeerId::from_i64(long(&value[0])),
        namespace: int(&value[1]),
        thread: value[2].as_i64(),
        tag: long(&value[3]) as u32,
        custom_tag: value[4].as_str().map(|_| bytes(&value[4])),
    }
}

fn listed(tx: &Transaction, scope: &TagSummaryKey) -> MessageList {
    let (history, tag) = (&tx.tables().history, Some(scope.tag));
    match &scope.custom_tag {
        Some(custom) => {
            history.custom_list(scope.peer, scope.namespace, scope.thread, custom, tag.filter(|tag| *tag != 0))
        }
        None => history.list(scope.peer, scope.namespace, scope.thread, tag),
    }
}

pub fn location(list: &MessageList, index: Option<MessageIndex>) -> Value {
    json!(index.filter(|index| list.contains(*index)).map(|index| {
        let (earlier, later) = (list.count(None, Some(index)), list.count(Some(index), None));
        [earlier - 1, earlier + later - 1]
    }))
}

fn message(row: &Value) -> StoreMessage {
    let MessageIndex { id, timestamp } = index(&row[0]);
    let mut message = text_message(id, timestamp, "tag fixture");
    message.data.thread = row[1].as_i64();
    message.data.tags = long(&row[2]) as u32;
    message.data.global_tags = long(&row[3]) as u32;
    message.data.local_tags = long(&row[4]) as u32;
    message.data.attributes = list(&row[5]).iter().map(|tag| TAG.object(tag)).collect();
    message
}

fn entry(entry: GlobalTagEntry) -> Value {
    let kind = match entry {
        GlobalTagEntry::Message(_) => "message",
        GlobalTagEntry::Hole(_) => "hole",
    };
    json!([kind, fields(entry.index())])
}

fn global(tx: &Transaction, a: &[Value]) -> Value {
    let table = &tx.tables().history.global_tags;
    let (tag, index) = (long(&a[1]) as u32, a[2].as_array().map(|_| index(&a[2])));
    let position = || index.expect("a position");
    let count = || int(&a[3]) as usize;
    let entries = |entries: Vec<GlobalTagEntry>| entries.into_iter().map(entry).collect();
    match text(&a[0]) {
        "global-get" => json!(table.get(tag, position()).map(entry)),
        "global-earlier" => entries(table.earlier(tag, index, count())),
        "global-later" => entries(table.later(tag, index, count())),
        "global-window" => {
            let around = table.around(tag, position(), count());
            json!([entries(around.entries), around.lower.map(entry), around.upper.map(entry)])
        }
        "global-resolved" => {
            let view = GlobalTagView::new(tx.tables(), GlobalTagKey { tag, position: position(), count: count() });
            view.rows().iter().map(|row| fields(row.index())).collect()
        }
        name => unsupported(&format!("taggaps {name}")),
    }
}

fn invalid(entry: InvalidatedSummary) -> Value {
    let TagSummaryKey { peer, namespace, tag, thread, custom_tag } = entry.key;
    json!([peer.to_i64(), namespace, thread, tag, custom_tag.as_deref().map(hex), entry.version])
}

fn read(tx: &Transaction, a: &[Value]) -> Value {
    let scope = scope(&a[1]);
    let list = listed(tx, &scope);
    let position = |place: usize| index_in(&scope, &a[place]);
    match text(&a[0]) {
        "location" => location(&list, position(2)),
        "sides" => {
            let start = Start { index: position(2), is_inclusive: a[3] == true };
            let limit = int(&a[5]) as usize;
            json!([rows(list.earlier(start, position(4), limit)), rows(list.later(start, limit))])
        }
        "range" => {
            let ids = int(&a[2])..=int(&a[3]);
            rows(list.in_id_range(&ids, position(4), position(5), a[6] == true, int(&a[7]) as usize))
        }
        "count" => json!(list.count(position(2), position(3))),
        "all" => rows(list.earlier(Start::EDGE, None, 0)),
        "get-invalidation" => json!(tx.tables().history.summaries.invalidated(&scope).map(invalid)),
        "get-including-custom" => {
            tx.tables().history.summaries.invalidated_with_custom_tags(&scope).into_iter().map(invalid).collect()
        }
        name => unsupported(&format!("taggaps {name}")),
    }
}

impl Probe {
    pub fn random_message(
        &mut self,
        indices: &[MessageIndex],
        (peer, namespace): (PeerId, i32),
        ignored: &Value,
        allowed: &Value,
    ) -> Result<Option<MessageIndex>, Error> {
        self.own_databases += 1;
        let name = format!("random-{}", self.own_databases);
        let mut postbox = open_own(&self.directory, &name, Fixtures::default(), Seed::default())?;
        let id = |id: &Value| MessageId { peer, namespace, id: int(id) };
        let [ignored, allowed] = [ignored, allowed].map(|ids| list(ids).iter().map(id).collect::<Vec<_>>());
        postbox.transaction(|tx| {
            let messages = indices.iter().filter(|index| allowed.contains(&index.id));
            tx.add_messages(messages.map(|index| text_message(index.id, index.timestamp, "allowed")).collect());
            let history = &tx.tables().history;
            let list = history.list(peer, namespace, None, Some(FIRST_TAG));
            indices.iter().for_each(|index| list.add(*index));
            history.random_message(&list, &ignored, |_| 0)
        })
    }

    pub fn tag_gaps(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let mut reads = Vec::new();
        for a in op[1..].iter().map(list) {
            if a[0] == "eligible" {
                let scope = scope(&a[1]);
                let indices = self.postbox.transaction(|tx| listed(tx, &scope).all())?;
                let found = self.random_message(&indices, (scope.peer, scope.namespace), &a[2], &a[3])?;
                reads.push(json!(found.map(fields)));
            } else {
                reads.extend(self.postbox.transaction(|tx| perform(tx, a))?);
            }
        }
        Ok(reads)
    }
}

fn perform(tx: &mut Transaction, a: &[Value]) -> Option<Value> {
    match text(&a[0]) {
        "put" => {
            tx.add_messages(list(&a[1]).iter().map(message).collect());
        }
        "delete" => {
            tx.delete_messages(&list(&a[1]).iter().map(|value| index(value).id).collect::<Vec<_>>(), |_| {});
        }
        "invalidate" => tx.invalidate_tag_summary(&scope(&a[1])),
        "global-replace-hole" => {
            let [old, new] = [&a[2], &a[3]].map(|value| value.as_array().map(|_| index(value)));
            tx.replace_global_tag_hole(long(&a[1]) as u32, old.unwrap_or(MessageIndex::HIGHEST), new, Vec::new());
        }
        "diagnostic-indices" => {
            return Some(rows(tx.tables().history.list(PeerId::from_i64(FIRST_PEER), 0, None, Some(FIRST_TAG)).all()));
        }
        "local" => {
            let ids = tx.tables().history.local_tags.get(long(&a[1]) as u32);
            return Some(ids.iter().map(|id| json!([id.peer.to_i64(), id.namespace, id.id])).collect());
        }
        "tag-id" => {
            let (holes, tag) = (&tx.tables().history.holes, bytes(&a[1]));
            return Some(json!((1..)
                .map_while(|id| Some((id, holes.custom_tag(id)?)))
                .find_map(|(id, known)| { (known == tag).then_some(id) })));
        }
        "compare-invalidations" => {
            let (first, second) = (scope(&a[1]), scope(&a[2]));
            return Some(json!([first < second, second < first]));
        }
        "sort-invalidations" => {
            let mut keys: Vec<_> = list(&a[1]).iter().map(scope).collect();
            keys.sort();
            return Some(keys.into_iter().map(|key| invalid(InvalidatedSummary { key, version: 0 })).collect());
        }
        name if name.starts_with("global-") => return Some(global(tx, a)),
        _ => return Some(read(tx, a)),
    }
    None
}
