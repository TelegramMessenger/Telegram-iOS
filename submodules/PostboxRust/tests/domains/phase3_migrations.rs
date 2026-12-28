// Phase 5 Database migration compatibility conformance tests
use super::*;

const GLOBAL_IDS: u32 = 3;
const HISTORY_INDEX: u32 = 4;
const MEDIA: u32 = 6;
const HISTORY: u32 = 7;
const CHAT_INDEX: u32 = 8;
const CHAT_LIST: u32 = 9;
const HISTORY_METADATA: u32 = 10;
const TAGS: u32 = 12;
const READ_STATE: u32 = 14;
const NOTIFICATION_SETTINGS: u32 = 19;
const OP_LOG_METADATA: u32 = 29;
const OP_LOG_MERGED_INDEX: u32 = 30;
const OP_LOG_ENTRIES: u32 = 31;
const PREFERENCES: u32 = 35;
const GLOBAL_TAGS: u32 = 39;
const LOCAL_TAGS: u32 = 52;
const GROUP_STATS_SYNC: u32 = 59;
const TEMP_HISTORY: u32 = 99;
const TEMP_TAGS: u32 = 100;

const P3_MEDIA_TYPE: u32 = 0x5033_4d47;
const VIEW_COUNT_TYPE: u32 = 0xc6c6_67fd;
const MEDIA_NAMESPACE: u32 = 1;

const EMPTY_UNREAD_STATE: &str = "015f05c08e2bab1000000002616409000000000266640900000000";
const POPULATED_UNREAD_STATE: &str = concat!(
    "015f05c08e2bab5a000000",
    "0261640901000000",
    "2bf75b2407000000016b0001000000",
    "931ce1cc0e000000016d000900000001630002000000",
    "0266640901000000",
    "2bf75b2407000000016b0001000000",
    "931ce1cc0e000000016d000400000001630001000000"
);

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn peer(namespace: u32, id: u32) -> u64 {
    (u64::from(namespace) << 32) | u64::from(id)
}

fn peer_key(p: u64) -> String {
    format!("{p:016x}")
}

fn index_bytes(namespace: i32, id: i32, timestamp: i32) -> String {
    let mut out = Vec::with_capacity(12);
    out.extend(namespace.to_le_bytes());
    out.extend(id.to_le_bytes());
    out.extend(timestamp.to_le_bytes());
    hex(&out)
}

fn legacy_chat_key_v14(
    pin_value: u16,
    timestamp: u32,
    namespace: u32,
    id: u32,
    peer_id: u64,
    kind: u8,
) -> String {
    let pin = hex(&pin_value.to_le_bytes());
    format!("{pin}{timestamp:08x}{namespace:08x}{id:08x}{peer_id:016x}{kind:02x}")
}

fn chat_key_v15(
    group: u32,
    pin_value: u16,
    timestamp: u32,
    namespace: u8,
    id: u32,
    peer_id: u64,
    kind: u8,
) -> String {
    let pin = hex(&pin_value.to_le_bytes());
    format!("{group:08x}{pin}{timestamp:08x}{namespace:02x}{id:08x}{peer_id:016x}{kind:02x}")
}

fn chat_index_v15(
    top: Option<(i32, i32, i32)>,
    inclusion_id: u8,
    pin_value: Option<u16>,
    min_ts: Option<i32>,
) -> String {
    let mut out = vec![u8::from(top.is_some())];
    if let Some((ns, id, ts)) = top {
        out.extend(ns.to_le_bytes());
        out.extend(id.to_le_bytes());
        out.extend(ts.to_le_bytes());
    }
    out.push(inclusion_id);
    if inclusion_id == 3 {
        out.extend(pin_value.unwrap_or(0).to_le_bytes());
        out.push(u8::from(min_ts.is_some()));
        if let Some(ts) = min_ts {
            out.extend(ts.to_le_bytes());
        }
    }
    hex(&out)
}

fn chat_index_v25_included(
    top: Option<(i32, i32, i32)>,
    pin_value: u16,
    min_ts: Option<i32>,
    group_id: i32,
) -> String {
    let mut out = vec![u8::from(top.is_some())];
    if let Some((ns, id, ts)) = top {
        out.extend(ns.to_le_bytes());
        out.extend(id.to_le_bytes());
        out.extend(ts.to_le_bytes());
    }
    out.push(1);
    out.extend(pin_value.to_le_bytes());
    out.push(u8::from(min_ts.is_some()));
    if let Some(ts) = min_ts {
        out.extend(ts.to_le_bytes());
    }
    out.extend(group_id.to_le_bytes());
    hex(&out)
}

fn read_state_id_entry(
    ns: i32,
    in_id: i32,
    out_id: i32,
    known_id: i32,
    count: i32,
    with_flags: bool,
) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend(ns.to_le_bytes());
    out.push(0);
    out.extend(in_id.to_le_bytes());
    out.extend(out_id.to_le_bytes());
    out.extend(known_id.to_le_bytes());
    out.extend(count.to_le_bytes());
    if with_flags {
        out.extend(0_i32.to_le_bytes());
    }
    out
}

#[allow(clippy::too_many_arguments)]
fn read_state_index_entry(
    ns: i32,
    peer_id: u64,
    in_ts: i32,
    in_id: i32,
    out_ts: i32,
    out_id: i32,
    count: i32,
    with_flags: bool,
) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend(ns.to_le_bytes());
    out.push(1);
    out.extend(in_ts.to_le_bytes());
    out.extend(peer_id.to_le_bytes());
    out.extend(ns.to_le_bytes());
    out.extend(in_id.to_le_bytes());
    out.extend(out_ts.to_le_bytes());
    out.extend(peer_id.to_le_bytes());
    out.extend(ns.to_le_bytes());
    out.extend(out_id.to_le_bytes());
    out.extend(count.to_le_bytes());
    if with_flags {
        out.extend(0_i32.to_le_bytes());
    }
    out
}

fn read_state_row(entries: &[Vec<u8>]) -> String {
    let mut out = (entries.len() as i32).to_le_bytes().to_vec();
    for entry in entries {
        out.extend(entry);
    }
    hex(&out)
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
    root_object(P3_MEDIA_TYPE, &fields)
}

fn media_key(id: u64) -> String {
    format!("{MEDIA_NAMESPACE:08x}{id:016x}")
}

fn direct_media(id: u64, references: u32) -> String {
    hex(&[
        &[0],
        blob(&media_object(id)).as_slice(),
        references.to_le_bytes().as_slice(),
    ]
    .concat())
}

#[derive(Clone, Copy)]
struct MsgSpec {
    peer_id: u64,
    namespace: u32,
    id: u32,
    timestamp: u32,
}

impl MsgSpec {
    fn index_key(self) -> String {
        format!("{:016x}{:08x}{:08x}", self.peer_id, self.namespace, self.id)
    }

    fn index_value(self, hole: bool) -> String {
        let flags: u8 = if hole { 1 } else { 2 };
        hex(&[&[flags], self.timestamp.to_le_bytes().as_slice()].concat())
    }

    fn key_v19(self) -> String {
        format!(
            "{:016x}{:08x}{:08x}{:08x}",
            self.peer_id, self.timestamp, self.namespace, self.id
        )
    }

    fn key_v23(self) -> String {
        format!(
            "{:016x}{:08x}{:08x}{:08x}",
            self.peer_id, self.namespace, self.timestamp, self.id
        )
    }

    fn tag_key_v19(self, bit: u32) -> String {
        format!(
            "{:016x}{bit:08x}{:08x}{:08x}{:08x}",
            self.peer_id, self.timestamp, self.namespace, self.id
        )
    }

    fn tag_key_v23(self, bit: u32) -> String {
        format!(
            "{:016x}{bit:08x}{:08x}{:08x}{:08x}",
            self.peer_id, self.namespace, self.timestamp, self.id
        )
    }

    fn global_tag_key(self, bit: u32) -> String {
        format!(
            "{bit:08x}{:08x}{:08x}{:08x}{:016x}",
            self.timestamp, self.namespace, self.id, self.peer_id
        )
    }

    fn local_tag_key(self, bit: u32) -> String {
        format!(
            "{bit:08x}{:08x}{:08x}{:016x}",
            self.namespace, self.id, self.peer_id
        )
    }

    fn media_reference(self) -> String {
        hex(&[
            &[1],
            self.peer_id.to_le_bytes().as_slice(),
            self.namespace.to_le_bytes().as_slice(),
            self.id.to_le_bytes().as_slice(),
            self.timestamp.to_le_bytes().as_slice(),
        ]
        .concat())
    }
}

fn msg_body(
    msg: MsgSpec,
    text: &str,
    rich: bool,
    tags: u32,
    embedded: &[u64],
    references: &[u64],
) -> String {
    let mut v = vec![0_u8];
    v.extend(msg.id.to_le_bytes());
    v.extend(0_u32.to_le_bytes());
    v.push(if rich { 0b1_1111 } else { 0 });
    if rich {
        v.extend(7701_u64.to_le_bytes());
        v.extend(0b0101_u32.to_le_bytes());
        v.extend(8802_u64.to_le_bytes());
        v.extend(msg.id.to_le_bytes());
        v.extend(0b0011_u32.to_le_bytes());
    }
    v.extend(4_u32.to_le_bytes());
    v.extend(tags.to_le_bytes());
    v.push(if rich { 0b1111 } else { 0 });
    if rich {
        v.extend(peer(0, 401).to_le_bytes());
        v.extend(77_u32.to_le_bytes());
        v.extend(peer(2, 402).to_le_bytes());
        v.extend(peer(2, 402).to_le_bytes());
        v.extend(0_u32.to_le_bytes());
        v.extend(509_u32.to_le_bytes());
        v.extend(blob(b"Forward sig"));
    }
    v.push(if rich { 1 } else { 0 });
    if rich {
        v.extend(peer(0, 403).to_le_bytes());
    }
    v.extend(blob(text.as_bytes()));
    v.extend(u32::from(rich).to_le_bytes());
    if rich {
        let views = [&[1, b'c', 0], 42_u32.to_le_bytes().as_slice()].concat();
        v.extend(blob(&root_object(VIEW_COUNT_TYPE, &views)));
    }
    v.extend((embedded.len() as u32).to_le_bytes());
    for &m in embedded {
        v.extend(blob(&media_object(m)));
    }
    v.extend((references.len() as u32).to_le_bytes());
    for &m in references {
        v.extend(MEDIA_NAMESPACE.to_le_bytes());
        v.extend(m.to_le_bytes());
    }
    hex(&v)
}

fn msg_hole_body(msg: MsgSpec, lower_id: u32, tags: u32) -> String {
    hex(&[
        &[1],
        msg.id.to_le_bytes().as_slice(),
        lower_id.to_le_bytes().as_slice(),
        tags.to_le_bytes().as_slice(),
    ]
    .concat())
}

fn run_step(
    case_id: &str,
    version: u32,
    seeds: Value,
    queries: Value,
    expected_progress: Value,
    expected_results: Value,
) {
    let kind = if version == 21 {
        "standalone"
    } else {
        "inplace"
    };
    let mut expected = vec![
        json!(kind),
        json!(version),
        json!(version + 1),
        json!(1234),
        json!(true),
        expected_progress,
    ];
    expected.extend(expected_results.as_array().unwrap().iter().cloned());
    let mut rows = vec![];
    push(
        &mut rows,
        case_id,
        json!(["p3mig", "step", version, seeds, queries]),
        json!(expected),
        json!([]),
    );
    check(rows);
}

#[test]
fn p3mig_registry_covers_exact_contiguous_12_to_24_range() {
    let mut expected = vec![json!([11, null])];
    for v in 12..=24 {
        expected.push(json!([v, if v == 21 { "standalone" } else { "inplace" }]));
    }
    expected.push(json!([25, null]));
    expected.push(json!([26, null]));

    let mut rows = vec![];
    push(
        &mut rows,
        "P3M-REG",
        json!(["p3mig", "registry"]),
        json!(expected),
        json!([]),
    );
    check(rows);
}

#[test]
fn p3mig_upgrade_12to13_drops_operation_logs_and_preserves_metadata_and_prefs() {
    run_step(
        "P3M-12TO13",
        12,
        json!([
            [OP_LOG_MERGED_INDEX, "00000001000000000000006500000001", ""],
            [OP_LOG_MERGED_INDEX, "00000002000000010000006600000002", ""],
            [OP_LOG_ENTRIES, "000000000000006500000001", "01020304"],
            [OP_LOG_ENTRIES, "000000010000006600000002", "deadbeef"],
            [OP_LOG_METADATA, "0000000000000065", "05000000"],
            [PREFERENCES, "01", "aabbcc"],
            [
                NOTIFICATION_SETTINGS,
                peer_key(peer(0, 101)),
                "016e0001000000"
            ],
            [HISTORY_METADATA, "00", ""]
        ]),
        json!([
            [OP_LOG_MERGED_INDEX, "count"],
            [OP_LOG_ENTRIES, "count"],
            [OP_LOG_METADATA, "0000000000000065"],
            [PREFERENCES, "01"],
            [NOTIFICATION_SETTINGS, peer_key(peer(0, 101))],
            [HISTORY_METADATA, "00"]
        ]),
        json!([]),
        json!([0, 0, "05000000", "aabbcc", "016e0001000000", ""]),
    );
}

#[test]
fn p3mig_upgrade_13to14_wraps_peer_notification_settings_with_flags_and_lengths() {
    let p_user = peer_key(peer(0, 201));
    let p_group = peer_key(peer(1, 202));
    let p_channel = peer_key(peer(2, 203));
    let p_secret = peer_key(peer(3, 204));
    run_step(
        "P3M-13TO14",
        13,
        json!([
            [NOTIFICATION_SETTINGS, p_user, ""],
            [NOTIFICATION_SETTINGS, p_group, "016e0001000000"],
            [NOTIFICATION_SETTINGS, p_channel, "016e0002000000017a0b"],
            [NOTIFICATION_SETTINGS, p_secret, "abcdef0123456789"],
            [PREFERENCES, "02", "1122"]
        ]),
        json!([
            [NOTIFICATION_SETTINGS, "count"],
            [NOTIFICATION_SETTINGS, p_user],
            [NOTIFICATION_SETTINGS, p_group],
            [NOTIFICATION_SETTINGS, p_channel],
            [NOTIFICATION_SETTINGS, p_secret],
            [PREFERENCES, "02"]
        ]),
        json!([]),
        json!([
            4,
            "0100000000000000",
            "0100000007000000016e0001000000",
            "010000000a000000016e0002000000017a0b",
            "0100000008000000abcdef0123456789",
            "1122"
        ]),
    );
}

#[test]
fn p3mig_upgrade_14to15_prepends_root_group_and_narrows_chat_list_namespace() {
    let pin0 = u16::MAX - 1;
    let pin3 = u16::MAX - 1 - 3;

    let old_pinned = legacy_chat_key_v14(pin0, 1000, 0, 10, peer(0, 301), 1);
    let new_pinned = chat_key_v15(0, pin0, 1000, 0, 10, peer(0, 301), 1);
    let val_pinned = index_bytes(0, 10, 1000);

    let old_pin3 = legacy_chat_key_v14(pin3, 1050, 1, 11, peer(1, 302), 1);
    let new_pin3 = chat_key_v15(0, pin3, 1050, 1, 11, peer(1, 302), 1);
    let val_pin3 = index_bytes(1, 11, 1050);

    let old_unpinned = legacy_chat_key_v14(0, 1100, 2, 12, peer(3, 303), 1);
    let new_unpinned = chat_key_v15(0, 0, 1100, 2, 12, peer(3, 303), 1);
    let val_unpinned = index_bytes(2, 12, 1100);

    let old_hole = legacy_chat_key_v14(0, 900, 0, 5, peer(2, 304), 2);
    let new_hole = chat_key_v15(0, 0, 900, 0, 5, peer(2, 304), 2);

    run_step(
        "P3M-14TO15",
        14,
        json!([
            [CHAT_LIST, old_pinned, val_pinned],
            [CHAT_LIST, old_pin3, val_pin3],
            [CHAT_LIST, old_unpinned, val_unpinned],
            [CHAT_LIST, old_hole, ""]
        ]),
        json!([
            [CHAT_LIST, "count"],
            [CHAT_LIST, old_pinned],
            [CHAT_LIST, old_pin3],
            [CHAT_LIST, old_unpinned],
            [CHAT_LIST, old_hole],
            [CHAT_LIST, new_pinned],
            [CHAT_LIST, new_pin3],
            [CHAT_LIST, new_unpinned],
            [CHAT_LIST, new_hole]
        ]),
        json!([]),
        json!([
            4,
            null,
            null,
            null,
            null,
            val_pinned,
            val_pin3,
            val_unpinned,
            ""
        ]),
    );
}

#[test]
fn p3mig_upgrade_15to16_validates_all_chat_inclusions_and_resets_unread_state() {
    let top = Some((0, 77, 5000));
    let c0 = chat_index_v15(None, 0, None, None);
    let c1 = chat_index_v15(top, 1, None, None);
    let c2_no_top = chat_index_v15(None, 2, None, None);
    let c2_top = chat_index_v15(top, 2, None, None);
    let c3_pin = chat_index_v15(None, 3, Some(u16::MAX - 1), None);
    let c3_ts = chat_index_v15(None, 3, None, Some(4900));
    let c3_both = chat_index_v15(top, 3, Some(u16::MAX - 3), Some(4950));
    let c3_empty = chat_index_v15(None, 3, None, None);

    run_step(
        "P3M-15TO16",
        15,
        json!([
            [CHAT_INDEX, peer_key(peer(0, 401)), c0],
            [CHAT_INDEX, peer_key(peer(0, 402)), c1],
            [CHAT_INDEX, peer_key(peer(0, 403)), c2_no_top],
            [CHAT_INDEX, peer_key(peer(0, 404)), c2_top],
            [CHAT_INDEX, peer_key(peer(0, 405)), c3_pin],
            [CHAT_INDEX, peer_key(peer(0, 406)), c3_ts],
            [CHAT_INDEX, peer_key(peer(0, 407)), c3_both],
            [CHAT_INDEX, peer_key(peer(0, 408)), c3_empty],
            [HISTORY_METADATA, "00", ""],
            [HISTORY_METADATA, "04", POPULATED_UNREAD_STATE]
        ]),
        json!([
            [HISTORY_METADATA, "04"],
            [HISTORY_METADATA, "00"],
            [HISTORY_METADATA, "08", "exists"],
            [CHAT_INDEX, "count"],
            [CHAT_INDEX, peer_key(peer(0, 401))],
            [CHAT_INDEX, peer_key(peer(0, 407))]
        ]),
        json!([]),
        json!([EMPTY_UNREAD_STATE, "", false, 8, c0, c3_both]),
    );
}

#[test]
fn p3mig_upgrade_16to17_resets_populated_unread_state_and_preserves_siblings() {
    let top = Some((0, 88, 6000));
    let c_pin = chat_index_v15(top, 3, Some(u16::MAX - 2), Some(5900));
    let c_never = chat_index_v15(None, 1, None, None);
    let peer_init_key = format!("{}01", peer_key(peer(0, 501)));
    let notif = "0100000007000000016e0001000000";

    run_step(
        "P3M-16TO17",
        16,
        json!([
            [CHAT_INDEX, peer_key(peer(0, 501)), c_pin],
            [CHAT_INDEX, peer_key(peer(0, 502)), c_never],
            [HISTORY_METADATA, "04", POPULATED_UNREAD_STATE],
            [HISTORY_METADATA, "00", ""],
            [HISTORY_METADATA, peer_init_key, ""],
            [NOTIFICATION_SETTINGS, peer_key(peer(0, 501)), notif]
        ]),
        json!([
            [HISTORY_METADATA, "04"],
            [HISTORY_METADATA, "00"],
            [HISTORY_METADATA, peer_init_key],
            [HISTORY_METADATA, "08", "exists"],
            [CHAT_INDEX, peer_key(peer(0, 501))],
            [NOTIFICATION_SETTINGS, peer_key(peer(0, 501))]
        ]),
        json!([]),
        json!([EMPTY_UNREAD_STATE, "", "", false, c_pin, notif]),
    );
}

#[test]
fn p3mig_upgrade_17to18_appends_zero_flags_across_single_and_multi_namespace_read_states() {
    let p_empty = peer(0, 601);
    let p_id = peer(0, 602);
    let p_idx = peer(3, 603);
    let p_multi = peer(2, 604);

    let row_empty_in = read_state_row(&[]);
    let row_empty_out = read_state_row(&[]);

    let row_id_in = read_state_row(&[read_state_id_entry(0, 20, 18, 25, 5, false)]);
    let row_id_out = read_state_row(&[read_state_id_entry(0, 20, 18, 25, 5, true)]);

    let row_idx_in = read_state_row(&[read_state_index_entry(
        1, p_idx, 1000, 10, 1005, 11, 2, false,
    )]);
    let row_idx_out = read_state_row(&[read_state_index_entry(
        1, p_idx, 1000, 10, 1005, 11, 2, true,
    )]);

    let row_multi_in = read_state_row(&[
        read_state_id_entry(0, 100, 95, 110, 7, false),
        read_state_index_entry(1, p_multi, 2000, 30, 2010, 31, 4, false),
        read_state_id_entry(2, 5, 4, 6, 1, false),
    ]);
    let row_multi_out = read_state_row(&[
        read_state_id_entry(0, 100, 95, 110, 7, true),
        read_state_index_entry(1, p_multi, 2000, 30, 2010, 31, 4, true),
        read_state_id_entry(2, 5, 4, 6, 1, true),
    ]);

    run_step(
        "P3M-17TO18",
        17,
        json!([
            [READ_STATE, peer_key(p_empty), row_empty_in],
            [READ_STATE, peer_key(p_id), row_id_in],
            [READ_STATE, peer_key(p_idx), row_idx_in],
            [READ_STATE, peer_key(p_multi), row_multi_in]
        ]),
        json!([
            [READ_STATE, "count"],
            [READ_STATE, peer_key(p_empty)],
            [READ_STATE, peer_key(p_id)],
            [READ_STATE, peer_key(p_idx)],
            [READ_STATE, peer_key(p_multi)]
        ]),
        json!([]),
        json!([4, row_empty_out, row_id_out, row_idx_out, row_multi_out]),
    );
}

#[test]
fn p3mig_upgrade_18to19_clears_global_ids_emits_zero_progress_and_preserves_tables_on_empty_history(
) {
    let p_user = peer(0, 701);
    let global_val = hex(&[
        p_user.to_le_bytes().as_slice(),
        0_u32.to_le_bytes().as_slice(),
    ]
    .concat());
    let rs = read_state_row(&[read_state_id_entry(0, 10, 9, 12, 2, true)]);

    run_step(
        "P3M-18TO19",
        18,
        json!([
            [GLOBAL_IDS, format!("{:016x}", 101_u64), global_val],
            [GLOBAL_IDS, format!("{:016x}", 102_u64), global_val],
            [READ_STATE, peer_key(p_user), rs],
            [PREFERENCES, "09", "cafe"]
        ]),
        json!([
            [GLOBAL_IDS, "count"],
            [HISTORY_INDEX, "count"],
            [READ_STATE, peer_key(p_user)],
            [PREFERENCES, "09"]
        ]),
        json!([0]),
        json!([0, 0, rs, "cafe"]),
    );
}

#[test]
fn p3mig_upgrade_19to20_clears_cloud_user_and_group_history_while_preserving_channels_and_secrets()
{
    let u_cloud = MsgSpec {
        peer_id: peer(0, 801),
        namespace: 0,
        id: 10,
        timestamp: 1000,
    };
    let u_local = MsgSpec {
        peer_id: peer(0, 801),
        namespace: 1,
        id: 11,
        timestamp: 1001,
    };
    let g_hole = MsgSpec {
        peer_id: peer(1, 802),
        namespace: 0,
        id: 20,
        timestamp: 1002,
    };
    let c_cloud = MsgSpec {
        peer_id: peer(2, 803),
        namespace: 0,
        id: 30,
        timestamp: 1003,
    };
    let s_msg = MsgSpec {
        peer_id: peer(3, 804),
        namespace: 2,
        id: 40,
        timestamp: 1004,
    };

    let m_shared: u64 = 9001;
    let m_sole: u64 = 9002;
    let m_embed: u64 = 9003;

    let u_body = msg_body(
        u_cloud,
        "user-cloud",
        true,
        0b0101,
        &[m_embed],
        &[m_shared, m_sole],
    );
    let u_local_body = msg_body(u_local, "user-local", false, 0b0100, &[], &[]);
    let g_hole_body = msg_hole_body(g_hole, 15, 0b0100);
    let c_body = msg_body(c_cloud, "chan-cloud", false, 0b0100, &[], &[m_shared]);
    let s_body = msg_body(s_msg, "secret-msg", false, 0b0100, &[], &[m_shared]);

    let u_chat_key = chat_key_v15(0, 0, u_cloud.timestamp, 0, u_cloud.id, u_cloud.peer_id, 1);
    let c_chat_key = chat_key_v15(0, 0, c_cloud.timestamp, 0, c_cloud.id, c_cloud.peer_id, 1);
    let s_chat_key = chat_key_v15(
        0,
        u16::MAX - 1,
        s_msg.timestamp,
        2,
        s_msg.id,
        s_msg.peer_id,
        1,
    );
    let s_hole_key = chat_key_v15(0, 0, 500, 2, 1, s_msg.peer_id, 2);

    let s_chat_val = index_bytes(2, s_msg.id as i32, s_msg.timestamp as i32);
    let s_idx_val = chat_index_v15(
        Some((2, s_msg.id as i32, s_msg.timestamp as i32)),
        3,
        Some(u16::MAX - 1),
        None,
    );

    let u_gid = hex(&[
        u_cloud.peer_id.to_le_bytes().as_slice(),
        0_u32.to_le_bytes().as_slice(),
    ]
    .concat());
    let u_init = format!("{}01", peer_key(u_cloud.peer_id));
    let c_init = format!("{}01", peer_key(c_cloud.peer_id));
    let s_init = format!("{}01", peer_key(s_msg.peer_id));

    run_step(
        "P3M-19TO20",
        19,
        json!([
            [
                HISTORY_INDEX,
                u_cloud.index_key(),
                u_cloud.index_value(false)
            ],
            [
                HISTORY_INDEX,
                u_local.index_key(),
                u_local.index_value(false)
            ],
            [HISTORY_INDEX, g_hole.index_key(), g_hole.index_value(true)],
            [
                HISTORY_INDEX,
                c_cloud.index_key(),
                c_cloud.index_value(false)
            ],
            [HISTORY_INDEX, s_msg.index_key(), s_msg.index_value(false)],
            [HISTORY, u_cloud.key_v19(), u_body],
            [HISTORY, u_local.key_v19(), u_local_body],
            [HISTORY, g_hole.key_v19(), g_hole_body],
            [HISTORY, c_cloud.key_v19(), c_body],
            [HISTORY, s_msg.key_v19(), s_body],
            [GLOBAL_IDS, format!("{:016x}", u_cloud.id), u_gid],
            [TAGS, u_cloud.tag_key_v19(1), ""],
            [TAGS, u_cloud.tag_key_v19(4), ""],
            [TAGS, u_local.tag_key_v19(4), ""],
            [TAGS, g_hole.tag_key_v19(4), ""],
            [TAGS, c_cloud.tag_key_v19(4), ""],
            [TAGS, s_msg.tag_key_v19(4), ""],
            [GLOBAL_TAGS, u_cloud.global_tag_key(1), ""],
            [GLOBAL_TAGS, u_cloud.global_tag_key(4), ""],
            [LOCAL_TAGS, u_cloud.local_tag_key(1), ""],
            [LOCAL_TAGS, u_cloud.local_tag_key(2), ""],
            [MEDIA, media_key(m_shared), direct_media(m_shared, 3)],
            [MEDIA, media_key(m_sole), direct_media(m_sole, 1)],
            [MEDIA, media_key(m_embed), u_cloud.media_reference()],
            [
                CHAT_INDEX,
                peer_key(u_cloud.peer_id),
                chat_index_v15(Some((0, 10, 1000)), 2, None, None)
            ],
            [
                CHAT_INDEX,
                peer_key(c_cloud.peer_id),
                chat_index_v15(Some((0, 30, 1003)), 2, None, None)
            ],
            [CHAT_INDEX, peer_key(s_msg.peer_id), s_idx_val],
            [CHAT_LIST, u_chat_key, index_bytes(0, 10, 1000)],
            [CHAT_LIST, c_chat_key, index_bytes(0, 30, 1003)],
            [CHAT_LIST, s_chat_key, s_chat_val],
            [CHAT_LIST, s_hole_key, ""],
            [HISTORY_METADATA, u_init, ""],
            [HISTORY_METADATA, c_init, ""],
            [HISTORY_METADATA, s_init, ""],
            [HISTORY_METADATA, "00", ""]
        ]),
        json!([
            [HISTORY, u_cloud.key_v19()],
            [HISTORY, u_local.key_v19()],
            [HISTORY, g_hole.key_v19()],
            [HISTORY, c_cloud.key_v19()],
            [HISTORY, s_msg.key_v19()],
            [GLOBAL_IDS, format!("{:016x}", u_cloud.id)],
            [TAGS, u_cloud.tag_key_v19(1)],
            [TAGS, u_local.tag_key_v19(4)],
            [TAGS, g_hole.tag_key_v19(4)],
            [TAGS, c_cloud.tag_key_v19(4)],
            [TAGS, s_msg.tag_key_v19(4)],
            [GLOBAL_TAGS, u_cloud.global_tag_key(1)],
            [LOCAL_TAGS, u_cloud.local_tag_key(1)],
            [MEDIA, media_key(m_shared)],
            [MEDIA, media_key(m_sole)],
            [MEDIA, media_key(m_embed)],
            [CHAT_LIST, u_chat_key],
            [CHAT_LIST, c_chat_key],
            [CHAT_LIST, s_chat_key],
            [CHAT_LIST, s_hole_key],
            [CHAT_INDEX, peer_key(c_cloud.peer_id)],
            [CHAT_INDEX, peer_key(s_msg.peer_id)],
            [HISTORY_METADATA, u_init],
            [HISTORY_METADATA, c_init],
            [HISTORY_METADATA, s_init],
            [HISTORY_METADATA, "00"],
            [HISTORY_METADATA, "08"]
        ]),
        json!([-3333, 0]),
        json!([
            null,
            u_local_body,
            null,
            c_body,
            s_body,
            null,
            null,
            "",
            null,
            "",
            "",
            null,
            null,
            direct_media(m_shared, 2),
            null,
            null,
            null,
            null,
            s_chat_val,
            null,
            null,
            s_idx_val,
            null,
            "",
            "",
            null,
            ""
        ]),
    );
}

#[test]
fn p3mig_upgrade_20to21_clears_all_cloud_including_channels_with_start_and_end_progress() {
    let c_cloud = MsgSpec {
        peer_id: peer(2, 901),
        namespace: 0,
        id: 50,
        timestamp: 2000,
    };
    let c_local = MsgSpec {
        peer_id: peer(2, 901),
        namespace: 1,
        id: 51,
        timestamp: 2001,
    };
    let u_cloud = MsgSpec {
        peer_id: peer(0, 902),
        namespace: 0,
        id: 52,
        timestamp: 2002,
    };
    let s_msg = MsgSpec {
        peer_id: peer(3, 903),
        namespace: 2,
        id: 53,
        timestamp: 2003,
    };

    let m_shared: u64 = 9101;
    let m_chan_sole: u64 = 9102;

    let c_body = msg_body(
        c_cloud,
        "chan-cloud",
        false,
        0b0010,
        &[],
        &[m_shared, m_chan_sole],
    );
    let c_local_body = msg_body(c_local, "chan-local", false, 0b0010, &[], &[]);
    let u_body = msg_body(u_cloud, "user-cloud", false, 0b0010, &[], &[]);
    let s_body = msg_body(s_msg, "secret-keep", false, 0b0010, &[], &[m_shared]);

    let c_init = format!("{}01", peer_key(c_cloud.peer_id));
    let s_init = format!("{}01", peer_key(s_msg.peer_id));
    let s_chat_key = chat_key_v15(0, 0, s_msg.timestamp, 2, s_msg.id, s_msg.peer_id, 1);
    let s_chat_val = index_bytes(2, s_msg.id as i32, s_msg.timestamp as i32);

    run_step(
        "P3M-20TO21",
        20,
        json!([
            [
                HISTORY_INDEX,
                c_cloud.index_key(),
                c_cloud.index_value(false)
            ],
            [
                HISTORY_INDEX,
                c_local.index_key(),
                c_local.index_value(false)
            ],
            [
                HISTORY_INDEX,
                u_cloud.index_key(),
                u_cloud.index_value(false)
            ],
            [HISTORY_INDEX, s_msg.index_key(), s_msg.index_value(false)],
            [HISTORY, c_cloud.key_v19(), c_body],
            [HISTORY, c_local.key_v19(), c_local_body],
            [HISTORY, u_cloud.key_v19(), u_body],
            [HISTORY, s_msg.key_v19(), s_body],
            [TAGS, c_cloud.tag_key_v19(2), ""],
            [TAGS, c_local.tag_key_v19(2), ""],
            [TAGS, u_cloud.tag_key_v19(2), ""],
            [TAGS, s_msg.tag_key_v19(2), ""],
            [MEDIA, media_key(m_shared), direct_media(m_shared, 2)],
            [MEDIA, media_key(m_chan_sole), direct_media(m_chan_sole, 1)],
            [CHAT_LIST, s_chat_key, s_chat_val],
            [HISTORY_METADATA, c_init, ""],
            [HISTORY_METADATA, s_init, ""],
            [HISTORY_METADATA, "00", ""]
        ]),
        json!([
            [HISTORY, c_cloud.key_v19()],
            [HISTORY, c_local.key_v19()],
            [HISTORY, u_cloud.key_v19()],
            [HISTORY, s_msg.key_v19()],
            [TAGS, c_cloud.tag_key_v19(2)],
            [TAGS, c_local.tag_key_v19(2)],
            [TAGS, u_cloud.tag_key_v19(2)],
            [TAGS, s_msg.tag_key_v19(2)],
            [MEDIA, media_key(m_shared)],
            [MEDIA, media_key(m_chan_sole)],
            [CHAT_LIST, s_chat_key],
            [HISTORY_METADATA, c_init],
            [HISTORY_METADATA, s_init],
            [HISTORY_METADATA, "00"],
            [HISTORY_METADATA, "08"]
        ]),
        json!([0, -3333, 0, 10000]),
        json!([
            null,
            c_local_body,
            null,
            s_body,
            null,
            "",
            null,
            "",
            direct_media(m_shared, 1),
            null,
            s_chat_val,
            null,
            "",
            null,
            ""
        ]),
    );
}

#[test]
fn p3mig_upgrade_21to22_standalone_returns_nil_bumps_version_and_preserves_all_tables() {
    let m = MsgSpec {
        peer_id: peer(3, 950),
        namespace: 2,
        id: 7,
        timestamp: 3000,
    };
    let body = msg_body(m, "standalone-msg", false, 0, &[], &[]);
    run_step(
        "P3M-21TO22",
        21,
        json!([
            [HISTORY, m.key_v19(), body],
            [CHAT_INDEX, peer_key(m.peer_id), "0000"],
            [PREFERENCES, "21", "beef2122"],
            [HISTORY_METADATA, "08", ""]
        ]),
        json!([
            [HISTORY, m.key_v19()],
            [CHAT_INDEX, peer_key(m.peer_id)],
            [PREFERENCES, "21"],
            [HISTORY_METADATA, "08"]
        ]),
        json!([]),
        json!([body, "0000", "beef2122", ""]),
    );
}

#[test]
fn p3mig_upgrade_22to23_rekeys_messages_and_tags_drops_temp_tables_and_reports_progress() {
    let m1 = MsgSpec {
        peer_id: peer(0, 1001),
        namespace: 0,
        id: 10,
        timestamp: 5000,
    };
    let m2 = MsgSpec {
        peer_id: peer(0, 1001),
        namespace: 1,
        id: 11,
        timestamp: 4000,
    };
    let m3 = MsgSpec {
        peer_id: peer(3, 1002),
        namespace: 2,
        id: 12,
        timestamp: 6000,
    };

    let b1 = msg_body(m1, "msg-one", false, 1, &[], &[]);
    let b2 = msg_body(m2, "msg-two", false, 4, &[], &[]);
    let b3 = msg_body(m3, "msg-three", false, 8, &[], &[]);

    run_step(
        "P3M-22TO23",
        22,
        json!([
            [HISTORY, m1.key_v19(), b1],
            [HISTORY, m2.key_v19(), b2],
            [HISTORY, m3.key_v19(), b3],
            [TAGS, m1.tag_key_v19(1), ""],
            [TAGS, m2.tag_key_v19(4), ""],
            [TAGS, m3.tag_key_v19(8), ""],
            [PREFERENCES, "22", "cafe2223"]
        ]),
        json!([
            [HISTORY, "count"],
            [TAGS, "count"],
            [TEMP_HISTORY, "count"],
            [TEMP_TAGS, "count"],
            [HISTORY, m1.key_v19()],
            [HISTORY, m2.key_v19()],
            [HISTORY, m3.key_v19()],
            [HISTORY, m1.key_v23()],
            [HISTORY, m2.key_v23()],
            [HISTORY, m3.key_v23()],
            [TAGS, m1.tag_key_v19(1)],
            [TAGS, m2.tag_key_v19(4)],
            [TAGS, m3.tag_key_v19(8)],
            [TAGS, m1.tag_key_v23(1)],
            [TAGS, m2.tag_key_v23(4)],
            [TAGS, m3.tag_key_v23(8)],
            [PREFERENCES, "22"]
        ]),
        json!([0, -1667, 0, 1667, 3333, 5000, 6667, 10000]),
        json!([3, 3, 0, 0, null, null, null, b1, b2, b3, null, null, null, "", "", "", "cafe2223"]),
    );
}

#[test]
fn p3mig_upgrade_23to24_schedules_unread_reindex_without_touching_group_sync_or_data() {
    let m = MsgSpec {
        peer_id: peer(0, 1101),
        namespace: 1,
        id: 21,
        timestamp: 7000,
    };
    let b = msg_body(m, "v23-msg", false, 2, &[], &[]);
    run_step(
        "P3M-23TO24",
        23,
        json!([
            [HISTORY, m.key_v23(), b],
            [TAGS, m.tag_key_v23(2), ""],
            [HISTORY_METADATA, "00", ""],
            [HISTORY_METADATA, "04", EMPTY_UNREAD_STATE],
            [PREFERENCES, "23", "feed2324"]
        ]),
        json!([
            [HISTORY, m.key_v23()],
            [TAGS, m.tag_key_v23(2)],
            [HISTORY_METADATA, "00"],
            [HISTORY_METADATA, "04"],
            [HISTORY_METADATA, "08"],
            [GROUP_STATS_SYNC, "0000000100000000"],
            [PREFERENCES, "23"]
        ]),
        json!([]),
        json!([b, "", "", EMPTY_UNREAD_STATE, "", null, "feed2324"]),
    );
}

#[test]
fn p3mig_upgrade_24to25_migrates_chat_list_inclusions_groups_pins_and_archive_sync() {
    let p_unspec = peer(0, 1201);
    let p_never_root = peer(0, 1202);
    let p_has_root = peer(0, 1203);
    let p_has_arch = peer(0, 1204);
    let p_has_hole_only = peer(0, 1205);
    let p_pin_root_ts = peer(0, 1206);
    let p_pin_arch_nots = peer(0, 1207);
    let p_unpin_arch_ts = peer(0, 1208);
    let p_pin_orphan = peer(0, 1209);

    let pin_a = u16::MAX - 1;
    let pin_b = u16::MAX - 3;

    let top_unspec = Some((0, 10, 8010));
    let top_has_root = Some((0, 30, 8030));
    let top_has_arch = Some((0, 40, 8040));
    let top_hole = Some((0, 50, 8050));
    let top_pin_arch = Some((0, 70, 8070));

    let k_never_root = chat_key_v15(0, 0, 8020, 0, 20, p_never_root, 1);
    let k_has_root = chat_key_v15(0, 0, 8030, 0, 30, p_has_root, 1);
    let k_has_arch = chat_key_v15(1, 0, 8040, 0, 40, p_has_arch, 1);
    let k_hole_only = chat_key_v15(1, 0, 8050, 0, 50, p_has_hole_only, 2);
    let k_pin_root = chat_key_v15(0, pin_a, 8060, 0, 0, p_pin_root_ts, 1);
    let k_pin_arch = chat_key_v15(1, pin_b, 8070, 0, 70, p_pin_arch_nots, 1);
    let k_unpin_arch = chat_key_v15(1, 0, 8080, 0, 0, p_unpin_arch_ts, 1);

    let idx_unspec = chat_index_v15(top_unspec, 0, None, None);

    run_step(
        "P3M-24TO25",
        24,
        json!([
            [CHAT_INDEX, peer_key(p_unspec), idx_unspec],
            [
                CHAT_INDEX,
                peer_key(p_never_root),
                chat_index_v15(None, 1, None, None)
            ],
            [
                CHAT_INDEX,
                peer_key(p_has_root),
                chat_index_v15(top_has_root, 2, None, None)
            ],
            [
                CHAT_INDEX,
                peer_key(p_has_arch),
                chat_index_v15(top_has_arch, 2, None, None)
            ],
            [
                CHAT_INDEX,
                peer_key(p_has_hole_only),
                chat_index_v15(top_hole, 2, None, None)
            ],
            [
                CHAT_INDEX,
                peer_key(p_pin_root_ts),
                chat_index_v15(None, 3, Some(pin_a), Some(8060))
            ],
            [
                CHAT_INDEX,
                peer_key(p_pin_arch_nots),
                chat_index_v15(top_pin_arch, 3, Some(pin_b), None)
            ],
            [
                CHAT_INDEX,
                peer_key(p_unpin_arch_ts),
                chat_index_v15(None, 3, None, Some(8080))
            ],
            [
                CHAT_INDEX,
                peer_key(p_pin_orphan),
                chat_index_v15(None, 3, Some(pin_a), Some(8090))
            ],
            [CHAT_LIST, k_never_root, ""],
            [CHAT_LIST, k_has_root, index_bytes(0, 30, 8030)],
            [CHAT_LIST, k_has_arch, index_bytes(0, 40, 8040)],
            [CHAT_LIST, k_hole_only, ""],
            [CHAT_LIST, k_pin_root, ""],
            [CHAT_LIST, k_pin_arch, index_bytes(0, 70, 8070)],
            [CHAT_LIST, k_unpin_arch, ""]
        ]),
        json!([
            [CHAT_INDEX, peer_key(p_unspec)],
            [CHAT_INDEX, peer_key(p_never_root)],
            [CHAT_INDEX, peer_key(p_has_root)],
            [CHAT_INDEX, peer_key(p_has_arch)],
            [CHAT_INDEX, peer_key(p_has_hole_only)],
            [CHAT_INDEX, peer_key(p_pin_root_ts)],
            [CHAT_INDEX, peer_key(p_pin_arch_nots)],
            [CHAT_INDEX, peer_key(p_unpin_arch_ts)],
            [CHAT_INDEX, peer_key(p_pin_orphan)],
            [HISTORY_METADATA, "08"],
            [GROUP_STATS_SYNC, "0000000100000000"],
            [GROUP_STATS_SYNC, "0000000000000000"]
        ]),
        json!([]),
        json!([
            idx_unspec,
            "0000",
            chat_index_v25_included(top_has_root, 0, None, 0),
            chat_index_v25_included(top_has_arch, 0, None, 1),
            format!("01{}00", index_bytes(0, 50, 8050)),
            chat_index_v25_included(None, pin_a, Some(8060), 0),
            chat_index_v25_included(top_pin_arch, pin_b, None, 1),
            chat_index_v25_included(None, 0, Some(8080), 1),
            "0000",
            "",
            "",
            null
        ]),
    );
}

#[test]
fn p3mig_step_by_step_chain_12to25_verifies_every_intermediate_version_and_progress() {
    let p_secret = peer(3, 1301);
    let p_cloud = peer(0, 1302);
    let pin0 = u16::MAX - 1;

    let legacy_secret_chat = legacy_chat_key_v14(pin0, 9000, 2, 15, p_secret, 1);
    let migrated_secret_chat = chat_key_v15(0, pin0, 9000, 2, 15, p_secret, 1);
    let legacy_cloud_chat = legacy_chat_key_v14(0, 9001, 0, 16, p_cloud, 1);
    let secret_top = (2, 15, 9000);
    let secret_top_bytes = index_bytes(2, 15, 9000);
    let rs_in = read_state_row(&[read_state_id_entry(0, 4, 3, 5, 1, false)]);
    let rs_out = read_state_row(&[read_state_id_entry(0, 4, 3, 5, 1, true)]);

    let expected_steps = json!([
        [12, "inplace", 13, []],
        [13, "inplace", 14, []],
        [14, "inplace", 15, []],
        [15, "inplace", 16, []],
        [16, "inplace", 17, []],
        [17, "inplace", 18, []],
        [18, "inplace", 19, [0]],
        [19, "inplace", 20, []],
        [20, "inplace", 21, [0, 10000]],
        [21, "standalone", 22, []],
        [22, "inplace", 23, [0, 10000]],
        [23, "inplace", 24, []],
        [24, "inplace", 25, []]
    ]);

    let mut rows = vec![];
    push(
        &mut rows,
        "P3M-CHAIN-STEP",
        json!([
            "p3mig",
            "step-chain",
            12,
            25,
            [
                [OP_LOG_MERGED_INDEX, "00000001", ""],
                [OP_LOG_ENTRIES, "00000001", "aa"],
                [NOTIFICATION_SETTINGS, peer_key(p_secret), "016e0001000000"],
                [CHAT_LIST, legacy_secret_chat, secret_top_bytes],
                [CHAT_LIST, legacy_cloud_chat, index_bytes(0, 16, 9001)],
                [
                    CHAT_INDEX,
                    peer_key(p_secret),
                    chat_index_v15(Some(secret_top), 3, Some(pin0), None)
                ],
                [
                    CHAT_INDEX,
                    peer_key(p_cloud),
                    chat_index_v15(Some((0, 16, 9001)), 2, None, None)
                ],
                [READ_STATE, peer_key(p_secret), rs_in],
                [
                    GLOBAL_IDS,
                    format!("{:016x}", 99_u64),
                    "000000000000000100000000"
                ],
                [PREFERENCES, "12", "12345678"]
            ],
            [
                [OP_LOG_MERGED_INDEX, "count"],
                [OP_LOG_ENTRIES, "count"],
                [NOTIFICATION_SETTINGS, peer_key(p_secret)],
                [CHAT_LIST, migrated_secret_chat],
                [CHAT_LIST, "count"],
                [CHAT_INDEX, peer_key(p_secret)],
                [CHAT_INDEX, peer_key(p_cloud)],
                [READ_STATE, peer_key(p_secret)],
                [GLOBAL_IDS, "count"],
                [HISTORY_METADATA, "04"],
                [HISTORY_METADATA, "08"],
                [GROUP_STATS_SYNC, "0000000100000000"],
                [PREFERENCES, "12"]
            ]
        ]),
        json!([
            expected_steps,
            25,
            4242,
            0,
            0,
            "0100000007000000016e0001000000",
            secret_top_bytes,
            1,
            chat_index_v25_included(Some(secret_top), pin0, None, 0),
            null,
            rs_out,
            0,
            EMPTY_UNREAD_STATE,
            "",
            "",
            "12345678"
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn p3mig_open_postbox_full_chain_12to25_upgrades_populated_store_and_reopens_cleanly() {
    let p_secret = peer(3, 1401);
    let p_cloud = peer(0, 1402);
    let pin0 = u16::MAX - 1;
    let legacy_secret_chat = legacy_chat_key_v14(pin0, 9100, 2, 25, p_secret, 1);
    let migrated_secret_chat = chat_key_v15(0, pin0, 9100, 2, 25, p_secret, 1);
    let legacy_secret_hole = legacy_chat_key_v14(0, 8000, 2, 1, p_secret, 2);
    let legacy_cloud_chat = legacy_chat_key_v14(0, 9101, 0, 26, p_cloud, 1);
    let secret_top = (2, 25, 9100);
    let secret_top_bytes = index_bytes(2, 25, 9100);
    let rs_in = read_state_row(&[read_state_id_entry(0, 8, 7, 9, 1, false)]);
    let rs_out = read_state_row(&[read_state_id_entry(0, 8, 7, 9, 1, true)]);

    let mut rows = vec![];
    push(
        &mut rows,
        "P3M-OPEN-12TO25",
        json!([
            "p3mig",
            "open-chain",
            12,
            [
                [OP_LOG_MERGED_INDEX, "01", ""],
                [OP_LOG_ENTRIES, "01", "ff"],
                [NOTIFICATION_SETTINGS, peer_key(p_secret), "016e0005000000"],
                [CHAT_LIST, legacy_secret_chat, secret_top_bytes],
                [CHAT_LIST, legacy_secret_hole, ""],
                [CHAT_LIST, legacy_cloud_chat, index_bytes(0, 26, 9101)],
                [
                    CHAT_INDEX,
                    peer_key(p_secret),
                    chat_index_v15(Some(secret_top), 3, Some(pin0), Some(9050))
                ],
                [
                    CHAT_INDEX,
                    peer_key(p_cloud),
                    chat_index_v15(Some((0, 26, 9101)), 2, None, None)
                ],
                [READ_STATE, peer_key(p_secret), rs_in],
                [
                    GLOBAL_IDS,
                    format!("{:016x}", 77_u64),
                    "000000000000000100000000"
                ],
                [PREFERENCES, "01", "a1b2c3"]
            ],
            [
                ["open", "owner", false],
                ["tx-get-pref", "01"],
                ["tx-put-pref", "02", "d4e5"],
                ["close"],
                [
                    "inspect",
                    [
                        [OP_LOG_MERGED_INDEX, "count"],
                        [OP_LOG_ENTRIES, "count"],
                        [NOTIFICATION_SETTINGS, peer_key(p_secret)],
                        [CHAT_LIST, migrated_secret_chat],
                        [CHAT_INDEX, peer_key(p_secret)],
                        [CHAT_INDEX, peer_key(p_cloud)],
                        [READ_STATE, peer_key(p_secret)],
                        [GLOBAL_IDS, "count"],
                        [GROUP_STATS_SYNC, "0000000100000000"],
                        [PREFERENCES, "01"],
                        [PREFERENCES, "02"]
                    ]
                ],
                ["open", "owner", false],
                ["tx-get-pref", "01"],
                ["tx-get-pref", "02"],
                ["close"]
            ]
        ]),
        json!([
            ["open", [0, 0, 10000, 0, 10000]],
            "a1b2c3",
            true,
            true,
            [
                25,
                7777,
                0,
                0,
                "0100000007000000016e0005000000",
                secret_top_bytes,
                chat_index_v25_included(Some(secret_top), pin0, Some(9050), 0),
                null,
                rs_out,
                0,
                "",
                "a1b2c3",
                "d4e5"
            ],
            ["open", []],
            "a1b2c3",
            "d4e5",
            true
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn p3mig_open_postbox_populated_chain_19to25_preserves_local_and_secret_history_through_rekey() {
    let u_cloud = MsgSpec {
        peer_id: peer(0, 1501),
        namespace: 0,
        id: 10,
        timestamp: 10000,
    };
    let u_local = MsgSpec {
        peer_id: peer(0, 1501),
        namespace: 1,
        id: 11,
        timestamp: 10001,
    };
    let g_hole = MsgSpec {
        peer_id: peer(1, 1502),
        namespace: 0,
        id: 20,
        timestamp: 10002,
    };
    let c_cloud = MsgSpec {
        peer_id: peer(2, 1503),
        namespace: 0,
        id: 30,
        timestamp: 10003,
    };
    let c_local = MsgSpec {
        peer_id: peer(2, 1503),
        namespace: 1,
        id: 31,
        timestamp: 10004,
    };
    let s_msg = MsgSpec {
        peer_id: peer(3, 1504),
        namespace: 2,
        id: 40,
        timestamp: 10005,
    };

    let m_shared: u64 = 9501;
    let m_sole: u64 = 9502;
    let m_embed: u64 = 9503;

    let u_cloud_body = msg_body(
        u_cloud,
        "drop-u-cloud",
        true,
        1,
        &[m_embed],
        &[m_shared, m_sole],
    );
    let u_local_body = msg_body(u_local, "keep-u-local", false, 4, &[], &[]);
    let g_hole_body = msg_hole_body(g_hole, 15, 4);
    let c_cloud_body = msg_body(c_cloud, "drop-c-cloud", false, 2, &[], &[m_shared]);
    let c_local_body = msg_body(c_local, "keep-c-local", false, 2, &[], &[]);
    let s_body = msg_body(s_msg, "keep-secret", false, 8, &[], &[m_shared]);

    let pin0 = u16::MAX - 1;
    let s_chat_key = chat_key_v15(0, pin0, s_msg.timestamp, 2, s_msg.id, s_msg.peer_id, 1);
    let s_hole_key = chat_key_v15(0, 0, 5000, 2, 1, s_msg.peer_id, 2);
    let s_top = (2, s_msg.id as i32, s_msg.timestamp as i32);
    let s_top_bytes = index_bytes(2, s_msg.id as i32, s_msg.timestamp as i32);

    let mut rows = vec![];
    push(
        &mut rows,
        "P3M-OPEN-19TO25",
        json!([
            "p3mig",
            "open-chain",
            19,
            [
                [
                    HISTORY_INDEX,
                    u_cloud.index_key(),
                    u_cloud.index_value(false)
                ],
                [
                    HISTORY_INDEX,
                    u_local.index_key(),
                    u_local.index_value(false)
                ],
                [HISTORY_INDEX, g_hole.index_key(), g_hole.index_value(true)],
                [
                    HISTORY_INDEX,
                    c_cloud.index_key(),
                    c_cloud.index_value(false)
                ],
                [
                    HISTORY_INDEX,
                    c_local.index_key(),
                    c_local.index_value(false)
                ],
                [HISTORY_INDEX, s_msg.index_key(), s_msg.index_value(false)],
                [HISTORY, u_cloud.key_v19(), u_cloud_body],
                [HISTORY, u_local.key_v19(), u_local_body],
                [HISTORY, g_hole.key_v19(), g_hole_body],
                [HISTORY, c_cloud.key_v19(), c_cloud_body],
                [HISTORY, c_local.key_v19(), c_local_body],
                [HISTORY, s_msg.key_v19(), s_body],
                [TAGS, u_cloud.tag_key_v19(1), ""],
                [TAGS, u_local.tag_key_v19(4), ""],
                [TAGS, g_hole.tag_key_v19(4), ""],
                [TAGS, c_cloud.tag_key_v19(2), ""],
                [TAGS, c_local.tag_key_v19(2), ""],
                [TAGS, s_msg.tag_key_v19(8), ""],
                [GLOBAL_TAGS, u_cloud.global_tag_key(1), ""],
                [LOCAL_TAGS, u_cloud.local_tag_key(1), ""],
                [MEDIA, media_key(m_shared), direct_media(m_shared, 3)],
                [MEDIA, media_key(m_sole), direct_media(m_sole, 1)],
                [MEDIA, media_key(m_embed), u_cloud.media_reference()],
                [CHAT_LIST, s_chat_key, s_top_bytes],
                [CHAT_LIST, s_hole_key, ""],
                [
                    CHAT_INDEX,
                    peer_key(s_msg.peer_id),
                    chat_index_v15(Some(s_top), 3, Some(pin0), None)
                ],
                [PREFERENCES, "19", "1925cafe"]
            ],
            [
                ["open", "owner", false],
                ["tx-get-msg", 0, 1501, 0, 10],
                ["tx-get-msg", 0, 1501, 1, 11],
                ["tx-get-msg", 2, 1503, 0, 30],
                ["tx-get-msg", 2, 1503, 1, 31],
                ["tx-get-msg", 3, 1504, 2, 40],
                ["tx-get-pref", "19"],
                ["close"],
                [
                    "inspect",
                    [
                        [HISTORY, "count"],
                        [HISTORY, u_local.key_v23()],
                        [HISTORY, c_local.key_v23()],
                        [HISTORY, s_msg.key_v23()],
                        [TAGS, "count"],
                        [TAGS, u_local.tag_key_v23(4)],
                        [TAGS, c_local.tag_key_v23(2)],
                        [TAGS, s_msg.tag_key_v23(8)],
                        [MEDIA, media_key(m_shared)],
                        [MEDIA, media_key(m_sole)],
                        [MEDIA, media_key(m_embed)],
                        [CHAT_INDEX, peer_key(s_msg.peer_id)],
                        [CHAT_LIST, s_chat_key],
                        [CHAT_LIST, s_hole_key]
                    ]
                ],
                ["open", "owner", false],
                ["tx-get-msg", 3, 1504, 2, 40],
                ["close"]
            ]
        ]),
        json!([
            [
                "open",
                [-3333, 0, 0, -3333, 10000, 0, -1667, 0, 1667, 3333, 5000, 6667, 10000]
            ],
            null,
            [11, 10001, "keep-u-local", 4],
            null,
            [31, 10004, "keep-c-local", 2],
            [40, 10005, "keep-secret", 8],
            "1925cafe",
            true,
            [
                25,
                7777,
                3,
                u_local_body,
                c_local_body,
                s_body,
                3,
                "",
                "",
                "",
                direct_media(m_shared, 1),
                null,
                null,
                chat_index_v25_included(Some(s_top), pin0, None, 0),
                s_top_bytes,
                null
            ],
            ["open", []],
            [40, 10005, "keep-secret", 8],
            true
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn p3mig_open_postbox_encrypted_chain_21to25_preserves_data_and_standalone_transition() {
    let m = MsgSpec {
        peer_id: peer(0, 1601),
        namespace: 1,
        id: 60,
        timestamp: 11000,
    };
    let b = msg_body(m, "enc-msg", false, 2, &[], &[]);

    let mut rows = vec![];
    push(
        &mut rows,
        "P3M-ENC-21TO25",
        json!([
            "p3mig",
            "open-chain",
            21,
            [
                [HISTORY_INDEX, m.index_key(), m.index_value(false)],
                [HISTORY, m.key_v19(), b],
                [TAGS, m.tag_key_v19(2), ""],
                [PREFERENCES, "aa", "e1e2e3"]
            ],
            [
                ["open", "owner", true],
                ["tx-get-pref", "aa"],
                ["tx-get-msg", 0, 1601, 1, 60],
                ["close"],
                [
                    "inspect",
                    [
                        [HISTORY, m.key_v23()],
                        [TAGS, m.tag_key_v23(2)],
                        [GROUP_STATS_SYNC, "0000000100000000"],
                        [PREFERENCES, "aa"]
                    ],
                    true
                ],
                ["open", "owner", true],
                ["tx-get-msg", 0, 1601, 1, 60],
                ["close"]
            ],
            true
        ]),
        json!([
            ["open", [0, -5000, 0, 10000]],
            "e1e2e3",
            [60, 11000, "enc-msg", 2],
            true,
            [25, 7777, b, "", "", "e1e2e3"],
            ["open", []],
            [60, 11000, "enc-msg", 2],
            true
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn p3mig_interrupted_uncommitted_upgrade_rolls_back_and_retries_cleanly_to_v25() {
    let m = MsgSpec {
        peer_id: peer(0, 1701),
        namespace: 1,
        id: 70,
        timestamp: 12000,
    };
    let b = msg_body(m, "retry-msg", false, 4, &[], &[]);

    let mut rows = vec![];
    push(
        &mut rows,
        "P3M-INTERRUPT",
        json!([
            "p3mig",
            "open-chain",
            22,
            [
                [HISTORY_INDEX, m.index_key(), m.index_value(false)],
                [HISTORY, m.key_v19(), b],
                [TAGS, m.tag_key_v19(4), ""],
                [PREFERENCES, "70", "aabb"]
            ],
            [
                ["uncommitted-upgrade", 22],
                [
                    "inspect",
                    [
                        [HISTORY, "count"],
                        [TAGS, "count"],
                        [HISTORY, m.key_v19()],
                        [HISTORY, m.key_v23()],
                        [TAGS, m.tag_key_v19(4)],
                        [TAGS, m.tag_key_v23(4)],
                        [PREFERENCES, "70"]
                    ]
                ],
                ["open", "owner", false],
                ["tx-get-msg", 0, 1701, 1, 70],
                ["tx-get-pref", "70"],
                ["close"],
                [
                    "inspect",
                    [
                        [HISTORY, "count"],
                        [TAGS, "count"],
                        [HISTORY, m.key_v19()],
                        [HISTORY, m.key_v23()],
                        [TAGS, m.tag_key_v23(4)],
                        [PREFERENCES, "70"]
                    ]
                ],
                ["open", "owner", false],
                ["tx-get-msg", 0, 1701, 1, 70],
                ["close"]
            ]
        ]),
        json!([
            [22, [0, -5000, 0, 10000]],
            [22, 7777, 1, 1, b, null, "", null, "aabb"],
            ["open", [0, -5000, 0, 10000]],
            [70, 12000, "retry-msg", 4],
            "aabb",
            true,
            [25, 7777, 1, 1, null, b, "", "aabb"],
            ["open", []],
            [70, 12000, "retry-msg", 4],
            true
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn p3mig_busy_exclusive_lock_blocks_temporary_open_and_subsequent_owner_migrates_cleanly() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P3M-BUSY",
        json!([
            "p3mig",
            "open-chain",
            23,
            [[PREFERENCES, "33", "beef33"]],
            [
                ["busy-open-attempt", "temporary"],
                ["inspect", [[PREFERENCES, "33"]]],
                ["open", "owner", false],
                ["tx-get-pref", "33"],
                ["close"],
                [
                    "inspect",
                    [[GROUP_STATS_SYNC, "0000000100000000"], [PREFERENCES, "33"]]
                ]
            ]
        ]),
        json!([
            [true, "error", [], true],
            [23, 7777, "beef33"],
            ["open", []],
            "beef33",
            true,
            [25, 7777, "", "beef33"]
        ]),
        json!([]),
    );
    super::phase3_storage_format::check_observed(rows, |reads| {
        let busy = reads[0].as_array().unwrap();
        assert_eq!(busy.len(), 4);
        let mut normalized = reads.to_vec();
        normalized[0] = json!([
            busy[0] == json!([true, true, true]),
            busy[1],
            busy[2],
            busy[3] == json!([true, true])
        ]);
        json!(normalized)
    });
}

#[test]
fn p3mig_corrupt_database_survives_non_owner_open_and_recreates_clean_v25_for_owner() {
    let corrupt_hex = "6e6f7420612073716c69746520646221";
    let mut rows = vec![];
    push(
        &mut rows,
        "P3M-CORRUPT",
        json!([
            "p3mig",
            "open-chain",
            24,
            [[PREFERENCES, "44", "1122"]],
            [
                ["corrupt-db", corrupt_hex],
                ["open", "non-owner", false],
                ["file-head", 16],
                ["open", "owner", false],
                ["tx-get-pref", "44"],
                ["tx-put-pref", "45", "9988"],
                ["close"],
                ["inspect", [[PREFERENCES, "44"], [PREFERENCES, "45"]], true],
                ["open", "owner", false],
                ["tx-get-pref", "45"],
                ["close"]
            ]
        ]),
        json!([
            true,
            ["error", []],
            corrupt_hex,
            ["open", []],
            null,
            true,
            true,
            [25, 0, null, "9988"],
            ["open", []],
            "9988",
            true
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn p3mig_temporary_reader_and_copy_modes_protect_legacy_store_until_owner_upgrades() {
    let m = MsgSpec {
        peer_id: peer(0, 1801),
        namespace: 1,
        id: 80,
        timestamp: 13000,
    };
    let b = msg_body(m, "copy-iso", false, 1, &[], &[]);

    let mut rows = vec![];
    push(
        &mut rows,
        "P3M-ISOLATE",
        json!([
            "p3mig",
            "open-chain",
            22,
            [
                [HISTORY_INDEX, m.index_key(), m.index_value(false)],
                [HISTORY, m.key_v19(), b],
                [PREFERENCES, "80", "5566"]
            ],
            [
                ["open", "temporary", false],
                ["open", "reader", false],
                ["inspect", [[HISTORY, m.key_v19()], [PREFERENCES, "80"]]],
                ["open", "copy", false],
                ["tx-get-msg", 0, 1801, 1, 80],
                ["tx-put-pref", "80", "9999"],
                ["close"],
                [
                    "inspect",
                    [
                        [HISTORY, m.key_v19()],
                        [HISTORY, m.key_v23()],
                        [PREFERENCES, "80"]
                    ]
                ],
                ["open", "owner", false],
                ["tx-get-msg", 0, 1801, 1, 80],
                ["tx-get-pref", "80"],
                ["close"],
                ["open", "temporary", false],
                ["tx-get-pref", "80"],
                ["close"],
                ["open", "reader", false],
                ["tx-get-msg", 0, 1801, 1, 80],
                ["close"]
            ]
        ]),
        json!([
            ["error", []],
            ["error", []],
            [22, 7777, b, "5566"],
            ["open", [0, -10000, 10000]],
            [80, 13000, "copy-iso", 1],
            true,
            true,
            [22, 7777, b, null, "5566"],
            ["open", [0, -10000, 10000]],
            [80, 13000, "copy-iso", 1],
            "5566",
            true,
            ["open", []],
            "5566",
            true,
            ["open", []],
            [80, 13000, "copy-iso", 1],
            true
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn p3mig_downgrade_future_and_unsupported_old_versions_rejected_by_temporary_without_drop() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P3M-VERSION-BOUNDS",
        json!([
            "p3mig",
            "open-chain",
            26,
            [[PREFERENCES, "26", "f00d"]],
            [
                ["open", "temporary", false],
                ["open", "reader", false],
                ["inspect", [[PREFERENCES, "26"]]]
            ]
        ]),
        json!([["error", []], ["error", []], [26, 7777, "f00d"]]),
        json!([]),
    );
    push(
        &mut rows,
        "P3M-VERSION-BOUNDS",
        json!([
            "p3mig",
            "open-chain",
            11,
            [[PREFERENCES, "11", "01d0"]],
            [
                ["open", "temporary", false],
                ["open", "reader", false],
                ["inspect", [[PREFERENCES, "11"]]]
            ]
        ]),
        json!([["error", []], ["error", []], [11, 7777, "01d0"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn p3mig_fresh_store_and_already_v25_idempotency_emit_zero_upgrade_progress() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P3M-IDEMPOTENT",
        json!([
            "p3mig",
            "open-chain",
            null,
            [[PREFERENCES, "01", "abcd"]],
            [
                ["inspect", [[PREFERENCES, "01"]]],
                ["open", "owner", false],
                ["tx-get-pref", "01"],
                ["tx-put-pref", "02", "ef01"],
                ["close"],
                ["inspect", [[PREFERENCES, "01"], [PREFERENCES, "02"]]],
                ["open", "owner", false],
                ["tx-get-pref", "01"],
                ["tx-get-pref", "02"],
                ["close"],
                ["open", "reader", false],
                ["tx-get-pref", "02"],
                ["close"]
            ]
        ]),
        json!([
            [null, 7777, "abcd"],
            ["open", []],
            "abcd",
            true,
            true,
            [25, 7777, "abcd", "ef01"],
            ["open", []],
            "abcd",
            "ef01",
            true,
            ["open", []],
            "ef01",
            true
        ]),
        json!([]),
    );
    check(rows);
}
