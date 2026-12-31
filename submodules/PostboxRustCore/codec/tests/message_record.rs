use postbox_codec::coding::{Reader, Writer};
use postbox_codec::ids::{MediaId, MessageId, MessageIndex, PeerId};
use postbox_codec::message_record::{decode, decode_authors, encode, StoredForward, StoredMessage};
use postbox_codec::type_hash;

const SMALLEST: [u8; 40] = {
    let mut record = [0; 40];
    record[1] = 7;
    record
};

fn index() -> MessageIndex {
    MessageIndex::new(PeerId { namespace: 0, id: 20 }, 0, 21, 22)
}

fn smallest() -> StoredMessage {
    StoredMessage { index: index(), stable_id: 7, ..StoredMessage::default() }
}

fn full(attributes: Vec<Vec<u8>>) -> StoredMessage {
    let peer = PeerId { namespace: 2, id: 14 };
    StoredMessage {
        index: index(),
        stable_id: 1,
        stable_version: 2,
        unique_id: Some(-3),
        global_tags: 4,
        grouping_key: Some(5),
        group_stable_id: Some(6),
        local_tags: 7,
        thread: Some(8),
        flags: 9,
        tags: 10,
        forward: Some(StoredForward {
            author: PeerId::new(0, 11),
            date: 12,
            source: PeerId::new(1, 13),
            source_message: Some(MessageId { peer, namespace: 0, id: 15 }),
            signature: Some("Anna".into()),
            psa_type: Some(String::new()),
            flags: 1,
        }),
        author: PeerId::new(0, 16),
        text: "Hi 👋".into(),
        attributes,
        embedded_media: vec![vec![1], vec![]],
        referenced_media: vec![MediaId { namespace: 1, id: -2 }],
        custom_tags: vec![vec![2, 3]],
    }
}

#[test]
fn the_smallest_record() {
    assert_eq!(encode(&smallest()), SMALLEST);
    assert_eq!(decode(index(), &SMALLEST), Some(smallest()));
}

#[test]
fn every_part_is_read_back() {
    let mut attribute = Writer::new();
    attribute.object("_", type_hash("Views"), |writer| writer.i32("count", 3));
    let message = full(vec![attribute.finish().unwrap()]);
    let record = encode(&message);
    let found = decode(index(), &record).unwrap();
    assert_eq!(found, message);
    let views = Reader::new(&found.attributes[0]).object("_").unwrap();
    assert_eq!((views.hash, views.reader().i32("count")), (type_hash("Views"), Some(3)));
    assert_eq!(decode_authors(&record), Some((PeerId::new(0, 16), PeerId::new(0, 11))));
}

#[test]
fn a_record_from_before_custom_tags() {
    assert_eq!(decode(index(), &SMALLEST[..36]), Some(smallest()));
}

#[test]
fn a_cut_record_is_refused_at_every_place() {
    let record = encode(&full(vec![vec![4]]));
    let without_custom_tags = record.len() - 10;
    for end in (0..record.len()).filter(|end| *end != without_custom_tags) {
        assert_eq!(decode(index(), &record[..end]), None, "{end}");
    }
}

#[test]
fn damaged_lengths_and_types_are_refused() {
    let changed = |place: usize, value: i32| {
        let mut record = SMALLEST;
        record[place..place + 4].copy_from_slice(&value.to_le_bytes());
        decode(index(), &record)
    };
    for place in [20, 24, 28, 32, 36] {
        assert_eq!((changed(place, -1), changed(place, i32::MAX)), (None, None), "{place}");
    }
    assert_eq!(changed(0, 1), None);
}

#[test]
fn text_that_is_not_utf8() {
    let changed = |message: &StoredMessage, place: usize| {
        let mut record = encode(message);
        record[place] = 0xff;
        decode(index(), &record).unwrap()
    };
    let forward = |signature: &str| Some(StoredForward { signature: Some(signature.into()), ..Default::default() });
    assert_eq!(changed(&StoredMessage { text: "a".into(), ..smallest() }, 24).text, "");
    let forwarded = changed(&StoredMessage { forward: forward("a"), ..smallest() }, 35);
    assert_eq!(forwarded.forward, Some(StoredForward::default()));
    let marked = StoredMessage { text: "\u{feff}a".into(), forward: forward("\u{feff}a"), ..smallest() };
    let found = decode(index(), &encode(&marked)).unwrap();
    assert_eq!((found.text.as_str(), found.forward), ("\u{feff}a", forward("a")));
}
