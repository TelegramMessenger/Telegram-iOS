use serde_json::{json, Value};

type Bytes = Vec<u8>;
const DIFFERENCE: &str = "langpack.getDifference";
const LANGUAGE: &str = "langpack.getLanguage";
const LANGUAGES: &str = "langpack.getLanguages";
const PACK: &str = "langpack.getLangPack";
const STRINGS: &str = "langpack.getStrings";
const COUNTRIES: &str = "help.getCountriesList";
const CONFIG: &str = "help.getConfig";
const TEST: &str = "help.test";
const UPDATES: &str = "updates.getDifference";

fn run(replies: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let empty = words(&[0x5d75a138, 7200, 1]);
    let inputs = [json!({"replies":replies,"routes":{UPDATES:{"value":empty}},"steps":steps})];
    let mut outputs = crate::common::batch("linked-resources_localization", &inputs);
    outputs.remove(0).as_array().unwrap().clone()
}
fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn text(value: &str) -> Bytes {
    let data = value.as_bytes();
    assert!(data.len() < 254);
    let mut result = vec![data.len() as u8];
    result.extend_from_slice(data);
    result.resize((result.len() + 3) & !3, 0);
    result
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn texts(items: &[&str]) -> Bytes {
    vector(&items.iter().map(|item| text(item)).collect::<Vec<_>>())
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|byte| format!("{byte:02x}")).collect()
}
fn reply(data: Bytes) -> Value {
    json!({ "value": data })
}
fn failure(code: i32, message: &str) -> Value {
    json!({"error":message,"code":code})
}
fn yes() -> Value {
    reply(words(&[0x997275b5]))
}
fn string(key: &str, value: &str) -> Bytes {
    [words(&[0xcad181f6]), text(key), text(value)].concat()
}
fn deleted(key: &str) -> Bytes {
    [words(&[0x2979eeb2]), text(key)].concat()
}
fn plural(key: &str) -> Bytes {
    [
        words(&[0x6c47ac9f, 0b10110]),
        text(key),
        text("one"),
        text("two"),
        text("many"),
        text("other"),
    ]
    .concat()
}
fn plural_entry(key: &str) -> Value {
    json!([key, null, "one", "two", null, "many", "other"])
}
fn difference_bytes(code: &str, from: u32, version: u32, strings: &[Bytes]) -> Bytes {
    [
        words(&[0xf385c1f6]),
        text(code),
        words(&[from, version]),
        vector(strings),
    ]
    .concat()
}
fn difference(code: &str, from: u32, version: u32, strings: &[Bytes]) -> Value {
    reply(difference_bytes(code, from, version, strings))
}
fn language_bytes(code: &str, base: Option<&str>, official: bool) -> Bytes {
    let flags = official as u32 | ((base.is_some() as u32) << 1);
    let mut data = [
        words(&[0xeeca5ce3, flags]),
        text(&format!("{code} name")),
        text(&format!("{code} native")),
        text(code),
    ]
    .concat();
    if let Some(base) = base {
        data.extend(text(base));
    }
    data.extend(text("pl"));
    data.extend(words(&[20, 10]));
    data.extend(text("https://translate"));
    data
}
fn info(code: &str, base: Option<&str>, official: bool) -> Value {
    json!([
        code,
        base,
        "pl",
        format!("{code} name"),
        format!("{code} native"),
        official,
        20,
        10,
        "https://translate"
    ])
}
fn saved(code: &str) -> Value {
    json!([
        code,
        null,
        null,
        format!("{code} title"),
        format!("{code} native"),
        false,
        2,
        1,
        "u"
    ])
}
fn difference_request(code: &str, from: u32) -> String {
    hex(&[words(&[0xcd984aa5]), text(""), text(code), words(&[from])].concat())
}
fn pack_request(code: &str) -> String {
    hex(&[words(&[0xf2f2330a]), text(""), text(code)].concat())
}
fn component(code: &str, name: &str, version: u32, entries: Value) -> Value {
    json!({"code":code,"name":name,"version":version,"plural":null,"entries":entries})
}
fn seed(primary: Value, secondary: Value) -> Value {
    json!({"op":"seedSettings","primary":primary,"secondary":secondary})
}
fn german() -> Value {
    component(
        "de",
        "Deutsch",
        3,
        json!([["keep", "k"], ["a", "1"], ["b", "2"]]),
    )
}
fn base() -> Value {
    component("de-base", "Base", 5, json!([["c", "3"]]))
}
fn op(name: &str) -> Value {
    json!({ "op": name })
}
fn start(core: bool) -> Value {
    json!({"op":"startSync","core":core})
}
fn requests(method: &str) -> Value {
    json!({"op":"requests","method":method})
}
fn await_count(method: &str, count: u32) -> Value {
    json!({"op":"await","method":method,"count":count})
}
fn pause(seconds: f64) -> Value {
    json!({"op":"pause","seconds":seconds})
}

#[test]
fn pending_operation_merges_both_components_and_leaves_the_log_empty() {
    let output = run(
        json!({DIFFERENCE:[
            difference("de", 3, 4, &[string("b", "20"), deleted("a"), plural("p")]),
            difference("de-base", 5, 6, &[string("c", "30")])
        ]}),
        vec![
            seed(german(), base()),
            start(false),
            op("addOperation"),
            op("settle"),
            op("settings"),
            requests(DIFFERENCE),
        ],
    );
    assert_eq!(output[0], json!(true));
    assert_eq!(
        output[1],
        json!([
            component(
                "de",
                "Deutsch",
                4,
                json!([["keep", "k"], ["b", "20"], ["a", ""], plural_entry("p")])
            ),
            component("de-base", "Base", 6, json!([["c", "30"]]))
        ])
    );
    assert_eq!(
        output[2],
        json!([
            difference_request("de", 3),
            difference_request("de-base", 5)
        ])
    );
}

#[test]
fn without_stored_settings_english_version_zero_is_polled_and_saved() {
    let output = run(
        json!({DIFFERENCE:[difference("en", 0, 7, &[string("x", "y")])]}),
        vec![
            op("settings"),
            start(false),
            op("addOperation"),
            op("settle"),
            op("settings"),
            requests(DIFFERENCE),
        ],
    );
    assert_eq!(output[0], json!(null));
    assert_eq!(output[1], json!(true));
    assert_eq!(
        output[2],
        json!([component("en", "English", 7, json!([["x", "y"]])), null])
    );
    assert_eq!(output[3], json!([difference_request("en", 0)]));
}

#[test]
fn a_stale_from_version_discards_the_whole_round_and_polls_again() {
    let output = run(
        json!({DIFFERENCE:[
            difference("de", 3, 4, &[string("lost", "1")]),
            difference("de-base", 9, 10, &[]),
            difference("de", 2, 4, &[string("lost", "2")]),
            difference("de-base", 5, 6, &[]),
            difference("de", 3, 8, &[string("a", "9")]),
            difference("de-base", 5, 6, &[string("d", "4")])
        ]}),
        vec![
            seed(german(), base()),
            start(false),
            op("addOperation"),
            op("settle"),
            op("settings"),
            requests(DIFFERENCE),
        ],
    );
    assert_eq!(
        output[1],
        json!([
            component(
                "de",
                "Deutsch",
                8,
                json!([["keep", "k"], ["b", "2"], ["a", "9"]])
            ),
            component("de-base", "Base", 6, json!([["c", "3"], ["d", "4"]]))
        ])
    );
    let round = [
        difference_request("de", 3),
        difference_request("de-base", 5),
    ];
    assert_eq!(
        output[2],
        json!([&round[0], &round[1], &round[0], &round[1], &round[0], &round[1]])
    );
}

#[test]
fn a_difference_for_another_language_downloads_the_whole_pack_then_polls_again() {
    let output = run(
        json!({
            DIFFERENCE:[
                difference("fr", 3, 4, &[]),
                difference("de", 11, 12, &[string("fresh", "2")])
            ],
            LANGUAGE:[reply(language_bytes("de", None, true))],
            PACK:[difference("de", 0, 11, &[string("fresh", "1")])],
            TEST:[failure(400, "METHOD_INVALID")]
        }),
        vec![
            seed(german(), json!(null)),
            start(false),
            op("addOperation"),
            op("settle"),
            op("settings"),
            requests(DIFFERENCE),
            requests(PACK),
            op("listState"),
        ],
    );
    assert_eq!(output[0], json!(true));
    assert_eq!(
        output[1],
        json!([
            {"code":"de","name":"de native","version":12,"plural":"pl","entries":[["fresh","2"]]},
            null
        ])
    );
    assert_eq!(
        output[2],
        json!([difference_request("de", 3), difference_request("de", 11)])
    );
    assert_eq!(output[3], json!([pack_request("de")]));
    assert_eq!(
        output[4],
        json!({"official":[],"saved":[info("de", None, true)]})
    );
}

#[test]
fn a_failed_full_download_drops_the_operation_and_keeps_the_settings() {
    let output = run(
        json!({
            DIFFERENCE:[difference("fr", 3, 4, &[])],
            LANGUAGE:[failure(400, "LANG_CODE_INVALID")]
        }),
        vec![
            seed(german(), json!(null)),
            start(false),
            op("addOperation"),
            op("settle"),
            op("settings"),
            requests(DIFFERENCE),
        ],
    );
    assert_eq!(output[0], json!(true));
    assert_eq!(output[1], json!([german(), null]));
    assert_eq!(output[2], json!([difference_request("de", 3)]));
}

#[test]
fn transient_errors_are_asked_again_and_definite_ones_end_the_operation() {
    let output = run(
        json!({DIFFERENCE:[
            failure(500, "INTERNAL"),
            failure(400, "LANG_PACK_INVALID")
        ]}),
        vec![
            seed(german(), json!(null)),
            start(false),
            op("addOperation"),
            op("settle"),
            op("settings"),
            requests(DIFFERENCE),
        ],
    );
    assert_eq!(output[0], json!(true));
    assert_eq!(output[1], json!([german(), null]));
    assert_eq!(
        output[2],
        json!([difference_request("de", 3), difference_request("de", 3)])
    );
}

#[test]
fn a_newer_operation_or_a_stopped_loop_abandons_the_request_in_flight() {
    let output = run(
        json!({}),
        vec![
            seed(german(), json!(null)),
            start(false),
            op("addOperation"),
            await_count(DIFFERENCE, 1),
            op("stopSync"),
            op("operations"),
            start(false),
            await_count(DIFFERENCE, 2),
            json!({"op":"enqueue","method":DIFFERENCE,"replies":[difference("de", 3, 4, &[])]}),
            op("addOperation"),
            op("settle"),
            op("settings"),
            requests(DIFFERENCE),
        ],
    );
    assert_eq!(output[0], json!(true));
    assert_eq!(output[1], json!(1));
    assert_eq!(output[2], json!(true));
    assert_eq!(output[3], json!(true));
    assert_eq!(
        output[4],
        json!([
            component(
                "de",
                "Deutsch",
                4,
                json!([["keep", "k"], ["a", "1"], ["b", "2"]])
            ),
            null
        ])
    );
    let request = difference_request("de", 3);
    assert_eq!(output[5], json!([&request, &request, &request]));
}

#[test]
fn the_core_outbox_runs_the_same_poll_for_a_pending_operation() {
    let output = run(
        json!({DIFFERENCE:[difference("de", 3, 4, &[string("a", "core")])]}),
        vec![
            seed(german(), json!(null)),
            start(true),
            op("core"),
            op("addOperation"),
            op("settle"),
            op("settings"),
            requests(DIFFERENCE),
        ],
    );
    assert_eq!(output[0], json!(true));
    assert_eq!(output[1], json!(true));
    assert_eq!(
        output[2],
        json!([
            component(
                "de",
                "Deutsch",
                4,
                json!([["keep", "k"], ["b", "2"], ["a", "core"]])
            ),
            null
        ])
    );
    assert_eq!(output[3], json!([difference_request("de", 3)]));
}

#[test]
fn pushed_differences_apply_only_to_a_known_language_at_the_stored_version() {
    let apply = |code: &str, from: u32, version: u32, strings: &[Bytes]| json!({"op":"tryDifference","language":code,"difference":difference_bytes(code, from, version, strings)});
    let output = run(
        json!({}),
        vec![
            apply("de", 0, 1, &[]),
            apply("en", 1, 2, &[]),
            apply("en", 0, 1, &[string("n", "new")]),
            op("settings"),
            seed(german(), base()),
            apply(
                "de",
                3,
                4,
                &[string("b", "5"), deleted("keep"), plural("p")],
            ),
            apply("de-base", 5, 6, &[string("c", "6")]),
            apply("de-base", 5, 7, &[]),
            apply("fr", 3, 4, &[]),
            op("settings"),
        ],
    );
    assert_eq!(output[0], json!(false));
    assert_eq!(output[1], json!(false));
    assert_eq!(output[2], json!(true));
    assert_eq!(
        output[3],
        json!([component("en", "English", 1, json!([["n", "new"]])), null])
    );
    assert_eq!(output[4], json!(true));
    assert_eq!(output[5], json!(true));
    assert_eq!(output[6], json!(false));
    assert_eq!(output[7], json!(false));
    assert_eq!(
        output[8],
        json!([
            component(
                "de",
                "Deutsch",
                4,
                json!([["a", "1"], ["b", "5"], ["keep", ""], plural_entry("p")])
            ),
            component("de-base", "Base", 6, json!([["c", "6"]]))
        ])
    );
}

#[test]
fn country_list_is_cached_by_hash_and_emitted_again_only_when_it_differs() {
    let code_full = [
        words(&[0x4203c5ef, 3]),
        text("44"),
        texts(&["7"]),
        texts(&["XXXX XXXXXX"]),
    ]
    .concat();
    let code_bare = [words(&[0x4203c5ef, 0]), text("1")].concat();
    let gb = [
        words(&[0xc3878e23, 2]),
        text("GB"),
        text("United Kingdom"),
        text("Britain"),
        vector(&[code_full]),
    ]
    .concat();
    let ft = [
        words(&[0xc3878e23, 1]),
        text("FT"),
        text("Fragment"),
        vector(&[code_bare]),
    ]
    .concat();
    let list = |hash: u32| {
        reply(
            [
                words(&[0x87d0759e]),
                vector(&[gb.clone(), ft.clone()]),
                words(&[hash]),
            ]
            .concat(),
        )
    };
    let countries = json!([
        [
            "GB",
            "United Kingdom",
            "Britain",
            false,
            [["44", ["7"], ["XXXX XXXXXX"]]]
        ],
        ["FT", "Fragment", null, true, [["1", [], []]]]
    ]);
    let fetch =
        |language: Value, force: bool| json!({"op":"countries","language":language,"force":force});
    let output = run(
        json!({COUNTRIES:[
            list(5),
            reply(words(&[0x93cc1f32])),
            list(6),
            list(7)
        ]}),
        vec![
            op("storedCountries"),
            fetch(json!("de"), false),
            op("storedCountries"),
            fetch(json!(null), false),
            fetch(json!("de"), false),
            op("storedCountries"),
            json!({"op":"countries","language":"de","force":true,"unauthorized":true}),
            op("storedCountries"),
            requests(COUNTRIES),
        ],
    );
    assert_eq!(output[0], json!(null));
    assert_eq!(output[1], json!([[], countries, "completed"]));
    assert_eq!(output[2], json!([5, countries]));
    assert_eq!(output[3], json!([countries, "completed"]));
    assert_eq!(output[4], json!([countries, "completed"]));
    assert_eq!(output[5], json!([5, countries]));
    assert_eq!(output[6], json!([countries, "completed"]));
    assert_eq!(output[7], json!([7, countries]));
    let request = |language: &str, hash: u32| {
        hex(&[words(&[0x735787a8]), text(language), words(&[hash])].concat())
    };
    assert_eq!(
        output[8],
        json!([
            request("de", 0),
            request("", 5),
            request("de", 5),
            request("de", 0)
        ])
    );
}

#[test]
fn a_suggested_language_is_marked_seen_only_for_its_own_code() {
    let seen = |language: &str| json!({"op":"seen","language":language});
    let output = run(
        json!({}),
        vec![
            seen("fr"),
            json!({"op":"suggest","language":"de"}),
            seen("es"),
            json!({"op":"seen","language":"de","unauthorized":true}),
            seen("de"),
        ],
    );
    assert_eq!(
        output,
        vec![
            json!(["fr", true]),
            json!(["de", false]),
            json!(["de", true]),
            json!(["de", true])
        ]
    );
}

#[test]
fn localization_lists_drop_repeated_codes_and_keep_saved_entries_across_syncs() {
    let output = run(
        json!({LANGUAGES:[reply(vector(&[
            language_bytes("en", None, true),
            language_bytes("it", Some("en"), false),
            language_bytes("en", None, false)
        ]))]}),
        vec![
            op("listState"),
            json!({"op":"seedList","official":["a","b","a"],"saved":["x","y","x","y","z"]}),
            op("listState"),
            op("synchronizeList"),
            json!({"op":"removeSaved","language":"y"}),
            op("listState"),
            requests(LANGUAGES),
        ],
    );
    assert_eq!(output[0], json!({"official":[],"saved":[]}));
    assert_eq!(
        output[1],
        json!({"official":[saved("a"), saved("b")],"saved":[saved("x"), saved("y"), saved("z")]})
    );
    assert_eq!(output[2], json!(true));
    assert_eq!(output[3], json!(true));
    assert_eq!(
        output[4],
        json!({
            "official":[info("en", None, true), info("it", Some("en"), false)],
            "saved":[saved("x"), saved("z")]
        })
    );
    assert_eq!(
        output[5],
        json!([hex(&[words(&[0x42c6978f]), text("")].concat())])
    );
}

#[test]
fn available_localizations_show_the_cache_before_the_server_answer() {
    let list = |code: &str| reply(vector(&[language_bytes(code, None, true)]));
    let fetch = |cached: bool| json!({"op":"available","cached":cached});
    let output = run(
        json!({LANGUAGES:[list("aa"), list("bb"), list("cc")]}),
        vec![fetch(true), fetch(true), fetch(false)],
    );
    assert_eq!(output[0], json!([[info("aa", None, true)], "completed"]));
    assert_eq!(
        output[1],
        json!([
            [info("aa", None, true)],
            [info("bb", None, true)],
            "completed"
        ])
    );
    assert_eq!(output[2], json!([[info("cc", None, true)], "completed"]));
}

#[test]
fn previews_and_pack_downloads_map_server_values_and_errors() {
    let preview = json!({"op":"preview","language":"pt"});
    let download = json!({"op":"download","language":"pt"});
    let output = run(
        json!({
            LANGUAGE:[reply(language_bytes("pt", Some("es"), false)), failure(400, "LANG_CODE_INVALID")],
            PACK:[
                difference("pt", 0, 9, &[string("s", "v"), plural("p"), deleted("d")]),
                failure(400, "LANG_PACK_INVALID")
            ]
        }),
        vec![
            preview.clone(),
            preview,
            download.clone(),
            download,
            requests(LANGUAGE),
        ],
    );
    assert_eq!(
        output[0],
        json!([info("pt", Some("es"), false), "completed"])
    );
    assert_eq!(output[1], json!(["failed"]));
    assert_eq!(
        output[2],
        json!([[9, [["s", "v"], plural_entry("p"), ["d", ""]]], "completed"])
    );
    assert_eq!(output[3], json!(["failed"]));
    let request = hex(&[words(&[0x6a596502]), text(""), text("pt")].concat());
    assert_eq!(output[4], json!([request, request]));
}

#[test]
fn applying_a_language_stores_it_with_its_base_and_moves_it_to_the_front_of_saved() {
    let output = run(
        json!({
            LANGUAGE:[reply(language_bytes("pt", Some("es"), true))],
            PACK:[
                difference("pt", 0, 9, &[string("s", "pt")]),
                difference("es", 0, 4, &[string("s", "es")])
            ],
            TEST:[yes()]
        }),
        vec![
            json!({"op":"seedList","official":[],"saved":["x","pt","y"]}),
            json!({"op":"apply","language":"pt"}),
            op("settings"),
            op("listState"),
            requests(PACK),
            requests(TEST),
        ],
    );
    assert_eq!(output[0], json!(["completed"]));
    assert_eq!(
        output[1],
        json!([
            {"code":"pt","name":"pt native","version":9,"plural":"pl","entries":[["s","pt"]]},
            component("es", "", 4, json!([["s", "es"]]))
        ])
    );
    assert_eq!(
        output[2],
        json!({"official":[],"saved":[info("pt", Some("es"), true), saved("x"), saved("y")]})
    );
    assert_eq!(output[3], json!([pack_request("pt"), pack_request("es")]));
    assert_eq!(output[4], json!([hex(&words(&[0xc0e202f7]))]));
}

#[test]
fn applying_a_language_fails_without_changes_when_either_request_fails() {
    let apply = json!({"op":"apply","language":"pt","unauthorized":true});
    let output = run(
        json!({
            LANGUAGE:[failure(400, "LANG_CODE_INVALID"), reply(language_bytes("pt", None, true))],
            PACK:[failure(400, "LANG_PACK_INVALID")]
        }),
        vec![apply.clone(), apply, op("settings"), op("listState")],
    );
    assert_eq!(output[0], json!(["failed"]));
    assert_eq!(output[1], json!(["failed"]));
    assert_eq!(output[2], json!(null));
    assert_eq!(output[3], json!({"official":[],"saved":[]}));
}

#[test]
fn suggested_language_info_joins_the_language_list_with_the_requested_strings() {
    let config = |suggested: Option<&str>| {
        let mut data = words(&[
            0xcc1a241e,
            if suggested.is_some() { 4 } else { 0 },
            100,
            200,
            0xbc799737,
            2,
        ]);
        data.extend(vector(&[]));
        data.extend(text("dc.test"));
        data.extend(words(&[0; 17]));
        data.extend(words(&[0; 4]));
        data.extend(text("https://t.me/"));
        data.extend(words(&[1024, 4096, 4]));
        if let Some(code) = suggested {
            data.extend(text(code));
            data.extend(words(&[1, 1]));
        }
        reply(data)
    };
    let languages = || reply(vector(&[language_bytes("de", None, true)]));
    let strings = || reply(vector(&[string("k", "v"), plural("p"), deleted("d")]));
    let current = json!({"op":"suggestedInfo","current":true,"keys":["k","p","d"]});
    let output = run(
        json!({
            CONFIG:[config(Some("de")), config(None)],
            LANGUAGES:[languages(), languages()],
            STRINGS:[strings(), strings()]
        }),
        vec![
            json!({"op":"suggestedInfo","language":"it","keys":["k","p","d"]}),
            current.clone(),
            current,
            requests(STRINGS),
        ],
    );
    let entries = json!([["k", "v"], plural_entry("p"), ["d", ""]]);
    let languages = json!([info("de", None, true)]);
    assert_eq!(output[0], json!([["it", entries, languages], "completed"]));
    assert_eq!(output[1], json!([["de", entries, languages], "completed"]));
    assert_eq!(output[2], json!([null, "completed"]));
    let request = |code: &str| {
        hex(&[
            words(&[0xefea3803]),
            text(""),
            text(code),
            texts(&["k", "p", "d"]),
        ]
        .concat())
    };
    assert_eq!(output[3], json!([request("it"), request("de")]));
}
