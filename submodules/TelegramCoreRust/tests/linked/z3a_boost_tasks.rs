use serde_json::json;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

#[test]
fn channel_boost_status_equality_checks_every_field() {
    super::require_linked_backend();
    let inputs = vec![json!({ "kind": "channelBoostEquality" })];
    let expected = vec![json!([true, false, false, false, false, false])];
    assert_eq!(
        crate::common::batch("linked-z3a_boost_tasks", &inputs),
        expected
    );
}

#[test]
fn account_task_manager_wires_core_refresh_callbacks_and_proxy_change_promo_due() {
    super::require_linked_backend();
    let diff_empty = words(&[0x5d75a138, 1700000000, 1]);
    let tos_empty = words(&[0xe3309f7f, 1700003600]);
    let no_app_update = words(&[0xc45a6536]);
    let birthdays_empty = words(&[0x114ff30d, 0x1cb5c415, 0, 0x1cb5c415, 0]);
    let promo_empty = words(&[0x98f6ac75, 1700003600]);
    let inputs = vec![json!({
        "kind": "taskManagerCoreCallbacksAndProxy",
        "replies": {
            "updates.getDifference": [diff_empty],
            "help.getTermsOfServiceUpdate": [tos_empty],
            "help.getAppUpdate": [no_app_update],
            "contacts.getBirthdays": [birthdays_empty],
            "help.getPromoData": [promo_empty.clone(), promo_empty]
        }
    })];
    let expected = vec![json!({
        "tos": 1,
        "appUpdate": 1,
        "birthdays": 1,
        "promoInitial": 1
    })];
    assert_eq!(
        crate::common::batch("linked-z3a_boost_tasks", &inputs),
        expected
    );
}
