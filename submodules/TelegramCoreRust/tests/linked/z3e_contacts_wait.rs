use serde_json::json;

const DIFFERENCE: &str = "updates.getDifference";
const STATUSES: &str = "contacts.getStatuses";

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

#[test]
fn presences_are_requested_again_only_by_a_state_update_two_minutes_after_the_last_request() {
    super::require_linked_backend();
    let difference = words(&[0x5d75a138, 2, 0]);
    let no_statuses = words(&[0x1cb5c415, 0]);
    let input = json!({
        "replies":{
            (DIFFERENCE):[difference, difference, difference],
            (STATUSES):[no_statuses, no_statuses]
        },
        "updates":[
            {"secondsAfterFirst":0,"requests":1},
            {"secondsAfterFirst":0,"requests":1},
            {"secondsAfterFirst":120.5,"requests":2}
        ]
    });
    let observed = crate::common::batch("linked-z3e_contacts_wait", &[input]).remove(0);
    let request = words(&[0xc4a353ee]);
    assert_eq!(
        observed,
        json!({
            "statuses":[[request], [request], [request, request]],
            "differences":3
        })
    );
}
