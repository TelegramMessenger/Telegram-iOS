#[allow(dead_code)]
#[path = "../../tests/common/mod.rs"]
mod common;

fn require_linked_backend() {
    assert!(
        std::env::var_os("TELEGRAM_CORE_LINKED_BUNDLE").is_some()
            || std::env::var_os("TELEGRAM_CORE_CANDIDATE").is_some()
    );
}

mod call {
    include!("../isolation/call.rs");

    fn check_discard(control_confirm: bool) {
        let cases = [0, 1, 2, 3, 4, 5];
        let mut input = confirmation_schedule(&cases, control_confirm);
        let mut next_actions = Vec::new();
        let mut held = Vec::new();
        for action in input["actions"].as_array().unwrap() {
            if action["op"] == "watched" && action["count"] == 5 {
                let name = action["id"].as_str().unwrap();
                let tag = format!("discard-{name}");
                held.push(json!({"hold":tag,"value":updates(&[])}));
                next_actions.extend([
                    requests(DISCARD, held.len()),
                    watched(name, 4),
                    json!({"op":"release","tag":tag}),
                ]);
            }
            next_actions.push(action.clone());
        }
        assert_eq!(held.len(), 4);
        input["actions"] = json!(next_actions);
        input["replies"][DISCARD] = json!(held);
        let result = run(input);
        assert_confirmation_schedule(&result, &cases);
        let mut discard_releases = 0;
        let mut watched = 0;
        for row in result["callEvents"].as_array().unwrap() {
            if row[3] == "watch.append" {
                watched = row[4][2].as_u64().unwrap();
            }
            if row[3] == "action.begin" && row[4][1] == "release" {
                let index = row[4][0].as_u64().unwrap() as usize;
                if next_actions[index]["tag"]
                    .as_str()
                    .unwrap()
                    .starts_with("discard-")
                {
                    assert_eq!(watched, 4);
                    discard_releases += 1;
                }
            }
        }
        assert_eq!(discard_releases, 4);
    }

    #[test]
    fn hold_discard() {
        check_discard(false);
    }

    #[test]
    fn hold_both() {
        check_discard(true);
    }

    #[test]
    fn slow_context_subscriber_preserves_future_subscriber_order() {
        let mut input = confirmation_schedule(&[0], true);
        let actions = input["actions"].as_array_mut().unwrap();
        actions[0]["signalTerminal"] = json!(true);
        actions.insert(3, json!({"op":"pauseDrop","id":"0","tag":"discard"}));
        input["replies"][DISCARD] = json!([{"hold":"discard","value":updates(&[])}]);
        let result = run(input);
        let events = result["callEvents"].as_array().unwrap();
        let pauses: Vec<_> = events
            .iter()
            .filter_map(|event| event[3].as_str())
            .filter(|name| name.starts_with("pause."))
            .collect();
        assert_eq!(pauses, ["pause.enter", "pause.exit"]);
        assert_confirmation_schedule(&result, &[0]);
    }

    #[test]
    fn immediate_confirmation_reports_every_publication() {
        let cases = [0, 1, 2, 3, 4, 5];
        let result = run(confirmation_schedule(&cases, false));
        assert_confirmation_schedule(&result, &cases);
    }
}

mod folder {
    include!("folders.rs");

    #[test]
    fn startup_after_pull_queued() {
        check_folder(true, "queued");
    }

    #[test]
    fn startup_after_cleanup() {
        check_folder(true, "cleaned");
    }
}

include!("ads.rs");
mod callback {
    include!("callback.rs");
}
