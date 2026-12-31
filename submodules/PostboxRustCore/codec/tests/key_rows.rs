use postbox_codec::ids::{MessageIndex, PeerId};
use postbox_codec::keys::*;

fn hex(bytes: impl AsRef<[u8]>) -> String {
    bytes.as_ref().iter().map(|byte| format!("{byte:02x}")).collect()
}

fn bytes(text: &str) -> Vec<u8> {
    (0..text.len()).step_by(2).map(|place| u8::from_str_radix(&text[place..place + 2], 16).unwrap()).collect()
}

fn peer(namespace: i32, id: i64) -> PeerId {
    PeerId::new(namespace, id).unwrap()
}

macro_rules! assert_keys {
    ($($text:literal: $kind:ident { $($field:tt)* })*) => {$(
        let key = $kind { $($field)* };
        assert_eq!(hex(key.to_bytes()), $text);
        assert_eq!($kind::from_bytes(&bytes($text)), Some(key));
    )*};
}

#[test]
fn chat_list_and_message_keys() {
    let pin = Pin::at(2).unwrap();
    assert_keys! {
        "00000000fcff6553f4e80000000005000000000000038401":
            ChatListKey { group: 0, pin, timestamp: 1_700_001_000, namespace: 0, id: 5, peer: peer(0, 900), kind: 1 }
        "0000000000006553f8d00000000008000000000000038501": ChatListKey {
            group: 0, pin: Pin::NONE, timestamp: 1_700_002_000, namespace: 0, id: 8, peer: peer(0, 901), kind: 1
        }
        "0000000000006553f0ff0000000001000000000000038502": ChatListKey {
            group: 0, pin: Pin::NONE, timestamp: 1_699_999_999, namespace: 0, id: 1, peer: peer(0, 901), kind: 2
        }
        "00000000000001f4000000000000000a": MessageIdKey { peer: peer(0, 500), namespace: 0, id: 10 }
        "00000000000001f4000000006553f1000000000a":
            MessageKey { peer: peer(0, 500), namespace: 0, timestamp: 1_700_000_000, id: 10 }
    }
}

#[test]
fn hole_and_tag_keys() {
    let (chat, channel) = (peer(0, 600), peer(2, 700));
    let timestamp = 1_700_000_100;
    assert_keys! {
        "0000000000000258000000000000000000000014": HoleKey { peer: chat, namespace: 0, tag: 0, last_id: 20 }
        "0000000000000258000000000000000800000028": HoleKey { peer: chat, namespace: 0, tag: 8, last_id: 40 }
        "000000000000025800000000": PeerNamespaceKey { peer: chat, namespace: 0 }
        "00000002000002bc00000004000000006553f1640000000f":
            TagKey { peer: channel, tag: 4, namespace: 0, timestamp, id: 15 }
        "000000026553f164000000000000000f00000002000002bc":
            GlobalTagKey { tag: 2, timestamp, namespace: 0, id: 15, peer: channel }
        "00000002000002bc00000000000001f4000000006553f1640000000f":
            ThreadKey { peer: channel, thread: 500, namespace: 0, timestamp, id: 15 }
        "00000002000002bc00000000000001f4": PeerThreadKey { peer: channel, thread: 500 }
        "00000002000002bc6553f16400000000000001f4000000000000000f":
            ThreadIndexKey { peer: channel, timestamp, thread: 500, namespace: 0, id: 15 }
    }
}

#[test]
fn counter_list_and_operation_keys() {
    let (chat, thread) = (MarkedThread(None), MarkedThread(Some(77)));
    assert_keys! {
        "000000000000032000000000000000000000000001": CounterKey { peer: peer(0, 800), thread: chat, kind: 1 }
        "0000000000000320000000000000004d0100000002": CounterKey { peer: peer(0, 800), thread, kind: 2 }
        "0000000000000320000000000000000000000000010000000a":
            CounterIdKey { peer: peer(0, 800), thread: chat, kind: 1, id: 10 }
        "0000000000000320000000000000004d010000000200000001":
            CounterIdKey { peer: peer(0, 800), thread, kind: 2, id: 1 }
        "0003": CachePrefix { section: 0, collection: 3 }
        "000000000700000001": ListIndexKey { section: 0, list: 7, index: 1 }
        "0100000007": ListPrefix { section: 1, list: 7 }
        "0400000001": MergedOperationKey { tag: 4, index: 1 }
        "00000000000000044c04": NextOperationKey { section: 0, peer: peer(0, 1100), tag: 4 }
        "000000000000044c0400000000": OperationKey { peer: peer(0, 1100), tag: 4, index: 0 }
        "00000000000000044c00000000": PendingCountKey { section: 0, peer: peer(0, 1100), namespace: 0 }
        "01000000000000044c0000000000000000":
            PendingActionCountKey { section: 1, peer: peer(0, 1100), namespace: 0, action: 0 }
        "00000000000000044c000000000000002100000000":
            PendingActionKey { section: 0, peer: peer(0, 1100), namespace: 0, id: 33, action: 0 }
        "0100000000000000000000044c0000000000000021":
            PendingActionIndexKey { section: 1, action: 0, peer: peer(0, 1100), namespace: 0, id: 33 }
        "0100000001": StoryListStateKey { section: 1, list: 1 }
        "0200000000000004b0": StoryPeerStateKey { section: 2, peer: peer(0, 1200) }
        "00000000000004b000000007": StoryKey { peer: peer(0, 1200), id: 7 }
        "00000000000004b0": PeerKey { peer: peer(0, 1200) }
    }
}

#[test]
fn neighbours_of_keys_and_indices() {
    assert_eq!((successor([0x00, 0x7f, 0xff]), successor([0xff; 3])), ([0x00, 0x80, 0x00], [0; 3]));
    assert_eq!((predecessor(&[1, 0, 0]), predecessor(&[0, 0])), (vec![0, 0xff, 0xff], vec![0]));
    let index = |peer_id, namespace, id, timestamp| MessageIndex::new(peer(0, peer_id), namespace, id, timestamp);
    assert_eq!(index(0, 9, 1, 0).predecessor(), index(0, 9, 0, 0));
    assert_eq!(index(0, 7, i32::MAX, 82).predecessor(), index(0, 7, i32::MAX - 1, 82));
    assert_eq!(index(10, 3, 19, i32::MAX).predecessor(), index(9, 3, 19, i32::MAX));
}
