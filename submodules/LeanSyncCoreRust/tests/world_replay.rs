mod common;

use serde_json::Value;

fn queue(text: &str) -> Vec<&str> {
    if text.is_empty() {
        Vec::new()
    } else {
        text.split(',').collect()
    }
}

fn check_priority(state: &[&str], phase: &mut u32, context: &str, priority: bool) {
    assert_eq!(state.len(), if priority { 18 } else { 22 }, "{context}");
    let next = state[10].parse::<u32>().unwrap();
    assert!(next <= 2, "{context}");
    let held = state[2] == "true";
    assert_eq!(held, state[15] != "-", "{context}");
    if held {
        assert_eq!(next, 0, "{context}");
        assert_eq!(
            state[15].parse::<u64>().unwrap() + 1,
            state[16].parse::<u64>().unwrap(),
            "{context}"
        );
    }
    if next == 1 && *phase != 1 {
        assert_eq!(&state[11..14], ["true", "true", "false"], "{context}");
        for channel in queue(state[14]) {
            let row: Vec<_> = channel.split('/').collect();
            if row.len() == 1 {
                continue;
            }
            assert_eq!(row.len(), 6, "{context}");
            if row[1] == "false" {
                assert_eq!(&row[2..], ["false", "false", "false", "0"], "{context}");
            }
        }
    }
    *phase = next;
    if priority {
        let timers = queue(state[17]);
        if held {
            assert_eq!(timers.last(), Some(&state[15]), "{context}");
        }
        for pair in timers.windows(2) {
            assert_eq!(
                pair[0].parse::<u64>().unwrap() + 1,
                pair[1].parse::<u64>().unwrap(),
                "{context}"
            );
        }
    } else {
        if state[3] == "-" {
            assert_eq!(state[17], "false", "{context}");
        }
        let effects = queue(state[20]);
        let running = queue(state[21]);
        for read in queue(state[19]) {
            assert!(held || state[18] == "true", "{context}");
            assert!(effects.contains(&read), "{context}");
            assert!(
                running.contains(&format!("{read}/true").as_str()),
                "{context}"
            );
        }
    }
}

#[test]
fn expanded_world_events_preserve_order_tokens_and_store_progress() {
    let mut scripts = Vec::new();
    let mut cases = Vec::new();
    for line in include_str!("world_inputs.jsonl").lines() {
        let mut case: Value = serde_json::from_str(line).unwrap();
        let seed = case.as_object_mut().unwrap().remove("seed").unwrap();
        scripts.push(case.to_string());
        cases.push((seed, case));
    }
    assert_eq!(cases.len(), 13);
    let mut total = 0;
    for (chunk, inputs) in cases.chunks(5).zip(scripts.chunks(5)) {
        let args: Vec<_> = inputs.iter().map(String::as_str).collect();
        for ((seed, case), trace) in chunk.iter().zip(common::run("WorldReplay", &args)) {
            let events = case["events"].as_array().unwrap();
            let rows: Vec<_> = trace.split(';').collect();
            assert_eq!(rows.len(), events.len());
            total += events.len();
            let initial_pts = if case["fresh"] == true { "-" } else { "1" };
            let mut previous = vec![
                "false",
                "false",
                "false",
                initial_pts,
                "1",
                "",
                "",
                "",
                "",
                "0",
            ];
            let mut phase = 0;
            let mut launches = 0;
            let mut performed = 0;
            for (step, (event, row)) in events.iter().zip(rows).enumerate() {
                let context = format!("{} seed {seed} step {step} {event}", case["mode"]);
                let state: Vec<_> = row.split(':').collect();
                if case["mode"] == "account" || case["mode"] == "channels" {
                    assert_eq!(state.len(), 10, "{context}");
                } else {
                    check_priority(&state, &mut phase, &context, case["mode"] == "priority");
                }
                let state = state[..10].to_vec();
                let choice = &event["move"]["choice"];
                let inbox = state[9].parse::<usize>().unwrap();
                let before_inbox = previous[9].parse::<usize>().unwrap();
                if event.get("page").is_some() || event.get("tick").is_some() {
                    assert_eq!(state[0], previous[1], "{context}");
                }
                if let Some(history) = event.get("history") {
                    assert_eq!(&state[1..], &previous[1..], "{context}");
                    if history["choice"].is_null() {
                        assert_eq!(state[0], "false", "{context}");
                    }
                }
                if case["mode"] == "account" || case["mode"] == "channels" {
                    assert_eq!(state[2], "false", "{context}");
                }
                if choice == "launch"
                    || choice.get("mutate").is_some()
                    || choice.get("dropOther").is_some()
                    || event == "cap"
                    || choice == "kill"
                    || ["perform", "fire", "fail", "deliver"]
                        .iter()
                        .any(|key| choice.get(*key).is_some())
                {
                    assert_eq!(state[0], "true", "{context}");
                }
                if choice != "launch" && choice != "kill" {
                    assert_eq!(state[1], previous[1], "{context}");
                }
                if choice.get("deliver").is_some() {
                    assert_eq!(inbox + 1, before_inbox, "{context}");
                }
                if choice.get("fail").is_some() || choice.get("fire").is_some() {
                    assert_eq!(inbox, before_inbox + 1, "{context}");
                }
                let server = state[4].parse::<u64>().unwrap();
                assert!(server >= previous[4].parse().unwrap(), "{context}");
                if state[3] != "-" {
                    let pts = state[3].parse::<u64>().unwrap();
                    assert!(pts <= server, "{context}");
                    if previous[3] != "-" && choice.get("commitAccountReset").is_none() {
                        assert!(pts >= previous[3].parse().unwrap(), "{context}");
                    }
                } else {
                    assert_eq!(previous[3], "-", "{context}");
                }
                if state[0] == "false" {
                    assert_eq!(&state[1..], &previous[1..], "{context}");
                } else {
                    assert_eq!(state[0], "true", "{context}");
                    if choice == "launch" {
                        launches += 1;
                        assert_eq!(previous[1], "false", "{context}");
                        assert_eq!(state[1], "true", "{context}");
                        assert_eq!(state[5], "0@0", "{context}");
                    }
                    if choice == "kill" {
                        assert_eq!(&state[1..3], &["false", "false"], "{context}");
                        assert_eq!(&state[5..], &["", "", "", "", "0"], "{context}");
                    }
                    for (operation, column) in [
                        ("perform", 5),
                        ("answer", 6),
                        ("fail", 6),
                        ("fire", 7),
                        ("chPerform", 8),
                    ] {
                        if let Some(index) = choice.get(operation).and_then(|arg| arg["i"].as_u64())
                        {
                            let mut before = queue(previous[column]);
                            let removed = before.remove(index as usize);
                            assert_eq!(queue(state[column]), before, "{context}");
                            if operation == "perform" {
                                performed += 1;
                                let (kind, token) = removed.split_once('@').unwrap();
                                let mut requests = queue(previous[6]);
                                let mut timers = queue(previous[7]);
                                let callback =
                                    matches!(kind, "0" | "2" | "3" | "8" | "9" | "10" | "11");
                                assert_eq!(
                                    inbox,
                                    before_inbox + usize::from(callback),
                                    "{context}"
                                );
                                match kind {
                                    "1" => requests.push(token),
                                    "4" | "5" => timers.push(token),
                                    _ => {}
                                }
                                assert_eq!(queue(state[6]), requests, "{context}");
                                assert_eq!(queue(state[7]), timers, "{context}");
                            }
                        }
                    }
                }
                previous = state;
            }
            assert!(launches > 0 && performed > 0, "seed {seed}");
        }
    }
    assert_eq!(total, 3400);
}

#[test]
fn current_page_requires_both_chain_end_and_page_even_when_the_cap_fires_first() {
    use serde_json::json;
    let movement = |name: &str| json!({"move":{"choice":{(name):{"i":0}}}});
    let page = json!({"page":{"channels":[302,301]}});
    let end = movement("perform");
    let cap = json!("cap");
    for order in [
        [0, 1, 2],
        [0, 2, 1],
        [1, 0, 2],
        [1, 2, 0],
        [2, 0, 1],
        [2, 1, 0],
    ] {
        let mut events = vec![json!({"move":{"choice":"launch"}})];
        events.extend(
            [
                "perform", "deliver", "perform", "answer", "deliver", "perform", "deliver",
            ]
            .map(movement),
        );
        let actions = [&page, &end, &cap];
        events.extend(order.map(|i| actions[i].clone()));
        events.extend([cap.clone(), movement("deliver"), movement("perform")]);
        let script =
            json!({"mode":"priority","fresh":false,"limit":null,"resetPage":1,"events":events})
                .to_string();
        let output = common::run("WorldReplay", &[&script]);
        let frames: Vec<_> = output[0].split(';').collect();
        assert_eq!(frames.len(), events.len());
        let mut seen = [false; 3];
        let mut phase = 0;
        for (i, frame) in frames.iter().enumerate() {
            let row: Vec<_> = frame.split(':').collect();
            let context = format!("{order:?}, step {i}");
            check_priority(&row, &mut phase, &context, true);
            if (8..11).contains(&i) {
                seen[order[i - 8]] = true;
            }
            let [known, committed, capped] = seen;
            let current = known && committed;
            let held = i > 0 && !capped && !current;
            assert_eq!(row[0], if i == 11 { "false" } else { "true" }, "{context}");
            assert_eq!(row[2], held.to_string(), "{context}");
            assert_eq!(
                row[10],
                if i == 13 {
                    "2"
                } else if current {
                    "1"
                } else {
                    "0"
                },
                "{context}"
            );
            assert_eq!(row[11], committed.to_string(), "{context}");
            assert_eq!(row[12], known.to_string(), "{context}");
            assert_eq!(
                row[14],
                if known {
                    "302/false/false/false/false/0,301/false/false/false/false/0"
                } else {
                    ""
                },
                "{context}"
            );
            assert_eq!(row[15], if held { "0" } else { "-" }, "{context}");
            assert_eq!(
                row[17],
                if i > 0 && !capped { "0" } else { "" },
                "{context}"
            );
        }
    }
}
