use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use postbox_codec::coding::{Reader, Writer};
use postbox_codec::type_hash;

use crate::buffer::encode_object;
use crate::chat_list::GroupId;
use crate::history_metadata::HistoryMetadata;
use crate::key::{Key, KeyBytes};
use crate::postbox::Transaction;
use crate::value_box::{TableSpec, ValueBox};

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct UnreadCount {
    pub messages: i32,
    pub chats: i32,
}

impl UnreadCount {
    pub(crate) fn add(&mut self, messages: i32, chats: i32) {
        self.messages = self.messages.wrapping_add(messages).max(0);
        self.chats = self.chats.wrapping_add(chats).max(0);
    }

    fn write(self, writer: &mut Writer) {
        writer.i32("m", self.messages);
        writer.i32("c", self.chats);
    }

    fn read(mut reader: Reader) -> Self {
        Self { messages: reader.i32("m").unwrap_or(0), chats: reader.i32("c").unwrap_or(0) }
    }
}

pub type UnreadCounts = BTreeMap<i32, UnreadCount>;

pub fn unread_sum(counts: &UnreadCounts, includes: impl Fn(i32) -> bool) -> UnreadCount {
    counts.iter().filter(|(key, _)| includes(**key)).fold(UnreadCount::default(), |sum, (_, count)| UnreadCount {
        messages: sum.messages.wrapping_add(count.messages),
        chats: sum.chats.wrapping_add(count.chats),
    })
}

fn write_counts(
    writer: &mut Writer,
    key: &str,
    types: [&str; 2],
    counts: &UnreadCounts,
    write: impl Fn(&mut Writer, UnreadCount),
) {
    let [key_hash, value_hash] = types.map(type_hash);
    writer.dictionary(key, |entries| {
        for (key, count) in counts {
            entries.push(key_hash, value_hash, |writer, is_key| {
                if is_key {
                    writer.i32("k", *key);
                } else {
                    write(writer, *count);
                }
            });
        }
    });
}

fn read_counts(reader: &mut Reader, key: &str, read: impl Fn(Reader) -> UnreadCount) -> UnreadCounts {
    let entries = reader.dictionary(key).into_iter().flatten();
    entries.map(|(key, count)| (key.reader().i32("k").unwrap_or(0), read(count.reader()))).collect()
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct UnreadTotals {
    pub all: UnreadCounts,
    pub unmuted: UnreadCounts,
}

const TOTALS_TYPES: [&str; 2] = ["PeerSummaryCounterTags", "ChatListTotalUnreadCounters"];
const SUMMARY_TYPES: [&str; 2] = ["Int32", "PeerGroupUnreadCountersSummary"];

impl UnreadTotals {
    pub(crate) fn encode(&self) -> Vec<u8> {
        encode_object(|writer| {
            writer.object("_", type_hash("ChatListTotalUnreadState"), |writer| {
                write_counts(writer, "ad", TOTALS_TYPES, &self.all, |writer, count| count.write(writer));
                write_counts(writer, "fd", TOTALS_TYPES, &self.unmuted, |writer, count| count.write(writer));
            });
        })
    }

    fn decode(value: &[u8]) -> Option<Self> {
        let mut reader = Reader::new(value).object("_")?.reader();
        let mut counts = |key| read_counts(&mut reader, key, UnreadCount::read);
        Some(Self { all: counts("ad"), unmuted: counts("fd") })
    }
}

fn encode_summary(summary: &UnreadCounts) -> Vec<u8> {
    encode_object(|writer| {
        write_counts(writer, "n", SUMMARY_TYPES, summary, |writer, count| {
            writer.object("a", type_hash("PeerGroupUnreadCounters"), |writer| count.write(writer));
        });
    })
}

fn decode_summary(value: &[u8]) -> UnreadCounts {
    let count = |mut reader: Reader| reader.object("a").map(|all| UnreadCount::read(all.reader())).unwrap_or_default();
    read_counts(&mut Reader::new(value), "n", count)
}

#[derive(Default)]
pub struct UnreadChanges {
    pub totals: BTreeMap<GroupId, UnreadTotals>,
    pub summaries: BTreeMap<GroupId, UnreadCounts>,
    pub invalid_summaries: BTreeMap<(GroupId, i32), bool>,
    pub is_reindex_needed: bool,
}

impl UnreadChanges {
    pub fn is_empty(&self) -> bool {
        self.totals.is_empty()
            && self.summaries.is_empty()
            && self.invalid_summaries.is_empty()
            && !self.is_reindex_needed
    }
}

pub struct UnreadTables {
    value_box: Rc<ValueBox>,
    metadata: Rc<HistoryMetadata>,
    summaries: TableSpec,
    invalid_summaries: TableSpec,
}

fn group_key(group: GroupId) -> Key {
    Key::from_i64(i64::from(group))
}

impl UnreadTables {
    pub fn new(value_box: Rc<ValueBox>, metadata: Rc<HistoryMetadata>, summaries: i32, invalid_summaries: i32) -> Self {
        Self {
            value_box,
            metadata,
            summaries: TableSpec::compact_int64(summaries),
            invalid_summaries: TableSpec::compact(invalid_summaries),
        }
    }

    pub fn totals(&self, group: GroupId) -> UnreadTotals {
        self.metadata.unread_totals(group).as_deref().and_then(UnreadTotals::decode).unwrap_or_default()
    }

    pub fn set_totals(&self, group: GroupId, totals: UnreadTotals, changes: &mut UnreadChanges) {
        if self.totals(group) != totals {
            self.metadata.set_unread_totals(group, &totals.encode());
            changes.totals.insert(group, totals);
        }
    }

    pub fn summary(&self, group: GroupId) -> UnreadCounts {
        self.value_box.get(self.summaries, &group_key(group)).as_deref().map(decode_summary).unwrap_or_default()
    }

    pub fn set_summary(&self, group: GroupId, summary: UnreadCounts, changes: &mut UnreadChanges) {
        if self.summary(group) != summary {
            self.value_box.set(self.summaries, &group_key(group), &encode_summary(&summary));
            changes.summaries.insert(group, summary);
        }
    }

    pub fn groups_with_totals(&self) -> BTreeSet<GroupId> {
        self.metadata.groups_with_unread_totals()
    }

    pub fn groups_with_summaries(&self) -> BTreeSet<GroupId> {
        let mut groups = BTreeSet::new();
        self.value_box.scan_keys(self.summaries, |key| {
            groups.insert(key.i64_at(0) as GroupId);
            true
        });
        groups
    }

    pub fn mark_summary(&self, group: GroupId, namespace: i32, is_invalid: bool, changes: &mut UnreadChanges) {
        let key = Key::new().with_i32(group).with_i32(namespace);
        if is_invalid {
            self.value_box.set(self.invalid_summaries, &key, &[]);
        } else {
            self.value_box.remove(self.invalid_summaries, &key, false);
        }
        changes.invalid_summaries.insert((group, namespace), is_invalid);
    }

    pub fn invalid_summaries(&self) -> BTreeSet<(GroupId, i32)> {
        let mut summaries = BTreeSet::new();
        self.value_box.scan_keys(self.invalid_summaries, |key| {
            summaries.insert((key.i32_at(0), key.i32_at(4)));
            true
        });
        summaries
    }
}

impl Transaction<'_> {
    pub fn set_group_summary(&mut self, group: GroupId, namespace: i32, count: UnreadCount) {
        let mut summary = self.tables.unread.summary(group);
        summary.insert(namespace, count);
        self.replace_group_summary(group, summary);
    }

    pub fn replace_group_summary(&mut self, group: GroupId, summary: UnreadCounts) {
        self.tables.unread.set_summary(group, summary, &mut self.changes.unread);
    }

    pub fn mark_group_summary(&mut self, group: GroupId, namespace: i32, is_invalid: bool) {
        self.tables.unread.mark_summary(group, namespace, is_invalid, &mut self.changes.unread);
    }

    pub fn recalculate_group_summary(&mut self, group: GroupId) {
        self.tables.recalculate_group_summary(group, &mut self.changes);
    }

    pub fn reindex_unread_counters(&mut self) {
        self.tables.reindex_unread_counters(&mut self.changes);
    }

    pub fn note_global_notification_change(&mut self) {
        self.changes.unread.is_reindex_needed = true;
    }
}
