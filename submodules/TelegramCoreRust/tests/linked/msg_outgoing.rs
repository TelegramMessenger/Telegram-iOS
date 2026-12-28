use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_outgoing";

fn cat(parts: &[B]) -> B {
    parts.concat()
}
fn i(x: u32) -> B {
    x.to_le_bytes().to_vec()
}
fn l(x: i64) -> B {
    x.to_le_bytes().to_vec()
}
fn d(x: f64) -> B {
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

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), expected.len());
    for (index, (actual, expected)) in actual.into_iter().zip(&expected).enumerate() {
        assert_eq!(&normalize(actual), expected, "case {index}");
    }
}
fn normalize(value: Value) -> Value {
    match value {
        Value::String(mut text) => {
            for marker in ["=m7:", "=m8:"] {
                if let Some(start) = text.find(marker).map(|x| x + marker.len()) {
                    let length = text[start..]
                        .find(|c: char| c != '-' && !c.is_ascii_digit())
                        .unwrap_or(text.len() - start);
                    text.replace_range(start..start + length, "*");
                }
            }
            Value::String(text)
        }
        Value::Array(items) => items.into_iter().map(normalize).collect(),
        other => other,
    }
}
const MARKUP: &str = "ReplyMarkupMessageAttribute(rows=[ReplyMarkupRow(buttons=[ReplyMarkupButton(title='b',action=disabled)])],flags=8)";
const ENTITIES: &str =
    "TextEntitiesMessageAttribute(entities=[MessageTextEntity(range=0..2,type=Bold)])";
fn expected(value: Value) -> Value {
    match value {
        Value::String(text) => json!(text.replace("$M;", MARKUP).replace("$E;", ENTITIES)),
        Value::Array(items) => items.into_iter().map(expected).collect(),
        other => other,
    }
}
fn button(text: &str, kind: B) -> B {
    tf(0x11c1a322, 0, &[s(text), kind])
}
fn inline(flags: u32, buttons: &[B]) -> B {
    tf(0xb2b15770, flags, &[v(&[t(0x19420af6, &[v(buttons)])])])
}
fn web_document(url: &str, mime: &str, attributes: &[B]) -> B {
    t(0x1c570ed1, &[s(url), l(5), i(10), s(mime), v(attributes)])
}
fn plain_document(url: &str, mime: &str, attributes: &[B]) -> B {
    t(0xf9c8bcc6, &[s(url), i(11), s(mime), v(attributes)])
}
fn dimensions(w: u32, h: u32) -> B {
    t(0x6c37c15c, &[i(w), i(h)])
}
fn bold() -> B {
    v(&[t(0xbd610bc9, &[i(0), i(2)])])
}
fn auto(text: &str) -> B {
    tf(0x764cf810, 0, &[s(text)])
}
fn auto_full(text: &str, entities: B, markup: B) -> B {
    tf(0x764cf810, 6, &[s(text), entities, markup])
}
fn text_message(flags: u32, text: &str, parts: &[B]) -> B {
    tf(0x8c7f65e2, flags, &[s(text), parts.concat()])
}
fn point(long: f64, lat: f64) -> B {
    tf(0xb2a2f663, 0, &[d(long), d(lat), l(0)])
}
fn geo(flags: u32, parts: &[B]) -> B {
    tf(0x051846fd, flags, &[point(2.5, 1.5), parts.concat()])
}
fn contact(flags: u32, card: &str, parts: &[B]) -> B {
    tf(
        0x18d1cdc2,
        flags,
        &[s("123"), s("Ann"), s("Bee"), s(card), parts.concat()],
    )
}
fn invoice(flags: u32, title: &str, parts: &[B]) -> B {
    let photo = if flags & 1 != 0 {
        web_document("https://a/p.jpg", "image/jpeg", &[])
    } else {
        vec![]
    };
    tf(
        0x354a9b09,
        flags,
        &[s(title), s("desc"), photo, s("USD"), l(500), parts.concat()],
    )
}
fn webpage(flags: u32, text: &str, entities: B, url: &str, markup: B) -> B {
    tf(0x809ad9a6, flags, &[s(text), entities, s(url), markup])
}
fn rich(flags: u32, text: &str, markup: B) -> B {
    let block = t(0x467a0766, &[t(0x744694e0, &[s(text)])]);
    tf(
        0x0a617e7b,
        flags,
        &[markup, tf(0xbaf39d8b, 0, &[v(&[block]), v(&[]), v(&[])])],
    )
}
fn widget(flags: u32, before: &[B], message: &str, after: &[B]) -> B {
    tf(
        0xbaa17834,
        flags,
        &[
            i(100),
            i(50),
            y(&[1, 2, 3]),
            before.concat(),
            s(message),
            after.concat(),
        ],
    )
}
fn external(flags: u32, kind: &str, parts: &[B], send: B) -> B {
    tf(0x11965f3a, flags, &[s("r"), s(kind), parts.concat(), send])
}
fn media_result(flags: u32, kind: &str, parts: &[B], send: B) -> B {
    tf(0x92c86cf3, flags, &[s("m"), s(kind), parts.concat(), send])
}
fn result_photo() -> B {
    tf(
        0xfb197a65,
        0,
        &[
            l(21),
            l(1),
            y(&[3]),
            i(9),
            v(&[t(0x75c78e60, &[s("x"), i(10), i(20), i(30)])]),
            i(2),
        ],
    )
}
fn result_document() -> B {
    tf(
        0x8fd4c4d8,
        0,
        &[
            l(22),
            l(1),
            y(&[3]),
            i(9),
            s("video/mp4"),
            l(9),
            i(2),
            v(&[]),
        ],
    )
}
const USER: i64 = 12;
const SECRET: i64 = (3 << 32) | 5;
fn outgoing(peer: i64, bytes: B) -> Value {
    json!({"op":"outgoing","peer":peer,"bot":13,"bytes":bytes})
}

fn cases_e() -> Vec<Value> {
    let small = inline(0, &[button("b", i(0xa438619d))]);
    let thumb = web_document("https://a/t.jpg", "image/jpeg", &[dimensions(30, 40)]);
    let bare_thumb = plain_document("https://a/t.mp4", "video/mp4", &[]);
    let mut list = vec![];

    let out = |flags: u32, kind: &str, parts: &[B], send: B| external(flags, kind, parts, send);
    let media =
        |flags: u32, kind: &str, parts: &[B], send: B| media_result(flags, kind, parts, send);
    let captioned = auto_full("cap", bold(), small.clone());
    let titled = [result_photo(), result_document(), s("gt"), s("gd")];
    list.extend([
        outgoing(
            USER,
            media(1 | 2 | 4 | 8, "game", &titled, captioned.clone()),
        ),
        outgoing(USER, media(0, "game", &[], auto(""))),
        outgoing(
            SECRET,
            media(
                1 | 2,
                "game",
                &[result_photo(), result_document()],
                captioned.clone(),
            ),
        ),
        outgoing(
            SECRET,
            media(1, "game", &[result_photo()], captioned.clone()),
        ),
        outgoing(SECRET, media(0, "game", &[], captioned.clone())),
        outgoing(
            USER,
            media(
                1 | 2,
                "gif",
                &[result_photo(), result_document()],
                captioned.clone(),
            ),
        ),
        outgoing(
            USER,
            media(
                1 | 2,
                "video",
                &[result_photo(), result_document()],
                captioned.clone(),
            ),
        ),
        outgoing(
            USER,
            media(2, "video", &[result_document()], captioned.clone()),
        ),
        outgoing(USER, media(0, "video", &[], captioned.clone())),
        outgoing(USER, out(16, "photo", &[thumb.clone()], captioned.clone())),
        outgoing(USER, out(16, "photo", &[bare_thumb.clone()], auto("c"))),
        outgoing(USER, out(0, "photo", &[], auto("c"))),
        outgoing(
            USER,
            out(
                16 | 32,
                "document",
                &[
                    thumb.clone(),
                    plain_document("https://a/dir/report.pdf", "application/pdf", &[]),
                ],
                auto("d"),
            ),
        ),
        outgoing(
            USER,
            out(
                16 | 32,
                "gif",
                &[
                    bare_thumb.clone(),
                    web_document(
                        "https://a/x/clip.mp4",
                        "video/mp4",
                        &[dimensions(8, 6), tf(0x34b22519, 0, &[d(2.5), i(8), i(6)])],
                    ),
                ],
                auto("g"),
            ),
        ),
        outgoing(
            USER,
            out(
                2 | 4 | 32,
                "audio",
                &[
                    s("song"),
                    s("band"),
                    web_document("", "audio/mpeg", &[tf(0x9852f9c6, 0, &[i(7)])]),
                ],
                auto("a"),
            ),
        ),
        outgoing(USER, out(0, "voice", &[], auto("v"))),
        outgoing(
            SECRET,
            out(
                32,
                "document",
                &[web_document("https://a/s.bin", "a/b", &[])],
                auto("s"),
            ),
        ),
        outgoing(
            SECRET,
            out(
                32,
                "document",
                &[plain_document("https://a/h.bin", "a/b", &[])],
                auto("h"),
            ),
        ),
        outgoing(USER, out(0, "article", &[], auto("o"))),
        outgoing(
            USER,
            out(
                0,
                "article",
                &[],
                text_message(1 | 2 | 4, "t", &[bold(), small.clone()]),
            ),
        ),
        outgoing(USER, out(0, "article", &[], rich(4, "r", small.clone()))),
        outgoing(USER, out(0, "article", &[], geo(4, &[small.clone()]))),
        outgoing(
            USER,
            out(0, "article", &[], contact(4, "", &[small.clone()])),
        ),
        outgoing(
            USER,
            out(0, "article", &[], invoice(4, "i", &[small.clone()])),
        ),
        outgoing(
            USER,
            out(
                0,
                "article",
                &[],
                webpage(6, "w", bold(), "https://p", small.clone()),
            ),
        ),
        outgoing(
            USER,
            out(
                0,
                "article",
                &[],
                widget(4 | 16 | 32, &[small.clone()], "m", &[bold()]),
            ),
        ),
        outgoing(
            SECRET,
            out(
                0,
                "article",
                &[],
                widget(4 | 16, &[small.clone()], "m", &[bold()]),
            ),
        ),
        outgoing(SECRET, out(0, "article", &[], widget(0, &[], "", &[]))),
    ]);
    let article = out(0, "article", &[], auto("p"));
    list.extend([
        json!({"op":"outgoing","peer":USER,"bot":13,"bytes":article,"thread":40,"schedule":900,"silent":true,"stars":3,"postpone":true,"correlation":55}),
        json!({"op":"outgoing","peer":USER,"bot":13,"bytes":article,"thread":40,"reply":41,"hideVia":true}),
        json!({"op":"outgoing","peer":USER,"bot":13,"bytes":out(0, "article", &[], webpage(0, "w", vec![], "https://p", vec![])),"hideVia":true}),
        json!({"op":"enqueue","peer":USER,"bot":13,"bytes":article}),
        json!({"op":"enqueue","peer":USER,"bot":13,"bytes":media(0, "video", &[], auto("n"))}),
    ]);
    list
}

#[test]
fn inline_bot_results_become_outgoing_messages_and_enqueue() {
    check(
        cases_e(),
        vec![expected(json!("message(text='',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='m'),InlineBotMessageAttribute(peerId=u13),$E;,$M;],mediaReference=standalone(media=TelegramMediaGame(gameId=0,accessHash=0,name='',title='gt',description='gd',image=TelegramMediaImage(imageId=m0:21,representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId=21,accessHash=1,sizeSpec='x',size=30,fileReference=x03),typeHint=generic)],reference=cloud(imageId=21,accessHash=1,fileReference=x03),flags=0),file=TelegramMediaFile(fileId=m5:22,resource=CloudDocumentMediaResource(datacenterId=2,fileId=22,accessHash=1,size=9,fileReference=x03),mimeType='video/mp4',size=9))))")),expected(json!("message(text='',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='m'),InlineBotMessageAttribute(peerId=u13)],mediaReference=standalone(media=TelegramMediaGame(gameId=0,accessHash=0,name='',title='',description='')))")),expected(json!("message(text='cap',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='m'),InlineBotMessageAttribute(peerId=u13),$E;],mediaReference=standalone(media=TelegramMediaFile(fileId=m5:22,resource=CloudDocumentMediaResource(datacenterId=2,fileId=22,accessHash=1,size=9,fileReference=x03),mimeType='video/mp4',size=9)))")),expected(json!("message(text='cap',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='m'),InlineBotMessageAttribute(peerId=u13),$E;],mediaReference=standalone(media=TelegramMediaImage(imageId=m0:21,representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId=21,accessHash=1,sizeSpec='x',size=30,fileReference=x03),typeHint=generic)],reference=cloud(imageId=21,accessHash=1,fileReference=x03),flags=0)))")),expected(json!("message(text='cap',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='m'),InlineBotMessageAttribute(peerId=u13),$E;])")),expected(json!("message(text='cap',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='m'),InlineBotMessageAttribute(peerId=u13),$E;,$M;],mediaReference=standalone(media=TelegramMediaFile(fileId=m5:22,resource=CloudDocumentMediaResource(datacenterId=2,fileId=22,accessHash=1,size=9,fileReference=x03),mimeType='video/mp4',size=9)))")),expected(json!("message(text='cap',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='m'),InlineBotMessageAttribute(peerId=u13),$E;,$M;],mediaReference=standalone(media=TelegramMediaImage(imageId=m0:21,representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId=21,accessHash=1,sizeSpec='x',size=30,fileReference=x03),typeHint=generic)],reference=cloud(imageId=21,accessHash=1,fileReference=x03),flags=0)))")),expected(json!("message(text='cap',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='m'),InlineBotMessageAttribute(peerId=u13),$E;,$M;],mediaReference=standalone(media=TelegramMediaFile(fileId=m5:22,resource=CloudDocumentMediaResource(datacenterId=2,fileId=22,accessHash=1,size=9,fileReference=x03),mimeType='video/mp4',size=9)))")),expected(json!("-")),expected(json!("message(text='cap',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13),$E;,$M;],mediaReference=standalone(media=TelegramMediaImage(imageId=m7:*,representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=30,height=40),resource=WebFileReferenceMediaResource(url='https://a/t.jpg',actualSize=10,accessHash=5),typeHint=generic)],flags=0)))")),expected(json!("message(text='c',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13)],mediaReference=standalone(media=TelegramMediaImage(imageId=m7:*,representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=128,height=128),resource=HttpReferenceMediaResource(url='https://a/t.mp4',size=11),typeHint=generic)],flags=0)))")),expected(json!("message(text='c',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13)])")),expected(json!("message(text='d',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13)],mediaReference=standalone(media=TelegramMediaFile(fileId=m8:*,resource=EmptyMediaResource(),previewRepresentations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=30,height=40),resource=WebFileReferenceMediaResource(url='https://a/t.jpg',actualSize=10,accessHash=5),typeHint=generic)],mimeType='application/pdf',attributes=[FileName(fileName='report.pdf')])))")),expected(json!("message(text='g',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13)],mediaReference=standalone(media=TelegramMediaFile(fileId=m8:*,resource=EmptyMediaResource(),videoThumbnails=[VideoThumbnail(dimensions=PixelDimensions(width=128,height=128),resource=HttpReferenceMediaResource(url='https://a/t.mp4',size=11))],mimeType='video/mp4',attributes=[FileName(fileName='clip.mp4'),Animated,ImageSize(size=PixelDimensions(width=8,height=6)),Video(duration=2.5,size=PixelDimensions(width=8,height=6),flags=0)])))")),expected(json!("message(text='a',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13)],mediaReference=standalone(media=TelegramMediaFile(fileId=m8:*,resource=EmptyMediaResource(),mimeType='audio/mpeg',attributes=[FileName(fileName='file'),Audio(duration=7,title='song',performer='band')])))")),expected(json!("message(text='v',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13)],mediaReference=standalone(media=TelegramMediaFile(fileId=m8:*,resource=EmptyMediaResource(),mimeType='application/binary',attributes=[FileName(fileName='file'),Audio(isVoice=true,duration=0)])))")),expected(json!("message(text='s',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13)],mediaReference=standalone(media=TelegramMediaFile(fileId=m8:*,resource=WebFileReferenceMediaResource(url='https://a/s.bin',actualSize=10,accessHash=5),mimeType='a/b',attributes=[FileName(fileName='s.bin')])))")),expected(json!("message(text='h',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13)],mediaReference=standalone(media=TelegramMediaFile(fileId=m8:*,resource=EmptyMediaResource(),mimeType='a/b',attributes=[FileName(fileName='h.bin')])))")),expected(json!("message(text='o',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13)])")),expected(json!("message(text='t',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13),$E;,$M;,WebpagePreviewMessageAttribute(),OutgoingContentInfoMessageAttribute(flags=1)])")),expected(json!("message(text='',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13),RichTextMessageAttribute(instantPage=InstantPage(blocks=[paragraph(plain('r'))],isComplete=true,url='')),$M;])")),expected(json!("message(text='',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13),$M;],mediaReference=standalone(media=TelegramMediaMap(latitude=1.5,longitude=2.5)))")),expected(json!("message(text='',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13),$M;],mediaReference=standalone(media=TelegramMediaContact(firstName='Ann',lastName='Bee',phoneNumber='123')))")),expected(json!("message(text='',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13),$M;],mediaReference=standalone(media=TelegramMediaInvoice(title='i',description='desc',currency='USD',totalAmount=500,startParam='',flags=0,version=1)))")),expected(json!("message(text='w',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r',webpageUrl='https://p'),InlineBotMessageAttribute(peerId=u13),$E;,$M;,WebpagePreviewMessageAttribute()])")),expected(json!("message(text='m',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13),InvertMediaMessageAttribute(),$E;,$M;],mediaReference=standalone(media=TelegramMediaWidget(width=100,height=50,payload=x010203,invertMedia=true)))")),expected(json!("message(text='m',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13),$E;])")),expected(json!("-")),expected(json!("message(text='p',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r'),InlineBotMessageAttribute(peerId=u13),OutgoingScheduleInfoMessageAttribute(scheduleTime=900),NotificationInfoMessageAttribute(flags=1),PaidStarsMessageAttribute(stars=StarsAmount(value=3,nanos=0),postponeSending=true)],threadId=40,replyToMessageId=EngineMessageReplySubject(messageId=u12_0_40),correlationId=55)")),expected(json!("message(text='p',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r',hideVia=true)],threadId=40,replyToMessageId=EngineMessageReplySubject(messageId=u12_0_41))")),expected(json!("message(text='w',attributes=[OutgoingChatContextResultMessageAttribute(queryId=77,id='r',hideVia=true,webpageUrl='https://p'),WebpagePreviewMessageAttribute()])")),expected(json!([true,["p"]])),expected(json!([false,[]]))],
    );
}
