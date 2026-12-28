use serde_json::{json, Value};

const SIGNALING: u32 = 0x2661bf09;

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value);
    bytes.resize((bytes.len() + 3) & !3, 0);
    bytes
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, records.len() as u32]);
    records
        .iter()
        .for_each(|record| bytes.extend_from_slice(record));
    bytes
}

fn call(id: i64) -> Vec<u8> {
    [words(&[0xd8aa840f]), long(id), long(901)].concat()
}

fn slug_call() -> Vec<u8> {
    [words(&[0xfe06823f]), blob(b"slug")].concat()
}

fn participants(target: Vec<u8>, rows: &[Vec<u8>], version: u32) -> Vec<u8> {
    [
        words(&[0xf2ebdb4e]),
        target,
        vector(rows),
        words(&[version]),
    ]
    .concat()
}

fn chain(target: Vec<u8>, sub_chain: u32, blocks: &[&[u8]], next: u32) -> Vec<u8> {
    let blocks: Vec<Vec<u8>> = blocks.iter().map(|block| blob(block)).collect();
    [
        words(&[0xa477288f]),
        target,
        words(&[sub_chain]),
        vector(&blocks),
        words(&[next]),
    ]
    .concat()
}

#[derive(Default)]
struct Participant {
    flags: u32,
    peer: i64,
    source: u32,
    active: Option<u32>,
    volume: Option<u32>,
    about: Option<&'static str>,
    hand: Option<i64>,
    video: Option<Vec<u8>>,
    presentation: Option<Vec<u8>>,
    paid: Option<i64>,
}

impl Participant {
    fn bytes(&self) -> Vec<u8> {
        let flags = self.flags
            | (self.active.is_some() as u32) << 3
            | (self.video.is_some() as u32) << 6
            | (self.volume.is_some() as u32) << 7
            | (self.about.is_some() as u32) << 11
            | (self.hand.is_some() as u32) << 13
            | (self.presentation.is_some() as u32) << 14
            | (self.paid.is_some() as u32) << 16;
        let mut bytes = [
            words(&[0x2a3dc7ac, flags, 0x59511722]),
            long(self.peer),
            words(&[50]),
        ]
        .concat();
        if let Some(active) = self.active {
            bytes.extend(words(&[active]));
        }
        bytes.extend(words(&[self.source]));
        if let Some(volume) = self.volume {
            bytes.extend(words(&[volume]));
        }
        if let Some(about) = self.about {
            bytes.extend(blob(about.as_bytes()));
        }
        if let Some(hand) = self.hand {
            bytes.extend(long(hand));
        }
        if let Some(video) = &self.video {
            bytes.extend_from_slice(video);
        }
        if let Some(presentation) = &self.presentation {
            bytes.extend_from_slice(presentation);
        }
        if let Some(paid) = self.paid {
            bytes.extend(long(paid));
        }
        bytes
    }
}

fn video(endpoint: &str, paused: bool, audio: Option<u32>) -> Vec<u8> {
    let group = [
        words(&[0xdcb118b7]),
        blob(b"SIM"),
        words(&[0x1cb5c415, 2, 7, 0xffff_fffe]),
    ]
    .concat();
    let flags = paused as u32 | (audio.is_some() as u32) << 1;
    let mut bytes = [
        words(&[0x67753ac8, flags]),
        blob(endpoint.as_bytes()),
        vector(&[group]),
    ]
    .concat();
    if let Some(audio) = audio {
        bytes.extend(words(&[audio]));
    }
    bytes
}

struct Call {
    flags: u32,
    id: i64,
    title: Option<&'static str>,
    record: Option<u32>,
    schedule: Option<u32>,
    stars: Option<i64>,
}

impl Call {
    fn bytes(&self) -> Vec<u8> {
        let flags = self.flags
            | (self.title.is_some() as u32) << 3
            | (self.record.is_some() as u32) << 5
            | (self.schedule.is_some() as u32) << 7
            | (self.stars.is_some() as u32) << 20;
        let mut bytes = [
            words(&[0xefb2b617, flags]),
            long(self.id),
            long(self.id + 1),
            words(&[12]),
        ]
        .concat();
        if let Some(title) = self.title {
            bytes.extend(blob(title.as_bytes()));
        }
        if let Some(record) = self.record {
            bytes.extend(words(&[record]));
        }
        if let Some(schedule) = self.schedule {
            bytes.extend(words(&[schedule]));
        }
        bytes.extend(words(&[3, 4]));
        if let Some(stars) = self.stars {
            bytes.extend(long(stars));
        }
        bytes
    }
}

fn group_call(peer: Option<(u32, i64)>, call: Vec<u8>) -> Vec<u8> {
    let mut bytes = words(&[0x9d2216e0, (peer.is_some() as u32) << 1]);
    if let Some((constructor, id)) = peer {
        bytes.extend(words(&[constructor]));
        bytes.extend(long(id));
    }
    bytes.extend(call);
    bytes
}

fn discarded(id: i64) -> Vec<u8> {
    [words(&[0x7780bcb4]), long(id), long(id + 1), words(&[30])].concat()
}

fn channel(id: i64) -> Option<(u32, i64)> {
    Some((0xa2a5371e, id))
}

fn group(id: i64) -> Option<(u32, i64)> {
    Some((0x36c6019a, id))
}

fn user(id: i64) -> Option<(u32, i64)> {
    Some((0x59511722, id))
}

fn requested(id: i64) -> Vec<u8> {
    let protocol = [
        words(&[0xfc878fc8, 3, 65, 92, 0x1cb5c415, 1]),
        blob(b"5.0.0"),
    ]
    .concat();
    [
        words(&[0x14b0ed0c, 1 << 6]),
        long(id),
        long(id + 1),
        words(&[60]),
        long(2000),
        long(1000),
        blob(&[5; 32]),
        protocol,
    ]
    .concat()
}

fn phone_call(call: Vec<u8>) -> Vec<u8> {
    [words(&[0xab0f6b1e]), call].concat()
}

fn signaling(id: i64, data: &[u8]) -> Vec<u8> {
    [words(&[SIGNALING]), long(id), blob(data)].concat()
}

fn updates(records: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[100, 0]),
    ]
    .concat()
}

fn crc32(data: &[u8]) -> u32 {
    !data.iter().fold(!0u32, |crc, byte| {
        (0..8).fold(crc ^ *byte as u32, |crc, _| {
            (crc >> 1) ^ (0xedb8_8320 & 0u32.wrapping_sub(crc & 1))
        })
    })
}

fn gzip_packed(data: &[u8]) -> Vec<u8> {
    let size = data.len() as u16;
    let mut packed = vec![0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3, 1];
    packed.extend(size.to_le_bytes());
    packed.extend((!size).to_le_bytes());
    packed.extend_from_slice(data);
    packed.extend(crc32(data).to_le_bytes());
    packed.extend((data.len() as u32).to_le_bytes());
    [words(&[0x3072cfa1]), blob(&packed)].concat()
}

fn channel_peer(id: i64) -> i64 {
    (2 << 32) | id
}

fn group_peer(id: i64) -> i64 {
    (1 << 32) | id
}

fn observe(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-calls_updates", inputs)
}

fn row(peer: i64) -> Value {
    json!({"peer":peer,"ssrc":0,"video":null,"presentation":null,"joined":50,"active":null,"hand":null,
        "mute":null,"status":"none","volume":null,"about":null,"joinedVideo":false,"stars":null,"min":false})
}

fn with(mut base: Value, changes: Value) -> Value {
    for (key, value) in changes.as_object().unwrap() {
        base[key] = value.clone();
    }
    base
}

#[test]
fn participant_updates_parse_mute_video_and_status_flags() {
    let shown = || Some(video("cam", true, Some(0xffff_ffff)));
    let screen = || Some(video("screen", false, None));
    let rows = [
        Participant {
            flags: 1 | 1 << 2,
            peer: 1,
            video: shown(),
            presentation: screen(),
            ..Participant::default()
        },
        Participant {
            flags: 1,
            peer: 2,
            video: shown(),
            presentation: screen(),
            ..Participant::default()
        },
        Participant {
            flags: 1 << 9,
            peer: 3,
            video: shown(),
            ..Participant::default()
        },
        Participant {
            flags: 1 << 1 | 1 << 4,
            peer: 4,
            ..Participant::default()
        },
        Participant {
            flags: 1 << 4 | 1 << 8 | 1 << 15,
            peer: 5,
            source: 0xffff_ffff,
            active: Some(77),
            volume: Some(12000),
            about: Some("bio"),
            hand: Some(-3),
            paid: Some(25),
            ..Participant::default()
        },
        Participant {
            flags: 1 | 1 << 2 | 1 << 9,
            peer: 6,
            source: 9,
            ..Participant::default()
        },
    ];
    let rows: Vec<Vec<u8>> = rows.iter().map(Participant::bytes).collect();
    let observed = observe(&[json!({"ops":[
        ["push", [
            participants(slug_call(), &rows, 4),
            chain(slug_call(), 0, &[&[1]], 1),
            participants(call(900), &rows, 5),
            chain(call(900), 1, &[&[1, 2], &[3]], 7),
            chain(call(902), 0, &[], 0)
        ]],
        ["await", 3]
    ]})]);
    let cam = json!(["cam", [["SIM", [7, 4294967294u32]]], 4294967295u32, true]);
    let shared = json!(["screen", [["SIM", [7, 4294967294u32]]], null, false]);
    assert_eq!(
        observed[0],
        json!([[
            [
                900,
                "state",
                5,
                [
                    with(
                        row(1),
                        json!({"video":cam,"presentation":shared,"mute":[true,false]})
                    ),
                    with(row(2), json!({"mute":[false,false]})),
                    with(row(3), json!({"mute":[false,true]})),
                    with(row(4), json!({"status":"left"})),
                    with(
                        row(5),
                        json!({"ssrc":4294967295u32,"active":77,"hand":-3,"status":"joined",
                    "volume":12000,"about":"bio","joinedVideo":true,"stars":25,"min":true})
                    ),
                    with(row(6), json!({"ssrc":9,"mute":[true,true]}))
                ],
                []
            ],
            [900, "blocks", 1, [[1, 2], [3]], 7],
            [902, "blocks", 0, [], 0]
        ]])
    );
}

#[test]
fn group_call_updates_store_the_active_call_and_publish_the_call_state() {
    let full = Call {
        flags: 1 << 1 | 1 << 2 | 1 << 8 | 1 << 9 | 1 << 12 | 1 << 17 | 1 << 18 | 1 << 19,
        id: 700,
        title: Some("Talk"),
        record: Some(40),
        schedule: Some(80),
        stars: Some(15),
    };
    let bare = |id: i64| Call {
        flags: 0,
        id,
        title: None,
        record: None,
        schedule: None,
        stars: None,
    };
    let observed = observe(&[json!({
        "peers": [["channel", 10, null], ["group", 20, 500], ["user", 30, null]],
        "ops": [
            ["push", [
                group_call(channel(10), full.bytes()),
                group_call(group(20), bare(710).bytes()),
                group_call(user(30), bare(720).bytes()),
                group_call(None, bare(730).bytes())
            ]],
            ["await", 4],
            ["cached"]
        ]
    })]);
    let state = |id: i64, fields: Value| json!([id, "call", fields]);
    let empty = json!({"terminated":false,"muted":[false,false],"messages":[false,false,null],"title":null,
        "recording":null,"schedule":null,"videoEnabled":false,"count":12,"min":false});
    assert_eq!(
        observed[0],
        json!([
            [
                state(
                    700,
                    json!({"terminated":false,"muted":[true,true],"messages":[true,true,15],"title":"Talk",
                    "recording":40,"schedule":80,"videoEnabled":true,"count":12,"min":true})
                ),
                state(710, empty.clone()),
                state(720, empty.clone()),
                state(730, empty)
            ],
            [
                [700, 701, "Talk", 80, true, true],
                [710, 711, null, null, false, false],
                "user"
            ]
        ])
    );
}

#[test]
fn discarded_group_calls_clear_only_the_matching_active_call() {
    let observed = observe(&[json!({
        "peers": [["channel", 10, 700], ["group", 20, 700], ["channel", 11, 800],
            ["group", 21, 800], ["channel", 12, null], ["group", 22, null], ["user", 30, null]],
        "ops": [
            ["push", [
                group_call(channel(10), discarded(700)),
                group_call(group(20), discarded(700)),
                group_call(channel(11), discarded(700)),
                group_call(group(21), discarded(700)),
                group_call(channel(12), discarded(700)),
                group_call(group(22), discarded(700)),
                group_call(user(30), discarded(700)),
                group_call(None, discarded(700))
            ]],
            ["await", 8],
            ["cached"]
        ]
    })]);
    assert_eq!(channel_peer(10), 8589934602);
    assert_eq!(group_peer(20), 4294967316);
    let gone = json!([700, "call", {"terminated":true,"muted":[false,false],"messages":[false,false,null],
        "title":null,"recording":null,"schedule":null,"videoEnabled":false,"count":null,"min":false}]);
    assert_eq!(
        observed[0],
        json!([
            vec![gone; 8],
            [
                null,
                null,
                [800, 801, "old", null, false, false],
                [800, 801, "old", null, false, false],
                null,
                null,
                "user"
            ]
        ])
    );
}

#[test]
fn phone_call_updates_ring_and_deliver_signaling_data() {
    let observed = observe(&[json!({"ops":[
        ["push", [phone_call(requested(500))]],
        ["ringing", 1],
        ["push", [signaling(500, &[1, 2]), signaling(499, &[9])]],
        ["push", [chain(call(900), 0, &[], 0)]],
        ["await", 1],
        ["receive"],
        ["received", 1],
        ["push", [signaling(500, &[3])]],
        ["received", 2]
    ]})]);
    let peer = 2000;
    assert_eq!(
        observed[0],
        json!([
            [[peer, true, true]],
            [[900, "blocks", 0, [], 0]],
            [[[1, 2]]],
            [[[1, 2]], [[3]]]
        ])
    );
}

#[test]
fn a_notification_call_update_is_applied_plain_or_gzipped() {
    let ignored = |data: Vec<u8>| json!(["incoming", data]);
    let observed = observe(&[
        json!({"ops":[
            ignored(words(&[0x997275b5])),
            ignored(words(&[0xe317af7e])),
            ignored(updates(&[signaling(1, &[1])])),
            ignored(words(&[1, 2, 3])),
            ignored(words(&[0x3072cfa1, 0x0403_0203])),
            ["incoming", updates(&[signaling(1, &[1]), phone_call(requested(510))])],
            ["incoming", updates(&[phone_call(requested(510))])],
            ["ringing", 1]
        ]}),
        json!({"ops":[
            ["incoming", gzip_packed(&updates(&[phone_call(requested(520))]))],
            ["ringing", 1]
        ]}),
    ]);
    let rang = |stable: i64| json!([2000, true, true, stable, false, ["ringing"], true]);
    assert_eq!(
        observed[0],
        json!([
            "none",
            "none",
            "none",
            "none",
            "none",
            rang(510),
            "none",
            [[2000, true, true]]
        ])
    );
    assert_eq!(observed[1], json!([rang(520), [[2000, true, true]]]));
}
