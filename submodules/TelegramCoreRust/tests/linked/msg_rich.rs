use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_rich";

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

fn user(id: i64) -> B {
    t(0x59511722, &[l(id)])
}

fn message(peer: B, id: u32, extra: u32, extra2: u32, opt: &[(&str, B)]) -> B {
    let order: [(&str, u32, u32); 35] = [
        ("from", 0, 8),
        ("boosts", 0, 29),
        ("rank", 1, 12),
        ("peer", 9, 0),
        ("saved", 0, 28),
        ("fwd", 0, 2),
        ("via", 0, 11),
        ("biz", 1, 0),
        ("guest", 1, 19),
        ("reply", 0, 3),
        ("date", 9, 0),
        ("text", 9, 0),
        ("media", 0, 9),
        ("markup", 0, 6),
        ("entities", 0, 7),
        ("views", 0, 10),
        ("replies", 0, 23),
        ("edit", 0, 15),
        ("author", 0, 16),
        ("group", 0, 17),
        ("reactions", 0, 20),
        ("restriction", 0, 22),
        ("ttl", 0, 25),
        ("quick", 0, 30),
        ("effect", 1, 2),
        ("fact", 1, 3),
        ("report", 1, 5),
        ("paid", 1, 6),
        ("suggested", 1, 7),
        ("repeat", 1, 10),
        ("summary", 1, 11),
        ("rich", 1, 13),
        ("", 9, 0),
        ("", 9, 0),
        ("", 9, 0),
    ];
    for (name, _) in opt {
        assert!(order.iter().any(|x| x.0 == *name), "{name}");
    }
    let mut flags = [extra, extra2];
    let mut body = vec![];
    for (name, word, bit) in order {
        if name == "peer" {
            body.push(peer.clone());
        } else if let Some((_, value)) = opt.iter().find(|x| x.0 == name) {
            if word < 2 {
                flags[word as usize] |= 1 << bit;
            }
            body.push(value.clone());
        } else if name == "date" {
            body.push(i(100));
        } else if name == "text" {
            body.push(s(""));
        }
    }
    cat(&[
        i(0xf901a47e),
        i(flags[0]),
        i(flags[1]),
        i(id),
        body.concat(),
    ])
}

fn photo(id: i64) -> B {
    tf(
        0xfb197a65,
        0,
        &[
            l(id),
            l(1),
            y(&[1, 2]),
            i(3),
            v(&[t(0x75c78e60, &[s("x"), i(10), i(20), i(30)])]),
            i(2),
        ],
    )
}
fn document(id: i64, mime: &str, attributes: &[B]) -> B {
    tf(
        0x8fd4c4d8,
        0,
        &[
            l(id),
            l(1),
            y(&[]),
            i(3),
            s(mime),
            l(9),
            i(2),
            v(attributes),
        ],
    )
}
fn video(flags: u32) -> B {
    tf(0x34b22519, flags, &[d(2.0), i(4), i(5)])
}
fn audio(flags: u32) -> B {
    tf(0x9852f9c6, flags, &[i(7)])
}
fn animated() -> B {
    i(0x11b58939)
}
fn sticker() -> B {
    tf(0x6319d612, 0, &[s("a"), i(0xffb62b95)])
}
fn media_document(flags: u32, opt: &[B]) -> B {
    tf(0x52d8ccd9, flags, opt)
}
fn observe(op: &str, bytes: B, forum: bool) -> Value {
    json!({"op":op,"bytes":bytes,"forum":forum})
}

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), expected.len());
    for (index, (actual, expected)) in actual.iter().zip(&expected).enumerate() {
        assert_eq!(actual, expected, "case {index}");
    }
}

fn photo_dump(id: i64) -> String {
    format!("TelegramMediaImage(imageId=m0:{id},representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId={id},accessHash=1,sizeSpec='x',size=30,fileReference=x0102),typeHint=generic)],reference=cloud(imageId={id},accessHash=1,fileReference=x0102),flags=0)")
}
fn expand(text: &str) -> String {
    let mut out = text.to_string();
    for id in [1, 8, 100] {
        out = out.replace(&format!("$P{id};"), &photo_dump(id));
    }
    for id in [2, 5, 200, 201] {
        let head = format!("TelegramMediaFile(fileId=m5:{id},resource=CloudDocumentMediaResource(datacenterId=2,fileId={id},accessHash=1,size=9,fileReference=x),mimeType=");
        out = out.replace(&format!("$F{id};"), &head);
    }
    out
}

fn m(peer: &str, peers: &str, replies: &str, stored: &[&str]) -> Value {
    let stored: Vec<String> = stored.iter().map(|x| expand(x)).collect();
    json!({"peer":peer,"peers":peers,"replies":replies,"stored":stored})
}
fn cases_r() -> Vec<Value> {
    let u = user(10);
    let mut list = vec![];
    let with = |media: B, extra: u32| {
        observe(
            "message",
            message(user(10), 1, extra, 0, &[("media", media)]),
            false,
        )
    };
    let video_media = |flags: u32| media_document(1, &[document(5, "video/mp4", &[video(flags)])]);
    list.push(with(video_media(0), 1 << 27));
    list.push(with(
        tf(0xddf10c3b, 0, &[tf(0xb0d13e47, 0, &[l(3), i(4)])]),
        1 << 27,
    ));
    for attributes in [
        vec![video(0)],
        vec![audio(0)],
        vec![video(1), audio(0)],
        vec![sticker()],
        vec![video(0), animated()],
    ] {
        list.push(with(
            media_document(1, &[document(5, "video/mp4", &attributes)]),
            0,
        ));
    }
    list.push(with(
        media_document(1, &[document(5, "application/x-tgsticker", &[sticker()])]),
        0,
    ));
    list.push(with(
        media_document(1 | 4, &[document(5, "video/mp4", &[video(0)]), i(30)]),
        0,
    ));
    let caption = t(0x6f747657, &[i(0xdc3d824f), i(0xdc3d824f)]);
    let rich = |attributes: Vec<Vec<B>>| {
        let mut blocks = vec![tf(0x1759c560, 0, &[l(100), caption.clone()])];
        let mut documents = vec![];
        for (n, list) in attributes.iter().enumerate() {
            let id = 200 + n as i64;
            documents.push(document(id, "video/mp4", list));
            blocks.push(if list.len() == 1 && list[0] == video(0) {
                tf(0x7c8fe7b6, 0, &[l(id), caption.clone()])
            } else {
                t(0x804361ea, &[l(id), caption.clone()])
            });
        }
        tf(
            0xbaf39d8b,
            0,
            &[v(&blocks), v(&[photo(100)]), v(&documents)],
        )
    };
    for documents in [
        vec![vec![video(1)]],
        vec![vec![video(0)]],
        vec![vec![audio(1 << 10)]],
        vec![vec![audio(0)]],
        vec![vec![video(1), audio(0)]],
        vec![vec![sticker()]],
        vec![vec![video(0), animated()]],
        vec![vec![video(0)], vec![audio(0)]],
    ] {
        list.push(observe(
            "message",
            message(u.clone(), 2, 0, 0, &[("rich", rich(documents))]),
            false,
        ));
    }
    list.push(observe(
        "message",
        message(
            u.clone(),
            3,
            0,
            0,
            &[
                ("media", tf(0xe216eb63, 1 | 4, &[photo(1), i(60)])),
                ("rich", rich(vec![vec![video(0)]])),
            ],
        ),
        false,
    ));
    list
}

#[test]
fn file_attributes_and_rich_message_blocks_choose_media_tags() {
    check(
        cases_r(),
        vec![
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=1092 tags=513/0/0 author=u10 text=''",
                    r"InvertMediaMessageAttribute()",
                    r"TextEntitiesMessageAttribute()",
                    r"$F5;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0)])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=1092 tags=0/0/0 author=u10 text=''",
                    r"WebpagePreviewMessageAttribute(leadingPreview=true)",
                    r"InvertMediaMessageAttribute()",
                    r"TextEntitiesMessageAttribute()",
                    r"TelegramMediaWebpage(webpageId=m6:3,content=Pending(4))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=513/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"$F5;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0)])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=4/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"$F5;'video/mp4',size=9,attributes=[Audio(duration=7)])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=16/0/0 author=u10 text=''",
                    r"ConsumableContentMessageAttribute(consumed=true)",
                    r"TextEntitiesMessageAttribute()",
                    r"$F5;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=1),Audio(duration=7)])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"$F5;'video/mp4',size=9,attributes=[Sticker(displayText='a')])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=128/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"$F5;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0),Animated])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"$F5;'application/x-tgsticker',size=9,attributes=[Sticker(displayText='a')])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_1 time=100 flags=68 tags=0/0/0 author=u10 text=''",
                    r"AutoclearTimeoutMessageAttribute(timeout=30)",
                    r"ConsumableContentMessageAttribute()",
                    r"TextEntitiesMessageAttribute()",
                    r"$F5;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0)])",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_2 time=100 flags=68 tags=273/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"RichTextMessageAttribute(instantPage=InstantPage(blocks=[image(id=m0:100,caption=InstantPageCaption(text=empty,credit=empty)),audio(id=m5:200,caption=InstantPageCaption(text=empty,credit=empty))],rawMedia={m0:100:$P100;,m5:200:$F200;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=1)])},isComplete=true,url='',media={m0:100:image($P100;),m5:200:file($F200;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=1)]))}))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_2 time=100 flags=68 tags=769/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"RichTextMessageAttribute(instantPage=InstantPage(blocks=[image(id=m0:100,caption=InstantPageCaption(text=empty,credit=empty)),video(id=m5:200,caption=InstantPageCaption(text=empty,credit=empty))],rawMedia={m0:100:$P100;,m5:200:$F200;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0)])},isComplete=true,url='',media={m0:100:image($P100;),m5:200:file($F200;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0)]))}))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_2 time=100 flags=68 tags=273/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"RichTextMessageAttribute(instantPage=InstantPage(blocks=[image(id=m0:100,caption=InstantPageCaption(text=empty,credit=empty)),audio(id=m5:200,caption=InstantPageCaption(text=empty,credit=empty))],rawMedia={m0:100:$P100;,m5:200:$F200;'video/mp4',size=9,attributes=[Audio(isVoice=true,duration=7)])},isComplete=true,url='',media={m0:100:image($P100;),m5:200:file($F200;'video/mp4',size=9,attributes=[Audio(isVoice=true,duration=7)]))}))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_2 time=100 flags=68 tags=261/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"RichTextMessageAttribute(instantPage=InstantPage(blocks=[image(id=m0:100,caption=InstantPageCaption(text=empty,credit=empty)),audio(id=m5:200,caption=InstantPageCaption(text=empty,credit=empty))],rawMedia={m0:100:$P100;,m5:200:$F200;'video/mp4',size=9,attributes=[Audio(duration=7)])},isComplete=true,url='',media={m0:100:image($P100;),m5:200:file($F200;'video/mp4',size=9,attributes=[Audio(duration=7)]))}))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_2 time=100 flags=68 tags=273/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"RichTextMessageAttribute(instantPage=InstantPage(blocks=[image(id=m0:100,caption=InstantPageCaption(text=empty,credit=empty)),audio(id=m5:200,caption=InstantPageCaption(text=empty,credit=empty))],rawMedia={m0:100:$P100;,m5:200:$F200;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=1),Audio(duration=7)])},isComplete=true,url='',media={m0:100:image($P100;),m5:200:file($F200;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=1),Audio(duration=7)]))}))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_2 time=100 flags=68 tags=257/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"RichTextMessageAttribute(instantPage=InstantPage(blocks=[image(id=m0:100,caption=InstantPageCaption(text=empty,credit=empty)),audio(id=m5:200,caption=InstantPageCaption(text=empty,credit=empty))],rawMedia={m0:100:$P100;,m5:200:$F200;'video/mp4',size=9,attributes=[Sticker(displayText='a')])},isComplete=true,url='',media={m0:100:image($P100;),m5:200:file($F200;'video/mp4',size=9,attributes=[Sticker(displayText='a')]))}))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_2 time=100 flags=68 tags=385/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"RichTextMessageAttribute(instantPage=InstantPage(blocks=[image(id=m0:100,caption=InstantPageCaption(text=empty,credit=empty)),audio(id=m5:200,caption=InstantPageCaption(text=empty,credit=empty))],rawMedia={m0:100:$P100;,m5:200:$F200;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0),Animated])},isComplete=true,url='',media={m0:100:image($P100;),m5:200:file($F200;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0),Animated]))}))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_2 time=100 flags=68 tags=773/0/0 author=u10 text=''",
                    r"TextEntitiesMessageAttribute()",
                    r"RichTextMessageAttribute(instantPage=InstantPage(blocks=[image(id=m0:100,caption=InstantPageCaption(text=empty,credit=empty)),video(id=m5:200,caption=InstantPageCaption(text=empty,credit=empty)),audio(id=m5:201,caption=InstantPageCaption(text=empty,credit=empty))],rawMedia={m0:100:$P100;,m5:200:$F200;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0)]),m5:201:$F201;'video/mp4',size=9,attributes=[Audio(duration=7)])},isComplete=true,url='',media={m0:100:image($P100;),m5:200:file($F200;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0)])),m5:201:file($F201;'video/mp4',size=9,attributes=[Audio(duration=7)]))}))",
                ],
            ),
            m(
                r"u10",
                r"u10",
                r"-",
                &[
                    r"u10_0_3 time=100 flags=68 tags=257/0/0 author=u10 text=''",
                    r"AutoclearTimeoutMessageAttribute(timeout=60)",
                    r"ConsumableContentMessageAttribute()",
                    r"TextEntitiesMessageAttribute()",
                    r"RichTextMessageAttribute(instantPage=InstantPage(blocks=[image(id=m0:100,caption=InstantPageCaption(text=empty,credit=empty)),video(id=m5:200,caption=InstantPageCaption(text=empty,credit=empty))],rawMedia={m0:100:$P100;,m5:200:$F200;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0)])},isComplete=true,url='',media={m0:100:image($P100;),m5:200:file($F200;'video/mp4',size=9,attributes=[Video(duration=2.0,size=PixelDimensions(width=4,height=5),flags=0)]))}))",
                    r"$P1;",
                ],
            ),
        ],
    );
}
