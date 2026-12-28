use serde_json::{json, Value};

const FULL: &str = "messages.getEmojiKeywords";
const DIFFERENCE: &str = "messages.getEmojiKeywordsDifference";
const EN: i64 = -513_998_906;
const CAT: i64 = -2_207_608_490_897_301_968;
const BIG_CAT: i64 = -2_207_608_491_280_990_963;
const BIGCAT: i64 = -2_207_608_489_148_584_357;
const SUN: i64 = -2_207_608_488_876_811_004;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}

fn text(value: &str) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    out.resize((out.len() + 3) & !3, 0);
    out
}

fn keyword(id: u32, value: &str, emoticons: &[&str]) -> Vec<u8> {
    [
        words(&[id]),
        text(value),
        words(&[0x1cb5_c415, emoticons.len() as u32]),
        emoticons.iter().flat_map(|e| text(e)).collect(),
    ]
    .concat()
}

fn added(value: &str, emoticons: &[&str]) -> Vec<u8> {
    keyword(0xd5b3_b9f9, value, emoticons)
}

fn deleted(value: &str, emoticons: &[&str]) -> Vec<u8> {
    keyword(0x236d_f622, value, emoticons)
}

fn keywords(language: &str, from: u32, version: u32, records: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x5cc7_61bd]),
        text(language),
        words(&[from, version, 0x1cb5_c415, records.len() as u32]),
        records.concat(),
    ]
    .concat()
}

fn full_request(code: &str) -> String {
    hex(&[words(&[0x35a0_e062]), text(code)].concat())
}

fn difference_request(code: &str, version: u32) -> String {
    hex(&[words(&[0x1508_b6af]), text(code), words(&[version])].concat())
}

fn difference_empty() -> Vec<u8> {
    words(&[0x5d75_a138, 7200, 1])
}

fn key(value: &str) -> String {
    hex(&value
        .encode_utf16()
        .flat_map(|unit| unit.to_le_bytes())
        .collect::<Vec<u8>>())
}

fn run(replies: Value, actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    let input = json!({"replies": replies, "methods": [FULL, DIFFERENCE], "actions": actions});
    crate::common::batch("linked-synch_emoji", &[input])
        .pop()
        .unwrap()
}

#[test]
fn a_first_fetch_stores_only_keywords_with_emoticons_and_keeps_their_answer_positions() {
    let out = run(
        json!({FULL: [keywords("en", 0, 3, &[
            added("cat", &["a", "b"]),
            added("dog", &[]),
            deleted("fox", &["f"]),
            added("big cat", &["c"]),
        ])]}),
        vec![
            json!(["add", "en", null, null]),
            json!(["add", "en", "en", 9]),
            json!(["log", "emoji"]),
            json!(["start", "loop", "emoji", false]),
            json!(["waitLog", "emoji", 0]),
            json!(["waitVersion", "en", 3]),
            json!(["store", "en"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                [[["group", 513_998_906], 0, ["en", null, null]]],
                ["log", true],
                true,
                {
                    "infos": [["en", "en", 3, EN, true]],
                    "items": [
                        [0, CAT, EN, "cat", ["a", "b"], [key("cat")]],
                        [3, BIG_CAT, EN, "big cat", ["c"], [key("big"), key("cat")]]
                    ]
                }
            ],
            "requests": {FULL: [full_request("en")], DIFFERENCE: []}
        })
    );
}

#[test]
fn a_difference_merges_emoticons_drops_emptied_keywords_and_reindexes() {
    let out = run(
        json!({DIFFERENCE: [keywords("en", 3, 5, &[
            added("cat", &["b", "x", "x"]),
            deleted("dog", &["d"]),
            deleted("sun", &["zz"]),
            added("big cat", &["c"]),
            added("fox", &[]),
        ])]}),
        vec![
            json!([
                "seed",
                "en",
                "en",
                3,
                [["cat", ["a", "b"]], ["dog", ["d"]], ["sun", ["s"]]]
            ]),
            json!(["add", "en", "en", 3]),
            json!(["start", "loop", "emoji", false]),
            json!(["waitLog", "emoji", 0]),
            json!(["waitVersion", "en", 5]),
            json!(["store", "en"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                ["log", true],
                true,
                {
                    "infos": [["en", "en", 5, EN, true]],
                    "items": [
                        [0, CAT, EN, "cat", ["a", "b", "x"], ["01"]],
                        [1, SUN, EN, "sun", ["s"], ["03"]],
                        [2, BIGCAT, EN, "bigcat", ["c"], [key("bigcat")]]
                    ]
                }
            ],
            "requests": {FULL: [], DIFFERENCE: [difference_request("en", 3)]}
        })
    );
}

#[test]
fn a_difference_strips_spaces_from_added_keywords_only_so_a_spaced_one_is_a_separate_item() {
    let out = run(
        json!({DIFFERENCE: [keywords("en", 3, 5, &[
            added("big cat", &["e"]),
            deleted("big cat", &["c"]),
        ])]}),
        vec![
            json!([
                "seed",
                "en",
                "en",
                3,
                [["big cat", ["c"]], ["bigcat", ["d"]]]
            ]),
            json!(["add", "en", "en", 3]),
            json!(["start", "loop", "emoji", false]),
            json!(["waitLog", "emoji", 0]),
            json!(["waitVersion", "en", 5]),
            json!(["store", "en"]),
        ],
    );
    assert_eq!(
        out["trace"][2],
        json!({
            "infos": [["en", "en", 5, EN, true]],
            "items": [[0, BIGCAT, EN, "bigcat", ["d", "e"], ["02"]]]
        })
    );
}

#[test]
fn a_difference_at_the_requested_version_only_replaces_the_language_record() {
    let out = run(
        json!({DIFFERENCE: [keywords("en", 3, 3, &[added("fox", &["f"])])]}),
        vec![
            json!(["seed", "ru", "ru", 8, [["sun", ["s"]]]]),
            json!(["seed", "en", "old", 3, [["cat", ["a"]]]]),
            json!(["add", "en", "en", 3]),
            json!(["start", "loop", "emoji", false]),
            json!(["waitLog", "emoji", 0]),
            json!(["sleep", 100]),
            json!(["store", "en"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                ["log", true],
                {
                    "infos": [["en", "en", 3, EN, true], ["ru", "ru", 8, -1_703_180_530, false]],
                    "items": [[0, 1, EN, "cat", ["a"], ["01"]]]
                }
            ],
            "requests": {FULL: [], DIFFERENCE: [difference_request("en", 3)]}
        })
    );
}

#[test]
fn a_difference_for_another_language_code_loses_the_refetch_it_tries_to_queue() {
    for core in [false, true] {
        let out = run(
            json!({
                DIFFERENCE: [keywords("en-gb", 3, 4, &[added("fox", &["f"])])],
                "updates.getDifference": [difference_empty()],
            }),
            vec![
                json!(["seed", "en", "en", 3, [["cat", ["a"]]]]),
                json!(["add", "en", "en", 3]),
                json!(["start", "loop", "emoji", core]),
                json!(["waitLog", "emoji", 0]),
                json!(["sleep", 300]),
                json!(["log", "emoji"]),
                json!(["store", "en"]),
            ],
        );
        assert_eq!(
            out,
            json!({
                "trace": [
                    ["log", true],
                    [],
                    {
                        "infos": [["en", "en", 3, EN, false]],
                        "items": [[0, 1, EN, "cat", ["a"], ["01"]]]
                    }
                ],
                "requests": {FULL: [], DIFFERENCE: [difference_request("en", 3)]}
            }),
            "core {core}"
        );
    }
}

#[test]
fn a_bad_language_ends_the_fetch_and_a_server_failure_is_asked_again() {
    let out = run(
        json!({
            FULL: ["LANG_CODE_INVALID", [500, "INTERNAL"], keywords("en", 0, 2, &[])],
            DIFFERENCE: ["LANG_CODE_INVALID"],
        }),
        vec![
            json!(["start", "loop", "emoji", false]),
            json!(["add", "xx", null, null]),
            json!(["waitLog", "emoji", 0]),
            json!(["add", "en", null, null]),
            json!(["waitLog", "emoji", 0]),
            json!(["add", "yy", "yy", 4]),
            json!(["waitLog", "emoji", 0]),
            json!(["store", "en"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                ["log", true],
                ["log", true],
                ["log", true],
                {"infos": [["en", "en", 2, EN, true]], "items": []}
            ],
            "requests": {
                FULL: [full_request("xx"), full_request("en"), full_request("en")],
                DIFFERENCE: [difference_request("yy", 4)],
            }
        })
    );
}

#[test]
fn a_removed_or_stopped_fetch_is_abandoned_without_touching_the_store() {
    let out = run(
        json!({}),
        vec![
            json!(["start", "loop", "emoji", false]),
            json!(["add", "en", null, null]),
            json!(["waitRequests", FULL, 1]),
            json!(["remove", "emoji", 0]),
            json!(["waitLog", "emoji", 0]),
            json!(["add", "ru", null, null]),
            json!(["waitRequests", FULL, 2]),
            json!(["stop", "loop"]),
            json!(["log", "emoji"]),
            json!(["store", "ru"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                ["requests", FULL, true],
                ["log", true],
                ["requests", FULL, true],
                [[["group", 1_703_180_530], 0, ["ru", null, null]]],
                {"infos": [], "items": []}
            ],
            "requests": {FULL: [full_request("en"), full_request("ru")], DIFFERENCE: []}
        })
    );
}

#[test]
fn the_core_outbox_fetches_each_queued_language_and_drops_foreign_entries() {
    let out = run(
        json!({
            FULL: [keywords("en", 0, 6, &[added("cat", &["a"])])],
            "updates.getDifference": [difference_empty()],
        }),
        vec![
            json!(["alien"]),
            json!(["add", "en", null, null]),
            json!(["start", "loop", "emoji", true]),
            json!(["waitVersion", "en", 6]),
            json!(["waitLog", "emoji", 0]),
            json!(["store", "en"]),
        ],
    );
    assert_eq!(out["trace"][0], json!(true));
    assert_eq!(out["trace"][1], json!(["log", true]));
    assert_eq!(
        out["trace"][2],
        json!({
            "infos": [["en", "en", 6, EN, true]],
            "items": [[0, CAT, EN, "cat", ["a"], [key("cat")]]]
        })
    );
    assert_eq!(out["requests"][FULL], json!([full_request("en")]));
}

#[test]
fn a_transient_error_is_asked_again_and_a_full_fetch_replaces_the_stored_language() {
    let out = run(
        json!({
            FULL: [[500, "INTERNAL"], keywords("en", 0, 7, &[added("cat", &["a"])])],
            DIFFERENCE: [[500, "INTERNAL"], keywords("en", 7, 7, &[])]
        }),
        vec![
            json!(["seed", "en", "en", 2, [["old", ["o"]]]]),
            json!(["add", "en", null, null]),
            json!(["start", "loop", "emoji", false]),
            json!(["waitLog", "emoji", 0]),
            json!(["waitVersion", "en", 7]),
            json!(["store", "en"]),
            json!(["add", "en", "en", 7]),
            json!(["waitLog", "emoji", 0]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                ["log", true],
                true,
                {
                    "infos": [["en", "en", 7, EN, true]],
                    "items": [[0, CAT, EN, "cat", ["a"], [key("cat")]]]
                },
                ["log", true]
            ],
            "requests": {
                FULL: [full_request("en"), full_request("en")],
                DIFFERENCE: [difference_request("en", 7), difference_request("en", 7)]
            }
        })
    );
}
