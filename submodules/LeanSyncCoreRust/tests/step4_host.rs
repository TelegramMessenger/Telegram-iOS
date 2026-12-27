mod common;

fn check(rows: &[(&str, &str)]) {
    let inputs: Vec<&str> = rows.iter().map(|row| row.0).collect();
    for ((input, expected), seen) in rows.iter().zip(common::run("Step4Host", &inputs)) {
        assert_eq!(seen, *expected, "{input}");
    }
}

#[test]
fn step4_host_exports_hold_pulls_and_whole_tags() {
    check(&[
        ("held|pinned|0", "0"),
        ("held|saved|0", "0"),
        ("held|grouped|0", "0"),
        ("held|stickers|0", "1"),
        ("held|masks|0", "1"),
        ("held|emoji|0", "1"),
        ("held|featured|0", "0"),
        ("held|favs|0", "0"),
        ("held|gifs|0", "0"),
        ("held|recent|0", "0"),
        ("held|consume|0", "0"),
        ("held|drafts|0", "0"),
        ("held|cloud|0", "0"),
        ("held|stories|0", "0"),
        ("held|filters|0", "0"),
        ("held|log|0", "1"),
        ("held|peerstories|0", "1"),
        ("held|locale|0", "1"),
        ("held|keywords|0", "1"),
        ("held|pinned|1", "1"),
        ("held|saved|1", "1"),
        ("held|grouped|1", "1"),
        ("held|stickers|1", "1"),
        ("held|masks|1", "1"),
        ("held|emoji|1", "1"),
        ("held|featured|1", "1"),
        ("held|favs|1", "1"),
        ("held|gifs|1", "1"),
        ("held|recent|1", "1"),
        ("held|consume|1", "1"),
        ("held|drafts|1", "1"),
        ("held|cloud|1", "1"),
        ("held|stories|1", "1"),
        ("held|filters|1", "1"),
        ("held|log|1", "1"),
        ("held|peerstories|1", "1"),
        ("held|locale|1", "1"),
        ("held|keywords|1", "1"),
    ]);
}

#[test]
fn step4_host_exports_start_the_machine_and_read_its_head() {
    check(&[
        (
            "state|main:70:37:100:1000|launched|run",
            "held=0 phase=catchingUp empty=1 kept=0 settle=0 started=0 page=0 head=none; held=1 phase=catchingUp empty=0 kept=0 settle=0 started=0 page=0 head=made priority; held=1 phase=catchingUp empty=0 kept=0 settle=0 started=0 page=0 head=launched",
        ),
        (
            "state|ext:70:37:100:1000|launched|run",
            "held=0 phase=catchingUp empty=1 kept=0 settle=0 started=1 page=0 head=none; held=0 phase=catchingUp empty=0 kept=0 settle=0 started=1 page=0 head=launched; held=0 phase=catchingUp empty=1 kept=0 settle=0 started=1 page=0 head=none",
        ),
    ]);
}
