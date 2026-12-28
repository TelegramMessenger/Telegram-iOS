use serde_json::{json, Value};

const FIRE: &str = "\u{1f525}";
const SNOW: &str = "\u{2744}";

fn check(recent: Value, pack: Value, found: Value) {
    super::require_linked_backend();
    let inputs = [json!({"recent":recent,"pack":pack,"emoticon":[FIRE],"query":"fire"})];
    assert_eq!(
        crate::common::batch("linked-packs_recent", &inputs),
        vec![json!([found, found])]
    );
}

fn still(id: i64, text: Option<&str>) -> Value {
    json!({"id":id,"text":text,"mime":"image/webp"})
}
fn animated(id: i64, text: &str) -> Value {
    json!({"id":id,"text":text,"mime":"application/x-tgsticker"})
}
fn found(id: i64) -> Value {
    json!([id, [FIRE]])
}

#[test]
fn local_search_takes_only_the_first_recent_sticker_that_has_a_caption() {
    check(
        json!([still(1, None), still(2, Some(FIRE)), still(3, Some(FIRE))]),
        json!([
            still(2, Some(FIRE)),
            still(3, Some(FIRE)),
            still(4, Some(FIRE))
        ]),
        json!([found(2), found(3), found(4)]),
    );
}

#[test]
fn an_animated_recent_match_leads_the_installed_results() {
    check(
        json!([animated(7, FIRE)]),
        json!([still(4, Some(FIRE))]),
        json!([found(7), found(4)]),
    );
}

#[test]
fn a_first_recent_sticker_for_another_emoji_hides_later_recent_matches() {
    check(
        json!([still(2, Some(SNOW)), still(3, Some(FIRE))]),
        json!([]),
        json!([]),
    );
}
