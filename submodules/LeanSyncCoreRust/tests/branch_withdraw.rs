mod common;

fn expected(main: bool, capped: bool, choices: &[&str]) -> String {
    let mut frames = Vec::new();
    let mut kept = Vec::new();
    let mut held = main;
    let mut idle = false;
    let mut record = |label: &str, held: bool, idle: bool, kept: &[&str]| {
        let phase = if idle { "idle" } else { "catch" };
        let timer = if held { "0" } else { "-" };
        frames.push(format!(
            "{label}/{phase}/{held}/{timer}/{}/true/{}",
            u8::from(main),
            kept.join(",")
        ));
    };
    record(if main { "hold,timer0=37" } else { "" }, held, idle, &kept);
    for action in choices {
        let peer = &action[1..];
        let consumed = if main && action.starts_with('w') {
            if !kept.contains(&peer) {
                kept.push(peer);
            }
            true
        } else if action.starts_with('u') && kept.contains(&peer) {
            kept.retain(|p| *p != peer);
            true
        } else {
            false
        };
        record(if consumed { "kept" } else { "pass" }, held, idle, &kept);
    }
    record("", held, idle, &kept);
    record("", held, idle, &kept);
    let mut effects = Vec::new();
    if main {
        if !capped {
            effects.push("idle".into());
            idle = true;
        }
        effects.push(format!("release{capped}"));
        effects.extend(kept.drain(..).map(|p| format!("offer{p}")));
        effects.push(format!("done{capped}"));
        held = false;
    }
    record(&effects.join(","), held, idle, &kept);
    record("", held, idle, &kept);
    record("pass", held, idle, &kept);
    frames.join("|")
}

#[test]
fn withdrawing_only_the_matching_preload_preserves_offer_order_until_release() {
    let mut cases = Vec::new();
    let alphabet = ["w7", "w8", "u7", "u8", "v7"];
    for main in [true, false] {
        let mode = if main { "main" } else { "ext" };
        for capped in [true, false] {
            let end = if capped { "cap" } else { "idle" };
            for mut k in 0..alphabet.len().pow(4) {
                let choices: [&str; 4] = std::array::from_fn(|_| {
                    let action = alphabet[k % alphabet.len()];
                    k /= alphabet.len();
                    action
                });
                let command = format!(
                    "{mode} 37 begin {} stale begin {end} cap u7",
                    choices.join(" ")
                );
                cases.push((command, expected(main, capped, &choices)));
            }
        }
    }
    assert_eq!(cases.len(), 2500);
    for chunk in cases.chunks(250) {
        let commands: Vec<_> = chunk.iter().map(|(s, _)| s.as_str()).collect();
        for ((command, expected), actual) in
            chunk.iter().zip(common::run("Branchwithdraw", &commands))
        {
            assert_eq!(&actual, expected, "{command}");
        }
    }
}
