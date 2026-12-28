include!("../../tests/linked/calls_confirming.rs");

const TERMINATIONS: [(&str, u32); 6] = [
    ("hungUp", 0),
    ("hungUp", 0),
    ("busy", 1),
    ("hungUp", 0),
    ("hungUp", 0),
    ("hungUp", 2),
];

fn sends_discard(index: usize) -> bool {
    matches!(index, 0 | 1 | 3 | 4)
}

fn confirmation_schedule(cases: &[usize], gated: bool) -> Value {
    let mut request_replies = Vec::new();
    let mut confirm_replies = Vec::new();
    let mut actions = Vec::new();
    for (offset, &index) in cases.iter().enumerate() {
        let name = index.to_string();
        let id = 640 + index as i64;
        let release = json!({"op":"release","tag":name});
        let mut versionless = phone(id);
        versionless.versions.clear();
        request_replies.push(phone_reply(requested(id, false, &hash())));
        confirm_replies.push(match index {
            0 if gated => json!({"hold":name,"code":400,"text":"CALL_ALREADY_DECLINED"}),
            0 => json!("CALL_ALREADY_DECLINED"),
            1 if gated => json!({"hold":name,"value":versionless.reply()}),
            1 => json!(versionless.reply()),
            2 if gated => {
                json!({"hold":name,"value":phone_reply(discarded(id, 1 << 2, Some(BUSY)))})
            }
            2 => json!(phone_reply(discarded(id, 1 << 2, Some(BUSY)))),
            _ => json!({"hold":name,"value":phone(id).reply()}),
        });
        actions.extend([
            op("watch", &name),
            request(&name, false, false),
            watched(&name, 2),
            update(accepted_update(id, &["5.0.0"])),
            requests(CONFIRM, offset + 1),
        ]);
        if gated {
            actions.push(watched(&name, 3));
        }
        match index {
            0..=2 if gated => actions.push(release.clone()),
            3 => {
                actions.push(drop_call(&name, "missed"));
                if !gated {
                    actions.push(release.clone());
                }
            }
            4 => actions.push(update(accepted_update(id, &["5.0.0"]))),
            5 => actions.push(update(discarded(id, 1 << 3, Some(HANGUP)))),
            _ => {}
        }
        actions.push(watched(&name, if sends_discard(index) { 5 } else { 4 }));
        if gated && index >= 3 {
            actions.push(release);
        }
    }
    actions.push(json!({"op":"drain"}));
    let discard_count = cases.iter().filter(|&&index| sends_discard(index)).count();
    let replies = json!({
        (DH): vec![dh(); cases.len()],
        (REQUEST): request_replies,
        (CONFIRM): confirm_replies,
        (DISCARD): vec![updates(&[]); discard_count],
    });
    let mut input = standard(replies, actions, &[CONFIRM, DISCARD]);
    input["callIsolation"] = json!(true);
    if let [index] = cases {
        input["callIsolationCase"] = json!(index);
    }
    input
}

fn assert_confirmation_schedule(result: &Value, cases: &[usize]) {
    let events = &result["callEvents"];
    assert!(
        events.as_array().is_some_and(|events| !events.is_empty()),
        "missing call isolation events for cases {cases:?}"
    );
    for &index in cases {
        let name = index.to_string();
        let id = 640 + index as i64;
        let (reason, options) = TERMINATIONS[index];
        let session = |stable, state| outgoing(&name, stable, false, false, state);
        let mut expected = vec![
            session(Value::Null, json!(["requesting", false])),
            session(json!(id), json!(["requesting", false])),
            session(json!(id), json!(["requesting", true])),
        ];
        if sends_discard(index) {
            expected.push(session(Value::Null, json!(["dropping", "hungUp"])));
        }
        expected.push(session(json!(id), terminated(id, json!(reason), options)));
        assert!(
            result["watch"][&name] == json!(expected),
            "case {index}: unexpected ordered watch states. Events: {events}"
        );
    }
    let confirms: Vec<_> = cases
        .iter()
        .map(|&index| confirm_call(640 + index as i64, KEY_ID, "5.0.0"))
        .collect();
    let discards: Vec<_> = cases
        .iter()
        .copied()
        .filter(|&index| sends_discard(index))
        .map(|index| discard_request(640 + index as i64, false, 0, HANGUP))
        .collect();
    assert!(
        result["payloads"][CONFIRM] == json!(confirms),
        "cases {cases:?}: unexpected confirmation requests. Events: {events}"
    );
    assert!(
        result["payloads"][DISCARD] == json!(discards),
        "cases {cases:?}: unexpected discard requests. Events: {events}"
    );
}

#[test]
fn confirmation_failures_after_confirming_is_published() {
    let cases = [0, 1, 2, 3, 4, 5];
    let result = run(confirmation_schedule(&cases, true));
    assert_confirmation_schedule(&result, &cases);
}

#[test]
fn confirmation_failures_on_fresh_managers() {
    super::require_linked_backend();
    let cases = [[0], [1], [2], [3], [4], [5]];
    let inputs: Vec<_> = cases
        .iter()
        .map(|case| confirmation_schedule(case, false))
        .collect();
    let results = crate::common::batch("linked-calls_confirming", &inputs);
    for (result, case) in results.iter().zip(cases) {
        assert_confirmation_schedule(result, &case);
    }
}
