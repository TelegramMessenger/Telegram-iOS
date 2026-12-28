use super::*;

fn check_ctime_retry(injection: &str, replacement: Option<&str>, expected: bool) {
    let reads = fault(json!(["clockFault", "ctime", true, replacement]), injection);
    let observation = &reads[1][0];
    let before = &observation[0];
    let retained = &observation[1];
    let installed = &observation[2];
    let original_inode = before[1].as_str().expect("original inode");
    let retry_inode = installed[1].as_str().expect("retry inode");
    assert_eq!(before, retained);
    assert_eq!(
        before[0].as_str().expect("original device"),
        installed[0].as_str().expect("retry device")
    );
    assert_eq!(original_inode != retry_inode, replacement.is_some());
    assert_eq!(
        reads,
        json!([
            expected,
            [[before, retained, installed]],
            [],
            "",
            replacement
        ])
    );
}

#[test]
fn rename_probe_rejects_equal_change_time_on_both_attempts() {
    check_ctime_retry("clock-ctime-unchanged", None, false);
}

#[test]
fn rename_probe_accepts_advancing_change_time_on_the_original_inode() {
    check_ctime_retry("clock-ctime-retry-advance", None, true);
}

#[test]
fn rename_probe_rejects_a_replacement_inode_even_with_advancing_change_time() {
    check_ctime_retry("clock-ctime-retry-advance", Some("replacement"), false);
}

#[test]
fn rename_probe_rejects_a_missing_directory_without_retrying() {
    assert_eq!(
        fault(json!(["clockFault", "ctime", false, null]), ""),
        json!([false, [], null, null, null])
    );
}

fn check_directory_scan(symbolic_link: bool, injection: &str) {
    let threshold = 1_700_000_000;
    let fixtures = [
        ("expired", "stale", threshold - 1),
        ("current", "keep", threshold),
    ];
    let reads = fault(
        json!(["clockFault", "scan", symbolic_link, threshold, fixtures]),
        injection,
    );
    let (_, current, _) = fixtures[1];
    let (expired_name, expired, _) = fixtures[0];
    let expected = if symbolic_link {
        json!([0, 0, [], [expired, current]])
    } else {
        json!([
            current.len(),
            1,
            [format!("candidate/{expired_name}")],
            [null, current]
        ])
    };
    assert_eq!(reads, expected);
}

#[test]
fn unknown_directory_entry_type_does_not_follow_a_directory_symlink() {
    check_directory_scan(true, "clock-dirent-unknown");
}

#[test]
fn unknown_directory_entry_type_recurses_into_an_actual_directory() {
    check_directory_scan(false, "clock-dirent-unknown");
}

#[test]
fn native_directory_entry_type_does_not_follow_a_directory_symlink() {
    check_directory_scan(true, "");
}

#[test]
fn dirstat_returns_the_fast_result_without_requesting_a_fallback() {
    let contents = "x".repeat(12_345);
    let reads = fault(
        json!(["clockFault", "dirstat", contents]),
        "clock-dirstat-fast",
    );
    let blocks = reads[2].as_i64().expect("allocated 512-byte blocks");
    assert!(blocks > 0);
    assert_eq!(reads, json!([blocks * 512, [1], blocks]));
}

#[test]
fn dirstat_returns_zero_after_both_calls_fail_for_a_missing_directory() {
    assert_eq!(
        fault(json!(["clockFault", "dirstat", null]), ""),
        json!([0, [1, 0], null])
    );
}
