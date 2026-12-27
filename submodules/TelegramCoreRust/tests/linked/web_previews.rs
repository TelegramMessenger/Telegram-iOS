use serde_json::{json, Value};

type Bytes = Vec<u8>;
const PREVIEW: &str = "messages.getWebPagePreview";
const WEB: &str = "messages.getWebPage";
const CHANNELS: &str = "channels.getChannelRecommendations";
const APPS: &str = "bots.getPopularAppBots";
const URL: &str = "https://site.test/page";
const ALIAS: &str = "https://alias.test";
const NEW: &str = "https://site.test/new";
const PENDING: &str = "https://site.test/pending";
const CHANNEL: i64 = 2_i64 << 32;
const SECRET: i64 = (3_i64 << 32) | 20;

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-web_previews", &inputs);
    assert_eq!(actual.len(), expected.len());
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(actual) {
        assert_eq!(actual, expected, "{}", input["actions"]);
    }
}
fn case(
    method: &str,
    replies: Value,
    actions: Value,
    trace: Value,
    requests: Value,
) -> (Value, Value) {
    (
        json!({"replies":{(method):replies},"actions":actions}),
        json!({"trace":trace,"rpc":{(method):requests}}),
    )
}
fn w(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(id: i64) -> Bytes {
    id.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(rows: Vec<Bytes>) -> Bytes {
    [w(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}
fn user(id: i64, name: &str) -> Bytes {
    [
        w(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ]
    .concat()
}
fn wire_page(id: i64, url: &str, title: &str) -> Bytes {
    [
        w(&[0xe89c45b2, 0x2004]),
        long(id),
        text(url),
        text("site.test"),
        w(&[29]),
        text(title),
    ]
    .concat()
}
fn preview(media: Bytes, users: Vec<Bytes>) -> Bytes {
    [w(&[0x8c9a88ac]), media, vector(vec![]), vector(users)].concat()
}
fn media(page: Bytes) -> Bytes {
    [w(&[0xddf10c3b, 0]), page].concat()
}
fn web(page: Bytes, users: Vec<Bytes>) -> Bytes {
    [w(&[0xfd5e12bd]), page, vector(vec![]), vector(users)].concat()
}
fn preview_request(urls: &str) -> Bytes {
    [w(&[0x570d6f6f, 0]), text(urls)].concat()
}
fn web_request(hash: u32) -> Bytes {
    [w(&[0x8d9692a3]), text(URL), w(&[hash])].concat()
}
fn local(id: i64) -> Value {
    json!({"namespace":6,"id":id,"url":URL,"display":"site.test","hash":19,"title":"Local","large":false})
}
fn local_row(id: i64) -> Value {
    json!([
        6,
        id,
        "loaded",
        URL,
        "site.test",
        19,
        "Local",
        false,
        null,
        null
    ])
}
fn remote_row(id: i64, title: &str) -> Value {
    json!([
        6,
        id,
        "loaded",
        NEW,
        "site.test",
        29,
        title,
        true,
        null,
        null
    ])
}
fn read(id: i64) -> Value {
    json!({"op":"media","namespace":6,"id":id})
}
fn author(id: i64) -> Value {
    json!({"op":"user","peer":id})
}

#[test]
fn cache_uses_a_single_caller_url_and_otherwise_keeps_the_stored_source() {
    let pending = json!({"namespace":6,"id":42,"pending":7200,"url":PENDING});
    let row = local_row(41);
    check([case(
        PREVIEW,
        json!([]),
        json!([
        {"op":"store","pages":[local(41),pending]},
        {"op":"preview","id":41,"namespace":6,"urls":[ALIAS]},
        {"op":"preview","id":41,"namespace":6,"urls":[ALIAS,NEW]},
        {"op":"preview","id":41,"namespace":6,"urls":[]},
        {"op":"preview","id":42,"namespace":6,"urls":[]},
        {"op":"progress","id":42,"namespace":6,"urls":[ALIAS]}]),
        json!([
            [ALIAS, row],
            [URL, row],
            [URL, row],
            [PENDING, [6, 42, "pending", 7200, PENDING]],
            [ALIAS, [6, 42, "pending", 7200, PENDING]]
        ]),
        json!([]),
    )]);
}

#[test]
fn missing_cached_url_joins_inputs_and_persists_only_the_returned_author() {
    let reply = preview(
        media(wire_page(44, NEW, "Preview")),
        vec![user(1301, "Preview Author")],
    );
    check([case(
        PREVIEW,
        json!([reply]),
        json!([
        {"op":"store","pages":[{"namespace":6,"id":43,"pending":7200}]},author(1301),
        {"op":"preview","id":43,"namespace":6,"urls":["https://a.test","https://b.test"]},
        author(1301),read(43),read(44)]),
        json!([
            null,
            [NEW, remote_row(44, "Preview")],
            "Preview Author",
            [6, 43, "pending", 7200, null],
            null
        ]),
        json!([preview_request("https://a.test https://b.test")]),
    )]);
}

#[test]
fn rpc_errors_and_unusable_media_emit_nil_but_only_webpage_media_updates_users() {
    let request = json!({"op":"preview","peer":SECRET,"urls":[URL]});
    let empty = preview(w(&[0x3ded6320]), vec![user(1304, "Ignored")]);
    let absent = preview(media(w(&[0x211a1788, 0, 45, 0])), vec![user(1305, "Empty")]);
    let no_url = preview(
        media(w(&[0xb0d13e47, 0, 46, 0, 7200])),
        vec![user(1306, "Pending")],
    );
    check([case(
        PREVIEW,
        json!(["WEBPAGE_CURL_FAILED", empty, absent, no_url]),
        json!([
            request,
            request,
            author(1304),
            request,
            author(1305),
            request,
            author(1306)
        ]),
        json!([null, null, null, null, "Empty", null, "Pending"]),
        json!(vec![preview_request(URL); 4]),
    )]);
}

#[test]
fn pending_response_uses_the_server_url_and_date_for_both_preview_apis() {
    let page = [w(&[0xb0d13e47, 1, 47, 0]), text(PENDING), w(&[7250])].concat();
    let reply = preview(media(page), vec![]);
    check(["preview", "progress"].map(|op| {
        case(
            PREVIEW,
            json!([reply]),
            json!([{"op":op,"urls":[ALIAS]}]),
            json!([[PENDING, [6, 47, "pending", 7250, PENDING]]]),
            json!([preview_request(ALIAS)]),
        )
    }));
}

#[test]
fn actualization_merges_only_view_counts_and_completes_silently_on_mismatches() {
    let mut page = local(48);
    page["instant"] =
        json!({"paragraphs":["Text","Second"],"complete":true,"rtl":false,"views":14});
    let original = json!([
        6,
        48,
        "loaded",
        URL,
        "site.test",
        19,
        "Local",
        false,
        14,
        ["Text", "Second"]
    ]);
    let updated = json!([
        6,
        48,
        "loaded",
        URL,
        "site.test",
        19,
        "Local",
        false,
        76,
        ["Text", "Second"]
    ]);
    let load = json!({"op":"actualize","page":page});
    let same = web(wire_page(48, NEW, "Refreshed"), vec![user(1302, "Editor")]);
    let views = web(w(&[0x7311ca11, 1, 76]), vec![]);
    let unchanged = web(w(&[0x7311ca11, 0]), vec![]);
    let wrong = web(wire_page(49, NEW, "Wrong"), vec![user(1307, "Other")]);
    check([case(
        WEB,
        json!([same, views, unchanged, wrong, "WEBPAGE_NOT_FOUND"]),
        json!([
        {"op":"store","pages":[page]},load,author(1302),read(48),load,read(48),load,load,author(1307),load,
        {"op":"actualize","page":{"id":50,"namespace":6,"pending":7200}},read(48)]),
        json!([
            [true, [remote_row(48, "Refreshed")]],
            "Editor",
            original,
            [true, [updated]],
            updated,
            [true, []],
            [true, []],
            "Other",
            [true, []],
            [true, []],
            updated
        ]),
        json!(vec![web_request(19); 5]),
    )]);
}

#[test]
fn remote_references_distinguish_missing_mismatched_wildcard_and_matching_ids() {
    let page = local(51);
    let reply = web(
        wire_page(51, NEW, "Remote"),
        vec![user(1303, "Remote Author")],
    );
    let row = remote_row(51, "Remote");
    let load = json!({"op":"remote","page":page});
    check([true,false].map(|stored|{
        let pages=if stored {vec![page.clone()]}else{vec![]};
        let before=if stored {local_row(51)}else{Value::Null};
        let after=if stored {row.clone()}else{Value::Null};
        case(WEB,json!([reply,reply,reply,"WEBPAGE_NOT_FOUND"]),json!([
            {"op":"store","pages":pages},{"op":"remote"},{"op":"remote","id":99,"url":URL},
            {"op":"remote","id":0,"url":URL},read(51),author(1303),load,load,read(51),author(1303)]),
            json!([null,null,row,before,null,row,null,after,"Remote Author"]),json!(vec![web_request(0);4]))
    }));
}

fn channel(id: i64, left: bool, subscribers: u32) -> Bytes {
    [
        w(&[0x7ad15240, if left { 0x22024 } else { 0x22020 }, 0]),
        long(id),
        long(id + 2000),
        text(&format!("Channel {id}")),
        w(&[0x37c1011c, 7000, subscribers]),
    ]
    .concat()
}
fn cache(collection: i32, key: i64) -> Value {
    json!({"op":"cache","collection":collection,"key":key})
}
fn payloads(method: &str) -> Value {
    json!({"op":"payloads","method":method})
}

#[test]
fn scoped_recommendations_retry_filter_members_and_reset_hidden_on_forced_refresh() {
    let target = CHANNEL + 301;
    let seed = json!({"op":"seed","channels":[
        {"id":target,"hash":2301,"broadcast":true,"title":"Seed","date":1,"version":1},
        {"id":target+1,"broadcast":true,"title":"No hash","date":1,"version":1},
        {"id":target+2,"hash":2303,"broadcast":false,"title":"Group","date":1,"version":1}]});
    let request = |peer: i64, force: bool| json!({"op":"request","peer":peer,"force":force});
    let ids = json!({"op":"channelIds","peer":target});
    let visible = json!({"op":"channels","peer":target});
    let hide = json!({"op":"hide","peer":target,"hidden":true});
    let slice = [
        w(&[0x9cd81144, 31]),
        vector(vec![
            channel(311, true, 415),
            channel(312, false, 900),
            channel(313, true, 20),
        ]),
    ]
    .concat();
    let refreshed = [w(&[0x64ff9fd5]), vector(vec![channel(314, true, 60)])].concat();
    let wire = w(&[0x25a71742, 1, 0xf35aec28, 301, 0, 2301, 0]);
    let shown = json!([[CHANNEL + 311, 415], [CHANNEL + 313, 20]]);
    let all = json!([CHANNEL + 311, CHANNEL + 312, CHANNEL + 313]);
    let (mut input, expected) = case(
        CHANNELS,
        json!(["INTERNAL", slice, refreshed]),
        json!([
            seed,
            visible,
            ids,
            hide,
            request(target + 1, false),
            request(target + 2, false),
            request(target + 3, false),
            payloads(CHANNELS),
            request(target, false),
            ids,
            visible,
            hide,
            visible,
            request(target, false),
            payloads(CHANNELS),
            request(target, true),
            visible,
            ids,
            cache(33, target)
        ]),
        json!([
            null,
            null,
            true,
            true,
            true,
            true,
            [],
            true,
            all,
            [shown, 31, false],
            true,
            [shown, 31, true],
            true,
            [wire, wire],
            true,
            [[[CHANNEL + 314, 60]], 1, false],
            [CHANNEL + 314],
            [[CHANNEL + 314], 1, false, true]
        ]),
        json!([wire, wire, wire]),
    );
    input["codes"] = json!({"INTERNAL":500});
    check([(input, expected)]);
}

#[test]
fn global_recommendations_refresh_stale_and_legacy_entries_and_normalize_empty_slices() {
    let refresh = json!({"op":"global"});
    let ids = json!({"op":"channelIds"});
    let list = json!({"op":"channels"});
    let stale = json!({"op":"put","collection":33,"key":0,"entry":{"l":[CHANNEL+311],"h":true,"c":1,"ts":1}});
    let legacy = json!({"op":"put","collection":33,"key":0,"entry":{"l":[CHANNEL+315],"h":true}});
    let found = [w(&[0x64ff9fd5]), vector(vec![channel(315, true, 10)])].concat();
    let empty = [w(&[0x9cd81144, 50]), vector(vec![])].concat();
    let wire = w(&[0x25a71742, 0]);
    check([case(
        CHANNELS,
        json!([found, empty]),
        json!([
            list,
            stale,
            refresh,
            ids,
            list,
            refresh,
            payloads(CHANNELS),
            legacy,
            cache(33, 0),
            refresh,
            list,
            ids,
            cache(33, 0)
        ]),
        json!([
            null,
            true,
            [CHANNEL + 315],
            [[[CHANNEL + 315, 10]], 1, false],
            true,
            [wire],
            [[CHANNEL + 315], 0, true, false],
            true,
            [[], 0, false],
            null,
            [[], 50, false, true]
        ]),
        json!([wire, wire]),
    )]);
}

#[test]
fn popular_apps_use_a_separate_cache_and_refresh_stale_entries() {
    let apps = json!({"op":"apps"});
    let ids = json!({"op":"appIds"});
    let found = [
        w(&[0x1991b13b, 1]),
        text("next"),
        vector(vec![user(1401, "First"), user(1402, "Second")]),
    ]
    .concat();
    let empty = [w(&[0x1991b13b, 0]), vector(vec![])].concat();
    let wire = w(&[0xc2510192, 0, 100]);
    let stale =
        json!({"op":"put","collection":40,"key":0,"entry":{"l":[1402],"h":true,"c":1,"ts":1}});
    check([case(
        APPS,
        json!([found, empty]),
        json!([
        ids,apps,ids,author(1401),author(1402),{"op":"channelIds"},apps,payloads(APPS),cache(40,0),
        stale,ids,apps,ids,cache(40,0)]),
        json!([
            null,
            true,
            [1401, 1402],
            "First",
            "Second",
            null,
            true,
            [wire],
            [[1401, 1402], 2, false, true],
            [1402],
            true,
            null,
            [[], 0, false, true]
        ]),
        json!([wire, wire]),
    )]);
}

#[test]
fn recommendation_codec_defaults_legacy_count_and_preserves_timestamp_when_present() {
    let legacy = json!({"l":[1301,1302],"h":true});
    let current = json!({"l":[1302],"c":21,"h":false,"ts":7200});
    check([case(
        CHANNELS,
        json!([]),
        json!([{"op":"codec","entry":legacy},{"op":"codec","entry":current}]),
        json!([{"l":[1301,1302],"h":true,"c":0},current]),
        json!([]),
    )]);
}
