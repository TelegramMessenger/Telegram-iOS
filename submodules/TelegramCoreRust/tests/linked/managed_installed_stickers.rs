use serde_json::{json, Map, Value};

type Bytes = Vec<u8>;
const ALL: &str = "messages.getAllStickers";
const MASKS: &str = "messages.getMaskStickers";
const EMOJI: &str = "messages.getEmojiStickers";
const SET: &str = "messages.getStickerSet";
const INSTALL: &str = "messages.installStickerSet";
const UNINSTALL: &str = "messages.uninstallStickerSet";
const TOGGLE: &str = "messages.toggleStickerSets";
const REORDER: &str = "messages.reorderStickerSets";
const DIFFERENCE: &str = "updates.getDifference";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn hash(values: &[i64]) -> i64 {
    let mut acc: u64 = 0;
    for value in values {
        acc ^= acc >> 21;
        acc ^= acc << 35;
        acc ^= acc >> 4;
        acc = acc.wrapping_add(*value as u64);
    }
    acc as i64
}
fn set(id: i64, title: &str, set_hash: u32) -> Bytes {
    [
        words(&[0x2dd14edc, 0]),
        long(id),
        long(id + 50),
        text(title),
        text(&format!("s{id}")),
        words(&[1, set_hash]),
    ]
    .concat()
}
fn plain(id: i64) -> Bytes {
    set(id, &format!("T{id}"), 10 * id as u32 + id as u32)
}
fn plain_hash(id: i64) -> i64 {
    11 * id
}
fn document(id: i64, premium: bool) -> Bytes {
    let mut data = [
        words(&[0x8fd4c4d8, if premium { 2 } else { 0 }]),
        long(id),
        long(id + 1000),
        vec![2, 3, 7, 0],
        words(&[7200]),
        text("image/webp"),
        long(150),
    ]
    .concat();
    if premium {
        data.extend(vector(&[[
            words(&[0xde33b094, 0]),
            text("f"),
            words(&[128, 128, 6144]),
        ]
        .concat()]));
    }
    data.extend(words(&[2]));
    data.extend(vector(&[[
        words(&[0x6319d612, 0]),
        text("🙂"),
        words(&[0xffb62b95]),
    ]
    .concat()]));
    data
}
fn emoticon(value: &str, ids: &[i64]) -> Bytes {
    let ids: Vec<_> = ids.iter().map(|id| long(*id)).collect();
    [words(&[0x12b299d4]), text(value), vector(&ids)].concat()
}
fn keyword(id: i64, values: &[&str]) -> Bytes {
    let values: Vec<_> = values.iter().map(|value| text(value)).collect();
    [words(&[0xfcfeb29c]), long(id), vector(&values)].concat()
}
fn full(info: Bytes, packs: &[Bytes], keywords: &[Bytes], documents: &[Bytes]) -> Bytes {
    [
        words(&[0x6e153f16]),
        info,
        vector(packs),
        vector(keywords),
        vector(documents),
    ]
    .concat()
}
fn single(id: i64) -> Bytes {
    full(
        plain(id),
        &[emoticon("😀", &[id * 100])],
        &[],
        &[document(id * 100, false)],
    )
}
fn item(id: i64, keys: &[&str]) -> Value {
    json!([id, "image/webp", keys])
}
fn resolved(id: i64) -> Value {
    json!([
        id,
        format!("T{id}"),
        plain_hash(id),
        [item(id * 100, &["😀"])]
    ])
}
fn seeded_pack(id: i64) -> Value {
    json!([
        id,
        format!("T{id}"),
        plain_hash(id),
        [[id * 100 + 7, "seeded", []]]
    ])
}
fn local(id: i64) -> Value {
    json!([plain(id), [id * 100 + 7]])
}
fn seed(namespace: &str, ids: &[i64]) -> Value {
    json!([
        "seed",
        namespace,
        ids.iter().map(|id| local(*id)).collect::<Vec<_>>()
    ])
}
fn op(namespace: &str, content: &str, ids: &[i64]) -> Value {
    json!(["op", namespace, content, ids, false])
}
fn run(namespace: &str) -> Value {
    json!(["run", namespace])
}
fn state(packs: Vec<Value>) -> Value {
    json!({"packs":packs,"log":[],"premium":[]})
}
fn pending(packs: Vec<Value>, base: &[i64], archived: &[i64]) -> Value {
    json!({"packs":packs,"log":[[base,archived,false]],"premium":[]})
}
fn all(sets: &[Bytes]) -> Bytes {
    [words(&[0xcdbbcebb]), long(5), vector(sets)].concat()
}
fn not_modified() -> Bytes {
    words(&[0xe86602c3])
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn installed() -> Bytes {
    words(&[0x38641628])
}
fn input(id: i64) -> Bytes {
    [words(&[0x9de7a269]), long(id), long(id + 50)].concat()
}
fn get_all(method: u32, hashes: &[i64]) -> Bytes {
    [words(&[method]), long(hash(hashes))].concat()
}
fn all_stickers(ids: &[i64]) -> Bytes {
    let hashes: Vec<_> = ids.iter().map(|id| plain_hash(*id)).collect();
    get_all(0xb8a0a1a8, &hashes)
}
fn get_set(id: i64) -> Bytes {
    [words(&[0xc8a0ec74]), input(id), words(&[0])].concat()
}
fn install(id: i64, archived: bool) -> Bytes {
    [
        words(&[0xc78fe460]),
        input(id),
        words(&[if archived { 0x997275b5 } else { 0xbc799737 }]),
    ]
    .concat()
}
fn uninstall(id: i64) -> Bytes {
    [words(&[0xf96e55de]), input(id)].concat()
}
fn toggle(flags: u32, ids: &[i64]) -> Bytes {
    let inputs: Vec<_> = ids.iter().map(|id| input(*id)).collect();
    [words(&[0xb5052fea, flags]), vector(&inputs)].concat()
}
fn reorder(flags: u32, ids: &[i64]) -> Bytes {
    let ids: Vec<_> = ids.iter().map(|id| long(*id)).collect();
    [words(&[0x78337739, flags]), vector(&ids)].concat()
}
fn route(entries: &[(i64, Value)]) -> Value {
    Value::Object(
        entries
            .iter()
            .map(|(id, value)| (id.to_string(), value.clone()))
            .collect(),
    )
}
fn singles(ids: &[i64]) -> Value {
    route(
        &ids.iter()
            .map(|id| (*id, json!(single(*id))))
            .collect::<Vec<_>>(),
    )
}

struct Case {
    replies: Value,
    routes: Value,
    actions: Value,
    trace: Value,
    requests: Vec<(&'static str, Vec<Bytes>)>,
}

fn check(cases: Vec<Case>) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases
        .iter()
        .map(|case| {
            let methods: Vec<_> = case.requests.iter().map(|x| x.0).collect();
            let mut replies = case.replies.clone();
            replies[DIFFERENCE] = json!([words(&[0x5d75a138, 1, 1])]);
            let core = case
                .actions
                .as_array()
                .unwrap()
                .iter()
                .any(|x| x[0] == "coreRun");
            let actions: Vec<Value> = case
                .actions
                .as_array()
                .unwrap()
                .iter()
                .map(|x| {
                    if x[0] == "coreRun" {
                        run(x[1].as_str().unwrap())
                    } else {
                        x.clone()
                    }
                })
                .collect();
            json!({
                "core":core,
                "replies":replies,
                "routes":case.routes,
                "actions":actions,
                "methods":methods
            })
        })
        .collect();
    let actual = crate::common::batch("linked-managed_installed_stickers", &inputs);
    for (mut actual, case) in actual.into_iter().zip(cases) {
        if let Some(requests) = actual["requests"].as_object_mut() {
            for (method, payloads) in requests.iter_mut() {
                let mut data: Vec<Bytes> = serde_json::from_value(payloads.clone()).unwrap();
                if method == TOGGLE {
                    for payload in data.iter_mut() {
                        let mut inputs: Vec<Bytes> =
                            payload[16..].chunks(20).map(<[u8]>::to_vec).collect();
                        inputs.sort();
                        *payload = [payload[..16].to_vec(), inputs.concat()].concat();
                    }
                }
                if method == SET || method == INSTALL {
                    data.sort();
                }
                *payloads = json!(data);
            }
        }
        let requests: Map<String, Value> = case
            .requests
            .into_iter()
            .map(|(method, mut payloads)| {
                if method == SET || method == INSTALL {
                    payloads.sort();
                }
                (method.to_string(), json!(payloads))
            })
            .collect();
        assert_eq!(
            actual,
            json!({"trace":case.trace,"requests":requests}),
            "{}",
            case.actions
        );
    }
}

#[test]
fn first_sync_downloads_every_listed_set_with_emoticon_and_keyword_keys_and_premium_stickers() {
    let first = full(
        plain(1),
        &[emoticon("😀", &[101, 102]), emoticon("🔥", &[102])],
        &[keyword(101, &["k", "w"]), keyword(103, &["z"])],
        &[
            document(101, false),
            document(102, true),
            document(103, false),
        ],
    );
    let packs = vec![
        json!([
            1,
            "T1",
            11,
            [
                item(101, &["😀", "k", "w"]),
                item(102, &["😀", "🔥"]),
                item(103, &["z"])
            ]
        ]),
        resolved(2),
    ];
    check(vec![Case {
        replies: json!({(ALL):[all(&[plain(1), plain(2)])]}),
        routes: json!({(SET):route(&[(1, json!(first)), (2, json!(single(2)))])}),
        actions: json!([
            op("stickers", "sync", &[]),
            ["state", "stickers"],
            run("stickers"),
        ]),
        trace: json!([
            pending(vec![], &[], &[]),
            {"packs":packs,"log":[],"premium":[102]},
        ]),
        requests: vec![
            (ALL, vec![all_stickers(&[])]),
            (SET, vec![get_set(1), get_set(2)]),
        ],
    }]);
}

#[test]
fn unchanged_server_lists_store_nothing() {
    let case = |reply: Bytes| Case {
        replies: json!({(ALL):[reply]}),
        routes: json!({}),
        actions: json!([
            seed("stickers", &[1, 2]),
            op("stickers", "sync", &[]),
            run("stickers"),
        ]),
        trace: json!([state(vec![seeded_pack(1), seeded_pack(2)])]),
        requests: vec![(ALL, vec![all_stickers(&[1, 2])]), (SET, vec![])],
    };
    check(vec![case(not_modified()), case(all(&[plain(1), plain(2)]))]);
}

#[test]
fn server_changes_replace_changed_sets_drop_removed_ones_and_keep_items_of_failed_downloads() {
    check(vec![Case {
        replies: json!({(ALL):[all(&[plain(2), set(1, "New", 99), plain(4)])]}),
        routes: json!({(SET):route(&[
            (1, json!(full(set(1, "New", 99), &[], &[], &[document(150, false)]))),
            (4, json!("STICKERSET_INVALID")),
        ])}),
        actions: json!([
            seed("stickers", &[1, 2, 3]),
            op("stickers", "sync", &[]),
            run("stickers"),
            ["items", "stickers", [3, 4]],
        ]),
        trace: json!([
            state(vec![
                seeded_pack(2),
                json!([1, "New", 99, [item(150, &[])]]),
                json!([4, "T4", 44, []]),
            ]),
            [[], []],
        ]),
        requests: vec![
            (ALL, vec![all_stickers(&[1, 2, 3])]),
            (SET, vec![get_set(1), get_set(4)]),
        ],
    }]);
}

#[test]
fn not_modified_download_of_a_changed_set_leaves_it_without_items() {
    check(vec![Case {
        replies: json!({(ALL):[all(&[set(1, "T1", 99)])]}),
        routes: json!({(SET):route(&[(1, json!(words(&[0xd3f924eb])))])}),
        actions: json!([
            seed("stickers", &[1]),
            op("stickers", "sync", &[]),
            run("stickers"),
        ]),
        trace: json!([state(vec![json!([1, "T1", 99, []])])]),
        requests: vec![(ALL, vec![all_stickers(&[1])]), (SET, vec![get_set(1)])],
    }]);
}

#[test]
fn local_install_and_removal_are_refetched_then_uninstalled_installed_and_reordered() {
    let renamed = full(
        set(3, "Renamed", 34),
        &[emoticon("😀", &[300])],
        &[],
        &[document(300, true)],
    );
    check(vec![Case {
        replies: json!({
            (ALL):[all(&[plain(1), plain(2)])],
            (UNINSTALL):[yes()],
            (INSTALL):[installed()],
            (REORDER):[yes()],
        }),
        routes: json!({(SET):route(&[(3, json!(renamed))])}),
        actions: json!([
            seed("stickers", &[1, 2]),
            op("stickers", "sync", &[]),
            seed("stickers", &[3, 1]),
            run("stickers"),
        ]),
        trace: json!([{
            "packs":[[3, "Renamed", 34, [item(300, &["😀"])]], seeded_pack(1)],
            "log":[],
            "premium":[300]
        }]),
        requests: vec![
            (ALL, vec![get_all(0xb8a0a1a8, &[34, 11])]),
            (SET, vec![get_set(3), get_set(3)]),
            (UNINSTALL, vec![uninstall(2)]),
            (INSTALL, vec![install(3, false)]),
            (REORDER, vec![reorder(0, &[3, 1])]),
        ],
    }]);
}

#[test]
fn a_locally_added_set_whose_download_fails_keeps_its_items_and_refused_changes_are_ignored() {
    check(vec![Case {
        replies: json!({
            (ALL):[all(&[plain(1), plain(2)])],
            (UNINSTALL):["STICKERSET_INVALID"],
            (INSTALL):["STICKERSET_INVALID"],
            (REORDER):["INVALID"],
        }),
        routes: json!({(SET):route(&[(3, json!("STICKERSET_INVALID"))])}),
        actions: json!([
            seed("stickers", &[1, 2]),
            op("stickers", "sync", &[]),
            seed("stickers", &[3, 1]),
            run("stickers"),
        ]),
        trace: json!([state(vec![seeded_pack(3), seeded_pack(1)])]),
        requests: vec![
            (ALL, vec![all_stickers(&[3, 1])]),
            (SET, vec![get_set(3), get_set(3)]),
            (UNINSTALL, vec![uninstall(2)]),
            (INSTALL, vec![install(3, false)]),
            (REORDER, vec![reorder(0, &[3, 1])]),
        ],
    }]);
}

#[test]
fn archived_sets_are_archived_on_the_server_and_other_removals_uninstalled() {
    let case = |seeded: &[i64],
                archived: &[i64],
                toggles: Vec<Bytes>,
                installs: Vec<Bytes>,
                uninstalls: Vec<Bytes>| Case {
        replies: json!({
            (ALL):[all(&seeded.iter().map(|id| plain(*id)).collect::<Vec<_>>())],
            (TOGGLE):[yes(), yes()],
            (INSTALL):[installed()],
            (UNINSTALL):[yes()],
            (REORDER):[yes()],
        }),
        routes: json!({}),
        actions: json!([
            seed("stickers", seeded),
            op("stickers", "archive", archived),
            seed("stickers", &[1]),
            run("stickers"),
        ]),
        trace: json!([state(vec![seeded_pack(1)])]),
        requests: vec![
            (ALL, vec![all_stickers(&[1])]),
            (TOGGLE, toggles),
            (INSTALL, installs),
            (UNINSTALL, uninstalls),
            (REORDER, vec![reorder(0, &[1])]),
        ],
    };
    check(vec![
        case(
            &[1, 2, 3],
            &[2, 3],
            vec![toggle(2, &[2, 3])],
            vec![],
            vec![],
        ),
        case(
            &[1, 2, 3, 4],
            &[4],
            vec![toggle(1, &[2, 3])],
            vec![install(4, true)],
            vec![],
        ),
        case(
            &[1, 2, 3],
            &[3],
            vec![],
            vec![install(3, true)],
            vec![uninstall(2)],
        ),
    ]);
}

#[test]
fn refused_bulk_and_single_archive_calls_still_finish_the_sync() {
    let case = |seeded: &[i64], archived: &[i64], method: &str| Case {
        replies: json!({
            (ALL):[all(&seeded.iter().map(|id| plain(*id)).collect::<Vec<_>>())],
            (method):["STICKERSET_INVALID"],
            (REORDER):[yes()],
        }),
        routes: json!({}),
        actions: json!([
            seed("stickers", seeded),
            op("stickers", "archive", archived),
            seed("stickers", &[1]),
            run("stickers"),
        ]),
        trace: json!([state(vec![seeded_pack(1)])]),
        requests: vec![(REORDER, vec![reorder(0, &[1])])],
    };
    check(vec![
        case(&[1, 2, 3], &[2, 3], TOGGLE),
        case(&[1, 2, 3], &[], TOGGLE),
        case(&[1, 2], &[2], INSTALL),
    ]);
}

#[test]
fn install_that_archives_other_sets_drops_them_and_reports_their_count() {
    let covered = |id: i64| [words(&[0x6410a5d2]), plain(id), document(id, false)].concat();
    let multi = |id: i64| [words(&[0x3407e51b]), plain(id), vector(&[])].concat();
    let complete = |id: i64| {
        [
            words(&[0x40d13c0e]),
            plain(id),
            vector(&[]),
            vector(&[]),
            vector(&[]),
        ]
        .concat()
    };
    let bare = |id: i64| [words(&[0x77b15d1c]), plain(id)].concat();
    let archive = [
        words(&[0x35e410a8]),
        vector(&[covered(7), multi(8), complete(9), bare(10)]),
    ]
    .concat();
    let server: Vec<Bytes> = (6..=10).map(plain).collect();
    check(vec![Case {
        replies: json!({
            (ALL):[all(&server)],
            (INSTALL):[archive],
            (REORDER):[yes()],
        }),
        routes: json!({(SET):singles(&[5, 6, 7, 8, 9, 10])}),
        actions: json!([
            op("stickers", "sync", &[]),
            seed("stickers", &[5]),
            run("stickers"),
            ["events", "stickers"],
            ["items", "stickers", [7, 8, 9, 10]],
        ]),
        trace: json!([state(vec![resolved(6), resolved(5)]), [4], [[], [], [], []],]),
        requests: vec![
            (ALL, vec![all_stickers(&[5])]),
            (
                SET,
                vec![
                    get_set(5),
                    get_set(5),
                    get_set(6),
                    get_set(7),
                    get_set(8),
                    get_set(9),
                    get_set(10),
                ],
            ),
            (INSTALL, vec![install(5, false)]),
            (REORDER, vec![reorder(0, &[6, 5])]),
        ],
    }]);
}

#[test]
fn a_definite_refusal_of_the_list_ends_the_operation_without_changes() {
    check(vec![Case {
        replies: json!({(ALL):["FROZEN_METHOD_INVALID"]}),
        routes: json!({}),
        actions: json!([
            seed("stickers", &[1]),
            op("stickers", "sync", &[]),
            run("stickers"),
        ]),
        trace: json!([state(vec![seeded_pack(1)])]),
        requests: vec![(ALL, vec![all_stickers(&[1])])],
    }]);
}

#[test]
fn masks_and_emoji_use_their_own_list_requests_and_reorder_flags() {
    let case = |namespace: &str, method: &'static str, code: u32, flags: u32| Case {
        replies: json!({
            (method):[all(&[plain(1), plain(2)])],
            (REORDER):[yes()],
        }),
        routes: json!({}),
        actions: json!([
            seed(namespace, &[1, 2]),
            op(namespace, "sync", &[]),
            seed(namespace, &[2, 1]),
            run(namespace),
        ]),
        trace: json!([state(vec![seeded_pack(2), seeded_pack(1)])]),
        requests: vec![
            (method, vec![get_all(code, &[22, 11])]),
            (REORDER, vec![reorder(flags, &[2, 1])]),
        ],
    };
    check(vec![
        case("masks", MASKS, 0x640f82b8, 1),
        case("emoji", EMOJI, 0xfbfca18f, 2),
    ]);
}

#[test]
fn sets_changed_while_the_list_or_the_last_call_is_pending_restart_the_sync_from_fresh_state() {
    check(vec![
        Case {
            replies: json!({
                (ALL):[{"held":all(&[plain(1)])}, all(&[plain(1), plain(2)])],
                (REORDER):[yes()],
            }),
            routes: json!({(SET):singles(&[2])}),
            actions: json!([
                seed("stickers", &[1]),
                op("stickers", "sync", &[]),
                ["run", "stickers", {"method":ALL,"seed":[local(1), local(2)]}],
            ]),
            trace: json!([state(vec![seeded_pack(1), resolved(2)])]),
            requests: vec![
                (ALL, vec![all_stickers(&[1]), all_stickers(&[1, 2])]),
                (SET, vec![get_set(2)]),
                (REORDER, vec![reorder(0, &[1, 2])]),
            ],
        },
        Case {
            replies: json!({
                (ALL):[all(&[plain(1), plain(2)]), all(&[plain(1), plain(2)])],
                (REORDER):[{"held":yes()}, yes()],
            }),
            routes: json!({(SET):singles(&[1])}),
            actions: json!([
                seed("stickers", &[1, 2]),
                op("stickers", "sync", &[]),
                seed("stickers", &[2, 1]),
                ["run", "stickers", {"method":REORDER,"seed":[local(1), local(2)]}],
            ]),
            trace: json!([state(vec![seeded_pack(1), seeded_pack(2)])]),
            requests: vec![
                (ALL, vec![all_stickers(&[2, 1]), all_stickers(&[1, 2])]),
                (REORDER, vec![reorder(0, &[2, 1]), reorder(0, &[1, 2])]),
            ],
        },
    ]);
}

#[test]
fn pending_operation_keeps_its_base_while_archive_marks_accumulate_and_clear() {
    check(vec![Case {
        replies: json!({}),
        routes: json!({}),
        actions: json!([
            seed("stickers", &[1, 2, 3, 4]),
            op("stickers", "archive", &[2, 3]),
            ["state", "stickers"],
            seed("stickers", &[1]),
            op("stickers", "archive", &[3, 4]),
            ["state", "stickers"],
            op("stickers", "add", &[3]),
            ["state", "stickers"],
            ["op", "stickers", "remove", [2], true],
            ["state", "stickers"],
            ["opForeign", "stickers"],
            ["current", "stickers"],
            ["current", "masks"],
            ["current", "emoji"],
        ]),
        trace: json!([
            pending(
                (1..=4).map(seeded_pack).collect(),
                &[1, 2, 3, 4],
                &[2, 3]
            ),
            pending(vec![seeded_pack(1)], &[1, 2, 3, 4], &[2, 3, 4]),
            pending(vec![seeded_pack(1)], &[1, 2, 3, 4], &[2, 4]),
            {"packs":[seeded_pack(1)],"log":[[[1, 2, 3, 4], [4], true]],"premium":[]},
            [1, 2, 3, 4],
            null,
            null
        ]),
        requests: vec![],
    }]);
}

#[test]
fn server_answers_move_the_base_of_pending_operations() {
    let note = |kind: &str, ids: &[i64], other: &[i64]| json!(["note", "masks", kind, ids, other]);
    check(vec![Case {
        replies: json!({}),
        routes: json!({}),
        actions: json!([
            note("installed", &[9], &[]),
            seed("masks", &[1, 2, 3]),
            op("masks", "sync", &[]),
            note("installed", &[9], &[]),
            note("installed", &[2], &[]),
            ["current", "masks"],
            note("removed", &[1, 8], &[]),
            ["current", "masks"],
            note("reordered", &[3, 7, 9], &[]),
            ["current", "masks"],
            note("listed", &[5, 2, 3, 6], &[5]),
            ["current", "masks"],
            ["move", "masks", [4, 1]],
            ["current", "masks"],
        ]),
        trace: json!([[9, 1, 2, 3], [9, 2, 3], [3, 9, 2], [5, 2, 3], [4, 1]]),
        requests: vec![],
    }]);
}

#[test]
fn disposing_the_loop_cancels_the_running_request_and_keeps_the_operation() {
    check(vec![Case {
        replies: json!({}),
        routes: json!({}),
        actions: json!([
            seed("emoji", &[1]),
            op("emoji", "sync", &[]),
            ["hang", "emoji", EMOJI],
        ]),
        trace: json!([pending(vec![seeded_pack(1)], &[1], &[])]),
        requests: vec![(EMOJI, vec![get_all(0xfbfca18f, &[11])])],
    }]);
}

#[test]
fn core_path_runs_each_namespace_once_the_account_is_idle() {
    let case = |namespace: &str, method: &'static str, code: u32| Case {
        replies: json!({
            (method):[not_modified()],
        }),
        routes: json!({}),
        actions: json!([
            seed(namespace, &[1]),
            op(namespace, "sync", &[]),
            ["coreRun", namespace],
        ]),
        trace: json!([state(vec![seeded_pack(1)])]),
        requests: vec![(method, vec![get_all(code, &[11])])],
    };
    check(vec![
        case("stickers", ALL, 0xb8a0a1a8),
        case("masks", MASKS, 0x640f82b8),
        case("emoji", EMOJI, 0xfbfca18f),
    ]);
}
