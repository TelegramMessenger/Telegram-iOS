mod common;

fn check(probe: &str, cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|&(input, _)| input).collect();
    for ((input, expected), actual) in cases.iter().zip(common::run(probe, &inputs)) {
        assert_eq!(&actual, expected, "{input}");
    }
}

#[test]
fn filtering_a_page_does_not_change_the_answer_used_to_guard_the_close() {
    check(
        "WriteHost",
        &[
            (
                "fill commit ok channel 0/0/0 10:18 10:20 21 skip - - 0 16,10 16 - 8 -",
                "applied|store:0/0/0:16:10..18+delete:+closeFill:0/0/0:16,10:10..18:8:true",
            ),
            (
                "fill commit ok channel 0/0/0 11:18 10:20 21 skip - - 0 16,10 16 - 8 -",
                "guarded",
            ),
            (
                "fill commit gap channel 0/0/0 11:18 10:20 21 skip - - 0 16,10 16 - 8 -",
                "raced",
            ),
            (
                "fill commit ok channel 0/0/0 10:18 10:20 21 skip - - 0 16,10 - - 8 -",
                "applied|store:0/0/0::10..18+delete:+closeFill:0/0/0:16,10:10..18:8:true",
            ),
            (
                "fill commit gap channel 0/0/0 10:18 10:20 21 skip - - 0 16,10 - - 8 -",
                "stale|store:0/0/0::10..18+unverified:+closeFill:0/0/0:16,10:10..18:8:true",
            ),
        ],
    );
}

#[test]
fn fills_distinguish_the_hole_ceiling_from_the_last_signed_id() {
    check(
        "WriteHost",
        &[
            (
                "fill commit ok channel 0/0/0 2147483646:2147483646 2147483646:2147483646 2147483647 skip - - 0 2147483646 2147483646 - 2147483645 -",
                concat!(
                    "applied|store:0/0/0:2147483646:2147483646..2147483646+delete:",
                    "+closeFill:0/0/0:2147483646:2147483646..2147483646:2147483645:true+raise:2147483646",
                ),
            ),
            (
                "fill commit ok channel 0/0/0 2147483646:2147483647 2147483646:2147483647 2147483647 skip - - 0 2147483646 2147483646 - 2147483645 -",
                concat!(
                    "applied|store:0/0/0:2147483646:2147483646..2147483647+delete:",
                    "+closeFill:0/0/0:2147483646:2147483646..2147483647:2147483645:true",
                ),
            ),
            (
                "fill commit gap channel 0/0/0 2147483646:2147483646 2147483646:2147483646 2147483646 skip - - 0 2147483646 2147483646 - 2147483645 -",
                "raced",
            ),
            (
                "fill commit gap channel 0/0/0 2147483646:2147483646 2147483646:2147483646 2147483647 skip - - 0 2147483646 2147483646 - 2147483645 -",
                concat!(
                    "stale|store:0/0/0:2147483646:2147483646..2147483646+unverified:2147483646",
                    "+closeFill:0/0/0:2147483646:2147483646..2147483646:2147483645:true+raise:2147483646",
                ),
            ),
            (
                "fill commit ok channel 0/0/0 2147483647:2147483648 2147483647:2147483648 2147483648 skip - - 0 2147483647 2147483647 - 2147483646 -",
                "guarded",
            ),
        ],
    );
}

#[test]
fn a_confirming_fill_reopens_the_first_and_last_valid_hole_ids() {
    check(
        "WriteHost",
        &[
            (
                "fill commit ok confirm 0/0/0 1:3 1:4 5 read 1,3,4 1,3 1 2 2 - 4 1,3",
                concat!(
                    "applied|store:0/0/0:2:1..3+delete:+closeFill:0/0/0:2:1..3:4:false",
                    "+hole:0/0/0:4..4+hole:0/0/0:1..1+hole:0/0/0:3..3",
                ),
            ),
            (
                concat!(
                    "fill commit ok confirm 0/0/0 2147483644:2147483646 2147483643:2147483646 2147483647 read ",
                    "2147483643,2147483644,2147483646 2147483644,2147483646 1 2147483645 2147483645 - 2147483646 ",
                    "2147483644,2147483646",
                ),
                concat!(
                    "applied|store:0/0/0:2147483645:2147483644..2147483646+delete:",
                    "+closeFill:0/0/0:2147483645:2147483644..2147483646:2147483646:false",
                    "+hole:0/0/0:2147483643..2147483643+hole:0/0/0:2147483644..2147483644",
                    "+hole:0/0/0:2147483646..2147483646",
                ),
            ),
        ],
    );
}

#[test]
fn a_kept_window_can_open_and_close_at_a_single_id() {
    check(
        "Boundary4Writes",
        &[
            (
                "close|once|window|13;-;42.0.0;12+9;8-15;11;1",
                "none # unchanged",
            ),
            (
                "close|once|window|14;13-13;42.0.0;12+9;8-15;11;1",
                "[13-13] # unchanged",
            ),
            (
                "close|once|window|17;13-15;42.0.0;12+9;8-15;11;1",
                "[13-15] # unchanged",
            ),
            (
                "close|once|window|14;-;42.0.0;12+9;8-15;14;1",
                "none # unchanged",
            ),
            (
                "close|once|window|9;8-8;42.0.0;-;8-15;7;1",
                "[8-8] # unchanged",
            ),
        ],
    );
    check(
        "WriteHost",
        &[
            (
                "close 42/0/0 8:15 11 13 1 12,9 -",
                "close:42/0/0:8..15+mark:42:8..15:12",
            ),
            (
                "close 42/0/0 8:15 11 14 1 12,9 13:13",
                "close:42/0/0:8..12+close:42/0/0:14..15+mark:42:8..12,14..15:12",
            ),
            (
                "close 42/0/0 8:15 11 17 1 12,9 13:15",
                "close:42/0/0:8..12+mark:42:8..12:12",
            ),
            ("close 42/0/0 8:15 7 9 1 - 8:8", "close:42/0/0:9..15"),
            ("close 42/0/0 8:8 7 9 1 - 8:8", "-"),
        ],
    );
}

#[test]
fn stale_main_fill_raises_past_holes_only_after_preserving_the_newer_window() {
    check(
        "WriteCalls",
        &[
            (
                "direct;fill:8-25:23/18-19,22-22:2/3-5,7-7:1:1:1:8-2147483646:0:0:-:-:0:17,13,9:26:0.0.0:13,9:-:15:-",
                concat!(
                    "stale[store(0.0.0,8-25,13,9);stale(13,9);close(0.0.0,8-17);close(0.0.0,20-21);",
                    "close(0.0.0,23-25);all(3-5);all(7-7);anchor(13)]",
                ),
            ),
            (
                "direct;fill:8-25:23/18-19,22-22:13/-:1:1:1:8-2147483646:0:0:-:-:0:17,13,9:26:0.0.0:13,9:-:15:-",
                "stale[store(0.0.0,8-25,13,9);stale(13,9);close(0.0.0,8-17);close(0.0.0,20-21);close(0.0.0,23-25)]",
            ),
            (
                "direct;fill:8-25:23/18-19,22-22:2/-:1:1:1:8-2147483646:0:0:-:-:0:17,13,9:26:0.1024.0:13,9:-:15:-",
                "stale[store(0.1024.0,8-25,13,9);stale(13,9);close(0.1024.0,8-17);close(0.1024.0,20-21);close(0.1024.0,23-25)]",
            ),
        ],
    );
}

#[test]
fn reset_passes_preserve_a_single_id_close_at_the_hole_ceiling() {
    check(
        "WriteHost",
        &[
            (
                "reset at 2147483646 2147483645 - 2147483645 2147483645,2147483644",
                "all:1..2147483646|upper:2147483645,2147483644|-|-|close:0/0/0:2147483645..2147483646+anchor:2147483645",
            ),
            (
                "reset at 2147483646 2147483646 - 2147483646 2147483646,2147483645",
                "all:1..2147483646|upper:2147483646,2147483645|-|-|close:0/0/0:2147483646..2147483646",
            ),
            (
                "reset moved 2147483646 2147483646 - 2147483646 2147483646,2147483645",
                "all:1..2147483646|upper:2147483646,2147483645|-|anchor:2147483646|close:0/0/0:2147483646..2147483646+unverified-all",
            ),
            (
                "reset moved 2147483646 2147483645 - 2147483646 2147483645",
                "all:1..2147483646|upper:2147483645|-|anchor:2147483646|close:0/0/0:2147483645..2147483646+unverified-all",
            ),
        ],
    );
}

#[test]
fn previous_state_and_topic_replay_keep_their_bounds_and_spaces() {
    check(
        "WriteHost",
        &[
            ("prev 6 15 12", "all:6..11+hole:0/1024/0:1..11"),
            (
                "prev 16 15 0",
                "all:16..2147483646+hole:0/1024/0:1..2147483646",
            ),
            (
                "prev 2147483646 2147483645 2147483647",
                "all:2147483646..2147483646+hole:0/1024/0:1..2147483646+anchor:2147483647",
            ),
            ("prev 2147483647 2147483647 2147483647", "-"),
            (
                "topic 42 2147483646 1,2,4,8,16,64,128,256,512,1024,4096,8192,16384",
                concat!(
                    "hole:42/0/0:2147483646..2147483646+hole:42/1/0:2147483646..2147483646",
                    "+hole:42/2/0:2147483646..2147483646+hole:42/4/0:2147483646..2147483646",
                    "+hole:42/8/0:2147483646..2147483646+hole:42/16/0:2147483646..2147483646",
                    "+hole:42/64/0:2147483646..2147483646+hole:42/128/0:2147483646..2147483646",
                    "+hole:42/256/0:2147483646..2147483646+hole:42/512/0:2147483646..2147483646",
                    "+hole:42/1024/0:2147483646..2147483646+hole:42/4096/0:2147483646..2147483646",
                    "+hole:42/8192/0:2147483646..2147483646+hole:42/16384/0:2147483646..2147483646",
                ),
            ),
            ("topic 43 71 -", "hole:43/0/0:71..2147483646"),
        ],
    );
}

#[test]
fn a_full_confirmation_batch_commits_its_cut_before_releasing_the_history_key() {
    let candidates = (41..=241)
        .rev()
        .map(|id| id.to_string())
        .collect::<Vec<_>>()
        .join(",");
    let confirmed = (41..=240)
        .map(|id| id.to_string())
        .collect::<Vec<_>>()
        .join(",");
    let read_candidates = format!("history:3:candidates:1:{candidates}");
    let confirmation = format!("[confirm(2,81/-/0/40-250/10,90,{confirmed})]");
    let write = format!("write:3:242/-:-/-:0:0:1:40-242:1:1:{candidates}:{confirmed}:1:40,242:251:0.0.0:40,242:-:242:-");
    let cases = [
        ("history:1:want:preload:81/-/0/40/250/10/0.0.0.1.0.0", "[more]"),
        ("run", "[send(0,81/-/0/40-250/10,39,-10,10,251,39,40-250)]"),
        ("history:2:page:0:90:40,242:-:-:0", "[more]"),
        ("run", "[candidates(1,81/-/0/40-250/10,40-242,90,40,242)]"),
        (&read_candidates, "[more]"),
        ("run", &confirmation),
        ("state", "true/false/0/3;run=2/preload/confirming/40-240/90/0;wait=;pause="),
        (&write, "no-plan"),
        ("history:4:confirmed:2:41,240", "[more]"),
        ("run", "[commit(3,81/-/0/40-250/10,40-240,90,41,240)]"),
        (
            &write,
            "applied[store(0.0.0,40-240,40,242);delete(41,240);close(0.0.0,40-240);hole(0.0.0,241-242)]",
        ),
        ("history:5:want:view:81/-/0/241/250/10/0.0.0.1.0.0", "[more]"),
        ("run", "[]"),
        ("history:6:drop:preload:81/-/0/40/250/10/0.0.0.1.0.0", "[more]"),
        ("run", "[]"),
        ("history:7:done:2:applied", "[more]"),
        ("run", "[]"),
        ("state", "true/false/0/4;run=3/preload/committing;wait=;pause="),
        ("history:8:done:3:applied", "[more]"),
        ("run", "[send(5,81/-/0/241-250/10,240,-10,10,251,240,241-250);wake(20020,-)]"),
        ("state", "true/false/0/6;run=5/view/request/0;wait=;pause=81/-/0/40-250/10/4"),
    ];
    let input = std::iter::once("flow;ext:125:41:1000:750;1000:20:5")
        .chain(cases.iter().map(|&(command, _)| command))
        .collect::<Vec<_>>()
        .join(";");
    let output = common::run("WriteCalls", &[&input]);
    let observations: Vec<_> = output[0].split('|').collect();
    assert_eq!(observations.len(), cases.len());
    for ((command, expected), actual) in cases.iter().zip(observations) {
        assert_eq!(actual, *expected, "{command}");
    }
}

#[test]
fn raise_uses_the_anchor_successor_even_when_more_ranges_were_passed() {
    check(
        "WriteHost",
        &[
            ("raise 0 1 1:1,1:1", "all:1..1+all:1..1+anchor:1"),
            ("raise 1 1 1:1,1:1", "-"),
            ("raise 2 1 1:1,1:1", "-"),
            ("raise - 1 1:1,1:1", "all:1..1+all:1..1+anchor:1"),
            (
                "raise 18446744073709551615 18446744073709551616 2:3,1:1",
                "all:2..3+all:1..1+anchor:18446744073709551616",
            ),
            (
                "raise 18446744073709551616 18446744073709551615 2:3,1:1",
                "-",
            ),
        ],
    );
}
