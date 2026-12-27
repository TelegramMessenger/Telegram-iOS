mod common;
use serde_json::{json, Value};

const SUITE: &str = "notification-sounds";

fn cloud(id: i64) -> Value {
    json!({"identity":format!("cloud:{id}"),"stored":{"s.v":4,"s.cloud.fileId":id.to_string()},"wire":format!("ringtone:{id}"),"roundTrip":true})
}

#[test]
fn legacy_storage_resolves_the_file_used_in_topic_notifications() {
    let sound = json!({"stored":{"s.v":1,"s.i":3}});
    let result = common::invoke(SUITE, sound);
    assert_eq!(result, cloud(5078299559046677211));
}

#[test]
fn cloud_lookup_reverses_noncontiguous_modern_and_classic_ranges() {
    let cases = [
        ("5078299559046677200", "classic", "0"),
        ("5078299559046677207", "classic", "7"),
        ("5078299559046677208", "modern", "0"),
        ("5078299559046677219", "modern", "11"),
        ("5032932652722685163", "modern", "100"),
        ("5032932652722685168", "modern", "104"),
        ("5032932652722685161", "modern", "110"),
    ];
    let requests = cases.map(|(file, _, _)| json!({"file":file}));
    let results = common::batch(SUITE, &requests);
    for (result, (file, category, index)) in results.iter().zip(cases) {
        assert_eq!(*result, json!([category, category, index]), "{file}");
    }
}

#[test]
fn missing_legacy_ids_and_unmapped_indices_have_distinct_fallbacks() {
    let records = [
        json!({"s.v":2}),
        json!({"s.v":2,"s.i":8}),
        json!({"s.v":1,"s.i":-98}),
        json!({"s.v":1,"s.i":12}),
        json!({"s.v":1,"s.i":100}),
    ];
    let results = common::batch(SUITE, &records.map(|stored| json!({"stored":stored})));
    assert_eq!(
        results,
        [
            5078299559046677200,
            5078299559046677208,
            5078299559046677200,
            5078299559046677208,
            5032932652722685163
        ]
        .map(cloud)
    );
}

#[test]
fn local_sound_splits_at_first_dot_and_preserves_classic_vs_modern_identity() {
    let inputs = [
        "2.caf",
        "009",
        "100.mp3.extra",
        "111",
        "broken",
        "-1",
        "default.caf",
        "0",
    ];
    let results = common::batch(SUITE, &inputs.map(|local| json!({"local":local})));
    let expected = [
        "classic:0",
        "classic:7",
        "modern:0",
        "modern:11",
        "modern:0",
        "cloud:5032932652722685163",
        "default",
        "none",
    ];
    for ((value, label), input) in results.iter().zip(expected).zip(inputs) {
        assert_eq!(value["identity"], label, "{input}");
        assert_eq!(value["roundTrip"], true, "{input}");
    }
    assert_eq!(results[1]["wire"], "local:9:9");
    assert_eq!(results[2]["wire"], "local:100:100");
}

#[test]
fn none_default_and_unknown_local_sound_tokens_stay_distinct() {
    let inputs = ["", "0", "default", "001", "12", "foo", "100.a", "002", "2"];
    let groups = [0, 0, 1, 2, 2, 3, 3, 4, 4];
    let matrix = common::invoke(SUITE, json!({"compare":inputs}));
    for (i, left) in inputs.iter().enumerate() {
        for (j, right) in inputs.iter().enumerate() {
            assert_eq!(
                matrix[i][j],
                groups[i] == groups[j],
                "{left:?} vs {right:?}"
            );
        }
    }
}

#[test]
fn stored_cloud_ids_preserve_signed_extremes_and_missing_cloud_defaults() {
    let ids = [i64::MIN, -1, 0, 9007199254740993, i64::MAX];
    let input = ids.map(|id| json!({"stored":{"s.v":4,"s.cloud.fileId":id.to_string()}}));
    let actual = common::batch(SUITE, &input);
    assert_eq!(actual, ids.map(cloud));
    let missing = common::invoke(SUITE, json!({"stored":{"s.v":4}}));
    assert_eq!(
        missing,
        json!({"identity":"default","stored":{"s.v":3},"wire":"default","roundTrip":true})
    );
}
