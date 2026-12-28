use serde_json::{json, Value};

fn run(actions: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (steps, trace): (Vec<_>, Vec<_>) = actions.into_iter().unzip();
    let input = json!({"actions": steps});
    assert_eq!(
        crate::common::batch("linked-engine_data_lists", &[input])[0],
        Value::Array(trace)
    );
}

fn item(id: u8) -> Value {
    json!([id, 0, 0, 0, 0, 0, 0, 0])
}

#[test]
fn featured_packs_and_bot_reviews() {
    run(vec![
        (json!(["stickers"]), json!([])),
        (json!(["emoji"]), json!([])),
        (json!(["readReviews"]), json!([])),
        (
            json!([
                "featured",
                "stickers",
                [[3, "C", true], [1, null], [2, "B", false]]
            ]),
            json!(true),
        ),
        (
            json!(["stickers"]),
            json!([[3, "C", true], [2, "B", false]]),
        ),
        (json!(["emoji"]), json!([])),
        (
            json!(["featured", "emoji", [[5, "E", false], [4, "D", true]]]),
            json!(true),
        ),
        (json!(["emoji"]), json!([[5, "E", false], [4, "D", true]])),
        (json!(["readList", "emoji"]), json!([item(5), item(4)])),
        (
            json!([
                "reviews",
                [[7, "phone", "Dubai", 100], [8], [9, null, null, null]]
            ]),
            json!(true),
        ),
        (
            json!(["readReviews"]),
            json!([[7, "phone", "Dubai", 100], [9, null, null, null]]),
        ),
        (
            json!(["readList", "reviews"]),
            json!([item(7), item(8), item(9)]),
        ),
    ]);
}

#[test]
fn installed_pack_infos_by_namespace() {
    run(vec![
        (json!(["packInfos", 0]), json!([])),
        (json!(["packIds", 0]), json!([])),
        (
            json!(["packs", 0, [[20, "Twenty"], [10, "Ten"]]]),
            json!(true),
        ),
        (json!(["packs", 1, [[30, "Mask"]]]), json!(true)),
        (
            json!(["packInfos", 0]),
            json!([[20, "Twenty"], [10, "Ten"]]),
        ),
        (json!(["packIds", 0]), json!([[0, 10], [0, 20]])),
        (json!(["packInfos", 1]), json!([[30, "Mask"]])),
        (json!(["packIds", 1]), json!([[1, 30]])),
        (json!(["packs", 0, []]), json!(true)),
        (json!(["packInfos", 0]), json!([])),
        (json!(["packIds", 0]), json!([])),
    ]);
}

#[test]
fn contact_views() {
    run(vec![
        (json!(["list", true]), json!([[], []])),
        (json!(["top"]), json!([])),
        (json!(["closeFriends"]), json!([])),
        (
            json!(["contacts", [[12, false], [11, true], [13, true]]]),
            json!(true),
        ),
        (json!(["list", true]), json!([[11, 12, 13], [12]])),
        (json!(["list", false]), json!([[11, 12, 13], []])),
        (json!(["closeFriends"]), json!([11, 13])),
        (json!(["recent", true, [13, 11, 99]]), json!(true)),
        (json!(["top"]), json!([13, 11, 99])),
        (json!(["recent", false, [13]]), json!(true)),
        (json!(["top"]), json!([])),
    ]);
}
