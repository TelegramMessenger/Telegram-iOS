use serde_json::{json, Value};

type Bytes = Vec<u8>;
const LIST: &str = "contacts.getBlocked";
const BLOCK: &str = "contacts.block";
const UNBLOCK: &str = "contacts.unblock";
const SET: &str = "contacts.setBlocked";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(items: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn no() -> Bytes {
    words(&[0xbc799737])
}
fn user(id: i64) -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text("Wire"),
    ]
    .concat()
}
fn peers(ids: &[i64]) -> [Bytes; 3] {
    let blocked = ids
        .iter()
        .map(|id| [words(&[0xe8fd8014, 0x59511722]), long(*id), words(&[7200])].concat())
        .collect();
    let users = ids.iter().filter(|id| **id < 90).map(|id| user(*id));
    [vector(blocked), vector(vec![]), vector(users.collect())]
}
fn all(ids: &[i64]) -> Bytes {
    [words(&[0x0ade1591]), peers(ids).concat()].concat()
}
fn slice(count: i32, ids: &[i64]) -> Bytes {
    [words(&[0xe1664194, count as u32]), peers(ids).concat()].concat()
}
fn get(flags: u32, offset: u32, limit: u32) -> Bytes {
    words(&[0x9a868f80, flags, offset, limit])
}
fn input(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn list(ids: &[i64]) -> Value {
    json!(ids.iter().map(|id| json!([0, id])).collect::<Vec<_>>())
}
fn state(more: bool, count: Value, ids: &[i64]) -> Value {
    json!([more, count, list(ids)])
}

fn case(replies: Value, actions: Value, trace: Value, requests: Value) -> (Value, Value) {
    (
        json!({"replies":replies,"actions":actions}),
        json!({"trace":trace,"requests":requests}),
    )
}
fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-auth_blocked", &inputs);
    for (index, (actual, expected)) in actual.into_iter().zip(expected).enumerate() {
        assert_eq!(actual, expected, "case {index}");
    }
}

#[test]
fn slices_advance_by_raw_count_and_merge_duplicates_in_first_position() {
    let actions = json!([
        ["open", false],
        ["load"],
        ["state"],
        ["load"],
        ["state"],
        ["load"],
        ["state"],
        ["load"],
        ["state"]
    ]);
    let trace = json!([
        state(true, json!(7), &[11, 12]),
        state(true, json!(7), &[11, 12, 13]),
        state(false, json!(7), &[11, 12, 13, 14]),
        state(false, json!(7), &[11, 12, 13, 14])
    ]);
    let slices = case(
        json!({(LIST):[slice(7, &[11, 99, 12, 11]), slice(7, &[12, 13]), slice(7, &[14])]}),
        actions,
        trace,
        json!({(LIST):[get(0, 0, 200), get(0, 4, 100), get(0, 6, 100)]}),
    );
    let complete = case(
        json!({(LIST):[all(&[21, 22])]}),
        json!([["open", true], ["state"], ["load"], ["state"]]),
        json!([
            state(false, json!(2), &[21, 22]),
            state(false, json!(2), &[21, 22])
        ]),
        json!({(LIST):[get(1, 0, 200)]}),
    );
    let short = case(
        json!({(LIST):[slice(-4, &[31]), slice(9, &[])]}),
        json!([["open", false], ["state"]]),
        json!([state(false, json!(1), &[31])]),
        json!({(LIST):[get(0, 0, 200)]}),
    );
    let empty = case(
        json!({(LIST):[slice(9, &[])]}),
        json!([["open", false], ["state"]]),
        json!([state(false, json!(9), &[])]),
        json!({(LIST):[get(0, 0, 200)]}),
    );
    let frozen = case(
        json!({(LIST):["FROZEN_METHOD_INVALID"]}),
        json!([["open", false], ["state"], ["load"], ["state"]]),
        json!([
            state(false, json!(null), &[]),
            state(false, json!(null), &[])
        ]),
        json!({(LIST):[get(0, 0, 200)]}),
    );
    check(vec![slices, complete, short, empty, frozen]);
}

#[test]
fn adding_and_removing_reloads_from_the_start_and_updates_cached_flags() {
    let cases = [false, true].map(|stories| {
        let flags = stories as u32;
        let marked = |value: bool| json!([value && !stories, value && stories]);
        let actions = json!([
            ["peers", [[0, 11], [0, 12], [1, 22]]],
            ["open", stories],
            ["state"],
            ["add", [0, 12]],
            ["state"],
            ["cached", [0, 12]],
            ["remove", [0, 11]],
            ["state"],
            ["cached", [0, 11]],
            ["add", [1, 22]],
            ["state"],
            ["cached", [1, 22]],
            ["add", [0, 99]],
            ["remove", [0, 99]],
            ["add", [0, 11]],
            ["add", [0, 11]],
            ["remove", [0, 12]],
            ["remove", [0, 12]],
            ["cached", [0, 12]]
        ]);
        let trace = json!([
            state(true, json!(3), &[11]),
            "ok",
            state(true, json!(4), &[12]),
            marked(true),
            "ok",
            state(true, json!(3), &[12]),
            marked(false),
            "ok",
            state(false, json!(4), &[]),
            null,
            "generic",
            "generic",
            "generic",
            "generic",
            "generic",
            "generic",
            marked(true)
        ]);
        let block = |peer: Bytes| [words(&[0x74cf44fe, flags]), peer].concat();
        let unblock = |peer: Bytes| [words(&[0xb550d328, flags]), peer].concat();
        let club = [words(&[0x35a95cb9]), long(22)].concat();
        case(
            json!({
                (LIST): [slice(3, &[11]), slice(4, &[12]), slice(3, &[12]), slice(4, &[])],
                (BLOCK): [yes(), yes(), no(), "BLOCK_FIXTURE"],
                (UNBLOCK): [yes(), no(), "UNBLOCK_FIXTURE"]
            }),
            actions,
            trace,
            json!({
                (LIST): vec![get(flags, 0, 200); 4],
                (BLOCK): [block(input(12)), block(club), block(input(11)), block(input(11))],
                (UNBLOCK): [unblock(input(11)), unblock(input(12)), unblock(input(12))]
            }),
        )
    });
    check(cases.to_vec());
}

#[test]
fn a_frozen_reload_keeps_the_locally_merged_list_and_count() {
    let block = |peer: Bytes| [words(&[0x74cf44fe, 0]), peer].concat();
    let unblock = |peer: Bytes| [words(&[0xb550d328, 0]), peer].concat();
    let club = [words(&[0x35a95cb9]), long(22)].concat();
    let frozen = "FROZEN_METHOD_INVALID";
    let counted = case(
        json!({
            (LIST): [json!(slice(3, &[11])), json!(frozen), json!(frozen), json!(frozen), json!(frozen), json!(frozen), json!(frozen)],
            (BLOCK): [yes(), yes(), yes(), yes()],
            (UNBLOCK): [yes(), yes()]
        }),
        json!([
            ["peers", [[0, 11], [0, 12], [1, 22]]],
            ["open", false],
            ["state"],
            ["add", [0, 12]],
            ["state"],
            ["add", [0, 11]],
            ["state"],
            ["remove", [0, 11]],
            ["state"],
            ["remove", [0, 11]],
            ["state"],
            ["add", [1, 22]],
            ["state"],
            ["add", [0, 11]],
            ["state"]
        ]),
        json!([
            state(true, json!(3), &[11]),
            "ok",
            state(false, json!(4), &[12, 11]),
            "ok",
            state(false, json!(4), &[12, 11]),
            "ok",
            state(false, json!(3), &[12]),
            "ok",
            state(false, json!(3), &[12]),
            "ok",
            [false, 4, [[1, 22], [0, 12]]],
            "ok",
            [false, 5, [[0, 11], [1, 22], [0, 12]]]
        ]),
        json!({
            (LIST): vec![get(0, 0, 200); 7],
            (BLOCK): [block(input(12)), block(input(11)), block(club), block(input(11))],
            (UNBLOCK): [unblock(input(11)), unblock(input(11))]
        }),
    );
    let uncounted = case(
        json!({
            (LIST): [frozen, frozen, frozen],
            (BLOCK): [yes()],
            (UNBLOCK): [yes()]
        }),
        json!([
            ["peers", [[0, 12]]],
            ["open", false],
            ["state"],
            ["add", [0, 12]],
            ["state"],
            ["remove", [0, 12]],
            ["state"]
        ]),
        json!([
            state(false, json!(null), &[]),
            "ok",
            state(false, json!(null), &[12]),
            "ok",
            state(false, json!(null), &[])
        ]),
        json!({
            (LIST): vec![get(0, 0, 200); 3],
            (BLOCK): [block(input(12))],
            (UNBLOCK): [unblock(input(12))]
        }),
    );
    check(vec![counted, uncounted]);
}

#[test]
fn replacing_the_list_validates_peers_and_clears_missing_user_flags() {
    let set = |flags: u32, ids: &[i64], limit: u32| {
        [
            words(&[0x94c65c76, flags]),
            vector(ids.iter().map(|id| input(*id)).collect()),
            words(&[limit]),
        ]
        .concat()
    };
    let cases = [false, true].map(|stories| {
        let flags = stories as u32;
        let marked = |value: bool| json!([value && !stories, value && stories]);
        let actions = json!([
            ["peers", [[0, 11], [0, 12], [0, 13], [3, 44]]],
            ["open", stories],
            ["state"],
            ["replace", [[0, 12], [0, 13], [0, 12]]],
            ["state"],
            ["cached", [0, 11]],
            ["cached", [0, 12]],
            ["cached", [0, 13]],
            ["replace", [[0, 99]]],
            ["replace", [[3, 44]]],
            ["replace", [[0, 11]]],
            ["replace", [[0, 11]]],
            ["state"],
            ["replace", []],
            ["state"],
            ["cached", [0, 12]]
        ]);
        let trace = json!([
            state(false, json!(1), &[11]),
            "ok",
            state(false, json!(2), &[12, 13]),
            marked(false),
            marked(true),
            marked(true),
            "generic",
            "generic",
            "generic",
            "generic",
            state(false, json!(2), &[12, 13]),
            "ok",
            state(false, json!(0), &[]),
            marked(false)
        ]);
        case(
            json!({
                (LIST): [all(&[11]), all(&[12, 13]), all(&[])],
                (SET): [yes(), no(), "SET_FIXTURE", yes()]
            }),
            actions,
            trace,
            json!({
                (LIST): vec![get(flags, 0, 200); 3],
                (SET): [set(flags, &[12, 13], 2), set(flags, &[11], 1), set(flags, &[11], 1), set(flags, &[], 0)]
            }),
        )
    });
    check(cases.to_vec());
}

#[test]
fn a_block_or_unblock_answered_after_the_list_is_released_still_completes() {
    let held = |bytes: Bytes| json!({ "held": bytes });
    let add = [words(&[0x74cf44fe, 0]), input(11)].concat();
    let drop = [words(&[0xb550d328, 0]), input(11)].concat();
    let adding = case(
        json!({ (LIST): [all(&[])], (BLOCK): [held(yes())] }),
        json!([
            ["peers", [[0, 11]]],
            ["open", false],
            ["state"],
            ["releasedAdd", [0, 11]],
            ["cached", [0, 11]]
        ]),
        json!([state(false, json!(0), &[]), "ok", [true, false]]),
        json!({ (LIST): [get(0, 0, 200)], (BLOCK): [add] }),
    );
    let removing = case(
        json!({ (LIST): [all(&[11])], (UNBLOCK): [held(yes())] }),
        json!([
            ["open", false],
            ["state"],
            ["releasedRemove", [0, 11]],
            ["cached", [0, 11]]
        ]),
        json!([state(false, json!(1), &[11]), "ok", [false, false]]),
        json!({ (LIST): [get(0, 0, 200)], (UNBLOCK): [drop] }),
    );
    check(vec![adding, removing]);
}
