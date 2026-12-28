use super::*;

fn queued_release(custom: bool, cancel: bool, id: &str) {
    let data = "00fe127f";
    let (events, files) = if cancel {
        (json!([[false, 0]]), json!([data, null]))
    } else {
        (json!([[false, 0], [true, 4], "done"]), json!([null, data]))
    };
    let mut rows = Vec::new();
    push(
        &mut rows,
        id,
        json!(["mediagaps", "release", cancel, data, custom]),
        json!([true, false, events, files]),
        json!([]),
    );
    check(rows);
}

#[test]
fn cancel_queued_custom_result() {
    queued_release(true, true, "REACH-CUSTOM-CANCEL");
}

#[test]
fn deliver_queued_custom_result() {
    queued_release(true, false, "REACH-CUSTOM-DELIVER");
}

#[test]
fn cancel_queued_representation_result() {
    queued_release(false, true, "REACH-REP-CANCEL");
}

#[test]
fn deliver_queued_representation_result() {
    queued_release(false, false, "REACH-REP-DELIVER");
}
