use serde_json::{json, Value};

type Bytes = Vec<u8>;

const LIST: &str = "account.getWallPapers";
const SAVE: &str = "account.saveWallPaper";
const INSTALL: &str = "account.installWallPaper";
const RESET: &str = "account.resetWallPapers";
const PART: &str = "upload.saveFilePart";
const UPLOAD: &str = "account.uploadWallPaper";
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn blob(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn text(value: &str) -> Bytes {
    blob(value.as_bytes())
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn file_settings() -> Bytes {
    words(&[0x372efcd0, 31, 0x111111, 0x222222, 40, 45])
}
fn plain_settings() -> Bytes {
    words(&[0x372efcd0, 0])
}
fn document(id: i64) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1),
        blob(&[1, 2]),
        words(&[100]),
        text("image/jpeg"),
        long(5),
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}
fn file(id: i64, hash: i64, flags: u32, slug: &str, settings: Option<Bytes>) -> Bytes {
    let flags = flags | if settings.is_some() { 4 } else { 0 };
    [
        words(&[0xa437c3ed]),
        long(id),
        words(&[flags]),
        long(hash),
        text(slug),
        document(id),
        settings.unwrap_or_default(),
    ]
    .concat()
}
fn color(value: u32) -> Bytes {
    [
        words(&[0xe0804116]),
        long(3),
        words(&[4, 0x372efcd0, 1, value]),
    ]
    .concat()
}
fn papers(hash: i64, items: &[Bytes]) -> Bytes {
    [words(&[0xcdc3858c]), long(hash), vector(items)].concat()
}
fn list_request(hash: i64) -> Bytes {
    [words(&[0x07967d36]), long(hash)].concat()
}
fn run(replies: Value, methods: &[&str], steps: Value) -> Value {
    super::require_linked_backend();
    let input = json!({"replies": replies, "methods": methods, "steps": steps});
    crate::common::batch("linked-state_wallpapers", &[input])
        .pop()
        .unwrap()
}
fn sea() -> Value {
    json!(["file", 10, 20, "sea", false])
}

#[test]
fn a_cached_list_is_emitted_first_and_a_frozen_account_loses_every_wallpaper() {
    let server = papers(
        111,
        &[
            file(10, 20, 0, "sea", Some(file_settings())),
            color(0x123456),
        ],
    );
    let other = papers(222, &[file(11, 0, 2, "sky", None)]);
    let got = run(
        json!({(LIST): [server, server, "FROZEN_METHOD_INVALID", words(&[0x1c199183]), other]}),
        &[LIST],
        json!([
            ["stored"],
            ["list", true],
            ["stored"],
            ["list", false],
            ["list", false],
            ["stored"],
            ["list", false],
            ["corrupt"],
            ["list", false],
            ["stored"],
        ]),
    );
    let full = json!([sea(), "builtin", ["color", 0x123456]]);
    let sky = json!(["file", 11, 0, "sky", true]);
    assert_eq!(
        got["trace"],
        json!([
            [0, null],
            [full],
            [3, 111],
            [full],
            [full, []],
            [0, -1],
            [["builtin"]],
            null,
            [["builtin"], ["builtin", sky]],
            [2, 222],
        ])
    );
    assert_eq!(
        got["payloads"][LIST],
        json!([
            list_request(0),
            list_request(111),
            list_request(111),
            list_request(0),
            list_request(0)
        ])
    );
}

#[test]
fn only_file_wallpapers_are_saved_removed_and_installed_and_errors_are_swallowed() {
    let server = papers(
        7,
        &[
            file(10, 20, 0, "sea", Some(file_settings())),
            file(11, 0, 0, "sky", None),
        ],
    );
    let got = run(
        json!({
            (LIST): [server],
            (SAVE): [words(&[TRUE]), "WALLPAPER_INVALID"],
            (INSTALL): [words(&[TRUE]), "WALLPAPER_INVALID"],
            (RESET): [words(&[TRUE]), "RESET_FAILED"],
        }),
        &[SAVE, INSTALL, RESET],
        json!([
            ["list", true],
            ["save", -1],
            ["delete", -1],
            ["install", -1],
            ["save", 0],
            ["delete", 0],
            ["install", 0],
            ["install", 1],
            ["reset"],
            ["reset"],
        ]),
    );
    assert_eq!(
        got["trace"],
        json!([
            [[sea(), ["file", 11, 0, "sky", false], "builtin"]],
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0
        ])
    );
    let slug = |name: &str| [words(&[0x72091c80]), text(name)].concat();
    let save = |unsave: u32| {
        [
            words(&[0x6c5a5b37]),
            slug("sea"),
            words(&[unsave]),
            file_settings(),
        ]
        .concat()
    };
    assert_eq!(got["payloads"][SAVE], json!([save(FALSE), save(TRUE)]));
    let by_id = [
        words(&[0xfeed5769, 0xe630b979]),
        long(10),
        long(20),
        file_settings(),
    ]
    .concat();
    let by_slug = [words(&[0xfeed5769]), slug("sky"), plain_settings()].concat();
    assert_eq!(got["payloads"][INSTALL], json!([by_id, by_slug]));
    assert_eq!(
        got["payloads"][RESET],
        json!([words(&[0xbb3b9804]), words(&[0xbb3b9804])])
    );
}

#[test]
fn an_upload_ignores_the_requested_mime_type_and_reports_both_kinds_of_failure() {
    let got = run(
        json!({
            (PART): [words(&[TRUE]), words(&[TRUE]), "FILE_PART_INVALID"],
            (UPLOAD): [file(30, 40, 1, "mine", None), "WALLPAPER_FILE_INVALID"],
        }),
        &[PART, UPLOAD],
        json!([
            ["upload", 9, [4, 5, 6], "image/png", true],
            ["upload", 8, [7, 8], "image/png", false],
            ["upload", 7, [9], "image/png", false],
        ]),
    );
    assert_eq!(
        got["trace"],
        json!([
            [[["progress", 1], ["file", 30, 40, "mine", false]], false],
            [[["progress", 1]], true],
            [[], true],
        ])
    );
    let parts: Vec<Bytes> = serde_json::from_value(got["payloads"][PART].clone()).unwrap();
    assert_eq!(parts.len(), 3);
    let ids: Vec<Bytes> = parts.iter().map(|part| part[4..12].to_vec()).collect();
    for (index, bytes) in [vec![4, 5, 6], vec![7, 8]].iter().enumerate() {
        assert_eq!(
            parts[index],
            [
                words(&[0xb304a621]),
                ids[index].clone(),
                words(&[0]),
                blob(bytes)
            ]
            .concat()
        );
    }
    let request = |id: &Bytes, flags: u32| {
        [
            words(&[0xe39a8f03, flags, 0xf52ff27f]),
            id.clone(),
            words(&[1]),
            text("file.jpg"),
            text(""),
            text("image/jpeg"),
            words(&[0x372efcd0, 2]),
        ]
        .concat()
    };
    assert_eq!(
        got["payloads"][UPLOAD],
        json!([request(&ids[0], 1), request(&ids[1], 0)])
    );
}
