mod common;

#[test]
fn inactive_channels_do_not_block_release_and_busy_channels_do() {
    let actual = common::run(
        "PriorityHost",
        &[
            "main 42 begin busy end clear idle begin 0 1",
            "main 0 begin quiet end 0",
            "main 9 begin busy end begin end 0 clear",
            "ext 3 begin busy end clear idle 0",
        ],
    );
    assert_eq!(
        actual,
        [
            "hold+timer0:42|-|-|current+release|idle|catch+hold+timer1:42|-|timeout/false/2",
            "hold+timer0:0|-|current+release|-/false/1",
            "hold+timer0:9|-|-|-|-|timeout|current/false/1",
            "-|-|-|-|-|-/false/0",
        ]
    );
}

#[test]
fn page_work_preserves_query_order_and_reset_reads_check_both_token_and_kind() {
    let actual = common::run(
        "PriorityHost",
        &[
            "page 30 5 2 6 3 4 2",
            "page 31 2 3",
            "page 29 6 4 9",
            "page 30",
        ],
    );
    assert_eq!(
        actual,
        [
            "5+2+3+2/false+true+false+false+false+true",
            "2+3/false+false",
            "-/false+false+false",
            "-/-"
        ]
    );
}

#[test]
fn host_keeps_preload_and_whole_tags_but_passes_ordinary_edits() {
    let actual = common::run("PriorityHost", &["held edit", "held pull"]);
    assert_eq!(
        actual,
        [
            "false+true+false+false+false+false/false+true+false+true+true+false",
            "false+true+false+false+false+false/true+true+true+true+true+true",
        ]
    );
}

#[test]
fn superseding_a_send_cancels_before_replacing_and_stale_errors_are_ignored() {
    let actual = common::run(
        "PriorityHost",
        &[
            "outbox filters 3 3 8 fail:0 drop drop",
            "outbox filters 5 fail:0 fire:0 fire:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:3-3|-|cancel0+send1:3-8|-|cancel1|-/0/0/0",
            "send0:5-5|timer1:200|-|send2:5-5/1/0/1"
        ]
    );
}

#[test]
fn draft_delay_coalesces_changes_and_removal_invalidates_its_timer() {
    let actual = common::run(
        "PriorityHost",
        &[
            "outbox draft 2 4 fire:0 8 fire:0 fire:2",
            "outbox draft 2 drop 4 fire:0 fire:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "timer0:2000|-|send1:2-4|cancel1+timer2:2000|-|send3:2-8/1/0/1",
            "timer0:2000|-|timer1:2000|-|send2:4-4/1/0/1"
        ]
    );
}
