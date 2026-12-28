use serde_json::{json, Value};

type Bytes = Vec<u8>;
const IDS: &str = "account.getSavedMusicIds";
const SAVE: &str = "account.saveMusic";
const LOOKUP: &str = "users.getSavedMusicByID";
const PAGE: &str = "users.getSavedMusic";
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const SELF: i64 = 1000;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn vector(items: &[Bytes]) -> Bytes {
    let mut data = words(&[0x1cb5c415, items.len() as u32]);
    items.iter().for_each(|x| data.extend_from_slice(x));
    data
}
fn bytes(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn file(id: i64, title: &str, marker: u8) -> Value {
    json!({"id":id,"title":title,"marker":marker,"cloud":true})
}
fn plain(id: i64) -> Value {
    file(id, "Synthetic audio", 1)
}
fn local(id: i64) -> Value {
    json!({"id":id,"title":"Local only","marker":1,"cloud":false})
}
fn input_user(id: i64) -> Bytes {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}
fn input_document(id: i64, marker: u8, hash: i64) -> Bytes {
    [words(&[0x1abfb575]), long(id), long(hash), bytes(&[marker])].concat()
}
fn save(id: i64, marker: u8) -> Bytes {
    [
        words(&[0xb26732a9, 0]),
        input_document(id, marker, id + 2000),
    ]
    .concat()
}
fn save_after(id: i64, marker: u8, after: i64) -> Bytes {
    [
        words(&[0xb26732a9, 2]),
        input_document(id, marker, id + 2000),
        input_document(after, 1, after + 2000),
    ]
    .concat()
}
fn unsave(id: i64) -> Bytes {
    [words(&[0xb26732a9, 1]), input_document(id, 1, id + 2000)].concat()
}
fn document(id: i64, title: &str, marker: u8, hash: i64) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(hash),
        bytes(&[marker]),
        words(&[7200]),
        bytes(b"audio/ogg"),
        long(128),
        words(&[2]),
        vector(&[[
            words(&[0x9852f9c6, 3, 11]),
            bytes(title.as_bytes()),
            bytes(b"Fixture"),
        ]
        .concat()]),
    ]
    .concat()
}
fn doc(id: i64, title: &str) -> Bytes {
    document(id, title, 1, id + 2000)
}
fn empty_document(id: i64) -> Bytes {
    [words(&[0x36f8c871]), long(id)].concat()
}
fn page(count: u32, documents: &[Bytes]) -> Bytes {
    [words(&[0x34a2f297, count]), vector(documents)].concat()
}
fn not_modified(count: u32) -> Bytes {
    words(&[0xe3878aa4, count])
}
fn page_request(id: i64, offset: u32) -> Bytes {
    [
        words(&[0x788d7fe3]),
        input_user(id),
        words(&[offset, 32]),
        long(0),
    ]
    .concat()
}
fn lookup_request(user: i64, id: i64, marker: u8) -> Bytes {
    [
        words(&[0x7573a4e9]),
        input_user(user),
        vector(&[input_document(id, marker, id + 2000)]),
    ]
    .concat()
}
fn seed(files: Value, count: i64, ids: Value, preview: Value) -> Value {
    json!(["seed", {"files":files,"count":count,"ids":ids,"preview":preview,"cachedUser":true}])
}
fn check(cases: Vec<(Value, Value, Value, Value)>) {
    super::require_linked_backend();
    let mut inputs = vec![];
    let mut expected = vec![];
    for (replies, actions, trace, requests) in cases {
        let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
        inputs.push(json!({"replies":replies,"actions":actions,"methods":methods}));
        expected.push(json!({"trace":trace,"requests":requests}));
    }
    assert_eq!(
        crate::common::batch("linked-peers_saved_music", &inputs),
        expected
    );
}

#[test]
fn saved_ids_distinguish_absent_stored_not_modified_refused_failed_and_managed_refresh() {
    let answered = json!(["answered", null]);
    let stored = |ids: &[i64]| {
        [
            words(&[0x998d6636]),
            vector(&ids.iter().map(|x| long(*x)).collect::<Vec<_>>()),
        ]
        .concat()
    };
    let not_modified_ids = words(&[0x4fc81d6e]);
    let request = [words(&[0xe09d5faf]), long(0)].concat();
    check(vec![(
        json!({(IDS):[not_modified_ids, stored(&[9,7,9]), "USER_ID_INVALID", "FLOOD_WAIT_3", not_modified_ids, stored(&[]), stored(&[5])]}),
        json!([
            ["ids"],
            ["sync"],
            ["ids"],
            ["sync"],
            ["ids"],
            ["storedIds", [7, 9]],
            ["storedIds", [9, 7, 9]],
            ["sync"],
            ["sync"],
            ["sync"],
            ["ids"],
            ["keep"],
            ["ids"],
            ["managed", 7],
            ["ids"]
        ]),
        json!([
            null,
            answered,
            null,
            answered,
            [7, 9],
            [[9, 7, 9], true, false],
            [[9, 7, 9], true, true],
            "refused",
            "failed",
            answered,
            [7, 9],
            true,
            [],
            [5]
        ]),
        json!({(IDS): vec![request; 7]}),
    )]);
}

#[test]
fn lookup_by_id_requires_a_user_and_cloud_file_and_returns_only_the_first_document() {
    let requested = file(32, "Synthetic audio", 6);
    let refreshed = document(32, "Refreshed metadata", 8, 2032);
    check(vec![(
        json!({(LOOKUP):[
            page(2, &[refreshed.clone(), doc(33, "Other")]),
            page(2, &[empty_document(32), refreshed]),
            not_modified(2),
            "DOCUMENT_INVALID"
        ]}),
        json!([
            ["byId", ["group", 31], requested],
            ["byId", ["channel", 31], requested],
            ["byId", ["user", 31], local(32)],
            ["byId", ["user", 31], requested],
            ["byId", ["user", 31], requested],
            ["byId", ["user", 31], requested],
            ["byId", ["user", 31], requested]
        ]),
        json!([
            null,
            null,
            null,
            [32, "Refreshed metadata", 8, 2032],
            null,
            null,
            null
        ]),
        json!({(LOOKUP): vec![lookup_request(31, 32, 6); 4]}),
    )]);
}

#[test]
fn adding_moves_rows_counts_only_new_ids_and_updates_the_profile_preview() {
    let a = file(41, "A", 1);
    let b = file(42, "B", 1);
    let updated = file(42, "New B", 9);
    let new = file(44, "New", 1);
    let known = file(43, "Known remote", 1);
    let start = json!([[[[41, "A"], [42, "B"]], 8], [41, 42, 43, 43], 41, true]);
    check(vec![(
        json!({(SAVE):[words(&[NO]),"DOCUMENT_INVALID",words(&[YES]),words(&[YES]),words(&[YES])]}),
        json!([
            seed(json!([a, b]), 8, json!([41, 42, 43, 43]), a.clone()),
            ["add", updated, b, null],
            ["add", new, local(99), null],
            ["add", local(99), null, null],
            ["add", new, null, null],
            ["add", new, null, null],
            ["snapshot"],
            ["add", known, plain(45), null],
            ["snapshot"],
            ["add", updated, null, null],
            ["snapshot"],
            ["add", new, a, null],
            ["snapshot"]
        ]),
        json!([
            true,
            false,
            false,
            false,
            false,
            start,
            true,
            [
                [[[41, "A"], [42, "B"], [43, "Known remote"]], 8],
                [41, 42, 43],
                41,
                true
            ],
            true,
            [
                [[[42, "New B"], [41, "A"], [43, "Known remote"]], 8],
                [41, 42, 43],
                42,
                true
            ],
            true,
            [
                [
                    [[42, "New B"], [41, "A"], [44, "New"], [43, "Known remote"]],
                    9
                ],
                [41, 42, 43, 44],
                42,
                true
            ]
        ]),
        json!({(SAVE):[save(44,1),save(44,1),save_after(43,1,45),save(42,9),save_after(44,1,41)]}),
    )]);
}

#[test]
fn adding_without_cache_or_ids_only_sets_the_preview_when_the_file_goes_first() {
    check(vec![
        (
            json!({(SAVE):[words(&[YES]),words(&[YES])]}),
            json!([
                ["add", plain(12), plain(11), null],
                ["snapshot"],
                ["add", plain(13), null, null],
                ["snapshot"]
            ]),
            json!([
                true,
                [null, null, null, false],
                true,
                [null, null, null, false]
            ]),
            json!({(SAVE):[save_after(12,1,11),save(13,1)]}),
        ),
        (
            json!({(SAVE):[words(&[YES]),words(&[YES])]}),
            json!([
                ["seed", {"files":null,"count":0,"ids":[],"preview":null,"cachedUser":true}],
                ["add", plain(12), plain(11), null],
                ["snapshot"],
                ["add", plain(13), null, null],
                ["snapshot"]
            ]),
            json!([
                true,
                [null, [12], null, true],
                true,
                [null, [12, 13], 13, true]
            ]),
            json!({(SAVE):[save_after(12,1,11),save(13,1)]}),
        ),
    ]);
}

#[test]
fn removal_ignores_failures_and_promotes_the_next_row_only_when_the_preview_is_removed() {
    let unchanged = json!([
        [[[51, "Synthetic audio"], [52, "Synthetic audio"]], 5],
        [51, 52, 53],
        51,
        true
    ]);
    check(vec![(
        json!({(SAVE):["DOCUMENT_INVALID",words(&[NO]),words(&[YES]),words(&[YES]),words(&[YES]),words(&[YES])]}),
        json!([
            seed(
                json!([plain(51), plain(52)]),
                5,
                json!([51, 52, 53]),
                plain(51)
            ),
            ["remove", local(99), null],
            ["remove", plain(51), null],
            ["remove", plain(51), null],
            ["snapshot"],
            ["remove", plain(54), null],
            ["snapshot"],
            ["remove", plain(53), null],
            ["snapshot"],
            ["remove", plain(51), null],
            ["snapshot"],
            ["remove", plain(52), null],
            ["snapshot"]
        ]),
        json!([
            true,
            true,
            true,
            unchanged,
            true,
            unchanged,
            true,
            [
                [[[51, "Synthetic audio"], [52, "Synthetic audio"]], 4],
                [51, 52],
                51,
                true
            ],
            true,
            [[[[52, "Synthetic audio"]], 3], [52], 52, true],
            true,
            [[[], 2], [], null, true]
        ]),
        json!({(SAVE):[unsave(51),unsave(51),unsave(54),unsave(53),unsave(51),unsave(52)]}),
    )]);
}

#[test]
fn expired_references_reload_the_document_from_its_profile_and_fail_without_a_source() {
    let old = file(61, "Synthetic audio", 3);
    let refreshed = [words(&[0xb26732a9, 0]), input_document(61, 11, 9090)].concat();
    check(vec![(
        json!({
            (SAVE):["FILE_REFERENCE_EXPIRED",words(&[YES]),"FILE_REFERENCE_EXPIRED","FILE_REFERENCE_EXPIRED"],
            (LOOKUP):[page(1,&[document(61,"Refreshed",11,9090)]),page(1,&[doc(999,"Different document")])]
        }),
        json!([
            seed(json!([]), 0, json!([]), Value::Null),
            ["add", old, null, 62],
            ["snapshot"],
            ["add", old, null, 62],
            ["add", old, null, null],
            ["snapshot"]
        ]),
        json!([
            true,
            [[[[61, "Synthetic audio"]], 1], [61], 61, true],
            false,
            false,
            [[[[61, "Synthetic audio"]], 1], [61], 61, true]
        ]),
        json!({
            (SAVE):[save(61,3),refreshed,save(61,3),save(61,3)],
            (LOOKUP):[lookup_request(62,61,3),lookup_request(62,61,3)]
        }),
    )]);
}

#[test]
fn profile_paging_keeps_cached_rows_tracks_raw_offsets_and_merges_duplicates() {
    let initial = json!([[[71, "First"], [72, "Updated"]], 8, "more"]);
    let paged = json!([[[71, "First"], [72, "Refreshed"], [73, "Next"]], 8, "more"]);
    let requests: Vec<_> = [0, 0, 4, 4, 6, 0]
        .iter()
        .map(|offset| page_request(SELF, *offset))
        .collect();
    check(vec![(
        json!({(PAGE):[
            not_modified(9),
            page(8,&[doc(71,"First"),empty_document(99),doc(72,"Old"),doc(72,"Updated")]),
            "DOCUMENT_INVALID",
            page(8,&[doc(72,"Refreshed"),doc(73,"Next")]),
            page(8,&[]),
            page(1,&[doc(74,"Replacement"),doc(75,"Extra")])
        ]}),
        json!([
            ["users", [SELF]],
            seed(json!([file(70, "Cached", 1)]), 9, json!([]), Value::Null),
            ["context", "own", SELF],
            ["wait", "own", "more", [70]],
            ["loadMore", "own"],
            ["wait", "own", "more", [71, 72]],
            ["snapshot"],
            ["observe", "own"],
            ["loadMore", "own"],
            ["waitRequests", PAGE, 3],
            ["wait", "own", "more", [71, 72]],
            ["updates"],
            ["loadMore", "own"],
            ["wait", "own", "more", [71, 72, 73]],
            ["snapshot"],
            ["loadMore", "own"],
            ["wait", "own", "end", [71, 72, 73]],
            ["loadMore", "own"],
            ["current", "own"],
            ["reload", "own"],
            ["wait", "own", "end", [74, 75]],
            ["snapshot"]
        ]),
        json!([
            [[[70, "Cached"]], 9, "more"],
            initial,
            [[[[71, "First"], [72, "Updated"]], 8], [], null, true],
            initial,
            [
                initial,
                [[[71, "First"], [72, "Updated"]], 8, "loading"],
                initial
            ],
            paged,
            [[[[71, "First"], [72, "Updated"]], 8], [], null, true],
            [[[71, "First"], [72, "Refreshed"], [73, "Next"]], 8, "end"],
            [[[71, "First"], [72, "Refreshed"], [73, "Next"]], 8, "end"],
            [[[74, "Replacement"], [75, "Extra"]], 2, "end"],
            [[[[74, "Replacement"], [75, "Extra"]], 1], [], null, true]
        ]),
        json!({(PAGE):requests}),
    )]);
}

#[test]
fn a_peer_without_an_input_user_finishes_loading_without_a_request() {
    check(vec![(
        json!({}),
        json!([
            ["group", 8],
            ["context", "group", [8]],
            ["wait", "group", "more", []],
            ["release", "group"]
        ]),
        json!([[[], null, "more"]]),
        json!({(PAGE):[]}),
    )]);
}

#[test]
fn local_edits_invalidate_the_outstanding_page_and_reentrant_reload_supersedes_it() {
    check(vec![
        (
            json!({(PAGE):[]}),
            json!([
                ["users", [SELF]],
                seed(json!([file(81, "Cached", 1)]), 7, json!([81]), plain(81)),
                ["context", "own", SELF],
                ["wait", "own", "loading", [81]],
                ["waitRequests", PAGE, 1],
                ["contextAdd", "own", file(82, "Local", 1), plain(81), false],
                ["wait", "own", "more", [81, 82]],
                ["contextAdd", "own", file(82, "Renamed", 1), null, false],
                ["current", "own"],
                ["contextAdd", "own", plain(82), plain(82), false],
                ["snapshot"]
            ]),
            json!([
                [[[81, "Cached"]], 7, "loading"],
                true,
                [[[81, "Cached"], [82, "Local"]], 8, "more"],
                true,
                [[[82, "Renamed"], [81, "Cached"]], 8, "more"],
                true,
                [[[[81, "Cached"]], 7], [81], 81, true]
            ]),
            json!({(PAGE):[page_request(SELF,0)],(SAVE):[]}),
        ),
        (
            json!({(PAGE):[page(1,&[doc(83,"First answer")]),page(1,&[doc(84,"Reentrant")])]}),
            json!([
                ["users", [SELF]],
                ["context", "own", SELF],
                ["wait", "own", "end", [83]],
                ["reload", "own"],
                ["wait", "own", "end", [84]]
            ]),
            json!([
                [[[83, "First answer"]], 1, "end"],
                [[[84, "Reentrant"]], 1, "end"]
            ]),
            json!({(PAGE):[page_request(SELF,0),page_request(SELF,0)]}),
        ),
        (
            json!({(PAGE):[page(3,&[doc(85,"Kept")]),page(1,&[doc(86,"After")])]}),
            json!([
                ["users", [SELF]],
                ["context", "own", SELF],
                ["wait", "own", "more", [85]],
                ["reentrantReload", "own"],
                ["wait", "own", "end", [86]]
            ]),
            json!([[[[85, "Kept"]], 3, "more"], [[[86, "After"]], 1, "end"]]),
            json!({(PAGE):[page_request(SELF,0),page_request(SELF,0)]}),
        ),
    ]);
}

#[test]
fn concurrent_and_cancelled_edits_reconcile_with_one_reload() {
    check(vec![
        (
            json!({
                (PAGE):[page(2,&[doc(91,"A"),doc(92,"B")]),page(1,&[doc(92,"B retained")])],
                (SAVE):["DOCUMENT_INVALID",words(&[YES])]
            }),
            json!([
                ["users", [SELF]],
                seed(json!([plain(91), plain(92)]), 2, json!([91, 92]), plain(91)),
                ["context", "own", SELF],
                ["wait", "own", "end", [91, 92]],
                ["observe", "own"],
                [
                    "concurrent",
                    "own",
                    [["add", plain(93)], ["remove", plain(91)]]
                ],
                ["wait", "own", "end", [92]],
                ["updates"],
                ["snapshot"]
            ]),
            json!([
                [[[91, "A"], [92, "B"]], 2, "end"],
                ["error", "done"],
                [[[92, "B retained"]], 1, "end"],
                [
                    [[[91, "A"], [92, "B"]], 2, "end"],
                    [[[93, "Synthetic audio"], [91, "A"], [92, "B"]], 3, "more"],
                    [[[93, "Synthetic audio"], [92, "B"]], 2, "more"],
                    [[[93, "Synthetic audio"], [92, "B"]], 2, "loading"],
                    [[[92, "B retained"]], 1, "end"]
                ],
                [[[[92, "B retained"]], 1], [92], 92, true]
            ]),
            json!({(SAVE):[save(93,1),unsave(91)],(PAGE):[page_request(SELF,0),page_request(SELF,0)]}),
        ),
        (
            json!({(PAGE):[page(1,&[doc(94,"Server")]),page(1,&[doc(94,"Server again")])]}),
            json!([
                ["users", [SELF]],
                ["context", "own", SELF],
                ["wait", "own", "end", [94]],
                ["cancelled", "own", plain(95), 1],
                ["wait", "own", "end", [94]],
                ["waitRequests", PAGE, 2],
                ["current", "own"]
            ]),
            json!([
                [[[94, "Server"]], 1, "end"],
                [[[94, "Server again"]], 1, "end"],
                [[[94, "Server again"]], 1, "end"]
            ]),
            json!({(SAVE):[save(95,1)],(PAGE):[page_request(SELF,0),page_request(SELF,0)]}),
        ),
    ]);
}

#[test]
fn foreign_profiles_keep_their_rows_and_released_contexts_still_run_held_edits() {
    check(vec![
        (
            json!({
                (PAGE):[page(1,&[doc(103,"Foreign track")])],
                (SAVE):[words(&[YES]),words(&[YES])]
            }),
            json!([
                ["users", [101]],
                seed(json!([plain(102)]), 1, json!([102]), plain(102)),
                ["context", "other", 101],
                ["wait", "other", "end", [103]],
                ["contextAdd", "other", plain(103), null, false],
                ["contextAdd", "other", plain(103), null, true],
                ["snapshot"],
                ["contextRemove", "other", plain(103)],
                ["snapshot"],
                ["current", "other"]
            ]),
            json!([
                [[[103, "Foreign track"]], 1, "end"],
                true,
                true,
                [
                    [[[103, "Synthetic audio"], [102, "Synthetic audio"]], 2],
                    [102, 103],
                    103,
                    true
                ],
                true,
                [[[[102, "Synthetic audio"]], 1], [102], 102, true],
                [[[103, "Foreign track"]], 1, "end"]
            ]),
            json!({(SAVE):[save(103,1),unsave(103)],(PAGE):[page_request(101,0)]}),
        ),
        (
            json!({(PAGE):[page(0,&[])],(SAVE):[words(&[YES])]}),
            json!([
                ["users", [SELF]],
                ["context", "own", SELF],
                ["wait", "own", "end", []],
                ["contextHold", "own", plain(104), null, true],
                ["release", "own"],
                ["held"],
                ["snapshot"]
            ]),
            json!([
                [[], 0, "end"],
                true,
                [[[[104, "Synthetic audio"]], 1], null, null, false]
            ]),
            json!({(SAVE):[save(104,1)],(PAGE):[page_request(SELF,0)]}),
        ),
    ]);
}
