use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_texts";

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

fn hx(data: &[u8]) -> Value {
    json!(data.iter().map(|b| format!("{b:02x}")).collect::<String>())
}
fn plain(text: &str) -> B {
    t(0x744694e0, &[s(text)])
}
fn wrap(id: u32, inner: B) -> B {
    t(id, &[inner])
}
fn style(flags: u32) -> B {
    tf(0x03c610bd, flags, &[])
}
fn url_type(url: &str) -> B {
    t(0xeca4f8d4, &[s(url)])
}
fn button(label: &str, kind: B, look: Option<u32>) -> B {
    match look {
        Some(bits) => tf(0x692a5488, 1, &[plain(label), kind, style(bits)]),
        None => tf(0x692a5488, 0, &[plain(label), kind]),
    }
}
fn row(flags: u32, buttons: &[B]) -> B {
    tf(0x6d640318, flags, &[v(buttons)])
}

fn text_button(flags: u32, kind: B, tail: &[B]) -> B {
    tf(0xafc79cd6, flags, &[plain("b"), kind, tail.concat()])
}
fn date_text(flags: u32) -> B {
    tf(0xa5b45e2b, flags, &[plain("d"), i(77)])
}

fn text_cases() -> Vec<(Value, Value)> {
    let text = |input: B, out: B| (json!({"op":"text","bytes":input}), hx(&out));
    let keep = |input: B| text(input.clone(), input);
    let mut cases = vec![text(t(0xdc3d824f, &[]), plain("")), keep(plain("a"))];
    for id in [
        0x6724abc4, 0xd912a59c, 0xc12622c4, 0x9bf8bb95, 0x6c3f19b9, 0xed6a8504, 0xc7fb5e01,
        0x034b8621, 0xc556a45d, 0x24c26789, 0xac6a83aa, 0xb956812d, 0x3cd2a36a, 0x02ff29d3,
        0x7b9e1801, 0x519524ea, 0xcd24cf44, 0x4c2a5d62,
    ] {
        cases.push(keep(wrap(id, plain("x"))));
    }
    cases.extend([
        keep(t(0x3c2884c1, &[plain("u"), s("https://a"), l(0)])),
        keep(t(0x3c2884c1, &[plain("u"), s("https://b"), l(5)])),
        keep(t(0xde5a0dd6, &[plain("e"), s("a@b")])),
        keep(t(
            0x7e6260d7,
            &[v(&[plain("1"), wrap(0x6724abc4, plain("2"))])],
        )),
        keep(t(0x1ccb966a, &[plain("p"), s("+1")])),
        keep(t(0x081ccf4f, &[l(8), i(20), i(10)])),
        keep(t(0x35553762, &[plain("n"), s("top")])),
        keep(t(0x9d2eac97, &[s("x^2")])),
        keep(t(0xa26156c0, &[l(9), s("e")])),
        keep(t(0x01a9fbfc, &[plain("m"), l(42)])),
        keep(date_text(0)),
        keep(date_text(2 | 8 | 32)),
        keep(date_text(4 | 16)),
        text(date_text(1 | 32), date_text(1)),
        text(t(0x9686cb50, &[plain("new"), plain("old")]), plain("")),
        keep(text_button(0, url_type("https://c"), &[])),
        keep(text_button(1, url_type("https://c"), &[style(1)])),
        keep(text_button(1, url_type("https://c"), &[style(2)])),
        keep(text_button(1, url_type("https://c"), &[style(4)])),
        keep(text_button(1, url_type("https://c"), &[style(8)])),
        keep(text_button(1, url_type("https://c"), &[style(9)])),
        text(
            text_button(1, url_type("https://c"), &[style(7)]),
            text_button(1, url_type("https://c"), &[style(1)]),
        ),
        text(
            text_button(1, url_type("https://c"), &[style(6)]),
            text_button(1, url_type("https://c"), &[style(2)]),
        ),
        text(
            text_button(1, url_type("https://c"), &[style(0)]),
            text_button(0, url_type("https://c"), &[]),
        ),
    ]);
    cases
}

fn button_cases() -> Vec<(Value, Value)> {
    let kinds: Vec<(B, B)> = [
        url_type("https://u"),
        tf(0xbfd02da2, 0, &[s("https://auth"), i(7)]),
        t(0x3bcab5b4, &[s("https://web")]),
        tf(0x2955bc38, 0, &[y(&[1, 2])]),
        tf(0x2955bc38, 1, &[y(&[3])]),
        t(0x5cd3709d, &[]),
        t(0x48bad7a5, &[]),
        tf(0x93773ff5, 0, &[s("q")]),
        tf(0x93773ff5, 1, &[s("r")]),
        t(0x3fa33fcf, &[l(55)]),
        t(0xb41d3272, &[s("copy me")]),
        t(0xa438619d, &[]),
    ]
    .into_iter()
    .map(|x| (x.clone(), x))
    .chain([
        (
            tf(0xbfd02da2, 1, &[s("fwd"), s("https://auth"), i(7)]),
            tf(0xbfd02da2, 0, &[s("https://auth"), i(7)]),
        ),
        (
            tf(0x93773ff5, 2, &[s("s"), v(&[])]),
            tf(0x93773ff5, 0, &[s("s")]),
        ),
    ])
    .collect();
    let mut cases: Vec<(Value, Value)> = kinds
        .into_iter()
        .map(|(input, out)| {
            (
                json!({"op":"block","bytes":row(0, &[button("k", input, None)])}),
                hx(&row(0, &[button("k", out, None)])),
            )
        })
        .collect();
    let looks = [Some(1), Some(2), Some(4), Some(8), Some(12), None];
    let buttons: Vec<B> = looks
        .iter()
        .map(|x| button("s", url_type("z"), *x))
        .collect();
    for (flags, out) in [(0, 0), (1, 1), (2, 2), (4, 4), (7, 1), (6, 2)] {
        cases.push((
            json!({"op":"block","bytes":row(flags, &buttons)}),
            hx(&row(out, &buttons)),
        ));
    }
    let disabled = tf(0x692a5488, 0, &[plain("k"), t(0xa438619d, &[])]);
    for kind in [
        t(0xc9dd90e9, &[]),
        t(0xdf3d36f9, &[]),
        t(0x9beee140, &[]),
        tf(0xaacfff84, 0, &[]),
        tf(0x4f58a237, 0, &[i(3), tf(0x5f3b8a00, 0, &[]), i(2)]),
    ] {
        cases.push((json!({"op":"keyboardAction","bytes":kind}), hx(&disabled)));
    }
    cases.push((
        json!({"op":"keyboardAction","bytes":t(0xc01a597a, &[s("https://s")])}),
        hx(&button("k", t(0x3bcab5b4, &[s("https://s")]), None)),
    ));
    cases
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
fn rich_text_parses_every_kind_and_serializes_back_to_the_wire() {
    observe(
        text_cases(),
        &[
            r#"empty"#,
            r#"plain('a')"#,
            r#"bold(plain('x'))"#,
            r#"italic(plain('x'))"#,
            r#"underline(plain('x'))"#,
            r#"strikethrough(plain('x'))"#,
            r#"fixed(plain('x'))"#,
            r#"subscript(plain('x'))"#,
            r#"superscript(plain('x'))"#,
            r#"marked(plain('x'))"#,
            r#"textAutoEmail(text=plain('x'))"#,
            r#"textAutoPhone(text=plain('x'))"#,
            r#"textAutoUrl(text=plain('x'))"#,
            r#"textBankCard(text=plain('x'))"#,
            r#"textTonAddress(text=plain('x'))"#,
            r#"textBotCommand(text=plain('x'))"#,
            r#"textCashtag(text=plain('x'))"#,
            r#"textHashtag(text=plain('x'))"#,
            r#"textMention(text=plain('x'))"#,
            r#"textSpoiler(text=plain('x'))"#,
            r#"url(text=plain('u'),url='https://a')"#,
            r#"url(text=plain('u'),url='https://b',webpageId=m6:5)"#,
            r#"email(text=plain('e'),email='a@b')"#,
            r#"concat([plain('1'),bold(plain('2'))])"#,
            r#"phone(text=plain('p'),phone='+1')"#,
            r#"image(id=m5:8,dimensions=PixelDimensions(width=20,height=10))"#,
            r#"anchor(text=plain('n'),name='top')"#,
            r#"formula(latex='x^2')"#,
            r#"textCustomEmoji(fileId=9,alt='e')"#,
            r#"textMentionName(text=plain('m'),peerId=42)"#,
            r#"textDate(text=plain('d'),date=77)"#,
            r#"textDate(text=plain('d'),date=77,format=full(timeFormat=short,dateFormat=short,dayOfWeek=true))"#,
            r#"textDate(text=plain('d'),date=77,format=full(timeFormat=long,dateFormat=long))"#,
            r#"textDate(text=plain('d'),date=77,format=relative)"#,
            r#"empty"#,
            r#"textButton(InstantPageButton(text=plain('b'),action=url('https://c')))"#,
            r#"textButton(InstantPageButton(text=plain('b'),action=url('https://c'),color=primary))"#,
            r#"textButton(InstantPageButton(text=plain('b'),action=url('https://c'),color=danger))"#,
            r#"textButton(InstantPageButton(text=plain('b'),action=url('https://c'),color=success))"#,
            r#"textButton(InstantPageButton(text=plain('b'),action=url('https://c'),isLink=true))"#,
            r#"textButton(InstantPageButton(text=plain('b'),action=url('https://c'),color=primary,isLink=true))"#,
            r#"textButton(InstantPageButton(text=plain('b'),action=url('https://c'),color=primary))"#,
            r#"textButton(InstantPageButton(text=plain('b'),action=url('https://c'),color=danger))"#,
            r#"textButton(InstantPageButton(text=plain('b'),action=url('https://c')))"#,
        ],
    );
}

#[test]
fn page_buttons_keep_alignment_style_and_inline_action_bytes() {
    observe(
        button_cases(),
        &[
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=url('https://u'))])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=urlAuth(url='https://auth',buttonId=7))])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=openWebView(url='https://web'))])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=callback(data=x0102))])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=callback(requiresPassword=true,data=x03))])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=openWebApp)])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=payment)])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=switchInline(query='q',peerTypes=0))])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=switchInline(samePeer=true,query='r',peerTypes=0))])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=openUserProfile(peerId=u55))])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=copyText(payload='copy me'))])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=disabled)])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=urlAuth(url='https://auth',buttonId=7))])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('k'),action=switchInline(query='s',peerTypes=0))])||"#,
            r#"buttonRow(alignment=justify,buttons=[InstantPageButton(text=plain('s'),action=url('z'),color=primary),InstantPageButton(text=plain('s'),action=url('z'),color=danger),InstantPageButton(text=plain('s'),action=url('z'),color=success),InstantPageButton(text=plain('s'),action=url('z'),isLink=true),InstantPageButton(text=plain('s'),action=url('z'),color=success,isLink=true),InstantPageButton(text=plain('s'),action=url('z'))])||"#,
            r#"buttonRow(alignment=left,buttons=[InstantPageButton(text=plain('s'),action=url('z'),color=primary),InstantPageButton(text=plain('s'),action=url('z'),color=danger),InstantPageButton(text=plain('s'),action=url('z'),color=success),InstantPageButton(text=plain('s'),action=url('z'),isLink=true),InstantPageButton(text=plain('s'),action=url('z'),color=success,isLink=true),InstantPageButton(text=plain('s'),action=url('z'))])||"#,
            r#"buttonRow(alignment=center,buttons=[InstantPageButton(text=plain('s'),action=url('z'),color=primary),InstantPageButton(text=plain('s'),action=url('z'),color=danger),InstantPageButton(text=plain('s'),action=url('z'),color=success),InstantPageButton(text=plain('s'),action=url('z'),isLink=true),InstantPageButton(text=plain('s'),action=url('z'),color=success,isLink=true),InstantPageButton(text=plain('s'),action=url('z'))])||"#,
            r#"buttonRow(alignment=right,buttons=[InstantPageButton(text=plain('s'),action=url('z'),color=primary),InstantPageButton(text=plain('s'),action=url('z'),color=danger),InstantPageButton(text=plain('s'),action=url('z'),color=success),InstantPageButton(text=plain('s'),action=url('z'),isLink=true),InstantPageButton(text=plain('s'),action=url('z'),color=success,isLink=true),InstantPageButton(text=plain('s'),action=url('z'))])||"#,
            r#"buttonRow(alignment=left,buttons=[InstantPageButton(text=plain('s'),action=url('z'),color=primary),InstantPageButton(text=plain('s'),action=url('z'),color=danger),InstantPageButton(text=plain('s'),action=url('z'),color=success),InstantPageButton(text=plain('s'),action=url('z'),isLink=true),InstantPageButton(text=plain('s'),action=url('z'),color=success,isLink=true),InstantPageButton(text=plain('s'),action=url('z'))])||"#,
            r#"buttonRow(alignment=center,buttons=[InstantPageButton(text=plain('s'),action=url('z'),color=primary),InstantPageButton(text=plain('s'),action=url('z'),color=danger),InstantPageButton(text=plain('s'),action=url('z'),color=success),InstantPageButton(text=plain('s'),action=url('z'),isLink=true),InstantPageButton(text=plain('s'),action=url('z'),color=success,isLink=true),InstantPageButton(text=plain('s'),action=url('z'))])||"#,
            r#"InstantPageButton(text=plain('k'),action=text)"#,
            r#"InstantPageButton(text=plain('k'),action=requestPhone)"#,
            r#"InstantPageButton(text=plain('k'),action=requestMap)"#,
            r#"InstantPageButton(text=plain('k'),action=setupPoll())"#,
            r#"InstantPageButton(text=plain('k'),action=requestPeer(peerType=user(User()),buttonId=3,maxQuantity=2))"#,
            r#"InstantPageButton(text=plain('k'),action=openWebView(url='https://s',simple=true))"#,
        ],
    );
}
