use postbox_core::collections::CollectionId;
use postbox_core::global_tag_view::GlobalTagKey;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::item_cache::CacheEntryId;
use postbox_core::key::Key;
use postbox_core::message::flags;
use postbox_core::postbox::{Error, Postbox, Transaction};
use postbox_core::read_states::{PeerReadStates, ReadState};
use postbox_core::tag_summaries::TagSummaryKey;
use postbox_core::tag_views::InvalidTagSummaries;
use postbox_core::view::{CombinedPart, CombinedView, ViewKey};
use serde_json::{json, Value};

use crate::fixtures::text_message;
use crate::global::invalid_fields;
use crate::lists::{part_result, single_item};
use crate::objects::LIST_VALUE;
use crate::tags::page_row;
use crate::{bytes, hex, int, key, list, long, sample, text, unsupported, Probe, Sampled};

const PEER: PeerId = PeerId { namespace: 0, id: 917 };
const TAG: u32 = 8;
const INVALID_TAG: u32 = 2;
const ORDERED_LIST: i32 = 33;

fn summary_key(tag: u32, custom_tag: Option<Vec<u8>>) -> TagSummaryKey {
    TagSummaryKey { peer: PEER, namespace: 0, tag, thread: None, custom_tag }
}

fn tag_part(part: &CombinedPart) -> Value {
    match part {
        CombinedPart::LocalTag(view) => {
            view.messages().values().map(|message| json!([message.stored.index.id.id, message.stored.text])).collect()
        }
        CombinedPart::TagPresence(view) => json!(view.is_empty()),
        CombinedPart::InvalidTagSummaries(view) => invalid_fields(view)
            .into_iter()
            .map(|(key, version)| json!([key.thread, key.custom_tag.as_deref().map(hex), version]))
            .collect(),
        CombinedPart::TagSummary(view) => json!(view.count()),
        CombinedPart::GlobalTag(view) => view.rows().iter().map(page_row).collect(),
        _ => unreachable!("only requested parts"),
    }
}

fn combined(
    postbox: &mut Postbox,
    keys: &[ViewKey],
    part: impl Fn(&CombinedPart, &ViewKey) -> Value + 'static,
) -> Result<Sampled, Error> {
    let known = keys.to_vec();
    let snapshot =
        move |view: &CombinedView| view.parts().iter().zip(&known).map(|(one, key)| part(one, key)).collect();
    sample(postbox, |tables| CombinedView::new(tables, keys), snapshot)
}

fn once(
    postbox: &mut Postbox,
    keys: &[ViewKey],
    part: impl Fn(&CombinedPart, &ViewKey) -> Value + 'static,
) -> Result<Value, Error> {
    let (id, samples) = combined(postbox, keys, part)?;
    postbox.unwatch(id);
    Ok(samples.take().remove(0))
}

pub fn external_commits(postbox: &mut Postbox) -> Result<i64, Error> {
    postbox.transaction(|tx| tx.external_commits())
}

impl Probe {
    fn audit_local_tags(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let id = MessageId { peer: PEER, namespace: 0, id: int(&op[2]) };
        let invalid = |peer| InvalidTagSummaries { tag: INVALID_TAG, namespace: 0, peer };
        let keys = [
            ViewKey::LocalTag(1),
            ViewKey::TagPresence((PEER, TAG)),
            ViewKey::InvalidTagSummaries(invalid(Some((PEER, None)))),
        ];
        let part = |part: &CombinedPart, _: &ViewKey| tag_part(part);
        let mut message = text_message(id, id.id, text(&op[4]));
        message.data.flags = flags::INCOMING;
        message.data.tags = TAG;
        message.data.local_tags = 1;
        let postbox = &mut self.postbox;
        postbox.transaction(|tx| tx.add_messages(vec![message]))?;
        let (watch, samples) = combined(postbox, &keys, part)?;
        let mut reads = vec![samples.take().into()];
        let states = PeerReadStates::from([(0, ReadState::ids(id.id, id.id, id.id, 0, false))]);
        postbox.transaction(|tx| tx.reset_read_states(&[(PEER, states)].into()))?;
        reads.push(samples.take().into());
        postbox.transaction(|tx| tx.invalidate_tag_summary(&summary_key(INVALID_TAG, Some(bytes(&op[3])))))?;
        reads.push(samples.take().into());
        reads.push(once(postbox, &keys, part)?);
        reads.push(once(postbox, &[ViewKey::InvalidTagSummaries(invalid(None))], part)?[0].take());
        postbox.transaction(|tx| tx.confirm_custom_tag_summaries(&summary_key(INVALID_TAG, None)))?;
        reads.push(samples.take().into());
        postbox.unwatch(watch);
        Ok(reads)
    }

    fn audit_external_tags(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let index = |row: &Value| MessageIndex {
            id: MessageId { peer: PEER, namespace: 0, id: int(&row[0]) },
            timestamp: int(&row[1]),
        };
        let (first, second) = (index(&op[2]), index(&op[3]));
        let keys = [
            ViewKey::GlobalTag(GlobalTagKey { tag: 1, position: MessageIndex::HIGHEST, count: 4 }),
            ViewKey::TagSummary(summary_key(TAG, None)),
        ];
        let part = |part: &CombinedPart, _: &ViewKey| tag_part(part);
        let move_hole = |tx: &mut Transaction, from, to| tx.replace_global_tag_hole(1, from, Some(to), Vec::new());
        let set_count =
            |tx: &mut Transaction, count, top| tx.replace_tag_summary(&summary_key(TAG, None), int(count), top);
        let mut reader = self.open_client("tagaudit-external")?;
        let mut writer = self.open_client("tagaudit-external")?;
        reader.transaction(|tx| {
            move_hole(tx, MessageIndex::HIGHEST, first);
            set_count(tx, &op[4], first.id.id);
        })?;
        let (_, samples) = combined(&mut reader, &keys, part)?;
        let before = external_commits(&mut reader)?;
        let initial = samples.take();
        writer.transaction(|tx| {
            move_hole(tx, first, second);
            set_count(tx, &op[5], second.id.id);
        })?;
        let after = external_commits(&mut reader)?;
        let external = samples.take();
        let fresh = once(&mut reader, &keys, part)?;
        reader.transaction(|tx| move_hole(tx, second, first))?;
        let restored = samples.take();
        let last = once(&mut reader, &keys, part)?;
        Ok(vec![initial.into(), json!([before, after]), external.into(), fresh, restored.into(), last])
    }

    pub fn tagaudit(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "local" => self.audit_local_tags(op),
            "external" => self.audit_external_tags(op),
            "keys" => {
                let key = |row: &Value| TagSummaryKey {
                    thread: row[0].as_i64(),
                    ..summary_key(INVALID_TAG, row[1].as_str().map(|_| bytes(&row[1])))
                };
                let compare = |pair: &Value| {
                    let (first, second) = (key(&pair[0]), key(&pair[1]));
                    json!([first < second, second < first, first == second])
                };
                Ok(list(&op[2]).iter().map(compare).collect())
            }
            name => unsupported(&format!("tagaudit {name}")),
        }
    }

    pub fn listgaps(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if text(&op[1]) != "external" {
            unsupported(&format!("listgaps {}", op[1]));
        }
        let collection = CollectionId { namespace: int(&op[2][0]), id: long(&op[2][1]) };
        let cache = CacheEntryId { collection: 12, key: key(&op[3]) };
        let keys = [
            ViewKey::CachedItem(cache.clone()),
            ViewKey::OrderedList(ORDERED_LIST),
            ViewKey::CollectionInfo(collection),
            ViewKey::CollectionInfos(vec![collection.namespace]),
            ViewKey::CollectionIds(vec![collection.namespace]),
        ];
        let part = |part: &CombinedPart, key: &ViewKey| match part_result(part, key) {
            Value::Array(rows) if matches!(part, CombinedPart::OrderedList(_)) => {
                rows.into_iter().map(|row| row[0].clone()).collect()
            }
            Value::Array(mut namespaces) if matches!(part, CombinedPart::CollectionInfos(_)) => {
                let row = |row: &Value| json!([row[0], row[2], list(&row[3])[..3]]);
                list(&namespaces.remove(0)).iter().map(row).collect()
            }
            Value::Array(mut namespaces) if matches!(part, CombinedPart::CollectionIds(_)) => namespaces.remove(0),
            value => value,
        };
        let write = |postbox: &mut Postbox, row: &Value| {
            let entry = postbox_core::ordered_list::OrderedEntry { id: bytes(&row[1]), contents: bytes(&row[0]) };
            let item = single_item(long(&row[3]), text(&row[2]));
            postbox.transaction(|tx| {
                tx.put_cache_entry(cache.clone(), &entry.contents);
                tx.replace_ordered_list(ORDERED_LIST, vec![entry]);
                tx.replace_collections(collection.namespace, &[(collection, LIST_VALUE.object(&row[2]), vec![item])]);
            })
        };
        let mut reader = self.open_client("listgaps-external")?;
        let mut writer = self.open_client("listgaps-external")?;
        write(&mut reader, &op[4])?;
        let (_, samples) = combined(&mut reader, &keys, part)?;
        let before = external_commits(&mut reader)?;
        let initial = samples.take();
        reader.transaction(|tx| tx.set_preferences_entry(Key::from(b"unrelated".to_vec()), Some(vec![0])))?;
        write(&mut writer, &op[5])?;
        let after = external_commits(&mut reader)?;
        let external = samples.take();
        Ok(vec![initial.into(), json!([before, after]), external.into(), once(&mut reader, &keys, part)?])
    }
}
