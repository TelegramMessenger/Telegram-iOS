use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_leftovers";

fn cat(parts: &[B]) -> B {
    parts.concat()
}
fn i(x: u32) -> B {
    x.to_le_bytes().to_vec()
}
fn l(x: i64) -> B {
    x.to_le_bytes().to_vec()
}
fn y(data: &[u8]) -> B {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        vec![254, data.len() as u8, (data.len() >> 8) as u8, 0]
    };
    out.extend_from_slice(data);
    out.resize((out.len() + 3) & !3, 0);
    out
}
fn s(text: &str) -> B {
    y(text.as_bytes())
}
fn v(items: &[B]) -> B {
    cat(&[i(0x1cb5c415), i(items.len() as u32), items.concat()])
}
fn t(id: u32, parts: &[B]) -> B {
    cat(&[i(id), parts.concat()])
}
fn tf(id: u32, flags: u32, parts: &[B]) -> B {
    cat(&[i(id), i(flags), parts.concat()])
}

fn document(id: i64) -> B {
    tf(
        0x8fd4c4d8,
        0,
        &[l(id), l(1), y(&[1]), i(1), s("a/b"), l(10), i(2), v(&[])],
    )
}
fn photo(id: i64) -> B {
    t(
        0xfb197a65,
        &[
            i(0),
            l(id),
            l(1),
            y(&[1]),
            i(1),
            v(&[t(0x75c78e60, &[s("x"), i(10), i(20), i(30)])]),
            i(2),
        ],
    )
}
fn broken_gift() -> B {
    tf(
        0x313a9547,
        0,
        &[l(901), t(0x36f8c871, &[l(1)]), l(25), l(20)],
    )
}

fn theme_settings(flags: u32, base: u32, tail: &[B]) -> B {
    tf(
        0xfa58b6d4,
        flags,
        &[t(base, &[]), i(0xff0000aa), tail.concat()],
    )
}

fn theme_cases() -> Vec<Value> {
    let wallpaper = tf(0x372efcd0, 1, &[i(0x10)]);
    let no_file = t(0xe0804116, &[l(0), i(4), wallpaper]);
    let settings = [
        theme_settings(0, 0xc3a12462, &[]),
        theme_settings(
            1 | 2 | 4 | 8,
            0xfbd81688,
            &[i(0xfffffffe), v(&[i(1), i(0xff000002)]), no_file],
        ),
        theme_settings(0, 0xb7b31ea8, &[]),
        theme_settings(0, 0x6d5f77ee, &[]),
        theme_settings(0, 0x5b11125a, &[]),
    ];
    let full = tf(
        0xa00e67d6,
        1 | 2 | 4 | 8 | 16 | 64,
        &[
            l(5),
            l(6),
            s("slug"),
            s("Title"),
            document(7),
            v(&settings),
            s("e"),
            i(3),
        ],
    );
    let bare = tf(0xa00e67d6, 0, &[l(8), l(9), s("s"), s("T")]);
    [full, bare]
        .into_iter()
        .map(|x| json!({"op":"theme","bytes":x}))
        .collect()
}

fn rights_cases() -> Vec<Value> {
    [0, 1 | 4, 1 << 12, (1 << 20) | (1 << 12) | 2]
        .into_iter()
        .map(|flags| json!({"op":"rights","bytes":tf(0x5fb224d5, flags, &[])}))
        .collect()
}

fn game_cases() -> Vec<Value> {
    let game = |flags: u32, tail: &[B]| {
        tf(
            0xbdf9653b,
            flags,
            &[
                l(1),
                l(2),
                s("short"),
                s("Title"),
                s("About"),
                photo(3),
                tail.concat(),
            ],
        )
    };
    [game(0, &[]), game(1, &[document(4)])]
        .into_iter()
        .map(|x| json!({"op":"game","bytes":x}))
        .collect()
}

fn action_cases() -> Vec<Value> {
    let price = t(0xbbb6b4a3, &[l(5), i(0)]);
    [
        t(0xb91bbd3a, &[t(0x3458f9c8, &[broken_gift(), v(&[])])]),
        t(0xb91bbd3a, &[t(0xc3dffc04, &[s("sun")])]),
        tf(0xea2c31d3, 0, &[broken_gift()]),
        tf(0x7e1c1187, 0, &[broken_gift()]),
        tf(0x774278d4, 0, &[broken_gift(), price.clone(), i(9)]),
        tf(0x73ada76b, 0, &[broken_gift(), price]),
        tf(
            0x444a6568,
            0,
            &[l(1), broken_gift(), l(2), i(3), i(4), s("addr")],
        ),
    ]
    .into_iter()
    .map(|x| json!({"op":"action","bytes":x}))
    .collect()
}

fn observe(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    assert_eq!(inputs.len(), expected.len());
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), inputs.len());
    for (index, (actual, expected)) in actual.into_iter().zip(expected).enumerate() {
        assert_eq!(actual, expected, "case {index} {}", inputs[index]);
    }
}

#[test]
fn themes_parse_and_rebuild_their_input_settings() {
    observe(
        theme_cases(),
        vec![json!(["TelegramTheme(id=5,accessHash=6,slug='slug',emoticon='e',title='Title',file=TelegramMediaFile(fileId=m5:7,resource=CloudDocumentMediaResource(datacenterId=2,fileId=7,accessHash=1,size=10,fileReference=x01),mimeType='a/b',size=10),settings=[TelegramThemeSettings(baseTheme=classic,accentColor=4278190250),TelegramThemeSettings(baseTheme=day,accentColor=4278190250,outgoingAccentColor=4294967294,messageColors=[1,4278190082],animateMessageColors=true,wallpaper=color(16)),TelegramThemeSettings(baseTheme=night,accentColor=4278190250),TelegramThemeSettings(baseTheme=tinted,accentColor=4278190250),TelegramThemeSettings(baseTheme=day,accentColor=4278190250)],isCreator=true,isDefault=true,installCount=3)",["4f50de8f000000006224a1c3aa0000ff","4f50de8f0f0000008816d8fbaa0000fffeffffff15c4b51c0200000001000000020000ff2e467a960000000000000000d0fc2e370100000010000000","4f50de8f00000000a81eb3b7aa0000ff","4f50de8f00000000ee775f6daa0000ff","4f50de8f000000008816d8fbaa0000ff"]]),json!(["TelegramTheme(id=8,accessHash=9,slug='s',title='T')",[]])],
    );
}

#[test]
fn admin_rights_drop_the_other_bit_and_send_it_back() {
    observe(
        rights_cases(),
        vec![
            json!("-"),
            json!(["TelegramChatAdminRights(rights=5)", "d524b25f05100000"]),
            json!(["TelegramChatAdminRights(rights=0)", "d524b25f00100000"]),
            json!([
                "TelegramChatAdminRights(rights=1048578)",
                "d524b25f02101000"
            ]),
        ],
    );
}

#[test]
fn games_keep_their_photo_and_document() {
    observe(
        game_cases(),
        vec![json!("TelegramMediaGame(gameId=1,accessHash=2,name='short',title='Title',description='About',image=TelegramMediaImage(imageId=m0:3,representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId=3,accessHash=1,sizeSpec='x',size=30,fileReference=x01),typeHint=generic)],reference=cloud(imageId=3,accessHash=1,fileReference=x01),flags=0))"),json!("TelegramMediaGame(gameId=1,accessHash=2,name='short',title='Title',description='About',image=TelegramMediaImage(imageId=m0:3,representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId=3,accessHash=1,sizeSpec='x',size=30,fileReference=x01),typeHint=generic)],reference=cloud(imageId=3,accessHash=1,fileReference=x01),flags=0),file=TelegramMediaFile(fileId=m5:4,resource=CloudDocumentMediaResource(datacenterId=2,fileId=4,accessHash=1,size=10,fileReference=x01),mimeType='a/b',size=10))")],
    );
}

#[test]
fn actions_with_unreadable_gifts_are_dropped() {
    observe(
        action_cases(),
        vec![
            json!("-"),
            json!("TelegramMediaAction(action=setChatTheme(chatTheme=emoticon('sun')))"),
            json!("-"),
            json!("-"),
            json!("-"),
            json!("-"),
            json!("-"),
        ],
    );
}
