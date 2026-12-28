#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_resources";

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn tl_string(value: &[u8]) -> Vec<u8> {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn tl(constructor: u32, parts: &[Vec<u8>]) -> String {
    hex_of(&[constructor.to_le_bytes().to_vec(), parts.concat()].concat())
}
fn album(flags: u32, parts: &[Vec<u8>]) -> String {
    tl(
        0xf46fe924,
        &[vec![flags.to_le_bytes().to_vec()], parts.to_vec()].concat(),
    )
}
fn input_document(reference: &[u8]) -> Vec<u8> {
    [
        0x1abfb575u32.to_le_bytes().to_vec(),
        31i64.to_le_bytes().to_vec(),
        32i64.to_le_bytes().to_vec(),
        tl_string(reference),
    ]
    .concat()
}

fn cloud_file() -> Rec {
    vec![
        ("d", i(2)),
        ("v", l(100)),
        ("l", i(7)),
        ("s", l(-5)),
        ("n64", l(5_000_000_000)),
        ("fr", d(&[1, 2, 3])),
    ]
}
fn photo_size() -> Rec {
    vec![
        ("d", i(2)),
        ("i", l(100)),
        ("h", l(101)),
        ("s", s("x")),
        ("n64", l(640)),
        ("fr", d(&[4, 5])),
    ]
}
fn document_size() -> Rec {
    vec![
        ("d", i(2)),
        ("i", l(100)),
        ("h", l(101)),
        ("s", s("m")),
        ("fr", d(&[6])),
    ]
}
fn peer_photo() -> Rec {
    vec![
        ("d", i(2)),
        ("p", l(9)),
        ("s", i(1)),
        ("v", l(3)),
        ("l", i(4)),
    ]
}
fn sticker_thumb() -> Rec {
    vec![("d", i(2)), ("t", i(5)), ("v", l(3)), ("l", i(4))]
}
fn document() -> Rec {
    vec![
        ("d", i(2)),
        ("f", l(99)),
        ("a", l(98)),
        ("n64", l(12)),
        ("fr", d(&[7])),
        ("fn", s("a.txt")),
    ]
}
fn local_file() -> Rec {
    vec![("f", l(44)), ("sr", b(true)), ("s64", l(10))]
}

fn variants(base: &Rec, changes: &[(&'static str, V)]) -> Vec<Rec> {
    std::iter::once(base.clone())
        .chain(
            changes
                .iter()
                .map(|(key, value)| with(base, key, value.clone())),
        )
        .collect()
}

fn first_only(count: usize) -> Value {
    json!((0..count).map(|x| x == 0).collect::<Vec<_>>())
}

#[test]
fn cloud_resources_round_trip_and_compare_every_identity_field() {
    let cases: [(&str, Rec, Vec<(&'static str, V)>); 4] = [
        (
            "cloudFile",
            cloud_file(),
            vec![
                ("d", i(3)),
                ("v", l(101)),
                ("l", i(8)),
                ("s", l(5)),
                ("n64", l(6)),
                ("fr", d(&[1, 2])),
            ],
        ),
        (
            "photoSize",
            photo_size(),
            vec![
                ("d", i(3)),
                ("i", l(1)),
                ("h", l(1)),
                ("s", s("y")),
                ("n64", l(1)),
                ("fr", V::Nil),
            ],
        ),
        (
            "documentSize",
            document_size(),
            vec![
                ("d", i(3)),
                ("i", l(1)),
                ("h", l(1)),
                ("s", s("y")),
                ("fr", V::Nil),
            ],
        ),
        (
            "peerPhoto",
            peer_photo(),
            vec![
                ("d", i(3)),
                ("p", V::Nil),
                ("s", i(0)),
                ("v", V::Nil),
                ("l", V::Nil),
            ],
        ),
    ];
    for (kind, base, changes) in cases {
        let records = variants(&base, &changes);
        let out = run(kind, &records, &["bytes", "same"]);
        assert_eq!(out["bytes"], hexes(&records), "{kind}");
        assert_eq!(out["same"], first_only(records.len()), "{kind}");
    }
}

#[test]
fn document_sticker_local_and_http_resources_compare_their_identity_fields() {
    let records = variants(
        &sticker_thumb(),
        &[("d", i(3)), ("t", V::Nil), ("v", l(9)), ("l", i(9))],
    );
    let out = run("stickerThumb", &records, &["bytes", "same"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["same"], first_only(5));

    let records = variants(
        &document(),
        &[
            ("d", i(3)),
            ("f", l(1)),
            ("a", l(1)),
            ("n64", l(1)),
            ("fr", d(&[8])),
            ("fn", s("other")),
        ],
    );
    let out = run("document", &records, &["bytes", "same"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(
        out["same"],
        json!([true, false, false, false, false, false, true])
    );

    let records = variants(
        &local_file(),
        &[("f", l(1)), ("sr", b(false)), ("s64", V::Nil)],
    );
    let out = run("localFile", &records, &["bytes", "same"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["same"], first_only(4));

    let reference = vec![("p", s("/tmp/a")), ("r", l(8)), ("t", i(1)), ("s64", l(3))];
    let records = variants(&reference, &[("p", s("/tmp/b")), ("r", l(9)), ("t", i(0))]);
    let out = run("localReference", &records, &["bytes", "same"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["same"], first_only(4));

    let http = vec![("u", s("https://e.org/a")), ("s64", l(3))];
    let records = variants(&http, &[("u", s("https://e.org/b")), ("s64", l(4))]);
    let out = run("http", &records, &["bytes", "same"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["same"], json!([true, false, true]));

    let web = vec![("u", s("https://e.org/w")), ("s64", l(3)), ("h", l(5))];
    let records = variants(&web, &[("u", s("x")), ("s64", l(4)), ("h", l(6))]);
    let out = run("webFile", &records, &["bytes", "same"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["same"], first_only(4));
}

#[test]
fn empty_records_take_zero_defaults_and_legacy_32_bit_sizes_widen() {
    let empty: Rec = vec![];
    let cases: [(&str, Rec, Rec); 9] = [
        (
            "cloudFile",
            empty.clone(),
            vec![
                ("d", i(0)),
                ("v", l(0)),
                ("l", i(0)),
                ("s", l(0)),
                ("n64", V::Nil),
                ("fr", V::Nil),
            ],
        ),
        (
            "photoSize",
            vec![("n", i(77))],
            vec![
                ("d", i(0)),
                ("i", l(0)),
                ("h", l(0)),
                ("s", s("")),
                ("n64", l(77)),
                ("fr", V::Nil),
            ],
        ),
        (
            "documentSize",
            empty.clone(),
            vec![
                ("d", i(0)),
                ("i", l(0)),
                ("h", l(0)),
                ("s", s("")),
                ("fr", V::Nil),
            ],
        ),
        (
            "peerPhoto",
            vec![("s", i(7))],
            vec![
                ("d", i(0)),
                ("p", V::Nil),
                ("s", i(0)),
                ("v", V::Nil),
                ("l", V::Nil),
            ],
        ),
        (
            "stickerThumb",
            empty.clone(),
            vec![("d", i(0)), ("t", V::Nil), ("v", V::Nil), ("l", V::Nil)],
        ),
        (
            "document",
            vec![("n", i(-1))],
            vec![
                ("d", i(0)),
                ("f", l(0)),
                ("a", l(0)),
                ("n64", l(-1)),
                ("fr", V::Nil),
                ("fn", V::Nil),
            ],
        ),
        (
            "localFile",
            vec![("s", i(12))],
            vec![("f", l(0)), ("sr", b(false)), ("s64", l(12))],
        ),
        (
            "localReference",
            vec![("s", i(13))],
            vec![("p", s("")), ("r", l(0)), ("t", i(0)), ("s64", l(13))],
        ),
        (
            "http",
            vec![("s", i(14))],
            vec![("u", s("")), ("s64", l(14))],
        ),
    ];
    for (kind, old, new) in cases {
        let out = run(kind, &[old], &["bytes"]);
        assert_eq!(out["bytes"], hexes(&[new]), "{kind}");
    }
    for (kind, new) in [
        (
            "cloudFile",
            vec![
                ("d", i(0)),
                ("v", l(0)),
                ("l", i(0)),
                ("s", l(0)),
                ("n64", l(15)),
                ("fr", V::Nil),
            ],
        ),
        (
            "document",
            vec![
                ("d", i(0)),
                ("f", l(0)),
                ("a", l(0)),
                ("n64", V::Nil),
                ("fr", V::Nil),
                ("fn", V::Nil),
            ],
        ),
    ] {
        let old = if kind == "cloudFile" {
            vec![("n", i(15))]
        } else {
            vec![]
        };
        assert_eq!(run(kind, &[old], &["bytes"])["bytes"], hexes(&[new]));
    }
    let missing = run("localFile", &[empty.clone()], &["bytes"]);
    assert_eq!(
        missing["bytes"],
        hexes(&[vec![("f", l(0)), ("sr", b(false)), ("s64", V::Nil)]])
    );
    let out = run("localReference", &[empty.clone()], &["bytes"]);
    assert_eq!(
        out["bytes"],
        hexes(&[vec![("p", s("")), ("r", l(0)), ("t", i(0)), ("s", V::Nil)]])
    );
    let out = run("http", &[empty.clone()], &["bytes"]);
    assert_eq!(out["bytes"], hexes(&[vec![("u", s("")), ("s64", V::Nil)]]));
    for (old, size) in [(vec![("s", i(16))], 16), (empty.clone(), 0)] {
        let out = run("webFile", &[old], &["bytes"]);
        assert_eq!(
            out["bytes"],
            hexes(&[vec![("u", s("")), ("s64", l(size)), ("h", l(0))]])
        );
    }
}

#[test]
fn resource_identifiers_fields_and_table_identifiers_are_pinned() {
    let out = run("cloudFile", &[cloud_file()], &["fields", "probe"]);
    assert_eq!(
        out["fields"][0],
        json!({"datacenterId":2,"volumeId":100,"localId":7,"secret":-5,"size":5000000000i64,"fileReference":"010203"})
    );
    let id = "telegram-cloud-file-2-100-7--5";
    assert_eq!(
        out["probe"][0],
        json!({"id":id,"size":5000000000i64,"empty":false,"kind":"CloudFileMediaResource","tableId":id,"parsedId":id})
    );
    for (kind, record, class, size, id) in [
        (
            "photoSize",
            photo_size(),
            "CloudPhotoSizeMediaResource",
            json!(640),
            "telegram-cloud-photo-size-2-100-x",
        ),
        (
            "documentSize",
            document_size(),
            "CloudDocumentSizeMediaResource",
            json!(null),
            "telegram-cloud-document-size-2-100-m",
        ),
        (
            "peerPhoto",
            peer_photo(),
            "CloudPeerPhotoSizeMediaResource",
            json!(null),
            "telegram-peer-photo-size-2-9-1-3-4",
        ),
        (
            "stickerThumb",
            sticker_thumb(),
            "CloudStickerPackThumbnailMediaResource",
            json!(null),
            "telegram-stickerpackthumbnail-2-5-3-4",
        ),
        (
            "document",
            document(),
            "CloudDocumentMediaResource",
            json!(12),
            "telegram-cloud-document-2-99",
        ),
        (
            "localFile",
            local_file(),
            "LocalFileMediaResource",
            json!(10),
            "telegram-local-file-44",
        ),
    ] {
        let out = run(kind, &[record], &["probe"]);
        assert_eq!(
            out["probe"][0],
            json!({"id":id,"size":size,"empty":false,"kind":class,"tableId":id,"parsedId":id}),
            "{kind}"
        );
    }
}

#[test]
fn absent_optional_parts_change_identifiers_and_table_identifiers_keep_sentinels() {
    let out = run("peerPhoto", &[vec![("d", i(2)), ("s", i(1))]], &["probe"]);
    let id = "telegram-peer-photo-size-2-1-0-0";
    assert_eq!(out["probe"][0]["id"], id);
    assert_eq!(out["probe"][0]["parsedId"], id);
    assert_eq!(
        out["probe"][0]["tableId"],
        "telegram-peer-photo-size-2--9223372036854775808-1--9223372036854775808--2147483648"
    );
    let out = run("stickerThumb", &[vec![("d", i(2))]], &["probe"]);
    let id = "telegram-stickerpackthumbnail-2-0-0";
    assert_eq!(out["probe"][0]["id"], id);
    assert_eq!(out["probe"][0]["parsedId"], id);
    assert_eq!(
        out["probe"][0]["tableId"],
        "telegram-stickerpackthumbnail-2--2147483648--9223372036854775808--2147483648"
    );
}

#[test]
fn path_url_secret_empty_and_wallpaper_resources_report_their_identifiers() {
    let url = "https://e.org/a";
    let hash = type_hash(url);
    for (kind, record, class, size, id) in [
        (
            "localReference",
            vec![("r", l(-8))],
            "LocalFileReferenceMediaResource",
            json!(null),
            "local-file--8".to_owned(),
        ),
        (
            "http",
            vec![("u", s(url)), ("s64", l(3))],
            "HttpReferenceMediaResource",
            json!(3),
            format!("http-{hash}"),
        ),
    ] {
        let out = run(kind, &[record], &["probe"]);
        assert_eq!(
            out["probe"][0],
            json!({"id":id,"size":size,"empty":false,"kind":class})
        );
    }
    let out = run(
        "webFile",
        &[vec![("u", s(url)), ("s64", l(3)), ("h", l(5))]],
        &["probe"],
    );
    assert_eq!(out["probe"][0]["id"], format!("proxy-{hash}-3-5"));
    assert_eq!(
        out["probe"][0]["location"],
        tl(
            0xc239d686,
            &[tl_string(url.as_bytes()), 5i64.to_le_bytes().to_vec()]
        )
    );

    let out = run("empty", &[vec![]], &["bytes", "probe", "same"]);
    assert_eq!(out["bytes"], json!([""]));
    assert_eq!(out["same"], json!([true]));
    assert_eq!(
        out["probe"][0],
        json!({"id":"empty-resource","size":null,"empty":true,"hash":0})
    );
    let wallpaper = vec![("s", s("blue"))];
    let records = variants(&wallpaper, &[("s", s("red"))]);
    let out = run("wallpaper", &records, &["bytes", "probe", "same"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["same"], json!([true, false]));
    assert_eq!(
        out["probe"][0],
        json!({"id":"wallpaper-blue","size":null,"empty":false,"kind":"WallpaperDataResource","sameSlugHash":true})
    );
}

fn secret() -> Rec {
    vec![
        ("i", l(5)),
        ("a", l(6)),
        ("s64", l(48)),
        ("ds64", l(41)),
        ("d", i(4)),
        (
            "k",
            o(
                "SecretFileEncryptionKey",
                vec![("k", d(&[1; 32])), ("i", d(&[2; 32]))],
            ),
        ),
    ]
}

#[test]
fn secret_resources_compare_sizes_location_and_key() {
    let records = variants(
        &secret(),
        &[
            ("i", l(1)),
            ("a", l(1)),
            ("s64", l(1)),
            ("ds64", l(1)),
            ("d", i(1)),
            (
                "k",
                o(
                    "SecretFileEncryptionKey",
                    vec![("k", d(&[3; 32])), ("i", d(&[2; 32]))],
                ),
            ),
        ],
    );
    let out = run("secretFile", &records, &["bytes", "same", "probe"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["same"], first_only(7));
    assert_eq!(
        out["probe"][0],
        json!({"id":"secret-file-5-4","size":41,"empty":false,"kind":"SecretFileMediaResource","validKey":true})
    );
    let mut old = without(&secret(), &["s64", "ds64"]);
    old.push(("s", i(32)));
    old.push(("ds", i(31)));
    let out = run("secretFile", &[old], &["bytes"]);
    let new = with(&with(&secret(), "s64", l(32)), "ds64", l(31));
    assert_eq!(out["bytes"], hexes(&[new]));
    let out = run(
        "secretFile",
        &[without(&secret(), &["s64", "ds64"])],
        &["bytes"],
    );
    let new = with(&with(&secret(), "s64", l(0)), "ds64", l(0));
    assert_eq!(out["bytes"], hexes(&[new]));
}

#[test]
fn codable_local_files_accept_legacy_sizes_and_omit_absent_ones() {
    let records = [
        local_file(),
        vec![("f", l(1)), ("s", i(9))],
        vec![("f", l(2))],
        vec![("sr", b(true))],
    ];
    let out = run("localFileJson", &records, &["bytes", "fields"]);
    assert_eq!(
        out["bytes"],
        json!([
            hex(&records[0]),
            hex(&vec![("f", l(1)), ("sr", b(false)), ("s64", l(9))]),
            hex(&vec![("f", l(2)), ("sr", b(false))]),
            null
        ])
    );
    assert_eq!(
        out["fields"],
        json!([
            {"fileId":44,"size":10,"isSecretRelated":true},
            {"fileId":1,"size":9,"isSecretRelated":false},
            {"fileId":2,"size":null,"isSecretRelated":false},
            null
        ])
    );
}

#[test]
fn album_cover_locations_flag_document_text_and_thumbnail() {
    super::require_linked_backend();
    let cover = |document: Value, title: &str, performer: &str, thumbnail: bool| {
        crate::common::invoke(
            SUITE,
            json!({"albumCover":{"datacenter":4,"document":document,"title":title,"performer":performer,"thumbnail":thumbnail}}),
        )
    };
    let out = cover(json!(null), "", "", false);
    assert_eq!(
        out,
        json!({"id":"AlbumCoverResource-4--","size":null,"reference":null,"same":[true,false],"bytes":"",
            "location":album(0, &[])})
    );
    let out = cover(json!({"cloud":true,"reference":"0a0b"}), "Song", "", true);
    assert_eq!(out["id"], "AlbumCoverResource-4-Song-");
    assert_eq!(out["reference"], "0a0b");
    assert_eq!(
        out["location"],
        album(
            7,
            &[
                input_document(&[10, 11]),
                tl_string(b"Song"),
                tl_string(b"")
            ]
        )
    );
    let out = cover(json!({"cloud":true}), "", "Band", false);
    assert_eq!(out["reference"], json!(null));
    assert_eq!(
        out["location"],
        album(
            3,
            &[input_document(&[]), tl_string(b""), tl_string(b"Band")]
        )
    );
    let out = cover(json!({"cloud":false}), "A", "B", false);
    assert_eq!(out["reference"], json!(null));
    assert_eq!(
        out["location"],
        album(2, &[tl_string(b"A"), tl_string(b"B")])
    );
}

#[test]
fn flat_resource_tables_are_byte_exact_and_decode_back() {
    for (kind, record, table) in [
        ("cloudFile", cloud_file(), "0c00000008000c000b000400080000001800000000000001100030002c0020001c00100008000400100000002c00000000f2052a01000000fbffffffffffffff0000000007000000640000000000000000000000020000000300000001020300"),
        ("photoSize", photo_size(), "0c00000008000c000b000400080000001800000000000003100030002c0020001800140008000400100000002c0000008002000000000000000000002400000065000000000000006400000000000000000000000200000002000000040500000100000078000000"),
        ("documentSize", document_size(), "0c00000008000a0009000400080000001400000000020e002400200014000c00080004000e00000020000000240000006500000000000000640000000000000000000000020000000100000006000000010000006d000000"),
        ("peerPhoto", peer_photo(), "100000000000000008000a0009000400080000001400000000040e002800240018001400080004000e000000040000000300000000000000000000000100000009000000000000000000000002000000"),
        ("stickerThumb", sticker_thumb(), "100000000000000008000c000b0004000800000014000000000000050c00180014001000080004000c0000000400000003000000000000000500000002000000"),
        ("document", document(), "100000000000000008000c000b0004000800000018000000000000061000280024001c0014000c0008000400100000002c000000200000000c000000000000006200000000000000630000000000000002000000010000000700000005000000612e747874000000"),
        ("localFile", local_file(), "0c00000008000a0009000400080000001000000000070a0018001000080007000a000000000000010a000000000000002c00000000000000"),
    ] {
        let out = run(kind, std::slice::from_ref(&record), &["flat"]);
        assert_eq!(out["flat"], json!([table]), "{kind}");
        assert_eq!(out["back"], hexes(&[record]), "{kind}");
    }
}

#[test]
fn flat_resources_drop_zero_sizes_empty_references_and_sentinel_identifiers() {
    let zero = with(&with(&cloud_file(), "n64", l(0)), "fr", d(&[]));
    let absent = with(&with(&cloud_file(), "n64", V::Nil), "fr", V::Nil);
    let out = run("cloudFile", &[zero, absent.clone()], &["flat"]);
    assert_eq!(out["back"], hexes(&[absent.clone(), absent]));

    for (kind, base) in [("photoSize", photo_size()), ("document", document())] {
        let zero = with(&with(&base, "n64", l(0)), "fr", d(&[]));
        let absent = with(&with(&base, "n64", V::Nil), "fr", V::Nil);
        let out = run(kind, &[zero, absent.clone()], &["flat"]);
        assert_eq!(out["back"], hexes(&[absent.clone(), absent]), "{kind}");
    }
    let empty_name = with(&document(), "fn", s(""));
    let no_name = with(&document(), "fn", V::Nil);
    let records = [empty_name, no_name];
    let out = run("document", &records, &["flat"]);
    assert_eq!(out["back"], hexes(&records));

    let bare = with(&document_size(), "fr", V::Nil);
    let out = run("documentSize", std::slice::from_ref(&bare), &["flat"]);
    assert_eq!(out["back"], hexes(&[bare]));

    let sentinels = vec![
        ("d", i(2)),
        ("p", l(i64::MIN)),
        ("s", i(0)),
        ("v", l(i64::MIN)),
        ("l", i(i32::MIN)),
    ];
    let absent = vec![
        ("d", i(2)),
        ("p", V::Nil),
        ("s", i(0)),
        ("v", V::Nil),
        ("l", V::Nil),
    ];
    let out = run("peerPhoto", &[sentinels, absent.clone()], &["flat"]);
    assert_eq!(out["back"], hexes(&[absent.clone(), absent]));
    let sentinels = vec![
        ("d", i(2)),
        ("t", i(i32::MIN)),
        ("v", l(i64::MIN)),
        ("l", i(i32::MIN)),
    ];
    let absent = vec![("d", i(2)), ("t", V::Nil), ("v", V::Nil), ("l", V::Nil)];
    let out = run("stickerThumb", &[sentinels, absent.clone()], &["flat"]);
    assert_eq!(out["back"], hexes(&[absent.clone(), absent]));
    let sentinel = with(&local_file(), "s64", l(i64::MIN));
    let out = run("localFile", &[sentinel], &["flat"]);
    assert_eq!(out["back"], hexes(&[with(&local_file(), "s64", V::Nil)]));
}

#[test]
fn resource_tables_with_no_or_unknown_member_kind_are_rejected() {
    super::require_linked_backend();
    let none = union_without_value(0);
    let unknown = union_without_value(99);
    let out = tables(SUITE, "cloudFile", &[EMPTY_TABLE, &none, &unknown]);
    assert_eq!(out, json!(["error", "error", "error"]));
    let ids = crate::common::invoke(SUITE, json!({"tableIds":[EMPTY_TABLE, unknown]}));
    assert_eq!(ids, json!(["", ""]));
}

#[test]
fn memberwise_resources_default_their_optional_fields() {
    super::require_linked_backend();
    let out = crate::common::invoke(
        SUITE,
        json!({"made":{"text":"a","number":10,"keyLength":31}}),
    );
    let key = o(
        "SecretFileEncryptionKey",
        vec![("k", d(&[1; 31])), ("i", d(&[2; 32]))],
    );
    let records = [
        vec![("p", s("a")), ("r", l(10)), ("t", i(0)), ("s", V::Nil)],
        vec![("u", s("a")), ("s64", l(10))],
        vec![
            ("i", l(10)),
            ("a", l(11)),
            ("s64", l(12)),
            ("ds64", l(13)),
            ("d", i(2)),
            ("k", key),
        ],
        vec![("s", s("a"))],
    ];
    for (index, record) in records.iter().enumerate() {
        assert_eq!(out[index]["bytes"], hex(record), "{index}");
    }
    assert_eq!(out[2]["probe"]["validKey"], false);
    assert_eq!(out[2]["probe"]["id"], "secret-file-10-2");
    assert_eq!(out[2]["probe"]["size"], 13);
    assert_eq!(out[0]["probe"]["id"], "local-file-10");
    assert_eq!(out[1]["probe"]["id"], format!("http-{}", type_hash("a")));
    assert_eq!(out[3]["probe"]["id"], "wallpaper-a");
}
