use postbox_codec::ids::{MediaId, MessageId, MessageIndex, PeerId};
use postbox_codec::keys::MessageKey;
use postbox_codec::message_record::{decode, encode, StoredForward, StoredMessage};

fn hex(bytes: impl AsRef<[u8]>) -> String {
    bytes.as_ref().iter().map(|byte| format!("{byte:02x}")).collect()
}

fn bytes(text: &str) -> Vec<u8> {
    (0..text.len()).step_by(2).map(|place| u8::from_str_radix(&text[place..place + 2], 16).unwrap()).collect()
}

fn peer(namespace: i32, id: i64) -> PeerId {
    PeerId::new(namespace, id).unwrap()
}

fn rows() -> impl Iterator<Item = (MessageIndex, Vec<u8>)> {
    include_str!("message_rows.txt").lines().map(|line| {
        let (text, row) = line.split_once(' ').unwrap();
        let key = MessageKey::from_bytes(&bytes(text)).unwrap();
        assert_eq!(hex(key.to_bytes()), text);
        (MessageIndex::new(key.peer, key.namespace, key.id, key.timestamp), bytes(row))
    })
}

#[test]
fn every_message_row_comes_back() {
    let mut old_holes = 0;
    for (index, row) in rows() {
        let Some(message) = decode(index, &row) else {
            assert_eq!(row[0], 1);
            old_holes += 1;
            continue;
        };
        let written = encode(&message);
        let is_without_tag_list = written.len() == row.len() + 4 && message.custom_tags.is_empty();
        assert_eq!((message.index, &written[..row.len()]), (index, &row[..]));
        assert!(written.len() == row.len() || is_without_tag_list, "{index:?}");
    }
    assert_eq!(old_holes, 3);
}

#[test]
fn fields_of_two_message_rows() {
    let find = |text: &str| rows().filter_map(|(index, row)| decode(index, &row)).find(|row| row.text == text).unwrap();
    let expected = StoredMessage {
        index: MessageIndex::new(peer(0, 500), 0, 10, 1_700_000_000),
        stable_id: 42,
        unique_id: Some(9001),
        global_tags: 2,
        grouping_key: Some(777),
        group_stable_id: Some(1),
        local_tags: 1,
        thread: Some(123),
        flags: 4,
        tags: 4,
        author: Some(peer(0, 500)),
        text: "hello world".into(),
        ..StoredMessage::default()
    };
    assert_eq!(find("hello world"), expected);
    let source = peer(2, 402);
    let forward = StoredForward {
        author: Some(peer(0, 401)),
        date: 77,
        source: Some(source),
        source_message: Some(MessageId { peer: source, namespace: 0, id: 509 }),
        signature: Some("Forward sig".into()),
        ..StoredForward::default()
    };
    let message = find("user-cloud");
    assert_eq!((message.forward, message.author), (Some(forward), Some(peer(0, 403))));
    assert_eq!((message.attributes.len(), message.embedded_media.len()), (1, 1));
    assert_eq!(message.referenced_media, [9001, 9002].map(|id| MediaId { namespace: 1, id }));
}
