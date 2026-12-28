#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_references";

fn ask(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn user_peer(kind: i32) -> Rec {
    match kind {
        0 => vec![("_r", i(0)), ("i", l(5)), ("h", l(50))],
        1 => vec![("_r", i(1)), ("i", l(6))],
        _ => vec![("_r", i(2)), ("i", l(7)), ("h", l(70))],
    }
}

fn message(author: V, thread: V) -> Rec {
    vec![(
        "c",
        o(
            "MessageReferenceContent",
            vec![
                ("_r", i(1)),
                ("p", o("PeerReference", user_peer(2))),
                ("author", author),
                ("i.p", l((2 << 32) | 7)),
                ("i.n", i(0)),
                ("i.i", i(9)),
                ("tid", thread),
            ],
        ),
    )]
}

fn full_message() -> Rec {
    message(o("PeerReference", user_peer(0)), l(11))
}

fn read_message() -> Rec {
    message(V::Nil, l(11))
}

fn no_message() -> Rec {
    vec![("c", o("MessageReferenceContent", vec![("_r", i(0))]))]
}

fn page(id: i64, url: &str) -> Rec {
    vec![(
        "c",
        o(
            "WebpageReferenceContent",
            vec![("_r", i(1)), ("i", l(id)), ("u", s(url))],
        ),
    )]
}

fn no_page() -> Rec {
    vec![("c", o("WebpageReferenceContent", vec![("_r", i(0))]))]
}

#[test]
fn peer_references_round_trip_with_legacy_32_bit_ids() {
    for (kind, table) in [
        (0, "100000000000000008000c000b000400080000001000000000000001080014000c0004000800000032000000000000000500000000000000"),
        (1, "0c00000008000a0009000400080000000c000000000206000c000400060000000600000000000000"),
        (2, "100000000000000008000c000b000400080000001000000000000003080014000c0004000800000046000000000000000700000000000000"),
    ] {
        let record = user_peer(kind);
        let out = run("peer", std::slice::from_ref(&record), &["bytes", "flat"]);
        assert_eq!(out["bytes"], hexes(std::slice::from_ref(&record)));
        assert_eq!(out["back"], hexes(&[record]));
        assert_eq!(out["flat"], json!([table]));
    }
    let records = [
        vec![("i", i(-3)), ("h", l(1))],
        vec![("_r", i(1)), ("i", i(4))],
        vec![("_r", i(2)), ("i", i(8)), ("h", l(2))],
        vec![],
        vec![("_r", i(1))],
        vec![("_r", i(2))],
    ];
    let out = run("peer", &records, &["bytes"]);
    let channel = |id: i64, hash: i64| vec![("_r", i(2)), ("i", l(id)), ("h", l(hash))];
    let user = |id: i64, hash: i64| vec![("_r", i(0)), ("i", l(id)), ("h", l(hash))];
    let group = |id: i64| vec![("_r", i(1)), ("i", l(id))];
    assert_eq!(
        out["bytes"],
        hexes(&[
            user(-3, 1),
            group(4),
            channel(8, 2),
            user(0, 0),
            group(0),
            channel(0, 0)
        ])
    );
    let out = run(
        "peer",
        &[user_peer(0), user_peer(1), user_peer(2), user_peer(0)],
        &["same"],
    );
    assert_eq!(out["same"], json!([true, false, false, true]));
    let none = union_without_value(0);
    assert_eq!(
        tables(SUITE, "peer", &[EMPTY_TABLE, &none]),
        json!(["error", "error"])
    );
}

#[test]
fn peers_become_references_only_when_their_access_hash_is_known() {
    let id = |namespace: i64, id: i64| l((namespace << 32) | id);
    let out = ask(json!({"peerSources":[
        root("TelegramUser", vec![("i", id(0, 5)), ("ah", l(50))]),
        root("TelegramUser", vec![("i", id(0, 5))]),
        root("TelegramGroup", vec![("i", id(1, 6))]),
        root("TelegramChannel", vec![("i", id(2, 7)), ("ah", l(70))]),
        root("TelegramChannel", vec![("i", id(2, 7))]),
        root("TelegramCommunity", vec![("i", id(2, 8)), ("ah", l(80))]),
        root("TelegramCommunity", vec![("i", id(2, 8))]),
        root("TelegramSecretChat", vec![("i", id(3, 1)), ("r", id(0, 5)), ("h", l(9))]),
    ]}));
    assert_eq!(
        out,
        json!([
            hex(&user_peer(0)),
            null,
            hex(&user_peer(1)),
            hex(&user_peer(2)),
            null,
            hex(&vec![("_r", i(2)), ("i", l(8)), ("h", l(80))]),
            null,
            null
        ])
    );
}

#[test]
fn message_references_keep_location_and_drop_time_and_direction_in_postbox() {
    let records = [read_message(), message(V::Nil, V::Nil), no_message()];
    let out = run("message", &records, &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&records));
    let peer = hex(&user_peer(2));
    assert_eq!(
        out["probe"],
        json!([
            {"peer":peer,"author":null,"id":[[2,7],0,9],"timestamp":0,"incoming":false,"secret":false,"thread":11},
            {"peer":peer,"author":null,"id":[[2,7],0,9],"timestamp":0,"incoming":false,"secret":false,"thread":null},
            {"peer":null,"author":null,"id":null,"timestamp":null,"incoming":null,"secret":null,"thread":null}
        ])
    );
    let records = [
        read_message(),
        message(V::Nil, l(12)),
        message(V::Nil, V::Nil),
        no_message(),
        read_message(),
    ];
    let out = run("message", &records, &["same"]);
    assert_eq!(out["same"], json!([true, false, false, false, true]));
}

#[test]
fn message_references_lose_their_author_when_read_back_from_postbox() {
    let stored = [full_message()];
    let out = run("message", &stored, &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&[read_message()]));
    assert_eq!(out["probe"][0]["author"], Value::Null);
    let other = message(o("PeerReference", user_peer(1)), l(11));
    let out = run(
        "message",
        &[full_message(), other, read_message()],
        &["same"],
    );
    assert_eq!(out["same"], json!([true, true, true]));
}

#[test]
fn flat_message_and_webpage_references_skip_the_empty_case() {
    let records = [read_message(), message(V::Nil, V::Nil), no_message()];
    let out = run("message", &records, &["flat"]);
    assert_eq!(
        out["flat"],
        json!([
            "1c00000000000000000012002c00280000000c000000000000000400120000000b00000000000000020000000000000007000000000000000000000009000000000000000c00000008000c000b000400080000001000000000000003080014000c0004000800000046000000000000000700000000000000",
            "1c00000000000000000012002c00280000000c000000000000000400120000000000000000000080020000000000000007000000000000000000000009000000000000000c00000008000c000b000400080000001000000000000003080014000c0004000800000046000000000000000700000000000000",
            null
        ])
    );
    assert_eq!(
        out["back"],
        json!([hex(&records[0]), hex(&records[1]), null])
    );
    let records = [page(5, "u"), no_page()];
    let out = run("webpage", &records, &["bytes", "flat", "same"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(
        out["flat"],
        json!([
            "10000000000000000800100008000400080000000c00000005000000000000000100000075000000",
            null
        ])
    );
    assert_eq!(out["back"], json!([hex(&records[0]), null]));
    assert_eq!(out["same"], json!([true, false]));
    let out = run(
        "webpage",
        &[page(5, "u"), page(6, "u"), page(5, "v")],
        &["same"],
    );
    assert_eq!(out["same"], json!([true, false, false]));
    let defaults = vec![("c", o("WebpageReferenceContent", vec![("_r", i(1))]))];
    let out = run("webpage", &[defaults], &["bytes"]);
    assert_eq!(out["bytes"], hexes(&[page(0, "")]));
}

#[test]
fn theme_and_wallpaper_references_compare_slugs() {
    for kind in ["theme", "wallpaper"] {
        let slug = |value: &str| vec![("r", i(0)), ("s", s(value))];
        let records = [slug("a"), slug("b"), slug("a"), vec![]];
        let out = run(kind, &records, &["bytes", "same"]);
        assert_eq!(
            out["bytes"],
            hexes(&[slug("a"), slug("b"), slug("a"), slug("")])
        );
        assert_eq!(out["same"], json!([true, false, true, false]));
    }
}

#[test]
fn messages_become_references_only_for_stored_chats() {
    let id = |namespace: i64, id: i64| l((namespace << 32) | id);
    let chat = root("TelegramChannel", vec![("i", id(2, 7)), ("ah", l(70))]);
    let author = root("TelegramUser", vec![("i", id(0, 5)), ("ah", l(50))]);
    let source = |namespace: i32, known: bool, author: Value, peer: &str, secret: bool| {
        ask(
            json!({"messageSource":{"peer":peer,"author":author,"namespace":namespace,"known":known,
            "incoming":true,"secret":secret,"thread":11}}),
        )
    };
    let built = |author: V, secret: bool, time: i32| {
        let record = vec![(
            "c",
            o(
                "MessageReferenceContent",
                vec![
                    ("_r", i(1)),
                    ("p", o("PeerReference", user_peer(2))),
                    ("author", author.clone()),
                    ("i.p", l((2 << 32) | 7)),
                    ("i.n", i(0)),
                    ("i.i", i(5)),
                    ("tid", l(11)),
                ],
            ),
        )];
        let author_hex = match author {
            V::Object(_, fields) => json!(hex(&fields)),
            _ => Value::Null,
        };
        let facts = |time: i32, incoming: bool, secret: bool| {
            json!({"peer":hex(&user_peer(2)),"author":author_hex,"id":[[2,7],0,5],
                "timestamp":time,"incoming":incoming,"secret":secret,"thread":11})
        };
        json!({"bytes":hex(&record),"facts":facts(time, true, secret),"restored":facts(time, true, secret)})
    };
    let person = o("PeerReference", user_peer(0));
    let out = source(0, true, json!(author), &chat, true);
    assert_eq!(
        out,
        json!([built(person.clone(), true, 77), built(person, true, 78)])
    );
    let out = source(0, true, Value::Null, &chat, false);
    assert_eq!(
        out,
        json!([built(V::Nil, false, 77), built(V::Nil, false, 78)])
    );
    let empty = json!({"bytes":hex(&no_message()),"facts":{"peer":null,"author":null,"id":null,
        "timestamp":null,"incoming":null,"secret":null,"thread":null},"restored":null});
    let out = source(1, true, Value::Null, &chat, false);
    assert_eq!(out[0], empty);
    assert_eq!(out[1]["facts"]["thread"], 11);
    let out = source(0, false, Value::Null, &chat, false);
    assert_eq!(out[0], empty);
    let hidden = root("TelegramChannel", vec![("i", id(2, 7))]);
    let out = source(0, true, json!(author), &hidden, false);
    assert_eq!(out, json!([empty, empty]));
}

#[test]
fn only_loaded_webpages_become_references() {
    let loaded = vec![
        ("i", media_id(6, 12)),
        ("ct", i(1)),
        ("u", s("https://e.org")),
    ];
    let pending = vec![("i", media_id(6, 12)), ("ct", i(0)), ("pendingUrl", s("x"))];
    let out = ask(json!({"webpageSources":[hex(&loaded), hex(&pending)]}));
    assert_eq!(
        out,
        json!([hex(&page(12, "https://e.org")), hex(&no_page())])
    );
}

fn partials() -> Vec<Rec> {
    vec![
        vec![("_r", i(0)), ("msg", o("MessageReference", read_message()))],
        vec![("_r", i(1)), ("wpg", o("WebpageReference", page(5, "u")))],
        vec![
            ("_r", i(2)),
            (
                "spk",
                o("StickerPackReference", vec![("r", i(1)), ("n", s("p"))]),
            ),
        ],
        vec![("_r", i(3))],
        vec![("_r", i(4))],
        vec![("_r", i(5))],
        vec![("_r", i(6)), ("pg", o("PeerReference", user_peer(0)))],
    ]
}

#[test]
fn partial_references_round_trip_and_rebuild_full_references() {
    super::require_linked_backend();
    let media = root("TelegramMediaFile", file_record(1));
    let out = ask(
        json!({"type":"partial","records":hexes(&partials()),"media":media,
        "want":["bytes","probe","same","flat"]}),
    );
    assert_eq!(out["bytes"], hexes(&partials()));
    let file = o("TelegramMediaFile", file_record(1));
    let full = |kind: i32, mut context: Rec| {
        let mut record = vec![("_r", i(kind))];
        record.append(&mut context);
        record.push(("m", file.clone()));
        record
    };
    assert_eq!(
        out["probe"],
        hexes(&[
            full(1, vec![("msg", o("MessageReference", read_message()))]),
            full(2, vec![("wpg", o("WebpageReference", page(5, "u")))]),
            full(
                3,
                vec![(
                    "spk",
                    o("StickerPackReference", vec![("r", i(1)), ("n", s("p"))])
                )]
            ),
            full(4, vec![]),
            full(5, vec![]),
            full(6, vec![]),
            full(12, vec![("pr", o("PeerReference", user_peer(0)))]),
        ])
    );
    assert_eq!(
        out["same"],
        json!([true, false, false, false, false, false, false])
    );
    assert_eq!(out["back"], hexes(&partials()));
    assert_eq!(
        out["flat"],
        json!([
            "100000000000000008000a0009000400080000000c000000000106000a0004000600000018000000000012002c00280000000c000000000000000400120000000b00000000000000020000000000000007000000000000000000000009000000000000000c00000008000c000b000400080000001000000000000003080014000c0004000800000046000000000000000700000000000000",
            "100000000000000008000a0009000400080000000c0000000002060008000400060000000c0000000800100008000400080000000c00000005000000000000000100000075000000",
            "0c00000008000c000b000400080000000800000000000003e6ffffff0c00000008000a0009000400080000000c000000000206000800040006000000040000000100000070000000",
            "0c00000008000a000900040008000000080000000004020002000000",
            "0c00000008000a000900040008000000080000000005020002000000",
            "0c00000008000a000900040008000000080000000006020002000000",
            "100000000000000008000a0009000400080000000c0000000007060008000400060000000c00000008000c000b000400080000001000000000000001080014000c0004000800000032000000000000000500000000000000"
        ])
    );
}

#[test]
fn flat_saved_music_without_a_peer_is_no_reference() {
    let orphan = "0c00000008000c000800040008000000".to_owned() + "0c000000070000000400040004000000";
    assert_eq!(tables(SUITE, "partial", &[&orphan]), json!([null]));
}

#[test]
fn partial_references_without_context_or_with_unknown_tags() {
    let out = run("partial", &[vec![], vec![("_r", i(7))]], &["bytes"]);
    assert_eq!(out["bytes"], json!([null, null]));
    let empties = [
        vec![("_r", i(0)), ("msg", o("MessageReference", no_message()))],
        vec![("_r", i(1)), ("wpg", o("WebpageReference", no_page()))],
    ];
    let out = run("partial", &empties, &["flat"]);
    assert_eq!(
        out["flat"],
        json!([
            "0c00000008000a000900040008000000080000000001020002000000",
            "0c00000008000a000900040008000000080000000002020002000000"
        ])
    );
    assert_eq!(out["back"], hexes(&empties));
    let none = union_without_value(0);
    assert_eq!(
        tables(SUITE, "partial", &[EMPTY_TABLE, &none]),
        json!(["error", "error"])
    );
}

fn references(media: i64) -> Vec<Rec> {
    let file = o("TelegramMediaFile", file_record(media));
    let with_media = |kind: i32, context: Vec<(&'static str, V)>| {
        let mut record = vec![("_r", i(kind))];
        record.extend(context);
        record.push(("m", file.clone()));
        record
    };
    let peer = |kind| o("PeerReference", user_peer(kind));
    let transaction = o(
        "StarsTransactionReference",
        vec![
            ("peerId", l(5)),
            ("ton", b(false)),
            ("id", s("t")),
            ("refund", b(true)),
        ],
    );
    let story = with_media(10, vec![("pr", peer(0)), ("sid", i(3))]);
    vec![
        with_media(0, vec![]),
        with_media(1, vec![("msg", o("MessageReference", read_message()))]),
        with_media(2, vec![("wpg", o("WebpageReference", page(5, "u")))]),
        with_media(
            3,
            vec![("spk", o("StickerPackReference", vec![("r", i(2))]))],
        ),
        with_media(4, vec![]),
        with_media(5, vec![]),
        with_media(6, vec![]),
        with_media(7, vec![("pr", peer(0))]),
        with_media(8, vec![("pr", peer(0))]),
        with_media(9, vec![]),
        story,
        with_media(11, vec![("tr", transaction)]),
        with_media(12, vec![("pr", peer(0))]),
    ]
}

#[test]
fn media_references_round_trip_every_context() {
    super::require_linked_backend();
    let out = ask(json!({"type":"reference","records":hexes(&references(1)),
        "media":root("TelegramMediaFile", file_record(2)),"want":["bytes","probe"]}));
    assert_eq!(out["bytes"], hexes(&references(1)));
    let partial = partials();
    let expected_partials = [
        json!(null),
        json!(hex(&partial[0])),
        json!(hex(&partial[1])),
        json!(hex(&vec![
            ("_r", i(2)),
            ("spk", o("StickerPackReference", vec![("r", i(2))]))
        ])),
        json!(hex(&partial[3])),
        json!(hex(&partial[4])),
        json!(hex(&partial[5])),
        json!(null),
        json!(null),
        json!(null),
        json!(null),
        json!(null),
        json!(hex(&partial[6])),
    ];
    for (index, partial) in expected_partials.iter().enumerate() {
        let probe = &out["probe"][index];
        assert_eq!(
            *probe,
            json!({"media":[5,1],"abstractMedia":[5,1],"partial":partial,"anyPartial":partial,
                "file":hex(&references(1)[index]),"isImage":false,"updated":hex(&references(2)[index]),
                "replaced":hex(&references(2)[index]),
                "swappedIsFile":false,"swappedImage":[0,1],"resource":[true,false,true]}),
            "{index}"
        );
    }
}

#[test]
fn media_references_reject_unknown_tags_and_media_of_another_kind() {
    let mut records = vec![vec![], vec![("_r", i(13))]];
    for reference in references(1) {
        records.push(with(
            &reference,
            "m",
            o("TelegramMediaImage", image_record(1)),
        ));
    }
    let out = run("reference", &records, &["bytes"]);
    assert_eq!(out["bytes"], json!(vec![Value::Null; 15]));
}

#[test]
fn any_references_are_equal_only_with_the_same_context_and_media() {
    let mut all = references(1);
    all.extend(references(2));
    let hexes: Vec<String> = all.iter().map(hex).collect();
    let out = ask(json!({ "anyMatrix": hexes }));
    let expected: Vec<String> = (0..26)
        .map(|row| {
            (0..26)
                .map(|column| if row == column { '1' } else { '0' })
                .collect()
        })
        .collect();
    assert_eq!(out, json!(expected));
    let base = references(1);
    let other_peer = o("PeerReference", user_peer(1));
    let changed = vec![
        with(&base[1], "msg", o("MessageReference", no_message())),
        with(&base[2], "wpg", o("WebpageReference", page(6, "u"))),
        with(
            &base[3],
            "spk",
            o("StickerPackReference", vec![("r", i(4))]),
        ),
        with(&base[7], "pr", other_peer.clone()),
        with(&base[8], "pr", other_peer.clone()),
        with(&base[10], "pr", other_peer.clone()),
        with(&base[10], "sid", i(4)),
        with(
            &base[11],
            "tr",
            o("StarsTransactionReference", vec![("id", s("u"))]),
        ),
        with(&base[12], "pr", other_peer),
    ];
    let originals = [1, 2, 3, 7, 8, 10, 10, 11, 12];
    for (change, original) in changed.iter().zip(originals) {
        let records = vec![hex(&base[original]), hex(change), hex(&base[original])];
        let out = ask(json!({ "anyMatrix": records }));
        assert_eq!(out, json!(["101", "010", "101"]), "{original}");
    }
}

#[test]
fn resource_references_compare_context_and_resource() {
    let resource = |name: &str| root("WallpaperDataResource", vec![("s", s(name))]);
    let (first, second) = (resource("a"), resource("b"));
    let media = references(1);
    let peer = hex(&user_peer(0));
    let other = hex(&user_peer(1));
    let spec = |kind: &str, variant: bool, resource: &str| {
        json!({"kind":kind,"resource":resource,"media":hex(&media[if variant { 1 } else { 0 }]),
            "peer":if variant { &other } else { &peer },
            "message":hex(&if variant { no_message() } else { read_message() }),
            "wallpaper":if variant { Some("x") } else { None },
            "name":if variant { "n" } else { "m" }})
    };
    for kind in [
        "media",
        "standalone",
        "avatar",
        "avatarList",
        "author",
        "wallpaper",
        "pack",
        "theme",
        "sound",
    ] {
        let other_kind = if kind == "sound" {
            "standalone"
        } else {
            "sound"
        };
        let specs = [
            spec(kind, false, &first),
            spec(kind, false, &first),
            spec(kind, false, &second),
            spec(kind, true, &first),
            spec(other_kind, false, &first),
        ];
        let out = ask(json!({ "resourceMatrix": specs }));
        let context_free = kind == "standalone" || kind == "sound";
        let expected = if context_free {
            json!(["11010", "11010", "00100", "11010", "00001"])
        } else {
            json!(["11000", "11000", "00100", "00010", "00001"])
        };
        assert_eq!(out["matrix"], expected, "{kind}");
        assert_eq!(
            out["ids"],
            json!([
                "wallpaper-a",
                "wallpaper-a",
                "wallpaper-b",
                "wallpaper-a",
                "wallpaper-a"
            ])
        );
    }
}
