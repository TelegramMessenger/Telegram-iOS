use serde_json::{json, Value};

const CLOUD: &str = "account.getThemes";
const GET: &str = "account.getTheme";
const PART: &str = "upload.saveFilePart";
const UPLOAD: &str = "account.uploadTheme";
const CREATE: &str = "account.createTheme";
const UPDATE: &str = "account.updateTheme";
const ANSWER: &str = "answered(nextMillis: nil)";
const VECTOR: u32 = 0x1cb5c415;

fn run(replies: Value, routes: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let inputs = [json!({"replies":replies,"routes":routes,"actions":actions})];
    let mut output = crate::common::batch("linked-packs_themes", &inputs);
    output.remove(0)
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Vec<u8> {
    n.to_le_bytes().to_vec()
}
fn blob(value: &[u8]) -> Vec<u8> {
    let mut data = vec![u8::try_from(value.len()).unwrap()];
    data.extend_from_slice(value);
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}
fn text(s: &str) -> Vec<u8> {
    blob(s.as_bytes())
}
fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
fn format_name() -> Vec<u8> {
    text(super::reference_platform())
}
fn file_name() -> Vec<u8> {
    text(if super::reference_platform() == "ios" {
        "theme.tgios-theme"
    } else {
        "theme.palette"
    })
}
fn mime() -> Vec<u8> {
    text(&format!(
        "application/x-tgtheme-{}",
        super::reference_platform()
    ))
}
fn input_theme(id: i64) -> Vec<u8> {
    [words(&[0x3c5693e9]), long(id), long(id + 2000)].concat()
}
fn theme(id: i64, slug: &str, title: &str) -> Vec<u8> {
    [
        words(&[0xa00e67d6, 0]),
        long(id),
        long(id + 2000),
        text(slug),
        text(title),
    ]
    .concat()
}
fn list(hash: i64, items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x9a3d8c6d]), long(hash), vector(items)].concat()
}
fn document(id: i64) -> Vec<u8> {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 3000),
        blob(b"ref"),
        words(&[1]),
        mime(),
        long(4),
        words(&[2]),
        vector(&[[words(&[0x15590068]), file_name()].concat()]),
    ]
    .concat()
}
fn missing_document() -> Vec<u8> {
    [words(&[0x36f8c871]), long(9)].concat()
}
fn input_document(id: i64) -> Vec<u8> {
    [
        words(&[0x1abfb575]),
        long(id),
        long(id + 3000),
        blob(b"ref"),
    ]
    .concat()
}
fn input_style(accent: u32) -> Vec<u8> {
    words(&[0x8fde504f, 0, 0xfbd81688, accent])
}
fn yes() -> Vec<u8> {
    words(&[0x997275b5])
}
fn local(id: i64, slug: &str, title: &str) -> Value {
    json!({"id":id,"slug":slug,"title":title})
}
fn seen(id: i64, slug: &str, title: &str) -> Value {
    json!([id, slug, title, null, null, null])
}
fn payloads(output: &Value, method: &str) -> Vec<Vec<u8>> {
    serde_json::from_value(output["requests"][method].clone()).unwrap()
}
fn fetch(hash: i64) -> Vec<u8> {
    [words(&[0x7206e458]), format_name(), long(hash)].concat()
}
fn get(id: i64) -> Vec<u8> {
    [words(&[0x3a5869ec]), format_name(), input_theme(id)].concat()
}

fn input_file(part: &[u8]) -> Vec<u8> {
    [
        words(&[0xf52ff27f]),
        part[4..12].to_vec(),
        words(&[1]),
        text("file.jpg"),
        text(""),
    ]
    .concat()
}

fn part_holding<'a>(parts: &'a [Vec<u8>], id: &[u8], data: &[u8]) -> &'a [u8] {
    let part = parts
        .iter()
        .find(|part| part[4..12] == id[..])
        .expect("the referenced file was uploaded");
    assert_eq!(
        part,
        &[words(&[0xb304a621]), id.to_vec(), words(&[0]), blob(data)].concat()
    );
    part
}

fn expect_upload(request: &[u8], parts: &[Vec<u8>], main: &[u8], thumb: Option<&[u8]>) {
    let mut expected = words(&[0x1c3db333, u32::from(thumb.is_some())]);
    let main_part = part_holding(parts, &request[12..20], main);
    expected.extend(input_file(main_part));
    if let Some(thumb) = thumb {
        let thumb_part = part_holding(parts, &request[44..52], thumb);
        expected.extend(input_file(thumb_part));
    }
    expected.extend(file_name());
    expected.extend(mime());
    assert_eq!(request, expected);
}

#[test]
fn an_unchanged_list_is_not_stored_again_and_keeps_its_old_hash() {
    let item = theme(21, "first", "First");
    let output = run(
        json!({(CLOUD):[list(91,std::slice::from_ref(&item)),list(92,&[item])]}),
        json!({}),
        json!([{"op":"cloud","force":false,"take":2},{"op":"cloud","force":false,"take":2},{"op":"cloudCache"}]),
    );
    let a = seen(21, "first", "First");
    assert_eq!(output["trace"], json!([[[], [a]], [[a], [a]], [91, [a]]]));
    assert_eq!(payloads(&output, CLOUD), [fetch(0), fetch(91)]);
}

#[test]
fn an_actualized_theme_changes_only_with_its_title_slug_file_or_settings() {
    let base = local(1, "bay", "Bay");
    let with = |key: &str, value: Value| {
        let mut theme = base.clone();
        theme[key] = value;
        theme
    };
    let select = |theme: &Value| json!({"op":"select","theme":theme});
    let actual = |theme: &Value| json!({"op":"actual","theme":theme});
    let filed = with("file", json!(5));
    let styled = with("accent", json!(7));
    let renamed_emoji = with("emoji", json!("x"));
    let output = run(
        json!({(CLOUD):[list(91,&[theme(1,"bay","Bay"),theme(2,"hill","Hill")])]}),
        json!({}),
        json!([
            select(&base), actual(&with("title", json!("Old"))), actual(&with("slug", json!("old"))),
            select(&filed), actual(&with("file", json!(6))),
            select(&styled), actual(&with("accent", json!(8))),
            select(&renamed_emoji), actual(&with("emoji", json!("y"))),
            {"op":"cloud","force":true,"take":1},
            select(&local(2,"hill","Hill")), actual(&with("emoji", json!("z"))), actual(&with("title", json!("Old")))
        ]),
    );
    let bay = seen(1, "bay", "Bay");
    assert_eq!(
        output["trace"],
        json!([
            bay,
            bay,
            [1, "bay", "Bay", null, 5, null],
            [1, "bay", "Bay", null, null, [7]],
            [1, "bay", "Bay", "y", null, null],
            [[bay, seen(2, "hill", "Hill")]],
            [1, "bay", "Bay", "z", null, null],
            bay
        ])
    );
}

#[test]
fn creating_with_a_file_uploads_it_and_the_thumbnail_before_creating() {
    let main = [1u8, 2, 3, 4];
    let thumb = [9u8, 8, 7];
    let output = run(
        json!({(UPLOAD):[document(501)],(CREATE):[theme(41,"sand","Sand")]}),
        json!({(PART):yes()}),
        json!([
            {"op":"store","id":7,"data":main},
            {"op":"create","title":"Sand","file":7,"thumb":thumb,"styles":[0x11]},
            {"op":"cloudCache"}
        ]),
    );
    let sand = seen(41, "sand", "Sand");
    assert_eq!(output["trace"], json!([[1, sand], [null, [sand]]]));
    let parts = payloads(&output, PART);
    let uploads = payloads(&output, UPLOAD);
    assert_eq!(uploads.len(), 1);
    expect_upload(&uploads[0], &parts, &main, Some(&thumb));
    let create = [
        words(&[0x652e4400, 12]),
        text(""),
        text("Sand"),
        input_document(501),
        vector(&[input_style(0x11)]),
    ]
    .concat();
    assert_eq!(payloads(&output, CREATE), [create]);
}

#[test]
fn a_refused_thumbnail_is_left_out_and_other_upload_failures_are_generic() {
    let main = [1u8, 2, 3, 4];
    let thumb = [9u8, 8, 7];
    let create = json!({"op":"create","title":"Sand","file":7});
    let script = |replies: Value| json!({"op":"script","replies":replies});
    let output = run(
        json!({}),
        json!({(PART):yes()}),
        json!([
            {"op":"store","id":7,"data":main},
            script(json!({(PART):["FILE_PART_INVALID"],(UPLOAD):[document(501)],(CREATE):[theme(41,"sand","Sand")]})),
            {"op":"create","title":"Sand","file":7,"thumb":thumb},
            script(json!({(PART):["FILE_PART_INVALID"]})),
            create,
            script(json!({(UPLOAD):["THEME_FILE_INVALID"]})),
            create,
            script(json!({(UPLOAD):[missing_document()]})),
            create,
            script(json!({(UPLOAD):[document(502),document(503),document(504)],
                (CREATE):["THEME_SLUG_INVALID","THEME_SLUG_OCCUPIED","OTHER"]})),
            create,
            create,
            create
        ]),
    );
    assert_eq!(
        output["trace"],
        json!([
            [1, seen(41, "sand", "Sand")],
            "generic",
            "generic",
            "generic",
            "slugInvalid",
            "slugOccupied",
            "generic"
        ])
    );
    let parts = payloads(&output, PART);
    let uploads = payloads(&output, UPLOAD);
    assert_eq!(uploads.len(), 6);
    for upload in &uploads {
        expect_upload(upload, &parts, &main, None);
    }
    let creates = [501, 502, 503, 504].map(|id| {
        [
            words(&[0x652e4400, 4]),
            text(""),
            text("Sand"),
            input_document(id),
        ]
        .concat()
    });
    assert_eq!(payloads(&output, CREATE), creates);
}

#[test]
fn updating_with_a_file_replaces_only_that_theme_in_the_list() {
    let main = [5u8, 6, 7, 8];
    let thumb = [4u8, 4];
    let a = local(21, "first", "First");
    let script = |replies: Value| json!({"op":"script","replies":replies});
    let update =
        json!({"op":"update","theme":a,"file":7,"thumb":thumb,"title":"Renamed","styles":[0x22]});
    let plain = json!({"op":"update","theme":a,"file":7});
    let output = run(
        json!({(CLOUD):[list(91,&[theme(21,"first","First"),theme(22,"second","Second")])]}),
        json!({(PART):yes()}),
        json!([
            {"op":"store","id":7,"data":main},
            {"op":"cloud","force":true,"take":1},
            {"op":"select","theme":a},
            script(json!({(UPLOAD):[document(501)],(UPDATE):[theme(21,"first","Renamed")]})),
            update,
            {"op":"cloudCache"},
            {"op":"waitSelected","title":"Renamed"},
            {"op":"selected"},
            script(json!({(PART):["FILE_PART_INVALID"]})),
            plain,
            script(json!({(UPLOAD):[missing_document()]})),
            plain
        ]),
    );
    let renamed = json!([21, "first", "Renamed", null, null, [0x22]]);
    let second = seen(22, "second", "Second");
    assert_eq!(
        output["trace"],
        json!([
            [[seen(21, "first", "First"), second]],
            [1, renamed],
            [91, [renamed, second]],
            renamed,
            "generic",
            "generic"
        ])
    );
    let parts = payloads(&output, PART);
    let uploads = payloads(&output, UPLOAD);
    assert_eq!(uploads.len(), 2);
    expect_upload(&uploads[0], &parts, &main, Some(&thumb));
    expect_upload(&uploads[1], &parts, &main, None);
    let request = [
        words(&[0x2bf40ccc, 14]),
        format_name(),
        input_theme(21),
        text("Renamed"),
        input_document(501),
        vector(&[input_style(0x22)]),
    ]
    .concat();
    assert_eq!(payloads(&output, UPDATE), [request]);
}

#[test]
fn the_background_loop_refreshes_the_selected_theme_and_follows_the_selection() {
    let bay = local(31, "bay", "Bay");
    let hill = local(32, "hill", "Hill");
    let output = run(
        json!({
            (CLOUD):[list(101,&[theme(31,"bay","Bay"),theme(32,"hill","Hill")])],
            (GET):[theme(31,"bay","Bay Two"),"THEME_INVALID",theme(31,"bay","Bay Three")]
        }),
        json!({}),
        json!([
            {"op":"cloud","force":true,"take":1},
            {"op":"select","theme":bay},
            {"op":"manage"},
            {"op":"waitSelected","title":"Bay Two"},
            {"op":"waitCloud","titles":["Bay Two","Hill"]},
            {"op":"select"},
            {"op":"select","theme":hill},
            {"op":"waitRequests","method":GET,"count":2},
            {"op":"selected"},
            {"op":"select","theme":bay},
            {"op":"waitSelected","title":"Bay Three"},
            {"op":"waitCloud","titles":["Bay Three","Hill"]},
            {"op":"stop"},
            {"op":"cloudCache"}
        ]),
    );
    let hill_seen = seen(32, "hill", "Hill");
    assert_eq!(
        output["trace"],
        json!([
            [[seen(31, "bay", "Bay"), hill_seen]],
            hill_seen,
            [101, [seen(31, "bay", "Bay Three"), hill_seen]]
        ])
    );
    assert_eq!(payloads(&output, GET), [get(31), get(32), get(31)]);
}

#[test]
fn a_theme_picked_while_the_refresh_is_out_stays_picked() {
    let bay = local(31, "bay", "Bay");
    let hill = local(32, "hill", "Hill");
    let output = run(
        json!({
            (CLOUD):[list(101,&[theme(31,"bay","Bay"),theme(32,"hill","Hill")])],
            (GET):[{"held":theme(31,"bay","Bay Two")}]
        }),
        json!({}),
        json!([
            {"op":"cloud","force":true,"take":1},
            {"op":"select","theme":bay},
            {"op":"syncStart"},
            {"op":"waitRequests","method":GET,"count":1},
            {"op":"select","theme":hill},
            {"op":"release"},
            {"op":"syncWait"},
            {"op":"selected"},
            {"op":"cloudCache"}
        ]),
    );
    let bay_seen = seen(31, "bay", "Bay");
    let hill_seen = seen(32, "hill", "Hill");
    assert_eq!(
        output["trace"],
        json!([
            [[bay_seen, hill_seen]],
            ANSWER,
            hill_seen,
            [101, [bay_seen, hill_seen]]
        ])
    );
    assert_eq!(payloads(&output, GET), [get(31)]);
}

#[test]
fn an_unreadable_list_entry_makes_the_refresh_fetch_the_list_again() {
    let bay = local(31, "bay", "Bay");
    let output = run(
        json!({
            (CLOUD):[list(101,&[theme(31,"bay","Bay")]),list(102,&[theme(33,"cliff","Cliff")])],
            (GET):[theme(31,"bay","Bay Two")]
        }),
        json!({}),
        json!([
            {"op":"cloud","force":true,"take":1},
            {"op":"select","theme":bay},
            {"op":"corrupt"},
            {"op":"sync"},
            {"op":"waitCloud","titles":["Cliff"]},
            {"op":"selected"},
            {"op":"cloudCache"}
        ]),
    );
    assert_eq!(
        output["trace"],
        json!([
            [[seen(31, "bay", "Bay")]],
            ANSWER,
            seen(31, "bay", "Bay Two"),
            [102, [seen(33, "cliff", "Cliff")]]
        ])
    );
    assert_eq!(payloads(&output, CLOUD), [fetch(0), fetch(0)]);
}
