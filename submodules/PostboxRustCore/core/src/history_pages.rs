use std::collections::BTreeMap;

use crate::history::HistoryTables;
use crate::host::Object;
use crate::ids::{MediaId, MessageId, MessageIndex, PeerId};
use crate::key::KeyBytes;
use crate::message::{message_record, StoredMessage};
use crate::message_lists::{read_index, MessageList, Start};

#[derive(Debug, Clone, Copy)]
pub struct Scan {
    pub from_newest: bool,
    pub batch: usize,
    pub limit: usize,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct MediaPage {
    pub media: BTreeMap<MediaId, (Object, Vec<MessageId>)>,
    pub last: Option<MessageIndex>,
}

impl HistoryTables {
    pub fn between(&self, list: &MessageList, from: Start, to: Start, limit: usize) -> Vec<StoredMessage> {
        list.between(from, to, limit).into_iter().filter_map(|index| self.get(index)).collect()
    }

    pub fn scan(&self, list: &MessageList, scan: Scan, mut visit: impl FnMut(&StoredMessage) -> bool) {
        let (mut start, mut left) = (Start::EDGE, scan.limit);
        while left > 0 {
            let indices =
                if scan.from_newest { list.earlier(start, None, scan.batch) } else { list.later(start, scan.batch) };
            let Some(last) = indices.last() else { return };
            start = Start::after(*last);
            left = left.saturating_sub(indices.len());
            for message in indices.into_iter().filter_map(|index| self.get(index)) {
                if !visit(&message) {
                    break;
                }
            }
        }
    }

    pub fn latest_in_time(&self, list: &MessageList, (after, before): (i32, i32)) -> Option<StoredMessage> {
        let id = MessageId { peer: list.peer(), namespace: list.namespace(), id: 1 };
        let index = |timestamp| MessageIndex { id, timestamp };
        let found = list.earlier(Start::at(index(before)), Some(index(after)), 1);
        found.first().and_then(|index| self.get(*index))
    }

    pub fn random_message(
        &self,
        list: &MessageList,
        ignored: &[MessageId],
        random: impl FnOnce(usize) -> usize,
    ) -> Option<MessageIndex> {
        let mut indices = list.all();
        indices.retain(|index| self.exists(*index));
        let mut found: Vec<_> = indices.iter().copied().filter(|index| !ignored.contains(&index.id)).collect();
        if found.is_empty() {
            indices.retain(|index| ignored.last() != Some(&index.id));
            found = indices;
        }
        if found.is_empty() {
            return None;
        }
        found.get(random(found.len())).copied()
    }

    pub fn media_page(&self, after: Option<MessageIndex>, before: Option<MessageIndex>, limit: usize) -> MediaPage {
        let start = self.key(after.unwrap_or(MessageIndex::LOWEST));
        let end = self.key(before.unwrap_or(MessageIndex::HIGHEST));
        let mut rows = Vec::new();
        self.value_box.range(self.spec, &start, &end, limit as i64, |key, value| {
            rows.push((key.to_vec(), value.to_vec()));
            true
        });
        let mut page = MediaPage::default();
        for (key, value) in rows {
            let peer = PeerId::from_i64(key.i64_at(0));
            let index = read_index(peer, &key);
            page.last = Some(index);
            if before.is_some_and(|before| before.id.peer != peer) {
                continue;
            }
            let Some(message) = message_record::decode(index, &value) else { continue };
            for media in self.message_media(&message) {
                let Some(id) = self.media_id(&media) else { continue };
                let (found, messages) = page.media.entry(id).or_default();
                *found = media;
                if messages.last() != Some(&index.id) {
                    messages.push(index.id);
                }
            }
        }
        page
    }
}
