use crate::common::invoke;
use serde_json::{json, Value};

fn check(cases: &[(&str, &str, u32)]) {
    let mut wrong = Vec::new();
    for (item, file, line) in cases {
        let actual = invoke("linked-x3_holes_traps", json!({"item": item}));
        let expected: Value =
            super::expected_trap("x3_holes_traps", item, json!({"trap": [file, line, ""]}));
        if actual != expected {
            wrong.push(format!("{item} -> {actual}"));
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}

#[test]
fn history_fill_requests() {
    check(&[
        ("replies", "TelegramCore/Holes.swift", 1152),
        ("saved", "TelegramCore/Holes.swift", 1211),
        ("history", "TelegramCore/Holes.swift", 1275),
        ("tag", "TelegramCore/Holes.swift", 1347),
        ("tag_without_filter", "TelegramCore/Holes.swift", 1396),
        ("reaction", "TelegramCore/Holes.swift", 1422),
        ("reaction_unknown_tag", "TelegramCore/Holes.swift", 1469),
        ("custom_not_reaction", "TelegramCore/Holes.swift", 1484),
    ]);
}

#[test]
fn chat_list_page() {
    check(&[
        ("page_chat", "TelegramCore/Holes.swift", 1854),
        ("page_folder", "TelegramCore/Holes.swift", 1862),
    ]);
}
