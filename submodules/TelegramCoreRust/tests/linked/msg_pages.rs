use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_pages";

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

fn hx(data: &[u8]) -> Value {
    json!(data.iter().map(|b| format!("{b:02x}")).collect::<String>())
}
fn plain(text: &str) -> B {
    t(0x744694e0, &[s(text)])
}
fn wrap(id: u32, inner: B) -> B {
    t(id, &[inner])
}
fn caption(text: &str, credit: &str) -> B {
    t(0x6f747657, &[plain(text), plain(credit)])
}
fn paragraph(text: &str) -> B {
    wrap(0x467a0766, plain(text))
}
fn group(flags: u32, blocks: &[B]) -> B {
    tf(0x3382fa83, flags, &[v(blocks)])
}
fn photo_block(flags: u32, id: i64, tail: &[B]) -> B {
    tf(
        0x1759c560,
        flags,
        &[l(id), caption("c", "r"), tail.concat()],
    )
}
fn video_block(flags: u32) -> B {
    tf(0x7c8fe7b6, flags, &[l(31), caption("v", "w")])
}

fn block_case(input: B, out: Option<B>) -> (Value, Value) {
    (
        json!({"op":"block","bytes":input}),
        out.map(|x| hx(&x)).unwrap_or(Value::Null),
    )
}
fn same(input: B) -> (Value, Value) {
    block_case(input.clone(), Some(input))
}
fn dropped(input: B) -> (Value, Value) {
    block_case(input, None)
}

fn cell(flags: u32, tail: &[B]) -> B {
    tf(0x34566b6a, flags, &[tail.concat()])
}
fn table(flags: u32, cells: &[B]) -> B {
    tf(
        0xbf4dea82,
        flags,
        &[plain("t"), v(&[t(0xe0c0c5e5, &[v(cells)])])],
    )
}
fn article(flags: u32, tail: &[B]) -> B {
    tf(0xb390dc08, flags, &[s("u"), l(3), tail.concat()])
}
fn channel_chat(title: &str) -> B {
    tf(0x17d493d5, 1 << 5, &[l(70), l(71), s(title)])
}

fn simple_block_cases() -> Vec<(Value, Value)> {
    let mut cases = vec![dropped(t(0x13567e8a, &[]))];
    for id in [
        0x70abc3fd_u32,
        0x8ffa9a1f,
        0xbfd064ec,
        0xf12bb6e1,
        0x1e148390,
        0x3c29a3e2,
    ] {
        cases.push(dropped(wrap(id, plain("h"))));
    }
    cases.push(dropped(t(0xbaafe5e0, &[plain("me"), i(12)])));
    for id in [
        0xbaff072f_u32,
        0x096b2aec,
        0x67e731ad,
        0xb532772b,
        0xdbbe6c6a,
        0x682a41a9,
        0x467a0766,
        0x48870999,
    ] {
        cases.push(same(wrap(id, plain("h"))));
    }
    cases.extend([
        same(t(0xc070d93e, &[plain("code"), s("swift")])),
        same(t(0xc070d93e, &[plain("code"), s("")])),
        same(t(0xdb20b188, &[])),
        same(t(0xce0d37b0, &[s("here")])),
        same(t(0x59080c20, &[s("e=mc^2")])),
        same(t(0x4f4456d3, &[plain("q"), plain("by")])),
        same(tf(0x66d1670b, 0, &[plain("q"), plain("by")])),
        same(tf(0x66d1670b, 1, &[plain("q"), plain("by")])),
        same(tf(
            0x2613f896,
            1,
            &[v(&[paragraph("a"), paragraph("b")]), plain("by")],
        )),
        same(tf(0x2613f896, 0, &[v(&[t(0xdb20b188, &[])]), plain("by")])),
        block_case(
            tf(0x2613f896, 1, &[v(&[paragraph("only")]), plain("by")]),
            Some(tf(0x66d1670b, 1, &[plain("only"), plain("by")])),
        ),
        block_case(
            tf(0x2613f896, 0, &[v(&[]), plain("by")]),
            Some(tf(0x66d1670b, 0, &[plain(""), plain("by")])),
        ),
        same(photo_block(0, 30, &[])),
        same(photo_block(1, 30, &[s("https://p"), l(6)])),
        same(photo_block(2, 30, &[])),
        block_case(
            photo_block(1, 30, &[s("https://p"), l(0)]),
            Some(photo_block(0, 30, &[])).map(|_| tf(0x1759c560, 0, &[l(30), caption("c", "r")])),
        ),
        same(video_block(0)),
        same(video_block(1)),
        same(video_block(2)),
        same(video_block(4)),
        same(t(0x804361ea, &[l(32), caption("a", "b")])),
        same(t(0x38fa3ba3, &[l(33), caption("d", "e")])),
        same(t(
            0x65a0fa4d,
            &[v(&[video_block(7), paragraph("p")]), caption("k", "l")],
        )),
        same(t(
            0x031f9590,
            &[v(&[photo_block(2, 34, &[])]), caption("m", "n")],
        )),
        dropped(wrap(0x39f23300, paragraph("cover"))),
        dropped(tf(0xa8718dc5, 0, &[caption("", "")])),
        dropped(tf(
            0xa8718dc5,
            63,
            &[
                s("https://e"),
                s("<p>"),
                l(35),
                i(640),
                i(480),
                caption("em", "bed"),
            ],
        )),
        dropped(t(
            0xf259a80b,
            &[
                s("https://post"),
                l(0),
                l(0),
                s("au"),
                i(5),
                v(&[paragraph("in")]),
                caption("", ""),
            ],
        )),
        dropped(t(
            0xf259a80b,
            &[
                s("https://post"),
                l(36),
                l(37),
                s("au"),
                i(5),
                v(&[]),
                caption("", ""),
            ],
        )),
        dropped(wrap(0xef1751b5, channel_chat("News"))),
        dropped(wrap(0xef1751b5, t(0x6592a1a7, &[l(72), s("basic")]))),
    ]);
    cases
}

fn structured_block_cases() -> Vec<(Value, Value)> {
    let plain_cells = [
        cell(0, &[]),
        cell(1 | 128, &[plain("h")]),
        cell(8 | 32 | 2, &[i(2)]),
        cell(16 | 64 | 4, &[i(3)]),
        cell(128 | 2 | 4, &[plain("s"), i(4), i(5)]),
    ];
    let mut cases: Vec<(Value, Value)> = [0, 1, 2, 4, 7]
        .into_iter()
        .map(|flags| same(table(flags, &plain_cells)))
        .collect();
    cases.push(block_case(
        table(0, &[cell(8 | 16 | 32 | 64, &[])]),
        Some(table(0, &[cell(8 | 32, &[])])),
    ));
    let item_text = |flags: u32| tf(0x2f58683c, flags, &[plain("i")]);
    let item_blocks = |flags: u32| tf(0x63ca67aa, flags, &[v(&[paragraph("j")])]);
    cases.push(block_case(
        t(
            0xe4e88011,
            &[v(&[
                item_text(0),
                item_text(1),
                item_text(3),
                item_text(2),
                item_blocks(0),
                item_blocks(3),
            ])],
        ),
        Some(t(
            0xe4e88011,
            &[v(&[
                item_text(0),
                item_text(1),
                item_text(3),
                item_text(0),
                item_blocks(0),
                item_blocks(3),
            ])],
        )),
    ));
    cases.push(block_case(
        tf(
            0x1fd6f6c1,
            1 | 2 | 4,
            &[
                v(&[
                    tf(0x15031189, 0, &[plain("o")]),
                    tf(
                        0x15031189,
                        4 | 1 | 8 | 16,
                        &[s("2."), plain("o"), i(9), s("a")],
                    ),
                    tf(0x8ff2d5f0, 0, &[v(&[paragraph("k")])]),
                    tf(0x8ff2d5f0, 4 | 3, &[s("iv"), v(&[paragraph("k")])]),
                ]),
                i(5),
                s("A"),
            ],
        ),
        Some(tf(
            0x1fd6f6c1,
            0,
            &[v(&[
                tf(0x15031189, 0, &[plain("o")]),
                tf(0x15031189, 4 | 1, &[s("2."), plain("o")]),
                tf(0x8ff2d5f0, 0, &[v(&[paragraph("k")])]),
                tf(0x8ff2d5f0, 4 | 3, &[s("iv"), v(&[paragraph("k")])]),
            ])],
        )),
    ));
    for flags in [0, 1] {
        cases.push(same(tf(
            0x76768bed,
            flags,
            &[v(&[paragraph("in")]), plain("more")],
        )));
    }
    cases.push(dropped(t(
        0x16115a96,
        &[
            plain("rel"),
            v(&[
                article(0, &[]),
                article(31, &[s("T"), s("D"), l(4), s("A"), i(9)]),
            ]),
        ],
    )));
    let geo = tf(0xb2a2f663, 0, &[d(2.5), d(1.5), l(99)]);
    cases.push(block_case(
        t(0xa44f3ef6, &[geo, i(13), i(300), i(200), caption("m", "g")]),
        Some(t(
            0x574b617f,
            &[
                tf(0x48222faf, 0, &[d(1.5), d(2.5)]),
                i(13),
                i(300),
                i(200),
                caption("m", "g"),
            ],
        )),
    ));
    cases.push(dropped(t(
        0xa44f3ef6,
        &[t(0x1117dd5f, &[]), i(13), i(300), i(200), caption("", "")],
    )));
    cases.push(dropped(t(
        0x574b617f,
        &[t(0xe4c123d6, &[]), i(1), i(2), i(3), caption("", "")],
    )));
    cases
}

fn group_cases() -> Vec<(Value, Value)> {
    vec![
        block_case(group(0, &[paragraph("lone")]), Some(paragraph("lone"))),
        block_case(
            tf(0x3382fa83, 1, &[s("g"), v(&[paragraph("named")])]),
            Some(paragraph("named")),
        ),
        dropped(group(0, &[paragraph("a"), paragraph("b")])),
        dropped(group(0, &[])),
        block_case(
            tf(
                0x76768bed,
                0,
                &[
                    v(&[
                        paragraph("0"),
                        group(2, &[paragraph("1"), group(0, &[paragraph("2")])]),
                        group(0, &[paragraph("3"), group(2, &[paragraph("4")])]),
                        group(2, &[]),
                        paragraph("5"),
                    ]),
                    plain("t"),
                ],
            ),
            Some(tf(
                0x76768bed,
                0,
                &[
                    v(&[
                        paragraph("0"),
                        paragraph("1"),
                        paragraph("2"),
                        paragraph("3"),
                        paragraph("4"),
                        paragraph("5"),
                    ]),
                    plain("t"),
                ],
            )),
        ),
        same(t(
            0xe4e88011,
            &[v(&[
                tf(0x63ca67aa, 0, &[v(&[paragraph("x")])]),
                tf(0x63ca67aa, 0, &[v(&[paragraph("y")])]),
            ])],
        )),
        block_case(
            t(
                0xe4e88011,
                &[v(&[tf(
                    0x63ca67aa,
                    0,
                    &[v(&[group(2, &[paragraph("y")])])],
                )])],
            ),
            Some(t(
                0xe4e88011,
                &[v(&[tf(0x63ca67aa, 0, &[v(&[paragraph("y")])])])],
            )),
        ),
    ]
}

fn other_cases() -> Vec<(Value, Value)> {
    let remap = |block: B, out: B| {
        (
            json!({"op":"remap","bytes":block,"from":[[1,30],[0,31],[0,32],[0,33]],"to":[130,131,132,133]}),
            hx(&out),
        )
    };
    let mut cases = vec![
        remap(photo_block(0, 30, &[]), photo_block(0, 130, &[])),
        remap(
            tf(
                0x2613f896,
                0,
                &[
                    v(&[
                        video_block(0),
                        t(0x804361ea, &[l(32), caption("", "")]),
                        t(0x38fa3ba3, &[l(33), caption("", "")]),
                    ]),
                    plain(""),
                ],
            ),
            tf(
                0x2613f896,
                0,
                &[
                    v(&[
                        tf(0x7c8fe7b6, 0, &[l(131), caption("v", "w")]),
                        t(0x804361ea, &[l(132), caption("", "")]),
                        t(0x38fa3ba3, &[l(133), caption("", "")]),
                    ]),
                    plain(""),
                ],
            ),
        ),
    ];
    for (level, id) in [(0, 0xbaff072f_u32), (-3, 0x682a41a9), (9, 0x682a41a9)] {
        cases.push((
            json!({"op":"heading","level":level}),
            hx(&wrap(id, plain("h"))),
        ));
    }
    cases.push((
        json!({"op":"unknownItems","ordered":false}),
        hx(&t(0xe4e88011, &[v(&[tf(0x2f58683c, 0, &[plain("")])])])),
    ));
    cases.push((
        json!({"op":"unknownItems","ordered":true}),
        hx(&tf(0x1fd6f6c1, 0, &[v(&[tf(0x15031189, 0, &[plain("")])])])),
    ));
    cases
}

fn page_cases() -> Vec<(Value, Value)> {
    let photo = tf(
        0xfb197a65,
        0,
        &[
            l(80),
            l(81),
            y(&[1]),
            i(5),
            v(&[t(0x75c78e60, &[s("x"), i(10), i(20), i(30)])]),
            i(2),
        ],
    );
    let empty_photo = t(0x2331b22d, &[l(82)]);
    let document = tf(
        0x8fd4c4d8,
        0,
        &[
            l(83),
            l(84),
            y(&[2]),
            i(6),
            s("text/plain"),
            l(12),
            i(4),
            v(&[t(0x15590068, &[s("a.txt")])]),
        ],
    );
    let empty_document = t(0x36f8c871, &[l(85)]);
    let blocks = v(&[group(2, &[paragraph("g")]), paragraph("after")]);
    let full = tf(
        0x98657f0d,
        1 | 2 | 8,
        &[
            s("https://page"),
            blocks,
            v(&[photo, empty_photo]),
            v(&[document, empty_document]),
            i(15),
        ],
    );
    let bare = tf(0x98657f0d, 0, &[s(""), v(&[]), v(&[]), v(&[])]);
    vec![
        (json!({"op":"page","bytes":full}), Value::Null),
        (json!({"op":"page","bytes":bare}), Value::Null),
    ]
}

fn observe(cases: Vec<(Value, Value)>, models: &[&str]) {
    super::require_linked_backend();
    assert_eq!(cases.len(), models.len());
    let inputs: Vec<Value> = cases.iter().map(|x| x.0.clone()).collect();
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), cases.len());
    for (index, (actual, (case, model))) in
        actual.into_iter().zip(cases.iter().zip(models)).enumerate()
    {
        assert_eq!(actual, json!([model, case.1]), "case {index} {}", case.0);
    }
}

#[test]
fn page_blocks_parse_and_only_sendable_kinds_serialize() {
    observe(
        simple_block_cases(),
        &[
            r#"unsupported||"#,
            r#"title(plain('h'))||"#,
            r#"subtitle(plain('h'))||"#,
            r#"header(plain('h'))||"#,
            r#"subheader(plain('h'))||"#,
            r#"kicker(plain('h'))||"#,
            r#"thinking(plain('h'))||"#,
            r#"authorDate(author=plain('me'),date=12)||"#,
            r#"heading(text=plain('h'),level=1)||"#,
            r#"heading(text=plain('h'),level=2)||"#,
            r#"heading(text=plain('h'),level=3)||"#,
            r#"heading(text=plain('h'),level=4)||"#,
            r#"heading(text=plain('h'),level=5)||"#,
            r#"heading(text=plain('h'),level=6)||"#,
            r#"paragraph(plain('h'))||"#,
            r#"footer(plain('h'))||"#,
            r#"preformatted(text=plain('code'),language='swift')||"#,
            r#"preformatted(text=plain('code'))||"#,
            r#"divider||"#,
            r#"anchor('here')||"#,
            r#"formula(latex='e=mc^2')||"#,
            r#"pullQuote(text=plain('q'),caption=plain('by'))||"#,
            r#"blockQuote(blocks=[paragraph(plain('q'))],caption=plain('by'),collapsed=false)||"#,
            r#"blockQuote(blocks=[paragraph(plain('q'))],caption=plain('by'),collapsed=true)||"#,
            r#"blockQuote(blocks=[paragraph(plain('a')),paragraph(plain('b'))],caption=plain('by'),collapsed=true)||"#,
            r#"blockQuote(blocks=[divider],caption=plain('by'),collapsed=false)||"#,
            r#"blockQuote(blocks=[paragraph(plain('only'))],caption=plain('by'),collapsed=true)||"#,
            r#"blockQuote(caption=plain('by'),collapsed=false)||"#,
            r#"image(id=m0:30,caption=InstantPageCaption(text=plain('c'),credit=plain('r')))||"#,
            r#"image(id=m0:30,caption=InstantPageCaption(text=plain('c'),credit=plain('r')),url='https://p',webpageId=m6:6)||"#,
            r#"image(id=m0:30,caption=InstantPageCaption(text=plain('c'),credit=plain('r')),spoiler=true)||"#,
            r#"image(id=m0:30,caption=InstantPageCaption(text=plain('c'),credit=plain('r')),url='https://p')||"#,
            r#"video(id=m5:31,caption=InstantPageCaption(text=plain('v'),credit=plain('w')))||"#,
            r#"video(id=m5:31,caption=InstantPageCaption(text=plain('v'),credit=plain('w')),autoplay=true)||"#,
            r#"video(id=m5:31,caption=InstantPageCaption(text=plain('v'),credit=plain('w')),loop=true)||"#,
            r#"video(id=m5:31,caption=InstantPageCaption(text=plain('v'),credit=plain('w')),spoiler=true)||"#,
            r#"audio(id=m5:32,caption=InstantPageCaption(text=plain('a'),credit=plain('b')))||"#,
            r#"document(id=m5:33,caption=InstantPageCaption(text=plain('d'),credit=plain('e')))||"#,
            r#"collage(items=[video(id=m5:31,caption=InstantPageCaption(text=plain('v'),credit=plain('w')),autoplay=true,loop=true,spoiler=true),paragraph(plain('p'))],caption=InstantPageCaption(text=plain('k'),credit=plain('l')))||"#,
            r#"slideshow(items=[image(id=m0:34,caption=InstantPageCaption(text=plain('c'),credit=plain('r')),spoiler=true)],caption=InstantPageCaption(text=plain('m'),credit=plain('n')))||"#,
            r#"cover(paragraph(plain('cover')))||"#,
            r#"webEmbed(caption=InstantPageCaption(text=plain(''),credit=plain('')))||"#,
            r#"webEmbed(url='https://e',html='<p>',dimensions=PixelDimensions(width=640,height=480),caption=InstantPageCaption(text=plain('em'),credit=plain('bed')),stretchToWidth=true,allowScrolling=true,coverId=m0:35)||"#,
            r#"postEmbed(url='https://post',author='au',date=5,blocks=[paragraph(plain('in'))],caption=InstantPageCaption(text=plain(''),credit=plain('')))||"#,
            r#"postEmbed(url='https://post',webpageId=m6:36,avatarId=m0:37,author='au',date=5,caption=InstantPageCaption(text=plain(''),credit=plain('')))||"#,
            r#"channelBanner(TelegramChannel(id=c70,accessHash=personal(71),title='News',creationDate=0,version=0,participationStatus=kicked,info=broadcast(TelegramChannelBroadcastInfo(flags=0)),flags=0,bannedRights=TelegramChatBannedRights(flags=1,untilDate=2147483647)))||"#,
            r#"channelBanner(-)||"#,
        ],
    );
}

#[test]
fn tables_lists_details_articles_and_maps_normalize_their_flags() {
    observe(
        structured_block_cases(),
        &[
            r#"table(title=plain('t'),rows=[InstantPageTableRow(cells=[InstantPageTableCell(alignment=left,verticalAlignment=top,colspan=0,rowspan=0),InstantPageTableCell(text=plain('h'),header=true,alignment=left,verticalAlignment=top,colspan=0,rowspan=0),InstantPageTableCell(alignment=center,verticalAlignment=middle,colspan=2,rowspan=0),InstantPageTableCell(alignment=right,verticalAlignment=bottom,colspan=0,rowspan=3),InstantPageTableCell(text=plain('s'),alignment=left,verticalAlignment=top,colspan=4,rowspan=5)])])||"#,
            r#"table(title=plain('t'),rows=[InstantPageTableRow(cells=[InstantPageTableCell(alignment=left,verticalAlignment=top,colspan=0,rowspan=0),InstantPageTableCell(text=plain('h'),header=true,alignment=left,verticalAlignment=top,colspan=0,rowspan=0),InstantPageTableCell(alignment=center,verticalAlignment=middle,colspan=2,rowspan=0),InstantPageTableCell(alignment=right,verticalAlignment=bottom,colspan=0,rowspan=3),InstantPageTableCell(text=plain('s'),alignment=left,verticalAlignment=top,colspan=4,rowspan=5)])],bordered=true)||"#,
            r#"table(title=plain('t'),rows=[InstantPageTableRow(cells=[InstantPageTableCell(alignment=left,verticalAlignment=top,colspan=0,rowspan=0),InstantPageTableCell(text=plain('h'),header=true,alignment=left,verticalAlignment=top,colspan=0,rowspan=0),InstantPageTableCell(alignment=center,verticalAlignment=middle,colspan=2,rowspan=0),InstantPageTableCell(alignment=right,verticalAlignment=bottom,colspan=0,rowspan=3),InstantPageTableCell(text=plain('s'),alignment=left,verticalAlignment=top,colspan=4,rowspan=5)])],striped=true)||"#,
            r#"table(title=plain('t'),rows=[InstantPageTableRow(cells=[InstantPageTableCell(alignment=left,verticalAlignment=top,colspan=0,rowspan=0),InstantPageTableCell(text=plain('h'),header=true,alignment=left,verticalAlignment=top,colspan=0,rowspan=0),InstantPageTableCell(alignment=center,verticalAlignment=middle,colspan=2,rowspan=0),InstantPageTableCell(alignment=right,verticalAlignment=bottom,colspan=0,rowspan=3),InstantPageTableCell(text=plain('s'),alignment=left,verticalAlignment=top,colspan=4,rowspan=5)])],compact=true)||"#,
            r#"table(title=plain('t'),rows=[InstantPageTableRow(cells=[InstantPageTableCell(alignment=left,verticalAlignment=top,colspan=0,rowspan=0),InstantPageTableCell(text=plain('h'),header=true,alignment=left,verticalAlignment=top,colspan=0,rowspan=0),InstantPageTableCell(alignment=center,verticalAlignment=middle,colspan=2,rowspan=0),InstantPageTableCell(alignment=right,verticalAlignment=bottom,colspan=0,rowspan=3),InstantPageTableCell(text=plain('s'),alignment=left,verticalAlignment=top,colspan=4,rowspan=5)])],bordered=true,striped=true,compact=true)||"#,
            r#"table(title=plain('t'),rows=[InstantPageTableRow(cells=[InstantPageTableCell(alignment=center,verticalAlignment=middle,colspan=0,rowspan=0)])])||"#,
            r#"list(items=[text(plain('i')),text(plain('i'),false),text(plain('i'),true),text(plain('i')),blocks([paragraph(plain('j'))]),blocks([paragraph(plain('j'))],true)])||-/- -/false -/true -/- -/- -/true"#,
            r#"list(items=[text(plain('o')),text(plain('o'),'2.',false),blocks([paragraph(plain('k'))]),blocks([paragraph(plain('k'))],'iv',true)],ordered=true)||-/- 2./false -/- iv/true"#,
            r#"details(title=plain('more'),blocks=[paragraph(plain('in'))])||"#,
            r#"details(title=plain('more'),blocks=[paragraph(plain('in'))],expanded=true)||"#,
            r#"relatedArticles(title=plain('rel'),articles=[InstantPageRelatedArticle(url='u',webpageId=m6:3),InstantPageRelatedArticle(url='u',webpageId=m6:3,title='T',description='D',photoId=m0:4,author='A',date=9)])||"#,
            r#"map(latitude=1.5,longitude=2.5,zoom=13,dimensions=PixelDimensions(width=300,height=200),caption=InstantPageCaption(text=plain('m'),credit=plain('g')))||"#,
            r#"unsupported||"#,
            r#"unsupported||"#,
        ],
    );
}

#[test]
fn page_block_groups_splice_their_children_and_mark_static_paths() {
    observe(
        group_cases(),
        &[
            r#"paragraph(plain('lone'))||"#,
            r#"paragraph(plain('named'))||"#,
            r#"unsupported||"#,
            r#"unsupported||"#,
            r#"details(title=plain('t'),blocks=[paragraph(plain('0')),paragraph(plain('1')),paragraph(plain('2')),paragraph(plain('3')),paragraph(plain('4')),paragraph(plain('5'))])|[1][2][4]|"#,
            r#"list(items=[blocks([paragraph(plain('x'))]),blocks([paragraph(plain('y'))])])||-/- -/-"#,
            r#"list(items=[blocks([paragraph(plain('y'))])])|[0, 0]|-/-"#,
        ],
    );
}

#[test]
fn media_remap_heading_levels_and_unknown_items_shape_outgoing_bytes() {
    observe(
        other_cases(),
        &[
            r#"image(id=m0:30,caption=InstantPageCaption(text=plain('c'),credit=plain('r')))||"#,
            r#"blockQuote(blocks=[video(id=m5:31,caption=InstantPageCaption(text=plain('v'),credit=plain('w'))),audio(id=m5:32,caption=InstantPageCaption(text=plain(''),credit=plain(''))),document(id=m5:33,caption=InstantPageCaption(text=plain(''),credit=plain('')))],caption=plain(''),collapsed=false)||"#,
            r#"heading(text=plain('h'),level=0)||"#,
            r#"heading(text=plain('h'),level=-3)||"#,
            r#"heading(text=plain('h'),level=9)||"#,
            r#"list(items=[unknown])||-/-"#,
            r#"list(items=[unknown],ordered=true)||-/-"#,
        ],
    );
}

#[test]
fn pages_collect_media_and_drop_empty_photos_and_documents() {
    observe(
        page_cases(),
        &[
            r#"https://page|false|true|15|paragraph(plain('g')) paragraph(plain('after'))|[0]|m0:80=image(TelegramMediaImage(imageId=m0:80,representations=[TelegramMediaImageRepresentation(dimensions=PixelDimensions(width=10,height=20),resource=CloudPhotoSizeMediaResource(datacenterId=2,photoId=80,accessHash=81,sizeSpec='x',size=30,fileReference=x01),typeHint=generic)],reference=cloud(imageId=80,accessHash=81,fileReference=x01),flags=0)) m5:83=file(TelegramMediaFile(fileId=m5:83,resource=CloudDocumentMediaResource(datacenterId=4,fileId=83,accessHash=84,size=12,fileReference=x02,fileName='a.txt'),mimeType='text/plain',size=12,attributes=[FileName(fileName='a.txt')]))"#,
            r#"|true|false|-|||"#,
        ],
    );
}
