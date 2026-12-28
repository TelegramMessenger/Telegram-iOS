use serde_json::json;

#[test]
fn a_due_report_is_queued_a_minute_after_start_only_where_legacy_events_are_allowed() {
    super::require_linked_backend();
    let observed = crate::common::batch("linked-z3e_telemetry_wait", &[json!({})]).remove(0);
    let expected = if super::reference_platform() == "macos" {
        json!({"recorded": false, "completed": true, "events": []})
    } else {
        json!({
            "recorded": true,
            "loaded": {"periodAtLeastTwoHoursOld": true, "endedPeriods": 0, "sessionResets": [1]},
            "completed": false,
            "waitedFullDelay": true,
            "events": [["network_telemetry_summary", 0, 1, 0, 1]],
            "after": {"periodAtLeastTwoHoursOld": false, "endedPeriods": 0, "sessionResets": []}
        })
    };
    assert_eq!(observed, expected);
}
