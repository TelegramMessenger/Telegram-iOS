#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_cached_values";

fn text_hex(value: &Value) -> String {
    hex_of(value.to_string().as_bytes())
}

fn parsed(value: &Value) -> Value {
    let Some(text) = value.as_str() else {
        return value.clone();
    };
    let data: Vec<u8> = (0..text.len())
        .step_by(2)
        .map(|at| u8::from_str_radix(&text[at..at + 2], 16).unwrap())
        .collect();
    serde_json::from_slice(&data).unwrap()
}

fn all(values: &Value) -> Value {
    values.as_array().unwrap().iter().map(parsed).collect()
}

fn run(kind: &str, records: &[Value], want: &[&str]) -> Value {
    super::require_linked_backend();
    let records: Vec<String> = records.iter().map(text_hex).collect();
    crate::common::invoke(SUITE, json!({"type":kind,"records":records,"want":want}))
}

fn made(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

fn matrix(kind: &str, records: &[Value], rows: &[&str]) {
    let out = run(kind, records, &["matrix"]);
    assert_eq!(out["matrix"], json!(rows), "{kind}");
}

fn gift_status(date: Option<i32>) -> Value {
    let mut out = json!({"content": {
        "discriminator": 1, "id": 1, "fileId": 2, "title": "T", "slug": "s", "patternFileId": 3,
        "innerColor": 4, "outerColor": 5, "patternColor": 6, "textColor": -1
    }});
    if let Some(date) = date {
        out["expirationDate"] = json!(date);
    }
    out
}

fn emoji_status(file: i64, date: Option<i32>) -> Value {
    let mut out = json!({"content": {"discriminator": 0, "fileId": file}});
    if let Some(date) = date {
        out["expirationDate"] = json!(date);
    }
    out
}

#[test]
fn emoji_statuses_read_the_legacy_file_id_and_reject_unknown_content() {
    let out = run(
        "status",
        &[
            emoji_status(5, Some(9)),
            json!({"fileId": 6}),
            json!({}),
            gift_status(Some(10)),
            json!({"content": {"discriminator": 2}}),
        ],
        &["bytes", "probe"],
    );
    assert_eq!(
        all(&out["bytes"]),
        json!([
            emoji_status(5, Some(9)),
            emoji_status(6, None),
            emoji_status(0, None),
            gift_status(Some(10)),
            null
        ])
    );
    assert_eq!(
        out["probe"],
        json!([
            {"fileId": 5, "emojiFileId": 5, "associated": [5], "color": null},
            {"fileId": 6, "emojiFileId": 6, "associated": [6], "color": null},
            {"fileId": 0, "emojiFileId": 0, "associated": [0], "color": null},
            {"fileId": 2, "emojiFileId": null, "associated": [2, 3], "color": 4},
            null
        ])
    );
}

#[test]
fn emoji_status_tables_keep_both_content_kinds_and_use_the_smallest_date_for_none() {
    let records = [
        emoji_status(5, Some(9)),
        emoji_status(5, None),
        emoji_status(5, Some(i32::MIN)),
        gift_status(Some(10)),
    ];
    let out = run("status", &records, &["flat"]);
    assert_eq!(out["flat"], json!(["100000000000000008000c000800040008000000090000000c00000008000a0009000400080000000c000000000106000c000400060000000500000000000000", "100000000000000008000c000800040008000000000000800c00000008000a0009000400080000000c000000000106000c000400060000000500000000000000", "100000000000000008000c000800040008000000000000800c00000008000a0009000400080000000c000000000106000c000400060000000500000000000000", "100000000000000008000c0008000400080000000a0000000c00000008000a0009000400080000001c0000000002160034002c00240020001c00140010000c000800040016000000ffffffff0600000005000000040000000300000000000000180000001c0000000200000000000000010000000000000001000000730000000100000054000000"]));
    assert_eq!(
        all(&out["back"]),
        json!([
            emoji_status(5, Some(9)),
            emoji_status(5, None),
            emoji_status(5, None),
            gift_status(Some(10))
        ])
    );

    let contents = [
        emoji_status(5, None)["content"].clone(),
        gift_status(None)["content"].clone(),
    ];
    let out = run("content", &contents, &["flat"]);
    assert_eq!(out["flat"], json!(["0c00000008000a0009000400080000000c000000000106000c000400060000000500000000000000", "0c00000008000a0009000400080000001c0000000002160034002c00240020001c00140010000c000800040016000000ffffffff0600000005000000040000000300000000000000180000001c0000000200000000000000010000000000000001000000730000000100000054000000"]));
    assert_eq!(all(&out["back"]), json!(contents));
    assert_eq!(
        tables(SUITE, "content", &[&union_without_value(0)]),
        json!(["error"])
    );
}

fn collectible(accent: i32, colors: &[i32], dark: Option<i32>, darks: Option<&[i32]>) -> Value {
    let mut out = json!({
        "collectibleId": 1, "giftEmojiFileId": 2, "backgroundEmojiId": 3,
        "accentColor": accent, "colors": colors
    });
    if let Some(dark) = dark {
        out["darkAccentColor"] = json!(dark);
    }
    if let Some(darks) = darks {
        out["darkColors"] = json!(darks);
    }
    out
}

#[test]
fn collectible_colors_are_signed_in_json_and_lose_empty_dark_values_in_tables() {
    let records = [
        collectible(-1, &[1, -2], Some(-3), Some(&[4, 5])),
        collectible(7, &[], None, None),
        collectible(7, &[8], Some(0), Some(&[])),
    ];
    let out = run("collectible", &records, &["bytes", "flat"]);
    assert_eq!(all(&out["bytes"]), json!(records));
    assert_eq!(out["flat"], json!(["1c00000000000000000012002c0024001c00140010000c00080004001200000028000000fdffffff2c000000ffffffff0300000000000000020000000000000001000000000000000200000004000000050000000200000001000000feffffff", "1400000000000e0028001c0014000c00080004000e00000024000000070000000300000000000000020000000000000001000000000000000000000000000000", "18000000000012002c002000180010000c000800000004001200000028000000280000000700000003000000000000000200000000000000010000000000000000000000000000000100000008000000"]));
    assert_eq!(
        all(&out["back"]),
        json!([records[0], records[1], collectible(7, &[8], None, None)])
    );
    assert_eq!(out["backFields"][0]["accentColor"], json!(u32::MAX));
}

#[test]
fn name_colors_name_the_seven_presets_and_keep_other_values() {
    let records: Vec<Value> = [0, 1, 2, 3, 4, 5, 6, 7, -1]
        .iter()
        .map(|x| json!(x))
        .collect();
    let out = run("nameColor", &records, &["bytes", "probe", "flat"]);
    assert_eq!(all(&out["bytes"]), json!(records));
    assert_eq!(all(&out["back"]), json!(records));
    assert_eq!(
        out["probe"],
        json!([
            "red",
            "orange",
            "violet",
            "green",
            "cyan",
            "blue",
            "pink",
            "other(7)",
            "other(-1)"
        ])
    );
    assert_eq!(
        out["flat"][7],
        json!("0c00000000000600080004000600000007000000")
    );
}

#[test]
fn business_values_compare_every_field() {
    let hours = |zone: &str, start: i32, end: i32| json!({"timezoneId": zone, "weeklyTimeIntervals": [{"startMinute": start, "endMinute": end}]});
    matrix(
        "hours",
        &[
            hours("a", 1, 2),
            hours("a", 1, 2),
            hours("b", 1, 2),
            hours("a", 1, 3),
            hours("a", 0, 2),
        ],
        &["11000", "11000", "00100", "00010", "00001"],
    );
    let location = |address: &str, latitude: f64| json!({"address": address, "coordinates": {"latitude": latitude, "longitude": 2.5}});
    matrix(
        "location",
        &[
            location("a", 1.5),
            location("a", 1.5),
            location("b", 1.5),
            location("a", 2.0),
            json!({"address": "a"}),
        ],
        &["11000", "11000", "00100", "00010", "00001"],
    );

    let base = json!({
        "url": "u", "message": "m", "entities": [{"start": 0, "end": 1, "_rawValue": 6}],
        "title": "t", "viewCount": 1
    });
    let changed = |key: &str, value: Value| {
        let mut out = base.clone();
        out[key] = value;
        out
    };
    let links = [
        base.clone(),
        base.clone(),
        changed("url", json!("v")),
        changed("message", json!("n")),
        changed("entities", json!([])),
        changed("title", json!("s")),
        changed("viewCount", json!(2)),
    ];
    let rows = [
        "1100000", "1100000", "0010000", "0001000", "0000100", "0000010", "0000001",
    ];
    matrix("link", &links, &rows);
    let lists: Vec<Value> = links.iter().map(|x| json!({"links": [x]})).collect();
    matrix("links", &lists, &rows);
    assert_eq!(all(&run("link", &links, &["bytes"])["bytes"]), json!(links));
}

#[test]
fn star_ratings_and_referral_programs_compare_every_field() {
    let rating = |level: i32, current: i64, stars: i64, next: i64| json!({"level": level, "currentLevelStars": current, "stars": stars, "nextLevelStars": next});
    let ratings = [
        rating(1, 2, 3, 4),
        rating(1, 2, 3, 4),
        rating(0, 2, 3, 4),
        rating(1, 0, 3, 4),
        rating(1, 2, 0, 4),
        rating(1, 2, 3, 0),
    ];
    matrix(
        "rating",
        &ratings,
        &["110000", "110000", "001000", "000100", "000010", "000001"],
    );
    matrix(
        "pending",
        &[
            json!({"rating": ratings[0], "timestamp": 5}),
            json!({"rating": ratings[0], "timestamp": 5}),
            json!({"rating": ratings[2], "timestamp": 5}),
            json!({"rating": ratings[0], "timestamp": 6}),
        ],
        &["1100", "1100", "0010", "0001"],
    );
    let program = |bot: i64, permille: i32, months: i32, end: i32, stars: i64| {
        json!({
            "botId": {"iv": bot}, "commissionPermille": permille, "durationMonths": months,
            "endDate": end, "dailyRevenuePerUser": {"value": stars, "nanos": 0}
        })
    };
    let programs = [
        program(1, 2, 3, 4, 5),
        program(1, 2, 3, 4, 5),
        program(9, 2, 3, 4, 5),
        program(1, 9, 3, 4, 5),
        program(1, 2, 9, 4, 5),
        program(1, 2, 3, 9, 5),
        program(1, 2, 3, 4, 9),
    ];
    matrix(
        "program",
        &programs,
        &[
            "1100000", "1100000", "0010000", "0001000", "0000100", "0000010", "0000001",
        ],
    );
    assert_eq!(
        all(&run("program", &programs, &["bytes"])["bytes"]),
        json!(programs)
    );
}

#[test]
fn bot_previews_store_media_as_a_root_record_and_ignore_timestamps_in_equality() {
    let media = |id: i64| {
        base64(&bytes(&vec![(
            "_",
            o("TelegramMediaImage", image_record(id)),
        )]))
    };
    let item = |id: i64, time: i32| json!({"m": media(id), "t": time});
    let records = [
        item(1, 1),
        item(1, 2),
        item(2, 1),
        json!({"m": base64(b"junk"), "t": 1}),
        json!({"m": base64(&[]), "t": 1}),
    ];
    let out = run("item", &records, &["bytes", "matrix"]);
    assert_eq!(
        all(&out["bytes"]),
        json!([records[0], records[1], records[2], null, null])
    );
    assert_eq!(
        out["matrix"],
        json!(["110--", "110--", "001--", "-----", "-----"])
    );

    let preview = |items: Vec<Value>, codes: Value| json!({"items": items, "alternativeLanguageCodes": codes});
    matrix(
        "preview",
        &[
            preview(vec![item(1, 1)], json!(["de", "fr"])),
            preview(vec![item(1, 9)], json!(["de", "fr"])),
            preview(vec![item(2, 1)], json!(["de", "fr"])),
            preview(vec![item(1, 1)], json!(["fr", "de"])),
        ],
        &["1100", "1100", "0010", "0001"],
    );

    let entity = json!({"start": 0, "end": 1, "_rawValue": 6});
    matrix(
        "note",
        &[
            json!({"text": "a", "entities": [entity]}),
            json!({"text": "a", "entities": [entity]}),
            json!({"text": "b", "entities": [entity]}),
            json!({"text": "a", "entities": []}),
        ],
        &["1100", "1100", "0010", "0001"],
    );
}

#[test]
fn cached_user_data_never_equals_cached_data_of_another_peer_kind() {
    assert_eq!(
        made(json!({"made":"foreign"})),
        json!([true, false, false, false])
    );
}

#[test]
fn profile_tabs_map_to_their_api_constructors_and_back() {
    let constructors: [u32; 8] = [
        0xab339c00, 0xa2c0f695, 0x4d4bd46a, 0xd3656499, 0x72c64955, 0x9f27d26e, 0xb98cd696,
        0xe477092e,
    ];
    let expected: Vec<Value> = constructors
        .iter()
        .enumerate()
        .map(|(raw, id)| json!([hex_of(&id.to_le_bytes()), raw]))
        .collect();
    assert_eq!(made(json!({"made":"tabs"})), json!(expected));
}

struct Tl(Vec<u8>);

impl Tl {
    fn new(id: u32) -> Tl {
        Tl(id.to_le_bytes().to_vec())
    }

    fn word(mut self, value: u32) -> Tl {
        self.0.extend_from_slice(&value.to_le_bytes());
        self
    }

    fn long(mut self, value: i64) -> Tl {
        self.0.extend_from_slice(&value.to_le_bytes());
        self
    }

    fn double(mut self, value: f64) -> Tl {
        self.0.extend_from_slice(&value.to_le_bytes());
        self
    }

    fn text(mut self, value: &str) -> Tl {
        self.0.push(value.len() as u8);
        self.0.extend_from_slice(value.as_bytes());
        while self.0.len() % 4 != 0 {
            self.0.push(0);
        }
        self
    }

    fn raw(mut self, value: &Tl) -> Tl {
        self.0.extend_from_slice(&value.0);
        self
    }

    fn list(self, items: &[Tl]) -> Tl {
        items
            .iter()
            .fold(self.word(0x1cb5c415).word(items.len() as u32), Tl::raw)
    }

    fn hex(&self) -> String {
        hex_of(&self.0)
    }
}

#[test]
fn api_statuses_ratings_hours_and_locations_convert_to_stored_values() {
    let collectible = |flags: u32| {
        Tl::new(0x7184603b)
            .word(flags)
            .long(1)
            .long(2)
            .text("T")
            .text("s")
            .long(3)
            .word(4)
            .word(5)
            .word(6)
            .word(u32::MAX)
    };
    let rating = |flags: u32| Tl::new(0x1b0e4f07).word(flags).word(1).long(2).long(3);
    let interval = Tl::new(0x120b1ab9).word(60).word(120);
    let hours = Tl::new(0x8c92b098)
        .word(1)
        .text("Europe/Kyiv")
        .list(&[interval]);
    let point = Tl::new(0xb2a2f663).word(0).double(2.5).double(1.5).long(7);
    let location = |flags: u32, point: &Tl| {
        Tl::new(0xac5c1af7)
            .word(flags)
            .raw(point)
            .text("Main")
            .hex()
    };
    let out = made(json!({
        "made": "api",
        "emoji": [
            Tl::new(0x2de11aae).hex(),
            Tl::new(0xe7ff068a).word(0).long(5).hex(),
            Tl::new(0xe7ff068a).word(1).long(5).word(9).hex(),
            collectible(1).word(10).hex(),
            collectible(0).hex(),
            Tl::new(0x07141dbf).word(0).long(1).hex()
        ],
        "rating": [rating(1).long(4).hex(), rating(0).hex()],
        "hours": [hours.hex()],
        "location": [
            location(1, &point),
            location(1, &Tl::new(0x1117dd5f)),
            location(0, &Tl(vec![]))
        ]
    }));
    assert_eq!(
        all(&out["emoji"]),
        json!([
            null,
            emoji_status(5, None),
            emoji_status(5, Some(9)),
            gift_status(Some(10)),
            gift_status(None),
            null
        ])
    );
    assert_eq!(
        all(&out["rating"]),
        json!([
            {"level": 1, "currentLevelStars": 2, "stars": 3, "nextLevelStars": 4},
            {"level": 1, "currentLevelStars": 2, "stars": 3}
        ])
    );
    assert_eq!(
        parsed(&out["hours"][0][0]),
        json!({"timezoneId": "Europe/Kyiv", "weeklyTimeIntervals": [{"startMinute": 60, "endMinute": 120}]})
    );
    let written = Tl::new(0x8c92b098)
        .word(0)
        .text("Europe/Kyiv")
        .list(&[Tl::new(0x120b1ab9).word(60).word(120)]);
    assert_eq!(out["hours"][0][1], json!(written.hex()));
    let input = Tl::new(0x48222faf).word(0).double(1.5).double(2.5);
    assert_eq!(
        parsed(&out["location"][0][0]),
        json!({"address": "Main", "coordinates": {"latitude": 1.5, "longitude": 2.5}})
    );
    assert_eq!(out["location"][0][1], json!(input.hex()));
    for index in [1, 2] {
        assert_eq!(
            parsed(&out["location"][index][0]),
            json!({"address": "Main"})
        );
        assert_eq!(out["location"][index][1], Value::Null);
    }
}

fn api_link(url: &str, message: &str, title: Option<&str>, bold: bool, views: u32) -> Tl {
    let flags = u32::from(bold) | if title.is_some() { 2 } else { 0 };
    let mut out = Tl::new(0xb4ae666f).word(flags).text(url).text(message);
    if bold {
        out = out.list(&[Tl::new(0xbd610bc9).word(0).word(4)]);
    }
    if let Some(title) = title {
        out = out.text(title);
    }
    out.word(views)
}

fn stored_link(url: &str, message: &str, title: Option<&str>, bold: bool, views: u32) -> Value {
    let entities = if bold {
        json!([{"start": 0, "end": 4, "_rawValue": 6}])
    } else {
        json!([])
    };
    let mut out = json!({"url": url, "message": message, "entities": entities, "viewCount": views});
    if let Some(title) = title {
        out["title"] = json!(title);
    }
    out
}

fn input_link(message: &str, title: Option<&str>, bold: bool) -> Tl {
    let flags = u32::from(bold) | if title.is_some() { 2 } else { 0 };
    let mut out = Tl::new(0x11679fa7).word(flags).text(message);
    if bold {
        out = out.list(&[Tl::new(0xbd610bc9).word(0).word(4)]);
    }
    if let Some(title) = title {
        out = out.text(title);
    }
    out
}

fn outcomes(trace: &Value) -> Value {
    trace
        .as_array()
        .unwrap()
        .iter()
        .map(|step| match step {
            Value::Array(_) => all(step),
            _ => parsed(step),
        })
        .collect()
}

#[test]
fn business_chat_links_are_appended_replaced_removed_and_refreshed() {
    let created = |message: &str, title: Option<&str>, bold: bool| {
        Tl::new(0x8851e68e)
            .raw(&input_link(message, title, bold))
            .hex()
    };
    let edited = |url: &str, message: &str, title: Option<&str>| {
        Tl::new(0x8c3410af)
            .text(url)
            .raw(&input_link(message, title, false))
            .hex()
    };
    let deleted = |url: &str| Tl::new(0x60073674).text(url).hex();
    let listed = Tl::new(0xec43a2d1)
        .list(&[api_link("a", "Remote", None, false, 31)])
        .list(&[])
        .list(&[]);
    let out = made(json!({
        "made": "links",
        "replies": {
            "account.createBusinessChatLink": [
                api_link("a", "Talk", Some("Sales"), true, 2).hex(),
                api_link("b", "Inbox", None, false, 4).hex(),
                api_link("a", "Again", None, false, 9).hex(),
                ["CHATLINKS_TOO_MUCH"],
                ["OTHER"]
            ],
            "account.editBusinessChatLink": [
                api_link("b", "Edited", Some("New"), false, 10).hex(),
                api_link("c", "Added", None, false, 11).hex(),
                ["CHATLINKS_TOO_MUCH"]
            ],
            "account.deleteBusinessChatLink": [["DELETE_REJECTED"], Tl::new(0x997275b5).hex()],
            "account.getBusinessChatLinks": [["REFRESH_REJECTED"], listed.hex()]
        },
        "actions": [
            ["stored"],
            ["create", "Talk", "Sales", true],
            ["create", "Inbox", null],
            ["create", "Again", null],
            ["create", "Limited", null],
            ["create", "Error", null],
            ["stored"],
            ["edit", "Edited", "New", false, "b"],
            ["edit", "Added", null, false, "new"],
            ["edit", "Limited", null, true, "b"],
            ["stored"],
            ["delete", "b"],
            ["delete", "a"],
            ["stored"],
            ["refresh"],
            ["stored"],
            ["refresh"],
            ["stored"]
        ]
    }));
    let talk = stored_link("a", "Talk", Some("Sales"), true, 2);
    let inbox = stored_link("b", "Inbox", None, false, 4);
    let again = stored_link("a", "Again", None, false, 9);
    let new = stored_link("b", "Edited", Some("New"), false, 10);
    let added = stored_link("c", "Added", None, false, 11);
    let remote = stored_link("a", "Remote", None, false, 31);
    assert_eq!(
        outcomes(&out["trace"]),
        json!([
            null,
            talk,
            inbox,
            again,
            {"error": "tooManyLinks"},
            {"error": "generic"},
            [inbox, again],
            new,
            added,
            {"error": "generic"},
            [new, again, added],
            true,
            true,
            [added],
            true,
            [added],
            true,
            [remote]
        ])
    );
    let get = Tl::new(0x6f70dde1).hex();
    assert_eq!(
        out["requests"],
        json!({
            "account.createBusinessChatLink": [
                created("Talk", Some("Sales"), true),
                created("Inbox", None, false),
                created("Again", None, false),
                created("Limited", None, false),
                created("Error", None, false)
            ],
            "account.editBusinessChatLink": [
                edited("b", "Edited", Some("New")),
                edited("new", "Added", None),
                Tl::new(0x8c3410af)
                    .text("b")
                    .raw(&input_link("Limited", None, true))
                    .hex()
            ],
            "account.deleteBusinessChatLink": [deleted("b"), deleted("a")],
            "account.getBusinessChatLinks": [get, get]
        })
    );
}

#[test]
fn pending_ratings_and_notes_built_in_code_store_their_arguments() {
    let rating = json!({"level": 1, "currentLevelStars": 2, "stars": 3});
    let out = made(json!({
        "made": "built",
        "rating": text_hex(&rating),
        "timestamp": 5,
        "text": "a"
    }));
    assert_eq!(
        all(&out),
        json!([
            {"rating": rating, "timestamp": 5},
            {"text": "a", "entities": []}
        ])
    );
}
