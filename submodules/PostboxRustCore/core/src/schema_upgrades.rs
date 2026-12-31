use std::collections::BTreeMap;
use std::rc::Rc;

use crate::buffer::{Reader, Writer};
use crate::chat_list::{GroupId, CHAT, ROOT_GROUP};
use crate::host::Host;
use crate::ids::{MediaId, MessageId, MessageIndex, PeerId};
use crate::key::{Key, KeyBytes};
use crate::media::{MediaRow, MediaTable};
use crate::message::{message_record, single_tags};
use crate::message_tags::{global_key, local_key};
use crate::metadata::MetadataTable;
use crate::unread_counters::UnreadTotals;
use crate::value_box::{TableSpec, ValueBox};

pub const OLDEST_VERSION: i32 = 12;

const GLOBAL_IDS: TableSpec = TableSpec::int64(3);
const MESSAGE_INDEX: TableSpec = TableSpec::compact(4);
const METADATA: i32 = 0;
const MEDIA: i32 = 6;
const HISTORY: TableSpec = TableSpec::binary(7);
const CHAT_PLACES: TableSpec = TableSpec::compact_int64(8);
const CHAT_LIST: TableSpec = TableSpec::compact(9);
const HISTORY_METADATA: TableSpec = TableSpec::compact(10);
const TAGS: TableSpec = TableSpec::compact(12);
const READ_STATES: TableSpec = TableSpec::int64(14);
const NOTIFICATION_SETTINGS: TableSpec = TableSpec::int64(19);
const MERGED_OPERATIONS: TableSpec = TableSpec::compact(30);
const PEER_OPERATIONS: TableSpec = TableSpec::binary(31);
const GLOBAL_TAGS: TableSpec = TableSpec::compact(39);
const LOCAL_TAGS: TableSpec = TableSpec::compact(52);
const INVALID_GROUP_COUNTERS: TableSpec = TableSpec::compact(59);
const NEW_HISTORY: TableSpec = TableSpec::binary(99);
const NEW_TAGS: TableSpec = TableSpec::compact(100);

const CHAT_LIST_INITIALIZED: i8 = 0;
const TOTAL_UNREAD_STATE: i8 = 4;
const NEEDS_UNREAD_REINDEX: i8 = 8;
const PEER_HISTORY_INITIALIZED: i8 = 1;

const HOLE_ROW: i8 = 1;
const CLOUD: i32 = 0;
const USERS: i64 = 0;
const GROUPS: i64 = 1;
const CHANNELS: i64 = 2;
const SECRET_CHATS: i32 = 3;
const ARCHIVE: GroupId = 1;

struct Progress<'a> {
    report: &'a mut dyn FnMut(f32),
    total: i64,
    done: i64,
}

impl<'a> Progress<'a> {
    fn new(report: &'a mut dyn FnMut(f32), total: i64) -> Self {
        Self { report, total, done: -1 }
    }

    fn advance(&mut self) {
        if self.done % (self.total / 100).max(1) == 0 {
            (self.report)((self.done as f32 / self.total as f32).min(1.0));
        }
        self.done += 1;
    }
}

pub fn upgrade(value_box: &Rc<ValueBox>, host: &dyn Host, version: i32, report: &mut dyn FnMut(f32)) {
    match version {
        12 => reset_operation_logs(value_box),
        13 => wrap_notification_settings(value_box),
        14 => add_root_group(value_box),
        15 | 16 => reset_unread_totals(value_box),
        17 => add_read_state_flags(value_box),
        18 => rebuild_global_ids(value_box, report),
        19 => reset_cloud_history(value_box, host, &[USERS, GROUPS], report),
        20 => {
            report(0.0);
            reset_cloud_history(value_box, host, &[USERS, GROUPS, CHANNELS], report);
        }
        22 => order_history_by_namespace(value_box, report),
        23 => request_unread_reindex(value_box),
        24 => add_chat_groups(value_box),
        _ => {}
    }
    MetadataTable::new(value_box.clone(), METADATA).set_user_version(version + 1);
    if matches!(version, 20 | 22) {
        report(1.0);
    }
}

fn rows(value_box: &ValueBox, table: TableSpec) -> Vec<(Key, Vec<u8>)> {
    let mut rows = Vec::new();
    value_box.scan(table, |key, value| {
        rows.push((Key::from(key), value.to_vec()));
        true
    });
    rows
}

fn request_unread_reindex(value_box: &ValueBox) {
    value_box.set(HISTORY_METADATA, &Key::new().with_i8(NEEDS_UNREAD_REINDEX), &[]);
}

fn reset_operation_logs(value_box: &ValueBox) {
    value_box.remove_all(MERGED_OPERATIONS);
    value_box.remove_all(PEER_OPERATIONS);
}

fn wrap_notification_settings(value_box: &ValueBox) {
    for (key, settings) in rows(value_box, NOTIFICATION_SETTINGS) {
        value_box.set(NOTIFICATION_SETTINGS, &key, &Writer::default().i32(1).block(&settings).take());
    }
}

fn add_root_group(value_box: &ValueBox) {
    let rows = rows(value_box, CHAT_LIST);
    for (key, _) in &rows {
        value_box.remove(CHAT_LIST, key, false);
    }
    for (old, value) in rows {
        let key = Key::new().with_i32(ROOT_GROUP).with_bytes(&old[..6]).with_i8(old.i32_at(6) as i8);
        value_box.set(CHAT_LIST, &key.with_bytes(&old[10..]), &value);
    }
}

fn reset_unread_totals(value_box: &ValueBox) {
    value_box.set(HISTORY_METADATA, &Key::new().with_i8(TOTAL_UNREAD_STATE), &UnreadTotals::default().encode());
}

fn read_state_with_flags(value: &[u8]) -> Option<Vec<u8>> {
    let input = &mut Reader::new(value);
    let mut output = Writer::default();
    let count = input.i32()?;
    output.i32(count);
    for _ in 0..count {
        let (namespace, kind) = (input.i32()?, input.i8()?);
        let length = if kind == 0 { 16 } else { 44 };
        output.i32(namespace).i8(kind).raw(input.take(length)?).i32(0);
    }
    Some(output.take())
}

fn add_read_state_flags(value_box: &ValueBox) {
    for (peer, value) in rows(value_box, READ_STATES) {
        match read_state_with_flags(&value) {
            Some(value) => value_box.set(READ_STATES, &peer, &value),
            None => value_box.remove(READ_STATES, &peer, false),
        }
    }
}

fn indexed_peers(value_box: &ValueBox, namespaces: &[i64]) -> Vec<i64> {
    let mut peers = Vec::new();
    let mut start = 0;
    loop {
        let mut next = None;
        value_box.range_keys(MESSAGE_INDEX, &Key::from_i64(start), &Key::from_i64(i64::MAX - 1), 1, |key| {
            next = Some(key.i64_at(0));
            false
        });
        let Some(peer) = next else { return peers };
        if namespaces.contains(&(peer >> 32)) {
            peers.push(peer);
        }
        start = peer + 1;
    }
}

fn each_cloud_row(value_box: &ValueBox, peer: i64, mut row: impl FnMut(MessageIndex, bool)) {
    let start = Key::from_i64(peer).with_i32(CLOUD);
    value_box.range(MESSAGE_INDEX, &start, &start.successor(), 0, |key, value| {
        let input = &mut Reader::new(value);
        let is_message = input.i8().unwrap_or(0) & 1 == 0;
        let id = MessageId { peer: PeerId::from_i64(peer), namespace: CLOUD, id: key.i32_at(12) };
        row(MessageIndex { id, timestamp: input.i32().unwrap_or(0) }, is_message);
        true
    });
}

fn rebuild_global_ids(value_box: &ValueBox, report: &mut dyn FnMut(f32)) {
    report(0.0);
    value_box.remove_all(GLOBAL_IDS);
    let mut progress = Progress::new(report, value_box.count(MESSAGE_INDEX));
    for peer in indexed_peers(value_box, &[USERS, GROUPS]) {
        let place = Writer::default().i64(peer).i32(CLOUD).take();
        each_cloud_row(value_box, peer, |MessageIndex { id, .. }, is_message| {
            progress.advance();
            if is_message {
                value_box.set(GLOBAL_IDS, &Key::from_i64(i64::from(id.id)), &place);
            }
        });
    }
}

fn release_media(media: &MediaTable, id: MediaId) {
    match media.get(id) {
        Some(MediaRow::Shared { media: object, references }) if references > 1 => {
            media.set(id, &MediaRow::Shared { media: object, references: references - 1 });
        }
        Some(_) => media.remove(id),
        None => {}
    }
}

fn hole_tags(value: &[u8]) -> Option<u32> {
    let input = &mut Reader::new(value);
    if input.i8()? != HOLE_ROW {
        return None;
    }
    input.take(8)?;
    input.u32()
}

fn remove_message(value_box: &ValueBox, host: &dyn Host, media: &MediaTable, index: MessageIndex) {
    let MessageIndex { id, timestamp } = index;
    let peer = id.peer.to_i64();
    let place = |key: Key| key.with_i32(timestamp).with_i32(CLOUD).with_i32(id.id);
    let history_key = place(Key::from_i64(peer));
    let Some(value) = value_box.get(HISTORY, &history_key) else { return };
    let remove_tags = |tags| {
        for tag in single_tags(tags) {
            value_box.remove(TAGS, &place(Key::from_i64(peer).with_u32(tag)), false);
        }
    };
    if let Some(message) = message_record::decode(index, &value) {
        remove_tags(message.tags);
        for tag in single_tags(message.global_tags) {
            value_box.remove(GLOBAL_TAGS, &global_key(tag, index), false);
        }
        for tag in single_tags(message.local_tags) {
            value_box.remove(LOCAL_TAGS, &local_key(tag, id), false);
        }
        let embedded = message.embedded_media.iter().filter_map(|object| host.media(object).id);
        for id in message.referenced_media.iter().copied().chain(embedded) {
            release_media(media, id);
        }
    } else if let Some(tags) = hole_tags(&value) {
        remove_tags(tags);
    }
    value_box.remove(HISTORY, &history_key, false);
}

fn reset_cloud_history(value_box: &Rc<ValueBox>, host: &dyn Host, namespaces: &[i64], report: &mut dyn FnMut(f32)) {
    let media = MediaTable::new(value_box.clone(), MEDIA);
    let peers = indexed_peers(value_box, namespaces);
    let count = |peer: &i64| value_box.count_range(MESSAGE_INDEX, &Key::from_i64(*peer), &Key::from_i64(peer + 1));
    let mut progress = Progress::new(report, peers.iter().map(count).sum());
    for peer in peers {
        each_cloud_row(value_box, peer, |index, is_message| {
            progress.advance();
            if is_message {
                value_box.remove(GLOBAL_IDS, &Key::from_i64(i64::from(index.id.id)), false);
            }
            remove_message(value_box, host, &media, index);
        });
        let peer_key = Key::from_i64(peer);
        let start = peer_key.clone().with_i32(CLOUD);
        value_box.remove_range(MESSAGE_INDEX, &start, &start.successor());
        value_box.remove(CHAT_PLACES, &peer_key, false);
        value_box.remove(HISTORY_METADATA, &peer_key.with_i8(PEER_HISTORY_INITIALIZED), false);
    }
    reset_chat_list(value_box);
}

fn chat_row(key: &[u8]) -> (PeerId, GroupId, bool) {
    (PeerId::from_i64(key.i64_at(15)), key.i32_at(0), key[23] == CHAT as u8)
}

fn reset_chat_list(value_box: &ValueBox) {
    let mut keys = Vec::new();
    value_box.scan_keys(CHAT_LIST, |key| {
        keys.push(Key::from(key));
        true
    });
    for key in keys {
        let (peer, _, is_chat) = chat_row(&key);
        let is_secret = peer.namespace == SECRET_CHATS;
        if !is_secret {
            value_box.remove(CHAT_PLACES, &Key::from_i64(peer.to_i64()), false);
        }
        if !is_secret || !is_chat {
            value_box.remove(CHAT_LIST, &key, false);
        }
    }
    value_box.remove(HISTORY_METADATA, &Key::new().with_i8(CHAT_LIST_INITIALIZED), false);
    request_unread_reindex(value_box);
}

fn order_history_by_namespace(value_box: &ValueBox, report: &mut dyn FnMut(f32)) {
    report(0.0);
    let mut progress = Progress::new(report, value_box.count(HISTORY) + value_box.count(TAGS));
    for (old, new, prefix) in [(HISTORY, NEW_HISTORY, 8), (TAGS, NEW_TAGS, 12)] {
        value_box.scan_keys(old, |key| {
            progress.advance();
            let (place, rest) = key.split_at(prefix);
            let new_key = Key::from(place).with_bytes(&rest[4..8]).with_bytes(&rest[..4]).with_bytes(&rest[8..]);
            value_box.copy(old, key, new, &new_key);
            true
        });
    }
    for (old, new) in [(HISTORY, NEW_HISTORY), (TAGS, NEW_TAGS)] {
        assert_eq!(value_box.count(new), value_box.count(old), "every row is copied");
        value_box.remove_table(old);
        value_box.rename(new, old);
    }
}

fn place_with_group(value: &[u8], group: Option<GroupId>) -> Option<Vec<u8>> {
    let mut input = Reader::new(value);
    let mut output = Writer::default();
    let flags = input.i8()?;
    output.i8(flags);
    if flags & 1 != 0 {
        output.raw(input.take(12)?);
    }
    match (input.i8()?, group) {
        (0, _) => return None,
        (2, Some(group)) => output.i8(1).raw(&[0; 3]).i32(group),
        (3, Some(group)) => output.i8(1).raw(input.rest()).i32(group),
        _ => output.i8(0),
    };
    Some(output.take())
}

fn add_chat_groups(value_box: &ValueBox) {
    let mut groups = BTreeMap::new();
    value_box.scan_keys(CHAT_LIST, |key| {
        let (peer, group, is_chat) = chat_row(key);
        if is_chat {
            groups.insert(peer, group);
        }
        true
    });
    for (key, value) in rows(value_box, CHAT_PLACES) {
        let group = groups.get(&PeerId::from_i64(key.i64_at(0))).copied();
        if let Some(place) = place_with_group(&value, group) {
            value_box.set(CHAT_PLACES, &key, &place);
        }
    }
    request_unread_reindex(value_box);
    value_box.set(INVALID_GROUP_COUNTERS, &Key::new().with_i32(ARCHIVE).with_i32(CLOUD), &[]);
}
