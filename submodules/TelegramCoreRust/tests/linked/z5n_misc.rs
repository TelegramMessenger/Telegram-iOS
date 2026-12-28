use serde_json::{json, Value};

const SUITE: &str = "linked-z5n_misc";

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

#[test]
fn a_failure_record_with_an_infinite_duration_stays_in_memory_only() {
    let out = call(json!({"kind": "unencodableFailure"}));
    assert_eq!(out, json!([1, false]));
}

#[test]
fn managed_telemetry_reports_complete_when_disabled_and_old_records_are_deleted() {
    let out = call(json!({"kind": "managedDisabled"}));
    if super::reference_platform() == "ios" {
        assert_eq!(out, json!([true, false, false, false]));
    } else {
        assert_eq!(out, json!([false, true, false, false]));
    }
}

#[test]
fn cellular_network_type_maps_all_radio_technologies_and_handles_change_notification() {
    let out = call(json!({"kind": "networkType"}));
    if super::reference_platform() == "ios" {
        assert_eq!(
            out,
            json!(["gprs", "edge", "edge", "lte", "thirdG", "unknown"])
        );
    } else {
        assert_eq!(out, json!(["none", "wifi", "wifi"]));
    }
}

#[test]
fn multiplexed_request_manager_returns_nil_worker_after_network_deallocates() {
    let out = call(json!({"kind": "deallocatedNetworkWorker"}));
    assert_eq!(out, json!([true, 0, 0]));
}
