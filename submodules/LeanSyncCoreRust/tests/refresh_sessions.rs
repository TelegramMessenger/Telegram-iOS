mod common;
#[path = "common/refresh_rules.rs"]
mod refresh_rules;
#[path = "common/refresh_sessions.rs"]
mod refresh_sessions;

#[test]
fn refresh_replays_all_excluded_due_retry_prefixes_and_unfiltered_sessions() {
    let cases = refresh_sessions::generate().0;
    assert_eq!(cases.len(), 270);
    for batch in cases.chunks(28) {
        let args: Vec<_> = batch.iter().map(|c| c.0.as_str()).collect();
        for ((script, expected), actual) in batch.iter().zip(common::run("Refresh", &args)) {
            assert_eq!(&actual, expected, "{script}");
        }
    }
}
