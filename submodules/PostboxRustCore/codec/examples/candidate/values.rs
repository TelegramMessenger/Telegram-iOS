use std::collections::BTreeMap;

use postbox_codec::coding::{Reader, Writer};
use postbox_codec::ids::{self, MediaId, MessageId, PeerId};
use postbox_codec::json::Json;
use postbox_codec::message_record::{single_tags, KNOWN_FLAGS};

use crate::{all, hex, i32, i64, list, text};

pub fn answer(operation: &[Json]) -> Vec<Json> {
    let rest = &operation[1..];
    match text(&operation[0]) {
        "peers" => peers(&all(&rest[0], peer)),
        "messages" => messages(&all(&rest[0], message)),
        "media" => media(&all(&rest[0], |parts| media_id(list(parts)))),
        "story" => story(peer(&rest[0]), i32(&rest[1])),
        "equal" => equality(&all(&rest[0], item), &all(&rest[1], item)),
        "thread" => {
            let (first, second) = (list(&rest[0]), list(&rest[1]));
            vec![true.into(), (first == second).into(), (second == first).into()]
        }
        "flags" => flags(i64(&rest[0]) as u32),
        other => panic!("unknown value operation {other}"),
    }
}

pub fn coding_path(operation: &[Json]) -> Vec<Json> {
    let [_, name, index, information] = operation else { panic!("no coding path") };
    let path = vec![text(name).to_string(), i32(index).to_string()];
    vec![path.into(), Json::List(vec![index.clone()]), information.clone()]
}

fn peer(parts: &Json) -> PeerId {
    peer_id(list(parts))
}

fn peer_id(parts: &[Json]) -> PeerId {
    PeerId::new(i32(&parts[0]), i64(&parts[1])).unwrap()
}

fn message(parts: &Json) -> MessageId {
    let parts = list(parts);
    MessageId { peer: peer_id(parts), namespace: i32(&parts[2]), id: i32(&parts[3]) }
}

fn media_id(parts: &[Json]) -> MediaId {
    MediaId { namespace: i32(&parts[0]), id: i64(&parts[1]) }
}

fn peer_parts(peer: PeerId) -> Vec<i64> {
    vec![peer.namespace.into(), peer.id]
}

fn message_parts(id: MessageId) -> Vec<i64> {
    [peer_parts(id.peer), vec![id.namespace.into(), id.id.into()]].concat()
}

fn media_parts(id: MediaId) -> Vec<i64> {
    vec![id.namespace.into(), id.id]
}

fn sorted<T: Ord + Copy>(items: &[T]) -> Vec<T> {
    let mut items = items.to_vec();
    items.sort();
    items
}

fn each<T: Copy, R: Into<Json>>(items: &[T], show: impl Fn(T) -> R) -> Json {
    items.iter().map(|item| show(*item)).collect::<Vec<_>>().into()
}

fn listed<T: Copy, const N: usize>(items: &[T], write: fn(T) -> [u8; N], read: fn(&[u8; N]) -> T) -> (Vec<u8>, Vec<T>) {
    let bytes = ids::write_list(items.iter().map(|item| write(*item))).unwrap();
    let (found, rest) = ids::read_list(&bytes).unwrap();
    assert!(rest.is_empty());
    let found = found.iter().map(read).collect();
    (bytes, found)
}

fn peers(items: &[PeerId]) -> Vec<Json> {
    let read = |bytes: &[u8; 8]| PeerId::from_i64(i64::from_le_bytes(*bytes));
    let (bytes, found) = listed(items, |peer| peer.to_i64().to_le_bytes(), read);
    let coded = each(items, |peer| Json::map([("iv", peer.to_i64().into())]));
    let restored = all(&coded, |item| PeerId::from_i64(i64(item.get("iv").unwrap())));
    vec![
        hex(&bytes).into(),
        bytes.len().into(),
        each(&found, peer_parts),
        hex(&bytes[4..]).into(),
        each(&sorted(items), peer_parts),
        each(items, PeerId::to_i64),
        each(items, |peer| peer.to_string()),
        coded,
        each(&restored, peer_parts),
    ]
}

fn messages(items: &[MessageId]) -> Vec<Json> {
    let (bytes, found) = listed(items, MessageId::to_bytes, MessageId::from_bytes);
    let coded: Vec<Vec<u8>> = items
        .iter()
        .map(|id| {
            let mut writer = Writer::new();
            writer.i64("p", id.peer.to_i64());
            writer.i32("n", id.namespace);
            writer.i32("i", id.id);
            writer.finish().unwrap()
        })
        .collect();
    let decoded: Vec<MessageId> = coded
        .iter()
        .map(|data| {
            let mut reader = Reader::new(data);
            let peer = PeerId::from_i64(reader.i64("p").unwrap());
            MessageId { peer, namespace: reader.i32("n").unwrap(), id: reader.i32("i").unwrap() }
        })
        .collect();
    vec![
        hex(&bytes).into(),
        bytes.len().into(),
        each(&found, message_parts),
        hex(&bytes).into(),
        each(&found, message_parts),
        each(&sorted(items), message_parts),
        coded.iter().map(hex).collect::<Vec<_>>().into(),
        each(&decoded, message_parts),
        each(items, |id| id.to_string()),
    ]
}

fn media(items: &[MediaId]) -> Vec<Json> {
    let (bytes, found) = listed(items, MediaId::to_bytes, MediaId::from_bytes);
    let coded: Vec<Vec<u8>> = items
        .iter()
        .map(|id| {
            let mut writer = Writer::new();
            writer.i32("n", id.namespace);
            writer.i64("i", id.id);
            writer.finish().unwrap()
        })
        .collect();
    let decoded: Vec<MediaId> = coded
        .iter()
        .map(|data| {
            let mut reader = Reader::new(data);
            MediaId { namespace: reader.i32("n").unwrap(), id: reader.i64("i").unwrap() }
        })
        .collect();
    vec![
        hex(&bytes).into(),
        bytes.len().into(),
        each(&found, media_parts),
        each(&sorted(items), media_parts),
        coded.iter().map(hex).collect::<Vec<_>>().into(),
        each(&decoded, media_parts),
        each(items, |id| id.to_string()),
    ]
}

fn story(peer: PeerId, id: i32) -> Vec<Json> {
    let coded = Json::map([("p", peer.to_i64().into()), ("i", id.into())]);
    let read = Json::parse(&coded.to_string()).unwrap();
    let restored = PeerId::from_i64(i64(read.get("p").unwrap()));
    vec![coded, peer_parts(restored).into(), i32(read.get("i").unwrap()).into()]
}

fn item(parts: &Json) -> (i64, i64) {
    (i64(&list(parts)[0]), i64(&list(parts)[1]))
}

fn equality(first: &[(i64, i64)], second: &[(i64, i64)]) -> Vec<Json> {
    let map = |items: &[(i64, i64)]| items.iter().copied().collect::<BTreeMap<_, _>>();
    let have_same_ids = first.iter().map(|item| item.0).eq(second.iter().map(|item| item.0));
    let (lists, maps) = (first == second, map(first) == map(second));
    [first.first() == second.first(), lists, maps, maps, lists, have_same_ids, maps].map(Json::from).into()
}

fn flags(tags: u32) -> Vec<Json> {
    let single: Vec<u32> = single_tags(tags).collect();
    let known = tags & KNOWN_FLAGS;
    vec![
        (single.len() == 1).into(),
        single.clone().into(),
        single.clone().into(),
        single.into(),
        known.into(),
        known.into(),
    ]
}
