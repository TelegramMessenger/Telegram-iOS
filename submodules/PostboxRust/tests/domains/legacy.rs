use super::*;

const GLOBAL_IDS: u32 = 3;
const HISTORY_INDEX: u32 = 4;
const MEDIA: u32 = 6;
const HISTORY: u32 = 7;
const CHAT_INDEX: u32 = 8;
const CHAT_LIST: u32 = 9;
const HISTORY_METADATA: u32 = 10;
const TAGS: u32 = 12;
const GLOBAL_TAGS: u32 = 39;
const LOCAL_TAGS: u32 = 52;

const LEGACY_MEDIA_TYPE: u32 = 0xfa20_2314;
const VIEW_COUNT_TYPE: u32 = 0xc6c6_67fd;
const MEDIA_NAMESPACE: u32 = 1;

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn peer(namespace: u32, id: u32) -> u64 {
    (u64::from(namespace) << 32) | u64::from(id)
}

fn blob(bytes: &[u8]) -> Vec<u8> {
    [((bytes.len() as u32).to_le_bytes()).as_slice(), bytes].concat()
}

fn root_object(type_id: u32, fields: &[u8]) -> Vec<u8> {
    [
        &[1, b'_', 5],
        type_id.to_le_bytes().as_slice(),
        &blob(fields),
    ]
    .concat()
}

fn media_object(id: u64) -> Vec<u8> {
    let fields = [&[1, b'i', 1], id.to_le_bytes().as_slice()].concat();
    root_object(LEGACY_MEDIA_TYPE, &fields)
}

fn media_key(id: u64) -> String {
    format!("{MEDIA_NAMESPACE:08x}{id:016x}")
}

fn direct_media(id: u64, references: u32) -> Vec<u8> {
    [
        &[0],
        blob(&media_object(id)).as_slice(),
        references.to_le_bytes().as_slice(),
    ]
    .concat()
}

#[derive(Clone, Copy)]
struct Message {
    peer: u64,
    namespace: u32,
    id: u32,
    timestamp: u32,
}

impl Message {
    fn row(self) -> String {
        format!(
            "{:016x}{:08x}{:08x}{:08x}",
            self.peer, self.timestamp, self.namespace, self.id
        )
    }

    fn index(self) -> String {
        format!("{:016x}{:08x}{:08x}", self.peer, self.namespace, self.id)
    }

    fn index_value(self, hole: bool) -> Vec<u8> {
        let entry_flags = if hole { 1 } else { 2 };
        [vec![entry_flags], self.timestamp.to_le_bytes().to_vec()].concat()
    }

    fn tag(self, bit: u32) -> String {
        format!(
            "{:016x}{bit:08x}{:08x}{:08x}{:08x}",
            self.peer, self.timestamp, self.namespace, self.id
        )
    }

    fn global_tag(self, bit: u32) -> String {
        format!(
            "{bit:08x}{:08x}{:08x}{:08x}{:016x}",
            self.timestamp, self.namespace, self.id, self.peer
        )
    }

    fn local_tag(self, bit: u32) -> String {
        format!(
            "{bit:08x}{:08x}{:08x}{:016x}",
            self.namespace, self.id, self.peer
        )
    }

    fn media_reference(self) -> Vec<u8> {
        [
            &[1],
            self.peer.to_le_bytes().as_slice(),
            self.namespace.to_le_bytes().as_slice(),
            self.id.to_le_bytes().as_slice(),
            self.timestamp.to_le_bytes().as_slice(),
        ]
        .concat()
    }

    fn chat_key(self) -> String {
        format!(
            "000000000000{:08x}{:02x}{:08x}{:016x}01",
            self.timestamp, self.namespace, self.id, self.peer
        )
    }

    fn chat_value(self) -> Vec<u8> {
        [
            self.namespace.to_le_bytes(),
            self.id.to_le_bytes(),
            self.timestamp.to_le_bytes(),
        ]
        .concat()
    }

    fn chat_index(self) -> Vec<u8> {
        [&[1], self.chat_value().as_slice(), &[2]].concat()
    }
}

fn append_u32(buffer: &mut Vec<u8>, value: u32) {
    buffer.extend(value.to_le_bytes());
}

fn append_u64(buffer: &mut Vec<u8>, value: u64) {
    buffer.extend(value.to_le_bytes());
}

fn message_body(
    message: Message,
    rich: bool,
    tags: u32,
    embedded: &[u64],
    references: &[u64],
) -> Vec<u8> {
    let mut value = vec![0];
    append_u32(&mut value, message.id);
    append_u32(&mut value, 0);
    value.push(if rich { 0b1_1111 } else { 0 });
    if rich {
        append_u64(&mut value, 9901);
        append_u32(&mut value, 0b1001);
        append_u64(&mut value, 123);
        append_u32(&mut value, message.id);
        append_u32(&mut value, 0b11);
    }
    append_u32(&mut value, 4);
    append_u32(&mut value, tags);
    value.push(if rich { 0b1111 } else { 0 });
    if rich {
        append_u64(&mut value, peer(0, 301));
        append_u32(&mut value, 80);
        append_u64(&mut value, peer(2, 302));
        append_u64(&mut value, peer(2, 302));
        append_u32(&mut value, 0);
        append_u32(&mut value, 409);
        value.extend(blob(b"Original sender"));
    }
    value.push(if rich { 1 } else { 0 });
    if rich {
        append_u64(&mut value, peer(0, 303));
    }
    value.extend(blob(b"Fixture history"));
    append_u32(&mut value, u32::from(rich));
    if rich {
        let views = [&[1, b'c', 0], 27_u32.to_le_bytes().as_slice()].concat();
        value.extend(blob(&root_object(VIEW_COUNT_TYPE, &views)));
    }
    append_u32(&mut value, embedded.len() as u32);
    for &media in embedded {
        value.extend(blob(&media_object(media)));
    }
    append_u32(&mut value, references.len() as u32);
    for &media in references {
        append_u32(&mut value, MEDIA_NAMESPACE);
        append_u64(&mut value, media);
    }
    value
}

fn message_hole(message: Message, lower_id: u32, tags: u32) -> Vec<u8> {
    [
        &[1],
        message.id.to_le_bytes().as_slice(),
        lower_id.to_le_bytes().as_slice(),
        tags.to_le_bytes().as_slice(),
    ]
    .concat()
}

#[derive(Default)]
struct Fixture {
    seeds: Vec<Value>,
    queries: Vec<Value>,
    observations: Vec<Value>,
}

impl Fixture {
    fn row(&mut self, table: u32, key: String, initial: &[u8], expected: Option<&[u8]>) {
        self.seeds.push(json!([table, key, hex(initial)]));
        self.queries.push(json!([table, key]));
        self.observations.push(json!(expected.map(hex)));
    }

    fn same(&mut self, table: u32, key: String, value: &[u8], preserve: bool) {
        self.row(table, key, value, preserve.then_some(value));
    }

    fn message(&mut self, message: Message, body: &[u8], hole: bool, preserve: bool) {
        self.same(
            HISTORY_INDEX,
            message.index(),
            &message.index_value(hole),
            preserve,
        );
        self.same(HISTORY, message.row(), body, preserve);
    }

    fn chat(&mut self, message: Message, preserve: bool) {
        self.same(
            CHAT_INDEX,
            format!("{:016x}", message.peer),
            &message.chat_index(),
            preserve,
        );
        self.same(
            CHAT_LIST,
            message.chat_key(),
            &message.chat_value(),
            preserve,
        );
    }

    fn history_initialized(&mut self, peer: u64, preserve: bool) {
        self.same(HISTORY_METADATA, format!("{peer:016x}01"), &[], preserve);
    }

    fn check(self, version: u32) {
        let mut reads = vec![
            json!("inplace"),
            json!(version),
            json!(version + 1),
            json!(1234),
        ];
        reads.extend(self.observations);
        let mut rows = vec![];
        push(
            &mut rows,
            &format!("L{version}"),
            json!(["legacy", version, self.seeds, self.queries]),
            json!(reads),
            json!([]),
        );
        check(rows);
    }
}

#[test]
fn legacy_cloud_history_migrations_preserve_unaffected_records() {
    let user = Message {
        peer: peer(0, 101),
        namespace: 0,
        id: 11,
        timestamp: 90,
    };
    let local = Message {
        peer: user.peer,
        namespace: 1,
        id: 12,
        timestamp: 91,
    };
    let group = Message {
        peer: peer(1, 102),
        namespace: 0,
        id: 15,
        timestamp: 92,
    };
    let channel = Message {
        peer: peer(2, 103),
        namespace: 0,
        id: 22,
        timestamp: 93,
    };
    let secret = Message {
        peer: peer(3, 104),
        namespace: 2,
        id: 23,
        timestamp: 94,
    };
    let shared_media = 501;
    let sole_media = 502;
    let embedded_media = 503;
    let user_body = message_body(
        user,
        true,
        0b0101,
        &[embedded_media],
        &[shared_media, sole_media],
    );
    let local_body = message_body(local, false, 0b0100, &[], &[]);
    let group_body = message_hole(group, 13, 0b0100);
    let channel_body = message_body(channel, false, 0b0100, &[], &[]);
    let secret_body = message_body(secret, false, 0b0100, &[], &[shared_media]);
    let global_id = [
        user.peer.to_le_bytes().as_slice(),
        user.namespace.to_le_bytes().as_slice(),
    ]
    .concat();

    for version in [19, 20] {
        let mut fixture = Fixture::default();
        let preserve_channel_history = version == 19;
        fixture.message(user, &user_body, false, false);
        fixture.message(local, &local_body, false, true);
        fixture.message(group, &group_body, true, false);
        fixture.message(channel, &channel_body, false, preserve_channel_history);
        fixture.message(secret, &secret_body, false, true);

        fixture.same(GLOBAL_IDS, format!("{:016x}", user.id), &global_id, false);
        for bit in [1, 4] {
            fixture.same(TAGS, user.tag(bit), &[], false);
        }
        for bit in [1, 8] {
            fixture.same(GLOBAL_TAGS, user.global_tag(bit), &[], false);
        }
        for bit in [1, 2] {
            fixture.same(LOCAL_TAGS, user.local_tag(bit), &[], false);
        }
        fixture.same(TAGS, local.tag(4), &[], true);
        fixture.same(TAGS, group.tag(4), &[], false);
        fixture.same(TAGS, channel.tag(4), &[], preserve_channel_history);
        fixture.same(TAGS, secret.tag(4), &[], true);

        fixture.row(
            MEDIA,
            media_key(shared_media),
            &direct_media(shared_media, 2),
            Some(&direct_media(shared_media, 1)),
        );
        fixture.same(
            MEDIA,
            media_key(sole_media),
            &direct_media(sole_media, 1),
            false,
        );
        fixture.same(
            MEDIA,
            media_key(embedded_media),
            &user.media_reference(),
            false,
        );

        fixture.chat(user, false);
        fixture.chat(channel, false);
        fixture.chat(secret, true);
        fixture.history_initialized(user.peer, false);
        fixture.history_initialized(group.peer, false);
        fixture.history_initialized(channel.peer, preserve_channel_history);
        fixture.history_initialized(secret.peer, true);
        fixture.same(HISTORY_METADATA, "00".into(), &[], false);
        fixture.queries.push(json!([HISTORY_METADATA, "08"]));
        fixture.observations.push(json!(""));
        fixture.check(version);
    }
}
