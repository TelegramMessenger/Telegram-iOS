use super::*;

const DAY: i32 = 86_400;

fn check_store_times(case_id: &str, gigabytes_limit: i32, retained: [bool; 6]) {
    let fixtures = [
        ("old", false, 3 * DAY, "0102"),
        ("old", true, 3 * DAY, "030405"),
        ("recent", false, DAY, "06070809"),
        ("recent", true, DAY, "0a"),
        ("fresh", false, 0, "0b0c"),
        ("fresh", true, 0, "0d0e0f"),
    ];
    let inputs: Vec<_> = fixtures
        .iter()
        .map(|(id, short_lived, age, payload)| json!([id, "preview", short_lived, age, payload]))
        .collect();
    let before: Vec<_> = fixtures
        .iter()
        .map(|(_, _, _, payload)| json!([payload, true]))
        .collect();
    let after: Vec<_> = fixtures
        .iter()
        .zip(retained)
        .map(|((_, _, _, payload), keep)| {
            if keep {
                json!([payload, true])
            } else {
                json!([null, false])
            }
        })
        .collect();

    let mut rows = vec![];
    push(
        &mut rows,
        case_id,
        json!([
            "media",
            "setMaxStoreTimes",
            2 * DAY,
            3_600,
            gigabytes_limit,
            inputs
        ]),
        json!([before, after]),
        json!([]),
    );
    check(rows);
}

#[test]
fn media_max_store_times_evicts_at_distinct_general_and_short_lived_ages() {
    check_store_times(
        "PORT-media-retention-finite",
        1,
        [false, false, true, false, true, true],
    );
}

#[test]
fn media_max_store_times_keeps_short_lived_files_with_unlimited_size() {
    check_store_times(
        "PORT-media-retention-unlimited",
        i32::MAX,
        [false, true, true, true, true, true],
    );
}
