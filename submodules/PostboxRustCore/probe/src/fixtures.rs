use std::collections::{BTreeMap, BTreeSet};

use postbox_core::host::{CachedPeerData, MediaInfo, Object, Peer, PeerName, Transliteration};
use postbox_core::ids::{MediaId, PeerId};
use postbox_core::key::Key;
use postbox_core::seed::Seed;
use serde_json::Value;

use crate::{list, long, text};

pub fn seed() -> Seed {
    Seed {
        global_id_namespaces: BTreeSet::from([(1, 0)]),
        text_index_namespaces: BTreeSet::from([0]),
        summary_tags: 8,
        chat_namespaces: BTreeSet::from([0]),
        holes: BTreeMap::from([(3, BTreeMap::from([(0, BTreeSet::new())]))]),
        thread_holes: Box::new(|peer, thread| if peer == 3 && thread.is_some() { vec![0] } else { Vec::new() }),
        ..Seed::default()
    }
}

pub fn object(value: &Value) -> Object {
    value.to_string().into_bytes()
}

pub fn value(object: &[u8]) -> Value {
    serde_json::from_slice(object).expect("a fixture object")
}

fn peer_id(value: &Value) -> Option<PeerId> {
    value.as_i64().map(PeerId::from_i64)
}

pub fn peer(object: &[u8]) -> Peer {
    let fields = value(object);
    Peer {
        id: PeerId::from_i64(long(&fields[0])),
        name: PeerName::Title { title: text(&fields[1]).to_owned(), address_names: Vec::new() },
        associated: peer_id(&fields[2]),
        additional_associated: peer_id(&fields[5]),
        associated_overrides_identity: fields[4] == true,
        container: peer_id(&fields[3]),
        notification_settings: None,
        timeout: fields[7].as_u64().map(|timeout| timeout as u32),
    }
}

pub fn is_forum(peer: &[u8]) -> bool {
    value(peer)[6] == true
}

pub fn cached_peer_data(object: &[u8]) -> CachedPeerData {
    CachedPeerData { peers: list(&value(object)[0]).iter().filter_map(peer_id).collect() }
}

pub fn media_id(id: i64) -> MediaId {
    MediaId { namespace: 22, id }
}

pub fn media(object: &[u8]) -> MediaInfo {
    MediaInfo { id: value(object)[0].as_i64().map(media_id), ..MediaInfo::default() }
}

pub fn reset_timestamp(settings: &[u8]) -> Option<i32> {
    value(settings)[1].as_i64().map(|timestamp| timestamp as i32)
}

pub fn is_silenced(settings: &[u8]) -> bool {
    value(settings)[0].as_i64().is_some_and(|value| value > 0)
}

const CYRILLIC: [&str; 32] = [
    "a", "b", "v", "g", "d", "e", "z", "z", "i", "j", "k", "l", "m", "n", "o", "p", "r", "s", "t", "u", "f", "h", "c",
    "c", "s", "s", "", "y", "", "e", "u", "a",
];

fn latin(text: &str) -> String {
    let place = |letter: char| usize::try_from(u32::from(letter).checked_sub(u32::from('а'))?).ok();
    let part = |letter: char| match place(letter).and_then(|place| CYRILLIC.get(place)) {
        Some(latin) => (*latin).to_owned(),
        None => letter.to_string(),
    };
    text.chars().map(part).collect()
}

pub fn tokens(text: &str, transliteration: Transliteration) -> Vec<Key> {
    let text = text.to_lowercase();
    let text = match transliteration {
        Transliteration::None => text,
        Transliteration::Combined => format!("{text} {}", latin(&text)),
        Transliteration::Transliterated => latin(&text),
    };
    let mut tokens: Vec<Key> = Vec::new();
    for word in text.split(|letter: char| !letter.is_alphanumeric()).filter(|word| !word.is_empty()) {
        let token = Key::from(word.encode_utf16().flat_map(u16::to_le_bytes).collect::<Vec<u8>>());
        if !tokens.contains(&token) {
            tokens.push(token);
        }
    }
    tokens
}
