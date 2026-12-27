mod common;

fn check(mode: &str, can_preempt: bool, tail: &str) {
    let start = format!(
        concat!(
            "+preload4/@50>send0/@50/50/-4/9/2147483647/0>0:request0:{0}|",
            "answer0/81/55,50,44/14/2/false>read1/81/44-2147483646/55,50,44/50>1:reading0/81/44-2147483646:{0}|",
            "stored1/54,46,51,49>confirm2/81/49,51,46,54>2:checking0/81/44-2147483646:{0}|"
        ),can_preempt
    );
    let key_and_request_identity = match mode {
        "failure" | "interrupt" => "true/false/false/false",
        _ => "true/true/true/true",
    };
    assert_eq!(
        common::run("HistoryDispatch", &[mode]),
        [format!("{start}{tail}/{key_and_request_identity}")]
    );
}

#[test]
fn retry_count_survives_unchanged_page_and_raced_write_until_last_want_withdraws() {
    check(
        "failure",
        true,
        concat!(
            "fail2/true>timer3/200>-|tick3>send4/@50/50/-4/9/2147483647/0>4:request1:true|",
            "answer4/unchanged>read5/none/1-2147483646//50>5:reading1/none/1-2147483646:true|",
            "stored5/51>confirm6/none/51>6:checking1/none/1-2147483646:true|",
            "gone6/51>write7/none/1-2147483646/51>7:committing:false|",
            "raced7>timer8/400>-|reset7>>-|tick8>send9/@50/50/-4/9/2147483647/0>9:request2:true|",
            "answer9/failed/true>timer10/600>-|-preload4/@50>>-|tick10>>-|11/0/0/0/true"
        ),
    );
}

#[test]
fn opener_cancels_confirmation_and_last_key_withdrawal_stops_resumed_preload() {
    check("interrupt",true,concat!(
        "+opener0/40-61>cancel2+send3/40-61/39/-100/100/62/39>3:request0:false|",
        "gone2/51>>3:request0:false|answer3/unavailable>timer4/20000+send5/@50/50/-4/9/2147483647/0>5:request0:true|",
        "-preload4/@50>>5:request0:true|-opener0/40-61>cancel5>-|6/0/0/1/false"
    ));
}

#[test]
fn queued_validation_takes_key_after_stale_commit_and_keeps_it_when_pause_expires() {
    check(
        "blocked",
        false,
        concat!(
            "+validation5/40-61>>2:checking0/81/44-2147483646:false|",
            "gone2/46,51>write3/81/44-2147483646/46,51>3:committing:false|",
            "stale3>timer4/20000+send5/40-61/39/-100/100/62/39>5:request0:false|",
            "tick4>>5:request0:false|6/2/0/0/false"
        ),
    );
}

#[test]
fn committing_preload_holds_key_until_guarded_or_applied_then_launches_queued_range() {
    for (mode, source) in [("guarded", "sparse2"), ("applied", "thread3")] {
        check(
            mode,
            true,
            &format!(
                concat!(
                    "gone2/46,51>write3/81/44-2147483646/46,51>3:committing:false|",
                    "+{0}/40-61>>3:committing:false|",
                    "{1}3>timer4/20000+send5/40-61/39/-100/100/62/39>5:request0:false|",
                    "answer5/0/58,44/none/none/true>write6/0/40-58/>6:committing:false|7/2/0/1/false"
                ),
                source, mode
            ),
        );
    }
}
