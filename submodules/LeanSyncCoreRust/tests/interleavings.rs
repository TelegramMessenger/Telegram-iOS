mod common;

fn orders<const N: usize>() -> Vec<[usize; N]> {
    let mut result = vec![std::array::from_fn(|i| i)];
    for i in 1..N {
        result = result
            .into_iter()
            .flat_map(|order| {
                (0..=i).map(move |j| {
                    let mut next = order;
                    next.swap(i, j);
                    next
                })
            })
            .collect();
    }
    result
}

fn compare(probe: &str, cases: Vec<(String, String)>) {
    for batch in cases.chunks(256) {
        let inputs: Vec<_> = batch.iter().map(|(s, _)| s.as_str()).collect();
        for (actual, (script, expected)) in common::run(probe, &inputs).iter().zip(batch) {
            assert_eq!(actual, expected, "{script}");
        }
    }
}

#[test]
fn four_folders_keep_the_guarded_commit_until_settlement_and_cancel_only_requests() {
    let mut cases = Vec::new();
    for order in orders::<6>() {
        let mut script = String::from("want:0,1 page:0:0");
        let mut effects = String::from("send0:0@1|write1:0@1:0");
        let mut wanted = vec![0];
        let mut active = Some(0);
        let mut next = 2;
        for action in order {
            let mut step = Vec::new();
            match action {
                0..=2 => {
                    let folder = action + 1;
                    script.push_str(&format!(" want:{folder},{}", folder + 1));
                    wanted.push(folder);
                }
                3 => {
                    script.push_str(" gone:1");
                    active = None;
                    wanted.retain(|&f| f != 0);
                }
                4 | 5 => {
                    let folder = if action == 4 { 0 } else { 3 };
                    script.push_str(&format!(" drop:{folder},{}", folder + 1));
                    wanted.retain(|&f| f != folder);
                    if folder != 0 && active == Some(folder) {
                        step.push(format!("cancel{}", next - 1));
                        active = None;
                    }
                }
                _ => unreachable!(),
            }
            if active.is_none() {
                active = wanted.iter().copied().max();
                if let Some(folder) = active {
                    step.push(format!("send{next}:{folder}@{}", folder + 1));
                    next += 1;
                }
            }
            effects.push('|');
            effects.push_str(&if step.is_empty() {
                "-".into()
            } else {
                step.join("+")
            });
        }
        cases.push((script, format!("{effects}/{}/0", wanted.len())));
    }
    assert_eq!(cases.len(), 720);
    compare("ChatList", cases);
}

#[test]
fn sibling_cancellation_during_commit_preserves_the_other_read_and_queued_mark() {
    let mut cases = Vec::new();
    for order in orders::<4>() {
        for result in ["stale", "done"] {
            let mut script = String::from("read:4:7,read:4/0:9,ack:0:44");
            let mut effects = String::from("push:0:4:7,push:1:4/0:9,pushed:2:4:7:44");
            let mut queued = false;
            for action in order {
                match action {
                    0 => {
                        script.push_str(",drop:4");
                        queued = false;
                    }
                    1 => {
                        script.push_str(",read:4:10");
                        queued = true;
                    }
                    2 => {
                        script.push_str(",drop:4/0");
                        effects.push_str(",cancel:1");
                    }
                    3 => script.push_str(",done:1"),
                    _ => unreachable!(),
                }
            }
            script.push_str(&format!(",{result}:2,ack:1:77,{result}:2"));
            effects.push_str(if queued {
                ",push:3:4:10|0/1/0"
            } else {
                "|0/0/0"
            });
            cases.push((script, effects));
        }
    }
    assert_eq!(cases.len(), 48);
    compare("ReadState", cases);
}

#[test]
fn held_background_replacement_does_not_override_visible_generation_at_expiry() {
    let mut cases = Vec::new();
    for order in orders::<5>() {
        let mut script = String::from("w:r:4:2:b|f:0");
        let mut effects = String::from("send0:r4/2|timer1:200");
        let mut running = None;
        let mut pending = Some((2, false));
        for action in order {
            script.push('|');
            script.push_str(
                [
                    "h:w:r:4:9:b",
                    "h:w:r:4:3:v",
                    "w:r:4:5:b",
                    "h:fire:1",
                    "fire:1",
                ][action],
            );
            if action >= 3 && running.is_none() {
                let job = pending.take().unwrap();
                effects.push_str(&format!("|send2:r4/{}", job.0));
                running = Some(job);
            } else {
                effects.push_str("|-");
                if action == 1 || action == 2 {
                    let (generation, visible) = if action == 1 { (3, true) } else { (5, false) };
                    if !running.is_some_and(|(g, v)| g >= generation && (v || !visible)) {
                        let (g, v) = pending.unwrap_or((0, false));
                        pending = Some((generation.max(g), v || visible));
                    }
                }
            }
        }
        let want = |(g, v): (i32, bool)| format!("r4/{g}{}", if v { "v" } else { "b" });
        let queue = pending.map(want).unwrap_or_default();
        let active = want(running.unwrap());
        cases.push((
            script,
            format!("{effects} W[{queue}] R[2:{active}:r1] T[r4:-:1] N3"),
        ));
    }
    assert_eq!(cases.len(), 120);
    compare("Refs", cases);
}

#[test]
fn changing_a_boundary_while_two_peers_confirm_cannot_redirect_the_removed_ids() {
    let mut cases = Vec::new();
    for order in orders::<4>() {
        let mut script = String::from("want:1,want:2,page:0:31:7,page:1:32:8");
        let mut effects = String::from("send:0:1,send:1:2,confirm:2:1:[7],confirm:3:2:[8]");
        let mut next = 4;
        let mut committed = false;
        let mut dropped = false;
        for action in order {
            script.push(',');
            script.push_str(["gone:2:1:7", "gone:3:2:8", "drop:1", "gone:2:1@3/2/1:99"][action]);
            match action {
                0 if !dropped => {
                    effects.push_str(&format!(",commit:{next}:1:31:[7]"));
                    next += 1;
                    committed = true;
                }
                1 => {
                    effects.push_str(&format!(",commit:{next}:2:32:[8]"));
                    next += 1;
                }
                2 => {
                    dropped = true;
                    if !committed {
                        effects.push_str(",cancel:2");
                    }
                }
                _ => {}
            }
        }
        script.push_str(",want:1@3/2/1");
        if !committed {
            effects.push_str(&format!(",send:{next}:1@3/2/1"));
        }
        cases.push((script, format!("{effects}|2/2/0")));
    }
    assert_eq!(cases.len(), 24);
    compare("TopicList", cases);
}
