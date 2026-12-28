#[path = "codec_media_records.rs"]
mod media;
#[path = "codec_action_records.rs"]
mod records;
#[path = "codec_wire.rs"]
mod wire;

use media::*;
use records::{parse, unhex, PI};
use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_media_items";

fn story(peer: i64, id: i32, mention: bool) -> Rec {
    vec![("pid", l(peer)), ("sid", i(id)), ("mns", b(mention))]
}

#[test]
fn stories_name_their_owner_and_compare_owner_id_and_mention() {
    let probes = kept("story", &[story(PI, 3, true)]);
    let mut expected = facts(Value::Null, json!([[0, 5]]), false);
    expected["storyIds"] = json!([{"peerId": [0, 5], "id": 3}]);
    assert_eq!(probes[0], expected);
    equality(
        "story",
        &story(PI, 3, true),
        &[("pid", l(6)), ("sid", i(4)), ("mns", b(false))],
        &[],
    );
    recoded("story", &[(vec![], story(0, 0, false))]);
}

#[test]
fn live_streams_keep_the_call_reference_and_read_unknown_kinds_as_rtmp() {
    super::require_linked_backend();
    let stream = |call: &str, kind: i32| vec![("call", d(call.as_bytes())), ("k", i(kind))];
    let call = r#"{"id":1,"accessHash":2}"#;
    let records = [stream(call, 1), stream(call, 0), stream(call, 5)];
    let out = run("live", &records, &["bytes", "probe", "matrix"]);
    let expected = [stream(call, 1), stream(call, 0), stream(call, 0)];
    for (index, record) in expected.iter().enumerate() {
        assert_eq!(
            parse(&unhex(&out["bytes"][index])),
            parse(&bytes(record)),
            "{index}"
        );
    }
    assert_eq!(out["matrix"], json!(["100", "011", "011"]));
    assert_eq!(
        picked(&out["probe"][0]),
        facts(Value::Null, json!([]), false)
    );
    let other = [
        stream(call, 1),
        stream(r#"{"id":3,"accessHash":2}"#, 1),
        stream(r#"{"id":1,"accessHash":4}"#, 1),
    ];
    let out = run("live", &other, &["matrix"]);
    assert_eq!(out["matrix"], json!(["100", "010", "001"]));
}

fn preview(width: V, height: V, thumb: V, duration: V) -> Rec {
    vec![
        ("t", i(0)),
        ("width", width),
        ("height", height),
        ("thumb", thumb),
        ("duration", duration),
    ]
}

#[test]
fn extended_media_is_a_preview_or_the_full_media() {
    let shown = preview(i(3), i(4), d(&[1]), i(5));
    let hidden = preview(V::Nil, V::Nil, V::Nil, V::Nil);
    kept("extended", &[shown.clone(), hidden.clone(), full(image(1))]);
    recoded(
        "extended",
        &[
            (vec![("width", i(3))], hidden.clone()),
            (vec![("t", i(0)), ("height", i(4))], hidden.clone()),
        ],
    );
    let out = run(
        "extended",
        &[
            shown.clone(),
            with(&shown, "width", i(9)),
            with(&shown, "thumb", d(&[2])),
            with(&shown, "duration", i(6)),
            full(image(1)),
            full(image(1)),
            full(image(2)),
        ],
        &["matrix"],
    );
    assert_eq!(
        out["matrix"],
        json!(["1000000", "0100000", "0010000", "0001000", "0000110", "0000110", "0000001"])
    );
}

#[test]
fn paid_content_keeps_its_price_and_media_list() {
    let paid = |amount: i64, media: Vec<Rec>| {
        vec![
            ("a", l(amount)),
            (
                "m",
                oa(media
                    .into_iter()
                    .map(|x| ("TelegramExtendedMedia", x))
                    .collect()),
            ),
        ]
    };
    let both = paid(7, vec![full(image(1)), preview(i(1), i(2), V::Nil, V::Nil)]);
    let probes = kept("paid", &[both.clone()]);
    assert_eq!(picked(&probes[0]), facts(Value::Null, json!([]), false));
    recoded("paid", &[(vec![("a", l(7))], paid(7, vec![]))]);
    equality("paid", &both, &[("a", l(8)), ("m", oa(vec![]))], &[]);
    let replacement = paid(9, vec![full(image(2))]);
    assert_eq!(
        made(json!({"made":"paid","records":[hex(&both), hex(&replacement)]})),
        json!(hex(&paid(7, vec![full(image(2))])))
    );
}

#[test]
fn dice_default_to_the_die_and_keep_outcomes_only_with_seed_and_amount() {
    let dice = |emoji: &str, ton: V, value: V, seed: V, outcome: V| {
        vec![
            ("e", s(emoji)),
            ("ta", ton),
            ("v", value),
            ("gos", seed),
            ("goa", outcome),
        ]
    };
    let played = dice("🎯", l(2), i(6), d(&[1, 2]), l(3));
    let plain = dice("🎲", V::Nil, V::Nil, V::Nil, V::Nil);
    kept("dice", &[played.clone(), plain.clone()]);
    recoded(
        "dice",
        &[
            (vec![], plain.clone()),
            (vec![("gos", d(&[1]))], plain.clone()),
            (vec![("goa", l(1))], plain),
        ],
    );
    equality(
        "dice",
        &played,
        &[
            ("e", s("x")),
            ("ta", l(9)),
            ("v", i(1)),
            ("gos", d(&[9])),
            ("goa", l(9)),
        ],
        &[],
    );
}

#[test]
fn web_files_report_sizes_from_attributes_and_ignore_attributes_in_equality() {
    let file = web_file("a", "video/mp4", 10, vec![video()]);
    let bare = web_file("a", "video/mp4", 10, vec![]);
    let probes = kept("webfile", &[file.clone(), bare.clone()]);
    assert_eq!(probes[0]["dimensions"], json!({"width": 3, "height": 4}));
    assert_eq!(probes[0]["duration"], json!(1.5));
    assert_eq!(probes[1]["dimensions"], Value::Null);
    assert_eq!(probes[1]["duration"], Value::Null);
    let out = run(
        "webfile",
        &[
            file.clone(),
            bare,
            web_file("bb", "video/mp4", 10, vec![video()]),
            web_file("a", "video/webm", 10, vec![video()]),
            web_file("a", "video/mp4", 11, vec![video()]),
        ],
        &["matrix"],
    );
    assert_eq!(
        out["matrix"],
        json!(["11000", "11000", "00100", "00010", "00001"])
    );
}

#[test]
fn web_files_round_trip_through_json_as_a_root_record() {
    let file = web_file("a", "video/mp4", 10, vec![video()]);
    let other = vec![("_", o("TelegramMediaImage", image_record(1)))];
    let out = made(json!({"made":"webfile","records":[hex(&file), hex(&other)]}));
    assert_eq!(out["back"], json!(hex(&file)));
    assert_eq!(out["foreign"], json!(true));
    let data = unhex(&out["json"]);
    let value: Value = serde_json::from_slice(&data).unwrap();
    assert_eq!(value.as_object().unwrap().len(), 1);
    let root = vec![("_", o("TelegramMediaWebFile", file))];
    assert_eq!(value["data"], json!(base64(&bytes(&root))));
}

#[test]
fn games_are_identified_by_game_id_and_compare_their_media() {
    let game = vec![
        ("i", l(1)),
        ("h", l(2)),
        ("n", s("n")),
        ("t", s("t")),
        ("d", s("d")),
        ("p", image(1)),
        ("f", o("TelegramMediaFile", file_record(2))),
    ];
    let bare = with(&with(&game, "p", V::Nil), "f", V::Nil);
    let probes = kept("game", &[game.clone(), bare.clone()]);
    assert_eq!(picked(&probes[0]), facts(json!([11, 1]), json!([]), false));
    equality(
        "game",
        &game,
        &[
            ("i", l(9)),
            ("h", l(9)),
            ("n", s("x")),
            ("t", s("x")),
            ("d", s("x")),
            ("p", image(9)),
            ("p", V::Nil),
            ("f", o("TelegramMediaFile", file_record(9))),
            ("f", V::Nil),
        ],
        &[],
    );
    recoded(
        "game",
        &[(
            vec![],
            vec![
                ("i", l(0)),
                ("h", l(0)),
                ("n", s("")),
                ("t", s("")),
                ("d", s("")),
                ("p", V::Nil),
                ("f", V::Nil),
            ],
        )],
    );
}

fn giveaway(prize: Option<(&'static str, V)>, description: V) -> Rec {
    let mut out = vec![
        ("flg", i(3)),
        ("cns", la(&[PI, 6])),
        ("cnt", sa(&["US", "DE"])),
        ("qty", i(10)),
    ];
    out.extend(prize);
    out.push(("unt", i(99)));
    out.push(("des", description));
    out
}

#[test]
fn giveaways_list_their_channels_and_prefer_months_over_stars() {
    let premium = giveaway(Some(("mts", i(6))), s("win"));
    let stars = giveaway(Some(("str", l(500))), V::Nil);
    let probes = kept("giveaway", &[premium.clone(), stars.clone()]);
    assert_eq!(
        picked(&probes[0]),
        facts(Value::Null, json!([[0, 5], [0, 6]]), false)
    );
    let mut both = giveaway(Some(("str", l(500))), V::Nil);
    both.insert(4, ("mts", i(6)));
    recoded(
        "giveaway",
        &[
            (both, giveaway(Some(("mts", i(6))), V::Nil)),
            (
                giveaway(None, V::Nil),
                giveaway(Some(("mts", i(0))), V::Nil),
            ),
        ],
    );
    equality(
        "giveaway",
        &premium,
        &[
            ("flg", i(1)),
            ("cns", la(&[PI])),
            ("cnt", sa(&["US"])),
            ("qty", i(1)),
            ("mts", i(3)),
            ("unt", i(1)),
            ("des", V::Nil),
        ],
        &[],
    );
}

#[test]
fn media_built_in_code_encodes_and_compares_like_decoded_media() {
    let dice = |value: i32| {
        vec![
            ("e", s("x")),
            ("ta", V::Nil),
            ("v", i(value)),
            ("gos", V::Nil),
            ("goa", V::Nil),
        ]
    };
    rebuilt("dice", dice(1), dice(2), false);
    let game = |id: i64| {
        vec![
            ("i", l(id)),
            ("h", l(2)),
            ("n", s("n")),
            ("t", s("t")),
            ("d", s("d")),
            ("p", image(1)),
            ("f", V::Nil),
        ]
    };
    rebuilt("game", game(1), game(2), false);
    let prize = |amount: i64| giveaway(Some(("str", l(amount))), s("d"));
    rebuilt("giveaway", prize(1), prize(2), false);
    let stream = |kind: i32| vec![("call", d(br#"{"id":1,"accessHash":1}"#)), ("k", i(kind))];
    let out = made(json!({
        "made": "rebuilt",
        "type": "live",
        "records": [hex(&stream(1)), hex(&stream(0))]
    }));
    assert_eq!(parse(&unhex(&out[0])), parse(&bytes(&stream(1))));
    assert_eq!(json!([out[1], out[2]]), json!([true, false]));
    let paid = |amount: i64| vec![("a", l(amount)), ("m", oa(vec![]))];
    rebuilt("paid", paid(1), paid(2), false);
    rebuilt("story", story(PI, 1, true), story(PI, 2, true), false);
    rebuilt("story", story(PI, 1, true), story(PI, 1, false), false);
    rebuilt(
        "webfile",
        web_file("a", "a/b", 1, vec![video()]),
        web_file("a", "a/b", 2, vec![]),
        false,
    );
}
