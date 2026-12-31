use postbox_codec::json::Json;

fn number(text: &str) -> Option<i32> {
    Json::parse(text)?.get("v")?.as_i32()
}

#[test]
fn numbers_follow_foundation() {
    for text in
        [r#"{"v":7}"#, r#" {"v":7.0} "#, r#"{"v":70e-1}"#, r#"{"v":0.7E+1}"#, "\u{feff}{\"v\":7}", r#"{"v":7,"v":8}"#]
    {
        assert_eq!(number(text), Some(7), "{text}");
    }
    for text in [r#"{"v":7.5}"#, r#"{"v":07}"#, r#"{"v":+7}"#, r#"{"v":7.}"#, r#"{"v":2147483648}"#, r#"{"v":"7"}"#] {
        assert_eq!(number(text), None, "{text}");
    }
}

#[test]
fn malformed_text_is_refused() {
    for text in
        ["", "{", "[1", "[,]", "{'v':7}", r#"{"v":7}x"#, r#"{"v" 7}"#, r#""\x""#, r#""\u00""#, "\"a\nb\"", "nul", "-"]
    {
        assert_eq!(Json::parse(text), None, "{text}");
    }
    assert_eq!((Json::parse(r#""\ud83d""#), Json::parse(r#""\ude00""#)), (None, None));
    let nested = |depth| Json::parse(&("[".repeat(depth) + &"]".repeat(depth)));
    assert!(nested(512).is_some() && nested(513).is_none() && nested(100_000).is_none());
}

#[test]
fn text_is_written_as_foundation_writes_it() {
    let text = "a/b\\\"\n\r\t\u{8}\u{c}\u{1}\u{1f}\u{7f}é😀\0";
    let written = Json::from(text).to_string();
    assert_eq!(written, "\"a\\/b\\\\\\\"\\n\\r\\t\\b\\f\\u0001\\u001f\u{7f}é😀\\u0000\"");
    assert_eq!(Json::parse(&written), Some(text.into()));
    assert_eq!(Json::parse(r#""\ud83d\ude00\/""#), Some("😀/".into()));
}

#[test]
fn everything_comes_back() {
    let text = r#"{"a":[1,-2.50,true,null],"b":{},"c":[],"d":"x"}"#;
    assert_eq!(Json::parse(text).unwrap().to_string(), text);
    assert_eq!(Json::parse("[1,]"), Some(vec![1].into()));
}
