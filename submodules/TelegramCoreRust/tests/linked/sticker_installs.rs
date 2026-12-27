use serde_json::{json, Value};

const INSTALL: &str = "messages.installStickerSet";
const REMOVE: &str = "messages.uninstallStickerSet";
const ARCHIVE: &str = "messages.getArchivedStickers";
const GET: &str = "messages.getStickerSet";
const INVALID: &str = "STICKERSET_INVALID";
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const LARGE: i64 = 9_007_199_254_740_993;
type Bytes = Vec<u8>;

fn case(replies: Value, actions: Value, trace: Value, rpc: Value) -> (Value, Value) {
    (
        json!({"media":{"dc":2,"hash":-52,"size":123,"mime":"image/webp"},"replies":replies,"actions":actions}),
        json!({"trace":trace,"rpc":rpc}),
    )
}

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-sticker_installs", &inputs);
    assert_eq!(actual.len(), expected.len());
    for ((result, want), input) in actual.iter().zip(expected).zip(inputs) {
        assert_eq!(result, &want, "{}", input["actions"]);
    }
}

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(id: i64) -> Bytes {
    id.to_le_bytes().to_vec()
}

fn text(s: &str) -> Bytes {
    let mut data = vec![u8::try_from(s.len()).unwrap()];
    data.extend(s.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}

fn vector(rows: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}

fn set(id: i64, title: &str, flags: u32, count: u32) -> Bytes {
    let mut bytes = words(&[0x2dd14edc, flags]);
    if flags & 1 != 0 {
        bytes.extend(words(&[7200]));
    }
    bytes.extend([long(id), long(-id), text(title), text(&format!("set_{id}"))].concat());
    if flags & 0x100 != 0 {
        bytes.extend(long(LARGE + 4));
    }
    bytes.extend(words(&[count, 703]));
    bytes
}

fn document(id: i64) -> Bytes {
    let file = [words(&[0x15590068]), text("fixture.webp")].concat();
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(-52),
        vec![3, 0, 128, 255],
        words(&[7200]),
        text("image/webp"),
        long(123),
        words(&[2]),
        vector(vec![file]),
    ]
    .concat()
}

fn empty(id: i64) -> Bytes {
    [words(&[0x36f8c871]), long(id)].concat()
}

fn emoji(s: &str, ids: &[i64]) -> Bytes {
    [
        words(&[0x12b299d4]),
        text(s),
        vector(ids.iter().copied().map(long).collect()),
    ]
    .concat()
}

fn keywords(id: i64, keys: &[&str]) -> Bytes {
    [
        words(&[0xfcfeb29c]),
        long(id),
        vector(keys.iter().copied().map(text).collect()),
    ]
    .concat()
}

fn covers() -> Bytes {
    vector(vec![
        [words(&[0x6410a5d2]), set(61, "Single", 2, 1), document(611)].concat(),
        [
            words(&[0x3407e51b]),
            set(62, "Multiple", 2, 3),
            vector(vec![empty(620), document(621), document(622)]),
        ]
        .concat(),
        [words(&[0x77b15d1c]), set(63, "Empty", 2, 1)].concat(),
        [
            words(&[0x40d13c0e]),
            set(64, "Full", 2, 3),
            vector(vec![emoji("🙂", &[641, 999])]),
            vector(vec![keywords(641, &["smile", "happy"])]),
            vector(vec![document(641), empty(640), document(642)]),
        ]
        .concat(),
    ])
}

fn covered(ns: i32, second_index: i32, keys: &[&str]) -> Value {
    json!([
        [
            [ns, 61, -61, "Single", "set_61", 703, 1, 0, null],
            [[0, 611, []]]
        ],
        [
            [ns, 62, -62, "Multiple", "set_62", 703, 3, 0, null],
            [[0, 621, []], [second_index, 622, []]]
        ],
        [[ns, 63, -63, "Empty", "set_63", 703, 1, 0, null], []],
        [
            [ns, 64, -64, "Full", "set_64", 703, 3, 0, null],
            [[0, 641, keys], [second_index, 642, []]]
        ]
    ])
}

fn pack(ns: i32, id: i64, title: &str, file: i64) -> Value {
    json!([
        [ns, id, -id, title, format!("local_{id}"), 10, 1, 0, null],
        [[0, file, []]]
    ])
}

fn input_id(id: i64, hash: i64) -> Bytes {
    [words(&[0x9de7a269]), long(id), long(hash)].concat()
}

fn install(id: i64) -> Bytes {
    [words(&[0xc78fe460]), input_id(id, -id), words(&[NO])].concat()
}

fn uninstall(id: i64) -> Bytes {
    [words(&[0xf96e55de]), input_id(id, -id)].concat()
}

fn lookup(reference: Bytes) -> Bytes {
    [words(&[0xc8a0ec74]), reference, words(&[0])].concat()
}

#[test]
fn replacement_moves_to_front_without_touching_the_same_id_in_another_namespace() {
    check([(0, 8), (8, 1), (1, 0)].map(|(ns, other)| {
        let first = pack(ns, 4, "First", 401);
        let former = pack(ns, 5, "Former", 500);
        let last = pack(ns, 6, "Last", 601);
        let keep = pack(other, 5, "Other namespace", 599);
        let replacement = json!([
            [ns, 5, -5, "Replacement", "local_5", 99, 2, 0, null],
            [[0, 506, ["🙂"]], [1, 507, ["party"]]]
        ]);
        case(
            json!({(INSTALL):[words(&[0x38641628])]}),
            json!([
                ["seed", ns, [first, former, last]],
                ["seed", other, [keep]],
                ["install", replacement],
                ["stored", ns],
                ["stored", other]
            ]),
            json!([["successful"], [replacement, first, last], [keep]]),
            json!({(INSTALL):[install(5)]}),
        )
    }));
}

#[test]
fn install_archive_decodes_all_four_cover_forms_and_removes_only_matching_stickers() {
    let a = pack(0, 67, "Keep A", 670);
    let b = pack(0, 68, "Keep B", 680);
    let other = pack(8, 61, "Keep Emoji", 999);
    let new = json!([
        [0, 70, -70, "New", "local_70", 10, 1, 0, null],
        [[0, 701, ["new"]]]
    ]);
    let reply = [words(&[0x35e410a8]), covers()].concat();
    check([case(
        json!({(INSTALL):[reply]}),
        json!([
            [
                "seed",
                0,
                [
                    pack(0, 64, "Full", 640),
                    a,
                    pack(0, 61, "Single", 610),
                    pack(0, 62, "Multiple", 620),
                    b
                ]
            ],
            ["seed", 8, [other]],
            ["install", new],
            ["stored", 0],
            ["stored", 8]
        ]),
        json!([[covered(0, 1, &[])], [new, a, b], [other]]),
        json!({(INSTALL):[install(70)]}),
    )]);
}

#[test]
fn archive_listing_uses_namespace_flags_and_indexes_full_cover_previews() {
    let reply = [words(&[0x4fcba9c8, 99]), covers()].concat();
    check([(0, 0), (1, 1), (2, 8)].map(|(kind, ns)| {
        let request = words(&[0x57f17692, kind, 0, 0, 200]);
        case(
            json!({(ARCHIVE):[reply,INVALID]}),
            json!([
                ["archived", kind],
                ["stored", ns],
                ["archived", kind],
                ["stored", ns]
            ]),
            json!([covered(ns, 0, &["🙂", "smile", "happy"]), [], [], []]),
            json!({(ARCHIVE):[request,request]}),
        )
    }));
}

#[test]
fn failed_install_and_unacknowledged_uninstall_keep_items_until_true() {
    let removed = pack(8, 5, "Remove emoji", 51);
    let retained = pack(8, 7, "Keep emoji", 71);
    let proposed = pack(8, 9, "Do not add", 91);
    let other = pack(0, 5, "Keep stickers", 501);
    let original = json!([removed, retained]);
    check([case(
        json!({(INSTALL):[INVALID],(REMOVE):[words(&[NO]),INVALID,words(&[YES]),words(&[YES])]}),
        json!([
            ["seed", 8, original],
            ["seed", 0, [other]],
            ["install", proposed],
            ["stored", 8],
            ["uninstall", removed],
            ["stored", 8],
            ["uninstall", removed],
            ["stored", 8],
            ["uninstall", removed],
            ["stored", 8],
            ["uninstall", proposed],
            ["stored", 8],
            ["stored", 0]
        ]),
        json!([
            "generic",
            original,
            true,
            original,
            true,
            original,
            true,
            [retained],
            true,
            [retained],
            [other]
        ]),
        json!({(INSTALL):[install(9)],(REMOVE):[uninstall(5),uninstall(5),uninstall(5),uninstall(9)]}),
    )]);
}

#[test]
fn archived_removal_leaves_matching_installation_intact_for_every_reply() {
    let keep = pack(0, 61, "Installed", 611);
    let remove = json!(["removeArchived", keep]);
    check([case(
        json!({(REMOVE):[words(&[YES]),words(&[NO]),INVALID]}),
        json!([
            ["seed", 0, [keep]],
            remove,
            ["stored", 0],
            remove,
            ["stored", 0],
            remove,
            ["stored", 0]
        ]),
        json!([true, [keep], true, [keep], true, [keep]]),
        json!({(REMOVE):vec![uninstall(61);3]}),
    )]);
}

#[test]
fn installed_id_short_circuits_but_name_uses_network_without_replacing_local_items() {
    let mut local = pack(0, LARGE, "Local", 700);
    local[1][0][2] = json!(["local"]);
    let remote = json!([
        [
            0,
            LARGE,
            -LARGE,
            "Remote",
            format!("set_{LARGE}"),
            703,
            1,
            0,
            null
        ],
        [[0, 701, []]]
    ]);
    let reply = [
        words(&[0x6e153f16]),
        set(LARGE, "Remote", 1, 1),
        vector(vec![]),
        vector(vec![]),
        vector(vec![document(701)]),
    ]
    .concat();
    let request = lookup([words(&[0x861cc8a0]), text("remote_pack")].concat());
    check([case(
        json!({(GET):[reply]}),
        json!([
            ["seed", 0, [local]],
            ["lookup", "id", LARGE, 51],
            ["requests", GET],
            ["lookup", "name", "remote_pack"],
            ["stored", 0]
        ]),
        json!([
            [["local", local, [700]]],
            [],
            [[
                "remote",
                remote,
                [701],
                true,
                [["image/webp", -52, [0, 128, 255]]]
            ]],
            [local]
        ]),
        json!({(GET):[request]}),
    )]);
}

#[test]
fn cold_lookup_keeps_large_ids_flags_document_order_and_combined_index_keys() {
    let indexed = LARGE + 2;
    let reply = [
        words(&[0x6e153f16]),
        set(LARGE, "Remote set", 0x0f8c, 3),
        vector(vec![emoji("🙂", &[indexed, 777]), emoji("🎈", &[indexed])]),
        vector(vec![
            keywords(777, &["unused"]),
            keywords(701, &["solo"]),
            keywords(indexed, &["happy", "party"]),
        ]),
        vector(vec![
            empty(700),
            document(indexed),
            document(701),
            document(702),
        ]),
    ]
    .concat();
    let info = json!([
        0,
        LARGE,
        -LARGE,
        "Remote set",
        format!("set_{LARGE}"),
        703,
        3,
        243,
        LARGE + 4
    ]);
    let rows = json!([
        [0, indexed, ["🙂", "🎈", "happy", "party"]],
        [1, 701, ["solo"]],
        [2, 702, []]
    ]);
    let files = vec![json!(["image/webp", -52, [0, 128, 255]]); 3];
    check([case(
        json!({(GET):[reply]}),
        json!([["lookup", "id", LARGE, -101], ["stored", 0]]),
        json!([
            [["remote", [info, rows], [indexed, 701, 702], false, files]],
            []
        ]),
        json!({(GET):[lookup(input_id(LARGE,-101))]}),
    )]);
}

#[test]
fn special_references_complete_without_values_and_invalid_names_report_errors() {
    let refs = [
        (json!(["lookup", "animatedEmoji"]), words(&[0x028703c8])),
        (
            json!(["lookup", "dice", "🎯"]),
            [words(&[0xe67f520e]), text("🎯")].concat(),
        ),
        (
            json!(["lookup", "animatedEmojiAnimations"]),
            words(&[0x0cde3739]),
        ),
        (json!(["lookup", "premiumGifts"]), words(&[0xc88b3b02])),
        (
            json!(["lookup", "emojiGenericAnimations"]),
            words(&[0x04c4d4ce]),
        ),
        (json!(["lookup", "iconStatusEmoji"]), words(&[0x29d0f5ee])),
        (
            json!(["lookup", "iconChannelStatusEmoji"]),
            words(&[0x49748553]),
        ),
        (json!(["lookup", "iconTopicEmoji"]), words(&[0x44c1f8e9])),
        (json!(["lookup", "tonGifts"]), words(&[0x1cf671a0])),
    ];
    let mut actions = Vec::new();
    let mut requests = Vec::new();
    let mut replies = vec![json!(words(&[0xd3f924eb])); refs.len()];
    let mut trace = vec![json!([]); refs.len()];
    for (action, reference) in refs {
        actions.push(action);
        requests.push(lookup(reference));
    }
    actions.push(json!(["lookup", "name", "missing"]));
    requests.push(lookup([words(&[0x861cc8a0]), text("missing")].concat()));
    replies.push(json!(INVALID));
    trace.push(json!("invalid"));
    check([case(
        json!({(GET):replies}),
        json!(actions),
        json!(trace),
        json!({(GET):requests}),
    )]);
}

#[test]
fn interactive_archive_delete_and_restore_merge_the_operation_and_reindex_undo_items() {
    check([(1, 1), (0, 0), (8, 2)].map(|(ns, operation)| {
        let one = pack(ns, 81, "One", 811);
        let two = pack(ns, 82, "Two", 821);
        let three = pack(ns, 83, "Three", 831);
        let mut restored = three.clone();
        restored[1] = json!([[0, 832, ["restore"]]]);
        let mut incoming = restored.clone();
        incoming[1][0][0] = json!(10);
        let base = json!([81, 82, 83]);
        case(
            json!({}),
            json!([
                ["seed", ns, [one, two, three]],
                ["archive", ns, [82, 83]],
                ["stored", ns],
                ["counts", ns, [82, 83]],
                ["operation", operation],
                ["delete", ns, [82]],
                ["operation", operation],
                ["add", incoming, 1, true],
                ["stored", ns],
                ["operation", operation]
            ]),
            json!([
                [1, [[0, 821, []]]],
                [one],
                [0, 0],
                [base, [82, 83], false],
                null,
                [base, [83], false],
                true,
                [one, restored],
                [base, [], true]
            ]),
            json!({}),
        )
    }));
}
