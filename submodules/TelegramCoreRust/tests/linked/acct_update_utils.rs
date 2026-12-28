use serde_json::{json, Value};

type Bytes = Vec<u8>;

struct Tl(Bytes);

impl Tl {
    fn new(constructor: u32) -> Self {
        Tl(constructor.to_le_bytes().to_vec())
    }
    fn i(mut self, value: i32) -> Self {
        self.0.extend(value.to_le_bytes());
        self
    }
    fn l(mut self, value: i64) -> Self {
        self.0.extend(value.to_le_bytes());
        self
    }
    fn b(mut self, value: &[u8]) -> Self {
        assert!(value.len() < 254);
        self.0.push(value.len() as u8);
        self.0.extend_from_slice(value);
        while self.0.len() % 4 != 0 {
            self.0.push(0);
        }
        self
    }
    fn s(self, value: &str) -> Self {
        self.b(value.as_bytes())
    }
    fn o(mut self, value: Bytes) -> Self {
        self.0.extend(value);
        self
    }
    fn v(self, values: &[Bytes]) -> Self {
        self.i(0x1cb5c415).i(values.len() as i32).o(values.concat())
    }
    fn end(self) -> Bytes {
        self.0
    }
}

fn user_peer(id: i64) -> Bytes {
    Tl::new(0x59511722).l(id).end()
}

fn chat_peer(id: i64) -> Bytes {
    Tl::new(0x36c6019a).l(id).end()
}

fn channel_peer(id: i64) -> Bytes {
    Tl::new(0xa2a5371e).l(id).end()
}

fn message(flags: i32, flags2: i32, id: i32, peer: Bytes, tail: Bytes) -> Bytes {
    Tl::new(0xf901a47e)
        .i(flags)
        .i(flags2)
        .i(id)
        .o(peer)
        .o(tail)
        .end()
}

fn body(date: i32, text: &str) -> Bytes {
    Tl(vec![]).i(date).s(text).end()
}

fn plain(id: i32, peer: Bytes) -> Bytes {
    message(0, 0, id, peer, body(1000, ""))
}

fn reply_header(reply_id: i32) -> Bytes {
    Tl::new(0xddb5ab75).i(1 << 4).i(reply_id).end()
}

fn reply_message(id: i32, peer: Bytes, reply_id: i32) -> Bytes {
    message(
        1 << 3,
        0,
        id,
        peer,
        [reply_header(reply_id), body(1000, "")].concat(),
    )
}

fn empty_message(id: i32, peer: Option<Bytes>) -> Bytes {
    let flags = i32::from(peer.is_some());
    Tl::new(0x90a6ca84)
        .i(flags)
        .i(id)
        .o(peer.unwrap_or_default())
        .end()
}

fn case(kind: &str, bytes: Bytes) -> Value {
    json!({"kind":kind,"bytes":bytes})
}

fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_update_utils", &[json!({"cases":inputs})]);
    let observed = observed[0].as_array().expect("observation list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "case {index}");
    }
    assert_eq!(observed.len(), expected.len());
}

struct Ephemeral {
    flags: i32,
    from: Bytes,
    peer: Option<Bytes>,
    receiver: i64,
    media: Option<Bytes>,
    anchor: Option<i32>,
}

fn ephemeral(value: Ephemeral) -> Bytes {
    let flags = value.flags
        | if value.peer.is_some() { 1 << 9 } else { 0 }
        | if value.media.is_some() { 1 << 3 } else { 0 }
        | if value.anchor.is_some() { 1 << 11 } else { 0 };
    let mut tl = Tl::new(0xfb9b5858)
        .i(flags)
        .i(50)
        .o(value.from)
        .o(value.peer.unwrap_or_default())
        .l(value.receiver)
        .i(1000)
        .s("e")
        .o(value.media.unwrap_or_default());
    if let Some(anchor) = value.anchor {
        tl = tl.i(anchor);
    }
    tl.end()
}

fn update_seen(peers: Value) -> Value {
    json!({"raw":null,"sent":null,"id":null,"message":null,"peers":peers,"associated":null,"pts":null})
}

fn reply(target: Value, source: Value) -> Value {
    json!({"replies":[[target,source]],"general":[]})
}

fn new_message(message: Bytes, pts: i32) -> Bytes {
    Tl::new(0x1f2b0afd).o(message).i(pts).i(1).end()
}

fn new_channel_message(message: Bytes, pts: i32) -> Bytes {
    Tl::new(0x62ba04d9).o(message).i(pts).i(1).end()
}

fn edit_message(message: Bytes, pts: i32) -> Bytes {
    Tl::new(0xe40370a3).o(message).i(pts).i(1).end()
}

fn edit_channel_message(message: Bytes, pts: i32) -> Bytes {
    Tl::new(0x1b3f4df7).o(message).i(pts).i(1).end()
}

fn message_id_update(id: i32, random: i64) -> Bytes {
    Tl::new(0x4e90bfd6).i(id).l(random).end()
}

#[test]
fn peers_dialogs_and_secret_chats_map_to_their_namespaces() {
    let photo_empty = || Tl::new(0x37c1011c).end();
    let settings = || Tl::new(0x99622c0c).i(0).end();
    let dialog = Tl::new(0xfc89f7f3)
        .i(0)
        .o(channel_peer(7))
        .i(1)
        .i(2)
        .i(3)
        .i(4)
        .i(5)
        .i(6)
        .i(7)
        .o(settings())
        .end();
    let community_dialog = Tl::new(0xf78a0973).i(0).l(8).o(settings()).end();
    let folder = Tl::new(0xff544e65).i(0).i(1).s("F").end();
    let folder_dialog = Tl::new(0x71bd134c)
        .i(0)
        .o(folder)
        .o(user_peer(5))
        .i(1)
        .i(2)
        .i(3)
        .i(4)
        .i(5)
        .end();
    let secret_file = Tl::new(0xc21f497e).end();
    check(vec![
        (case("peer", user_peer(5)), json!([0, 5])),
        (case("peer", chat_peer(6)), json!([1, 6])),
        (case("peer", channel_peer(7)), json!([2, 7])),
        (case("chat", Tl::new(0x29562865).l(1).end()), json!([1, 1])),
        (
            case(
                "chat",
                Tl::new(0x41cbf256)
                    .i(0)
                    .l(2)
                    .s("g")
                    .o(photo_empty())
                    .i(1)
                    .i(2)
                    .i(3)
                    .end(),
            ),
            json!([1, 2]),
        ),
        (
            case("chat", Tl::new(0x6592a1a7).l(3).s("g").end()),
            json!([1, 3]),
        ),
        (
            case(
                "chat",
                Tl::new(0x7ad15240)
                    .i(0)
                    .i(0)
                    .l(4)
                    .s("c")
                    .o(photo_empty())
                    .i(1)
                    .end(),
            ),
            json!([2, 4]),
        ),
        (
            case("chat", Tl::new(0x17d493d5).i(0).l(5).l(9).s("c").end()),
            json!([2, 5]),
        ),
        (
            case(
                "chat",
                Tl::new(0x65efe954)
                    .i(0)
                    .i(0)
                    .l(6)
                    .s("m")
                    .o(photo_empty())
                    .i(1)
                    .end(),
            ),
            json!([2, 6]),
        ),
        (
            case("chat", Tl::new(0xfd3cdab8).i(0).l(7).s("m").end()),
            json!([2, 7]),
        ),
        (
            case("user", Tl::new(0xb1b8cc83).i(0).i(0).l(8).end()),
            json!([0, 8]),
        ),
        (case("user", Tl::new(0xd3bc4b7a).l(9).end()), json!([0, 9])),
        (case("dialog", dialog), json!([2, 7])),
        (case("dialog", community_dialog), json!([2, 8])),
        (case("dialog", folder_dialog), json!(null)),
        (
            case("dialogPeer", Tl::new(0xe56dbf05).o(chat_peer(6)).end()),
            json!([1, 6]),
        ),
        (
            case("dialogPeer", Tl::new(0x2f65c8e4).l(10).end()),
            json!([2, 10]),
        ),
        (
            case("dialogPeer", Tl::new(0x514519e2).i(1).end()),
            json!(null),
        ),
        (
            case(
                "encryptedChat",
                Tl::new(0x61f0d4c7)
                    .i(11)
                    .l(1)
                    .i(2)
                    .l(3)
                    .l(4)
                    .b(&[1])
                    .l(5)
                    .end(),
            ),
            json!([3, 11]),
        ),
        (
            case("encryptedChat", Tl::new(0x1e1c7c45).i(0).i(12).end()),
            json!([3, 12]),
        ),
        (
            case("encryptedChat", Tl::new(0xab7ec0a0).i(13).end()),
            json!([3, 13]),
        ),
        (
            case(
                "encryptedChat",
                Tl::new(0x48f1d94c)
                    .i(0)
                    .i(14)
                    .l(1)
                    .i(2)
                    .l(3)
                    .l(4)
                    .b(&[1])
                    .end(),
            ),
            json!([3, 14]),
        ),
        (
            case(
                "encryptedChat",
                Tl::new(0x66b25953).i(15).l(1).i(2).l(3).l(4).end(),
            ),
            json!([3, 15]),
        ),
        (
            case(
                "encryptedMessage",
                Tl::new(0xed18c118)
                    .l(1)
                    .i(-16)
                    .i(2)
                    .b(&[1])
                    .o(secret_file)
                    .end(),
            ),
            json!([3, -16]),
        ),
        (
            case(
                "encryptedMessage",
                Tl::new(0x23734b06).l(1).i(17).i(2).b(&[1]).end(),
            ),
            json!([3, 17]),
        ),
    ]);
}

#[test]
fn message_updates_expose_identity_reply_targets_and_channel_pts_by_constructor() {
    let replied = || reply_message(61, channel_peer(7), 60);
    let associated = || reply(json!([2, 7, 0, 60]), json!([2, 7, 0, 61]));
    check(vec![
        (
            case("update", message_id_update(33, -44)),
            json!({"raw":33,"sent":[-44,33],"id":null,"message":null,"peers":[],"associated":null,"pts":null}),
        ),
        (
            case("update", new_message(replied(), 4)),
            json!({"raw":61,"sent":null,"id":[2,7,0,61],"message":61,"peers":[[2,7]],"associated":associated(),"pts":null}),
        ),
        (
            case("update", new_channel_message(replied(), 5)),
            json!({"raw":61,"sent":null,"id":[2,7,0,61],"message":61,"peers":[[2,7]],"associated":associated(),"pts":5}),
        ),
        (
            case("update", edit_message(replied(), 6)),
            json!({"raw":null,"sent":null,"id":null,"message":61,"peers":[[2,7]],"associated":null,"pts":null}),
        ),
        (
            case("update", edit_channel_message(replied(), 7)),
            json!({"raw":null,"sent":null,"id":null,"message":61,"peers":[[2,7]],"associated":associated(),"pts":7}),
        ),
        (
            case("update", Tl::new(0x39a51dfb).o(replied()).end()),
            json!({"raw":null,"sent":null,"id":null,"message":61,"peers":[[2,7]],"associated":associated(),"pts":null}),
        ),
        (
            case("update", Tl::new(0x3e050d0f).o(replied()).end()),
            json!({"raw":null,"sent":null,"id":null,"message":61,"peers":[[2,7]],"associated":associated(),"pts":null}),
        ),
        (
            case("update", new_message(empty_message(62, None), 8)),
            json!({"raw":62,"sent":null,"id":null,"message":62,"peers":[],"associated":null,"pts":null}),
        ),
        (
            case("update", Tl::new(0xa229dd06).end()),
            update_seen(json!([])),
        ),
    ]);
}

#[test]
fn peer_updates_name_every_peer_that_must_be_known_before_applying() {
    let settings = || Tl::new(0x99622c0c).i(0).end();
    let update = |bytes: Tl, peers: Value| (case("update", bytes.end()), update_seen(peers));
    let wallet = |peer: Option<Tl>| {
        let tl = Tl::new(0xb1434d4a)
            .i(if peer.is_some() { 2 } else { 0 })
            .s("h");
        match peer {
            Some(peer) => tl.o(Tl::new(0x952dc143)
                .i(0)
                .s("t")
                .l(1)
                .l(2)
                .i(3)
                .o(peer.end())
                .end()),
            None => tl,
        }
    };
    let ephemeral_update = |constructor: u32, flags: i32| {
        let message = ephemeral(Ephemeral {
            flags,
            from: user_peer(30),
            peer: None,
            receiver: 20,
            media: None,
            anchor: None,
        });
        Tl::new(constructor).o(message)
    };
    let service = |flags: i32| {
        let tl = Tl::new(0xebe46819).i(flags);
        let tl = if flags & 2 != 0 { tl.i(1234) } else { tl };
        tl.s("t").s("m").o(Tl::new(0x3ded6320).end()).v(&[])
    };
    check(vec![
        update(
            wallet(Some(Tl::new(0xd4ea706d).i(0).l(71).s("a"))),
            json!([[0, 71]]),
        ),
        update(
            wallet(Some(Tl::new(0x54e70c31).i(0).l(72).s("a"))),
            json!([[2, 72]]),
        ),
        update(wallet(Some(Tl::new(0x62cc1bc).i(0).s("a"))), json!([])),
        update(wallet(None), json!([])),
        update(Tl::new(0x635b4c09).l(1), json!([[2, 1]])),
        update(Tl::new(0xf89a6a4e).l(2), json!([[1, 2]])),
        update(Tl::new(0x54dec275).i(0).l(3), json!([[2, 3]])),
        update(
            Tl::new(0x3dda5451).l(4).l(5).l(6).i(1).i(2),
            json!([[1, 4], [0, 5], [0, 6]]),
        ),
        update(
            Tl::new(0xd7ca61a2).l(4).l(5).i(0x997275b5u32 as i32).i(2),
            json!([[1, 4], [0, 5]]),
        ),
        update(Tl::new(0xe32f3d77).l(7).l(8).i(2), json!([[1, 7], [0, 8]])),
        update(
            Tl::new(0x7761198).o(Tl::new(0x3cbc93f8).l(9).v(&[]).i(1).end()),
            json!([[1, 9]]),
        ),
        update(
            Tl::new(0x7761198).o(Tl::new(0x8763d3e1).i(0).l(10).end()),
            json!([[1, 10]]),
        ),
        update(Tl::new(0xc32d5b12).l(11).v(&[]).i(1).i(1), json!([[2, 11]])),
        update(
            Tl::new(0x5bb98608).i(0).l(12).v(&[]).i(1).i(1),
            json!([[2, 12]]),
        ),
        update(
            Tl::new(0x2f2ba99f)
                .l(13)
                .o(Tl::new(0x211a1788).i(0).l(70).end())
                .i(1)
                .i(1),
            json!([[2, 13]]),
        ),
        update(ephemeral_update(0x20bcbba1, 0), json!([[0, 30]])),
        update(ephemeral_update(0x4bbb8f01, 1 << 5), json!([])),
        update(
            Tl::new(0x56dbfcf8).o(chat_peer(14)).v(&[]),
            json!([[1, 14]]),
        ),
        update(
            Tl::new(0x922e6e10).i(0).l(15).i(1).i(0).i(1),
            json!([[2, 15]]),
        ),
        update(
            Tl::new(0xbec268ef)
                .o(Tl::new(0x9fd40bd8).o(user_peer(16)).end())
                .o(settings()),
            json!([[0, 16]]),
        ),
        update(
            Tl::new(0xbec268ef)
                .o(Tl::new(0xb4c83b4c).end())
                .o(settings()),
            json!([]),
        ),
        update(
            Tl::new(0xa7848924).l(17).s("f").s("l").v(&[]),
            json!([[0, 17]]),
        ),
        update(Tl::new(0x5492a13).l(18).s("1"), json!([[0, 18]])),
        update(service(2), json!([[0, 777000]])),
        update(service(0), json!([])),
        update(
            Tl::new(0xedfc111e)
                .i(0)
                .o(channel_peer(19))
                .o(Tl::new(0x22c44bc8).i(0).end()),
            json!([[2, 19]]),
        ),
    ]);
}

#[test]
fn update_containers_aggregate_ids_messages_and_the_highest_channel_pts() {
    let items = || {
        vec![
            message_id_update(33, 9),
            new_channel_message(plain(61, channel_peer(7)), 12),
            message_id_update(34, -9),
            edit_channel_message(plain(62, channel_peer(7)), 15),
            new_channel_message(plain(63, channel_peer(7)), 14),
            new_message(plain(64, user_peer(5)), 3),
            Tl::new(0xa229dd06).end(),
        ]
    };
    let all = json!([
        {"raw":33,"sent":[9,33],"id":null,"message":null,"peers":[],"associated":null,"pts":null},
        {"raw":61,"sent":null,"id":[2,7,0,61],"message":61,"peers":[[2,7]],"associated":null,"pts":12},
        {"raw":34,"sent":[-9,34],"id":null,"message":null,"peers":[],"associated":null,"pts":null},
        {"raw":null,"sent":null,"id":null,"message":62,"peers":[[2,7]],"associated":null,"pts":15},
        {"raw":63,"sent":null,"id":[2,7,0,63],"message":63,"peers":[[2,7]],"associated":null,"pts":14},
        {"raw":64,"sent":null,"id":[0,5,0,64],"message":64,"peers":[[0,5]],"associated":null,"pts":null},
        {"raw":null,"sent":null,"id":null,"message":null,"peers":[],"associated":null,"pts":null},
    ]);
    let users = || vec![Tl::new(0xd3bc4b7a).l(5).end()];
    let chats = || {
        vec![
            Tl::new(0x29562865).l(2).end(),
            Tl::new(0x6592a1a7).l(3).s("g").end(),
        ]
    };
    let full = json!({"all":all,"raw":[33,61,34,63,64],"ids":[[2,7,0,61],[2,7,0,63],[0,5,0,64]],
        "sent":[[-9,34],[9,33]],"users":[[0,5]],"chats":[[1,2],[1,3]],"messages":[61,62,63,64],"pts":15});
    let container = |constructor: u32| {
        Tl::new(constructor)
            .v(&items())
            .v(&users())
            .v(&chats())
            .i(100)
    };
    let short = |update: Bytes| case("updates", Tl::new(0x78d4dec1).o(update).i(100).end());
    let summary = |all: Value, raw: Value, ids: Value, sent: Value, messages: Value, pts: Value| json!({"all":[all],"raw":raw,"ids":ids,"sent":sent,"users":[],"chats":[],"messages":messages,"pts":pts});
    let bare = |raw: Value, ids: Value| json!({"all":[],"raw":raw,"ids":ids,"sent":[],"users":[],"chats":[],"messages":[],"pts":null});
    check(vec![
        (
            case("updates", container(0x74ae4240).i(1).end()),
            full.clone(),
        ),
        (case("updates", container(0x725b04c3).i(1).i(2).end()), full),
        (
            short(edit_channel_message(plain(62, channel_peer(7)), 15)),
            summary(
                json!({"raw":null,"sent":null,"id":null,"message":62,"peers":[[2,7]],"associated":null,"pts":15}),
                json!([]),
                json!([]),
                json!([]),
                json!([62]),
                json!(15),
            ),
        ),
        (
            short(new_message(plain(64, user_peer(5)), 3)),
            summary(
                json!({"raw":64,"sent":null,"id":[0,5,0,64],"message":64,"peers":[[0,5]],"associated":null,"pts":null}),
                json!([64]),
                json!([[0, 5, 0, 64]]),
                json!([]),
                json!([64]),
                json!(null),
            ),
        ),
        (
            short(message_id_update(33, 9)),
            summary(
                json!({"raw":33,"sent":[9,33],"id":null,"message":null,"peers":[],"associated":null,"pts":null}),
                json!([33]),
                json!([]),
                json!([[9, 33]]),
                json!([]),
                json!(null),
            ),
        ),
        (
            short(Tl::new(0xa229dd06).end()),
            summary(
                update_seen(json!([])),
                json!([]),
                json!([]),
                json!([]),
                json!([]),
                json!(null),
            ),
        ),
        (
            case(
                "updates",
                Tl::new(0x9015e101).i(0).i(70).i(1).i(1).i(100).end(),
            ),
            bare(json!([70]), json!([])),
        ),
        (
            case("updates", Tl::new(0xe317af7e).end()),
            bare(json!([]), json!([])),
        ),
        (
            case(
                "updates",
                Tl::new(0x313bc7f8)
                    .i(0)
                    .i(71)
                    .l(5)
                    .s("m")
                    .i(1)
                    .i(1)
                    .i(100)
                    .end(),
            ),
            bare(json!([71]), json!([[0, 5, 0, 71]])),
        ),
        (
            case(
                "updates",
                Tl::new(0x4d6deea5)
                    .i(0)
                    .i(72)
                    .l(5)
                    .l(6)
                    .s("m")
                    .i(1)
                    .i(1)
                    .i(100)
                    .end(),
            ),
            bare(json!([72]), json!([[1, 6, 0, 72]])),
        ),
    ]);
}
