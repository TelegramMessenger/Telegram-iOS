use postbox_codec::ids::{MessageId, MessageIndex, PeerId};
use postbox_codec::keys::*;

fn message(peer: PeerId, namespace: i32, timestamp: i32, id: i32) -> [u8; 20] {
    MessageKey { peer, namespace, timestamp, id }.to_bytes()
}

#[test]
fn peers_keep_their_numbers() {
    let numbers =
        [(0, 777_000, 777_000), (2, 1 << 32, (1 << 35) + (2 << 32)), (3, -5, 0x3_ffff_fffb), (7, 0, 0x7fff_ffff << 32)];
    for (namespace, id, number) in numbers {
        let peer = PeerId::new(namespace, id).unwrap();
        assert_eq!((peer.to_i64(), PeerId::from_i64(number)), (number, peer));
    }
    assert_eq!((PeerId::new(8, 1), PeerId::new(0, i64::MIN), PeerId::new(0, 1 << 61)), (None, None, None));
    assert_eq!(PeerId::new(1, 0).unwrap().predecessor(), PeerId::new(0, i32::MAX.into()).unwrap());
    assert_eq!((PeerId::MAX.successor(), PeerId::ZERO.predecessor()), (PeerId::MAX, PeerId::ZERO));
}

#[test]
fn positive_numbers_sort_like_their_bytes() {
    let peers = [0, 1, 1 << 40].map(|id| PeerId::new(0, id).unwrap());
    let values = [0, 1, 255, 256, i32::MAX];
    let mut last = Vec::new();
    for peer in peers {
        for namespace in values {
            for timestamp in values {
                for id in values {
                    let key = message(peer, namespace, timestamp, id).to_vec();
                    assert!(last < key);
                    last = key;
                }
            }
        }
    }
}

#[test]
fn negative_numbers_sort_after_positive_ones() {
    let peer = PeerId::ZERO;
    assert!(message(peer, 0, 0, -1) > message(peer, 0, 0, i32::MAX));
    assert!(message(peer, 0, 0, -1) > message(peer, 0, 0, -2));
    assert!(MessageIndex::new(peer, 0, -1, 0) < MessageIndex::new(peer, 0, 0, 0));
}

#[test]
fn short_tags_sort_by_their_low_byte() {
    let key = |tag| TimedTagBound { tag: Native(tag), zero: 0 }.to_bytes();
    assert!(key(0x00ff) > key(0x0100));
    let pinned = |index| ChatListBound { group: 0, pin: Pin::at(index).unwrap(), timestamp: 0 }.to_bytes();
    assert!(pinned(0) > pinned(1));
    assert!(pinned(254) < pinned(255));
    assert_eq!((Pin::at(3).unwrap().index(), Pin::NONE.index(), Pin::at(u16::MAX)), (Some(3), None, None));
}

#[test]
fn ranges_hold_their_keys() {
    let peer = PeerId::new(2, 1234).unwrap();
    let (start, end) = range(PeerNamespaceKey { peer, namespace: 0 }.to_bytes());
    for key in [message(peer, 0, 0, 0), message(peer, 0, i32::MAX, i32::MAX), message(peer, 0, -1, -1)] {
        assert!(start[..] < key[..] && key[..] < end[..]);
    }
    assert!(message(peer, 1, 0, 0)[..] > end[..]);
    assert_eq!(successor([1, 0xff]), [2, 0]);
    assert_eq!((predecessor(&[1, 0]), predecessor(&[0, 0])), (vec![0, 0xff], vec![0]));
}

#[test]
fn keys_come_back_and_bad_lengths_do_not() {
    let key = CounterIdKey { peer: PeerId::MAX, thread: MarkedThread(Some(0)), kind: 4, id: -1 };
    assert_eq!(CounterIdKey::from_bytes(&key.to_bytes()), Some(key));
    assert_eq!(CounterIdKey::from_bytes(&key.to_bytes()[1..]), None);
    assert_eq!(PeerKey::from_bytes(&[0; 9]), None);
}

#[test]
fn text_ids() {
    let id = MessageId { peer: PeerId::new(3, -5).unwrap(), namespace: -1, id: 7 };
    assert_eq!(id.text(), "p17179869179a4294967295b7");
    assert_eq!(MessageId::from_text(&id.text()), Some(id));
    for text in ["", "p1", "p1a2", "p1b2", "pb1a2", "p1a2b", "p1a2b4294967296", "1a2b3"] {
        assert_eq!(MessageId::from_text(text), None);
    }
}
