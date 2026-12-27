mod common;

fn verify(cases: &[(&str, bool)]) {
    let inputs: Vec<_> = cases.iter().map(|case| case.0).collect();
    let results = common::run("ReadPayload", &inputs);
    for ((input, expected), outcome) in cases.iter().zip(results) {
        assert_eq!(outcome, expected.to_string(), "{input}");
    }
}

#[test]
fn slot_identity_distinguishes_chat_zero_thread_and_peer() {
    verify(&[
        ("input|read:7/0:1|read:7/0:1", true),
        ("input|read:7/0:1|read:7:1", false),
        ("input|read:7/0:1|read:8/0:1", false),
        ("input|read:7/0:1|read:7/1:1", false),
        ("input|read:7/0:1|read:7/0:2", false),
        ("input|read:7/0:1|check:7/0:1", false),
        ("input|check:7:1|check:7:2", false),
        ("input|drop:7|drop:7/0", false),
        ("input|drop:7/0|drop:7/0", true),
    ]);
}

#[test]
fn answer_identity_retains_opaque_content_mark_and_failure_details() {
    verify(&[
        ("input|ack:1:abc|ack:1:abc", true),
        ("input|ack:1:001|ack:1:1", false),
        ("input|ack:1:x|state:1:0:x", false),
        ("input|state:1:0:x|state:1:0:x", true),
        ("input|state:1:0:x|state:2:0:x", false),
        ("input|state:1:0:x|state:1:1:x", false),
        ("input|state:1:0:x|state:1:0:X", false),
        ("input|deny:1:403:NO|deny:1:403:NO", true),
        ("input|deny:1:403:NO|deny:1:403:no", false),
        ("input|deny:1:403:NO|deny:1:400:NO", false),
        ("input|wait:1:0|fail:1", false),
        ("input|wait:1:4|wait:1:5", false),
    ]);
}

#[test]
fn callbacks_distinguish_commit_results_cancellation_and_retry_tokens() {
    verify(&[
        ("input|done:0|done:0", true),
        ("input|done:0|stale:0", false),
        ("input|stale:0|stale:1", false),
        ("input|timer:0|done:0", false),
        ("input|timer:0|timer:1", false),
        ("effect|cancel:4|cancel:4", true),
        ("effect|cancel:4|cancel:5", false),
        ("effect|timer:4:200|cancel:4", false),
        ("effect|timer:4:200|timer:4:201", false),
        ("effect|timer:4:200|timer:5:200", false),
    ]);
}

#[test]
fn request_and_commit_comparisons_include_every_guard_field() {
    verify(&[
        ("effect|push:0:7:0|validate:0:7", false),
        ("effect|push:0:7:0|push:0:7:1", false),
        ("effect|push:0:7:0|push:0:7/0:0", false),
        ("effect|validate:0:7|validate:1:7", false),
        ("effect|pushed:1:7:3:x|validated:1:7:3:x", false),
        ("effect|pushed:1:7:3:x|pushed:1:7:3:y", false),
        ("effect|pushed:1:7:3:x|pushed:1:7:4:x", false),
        ("effect|pushed:1:7:3:x|pushed:1:8:3:x", false),
        ("effect|validated:1:7:3:x|validated:1:7:3:y", false),
        ("effect|validated:1:7:3:x|validated:1:7:4:x", false),
        ("effect|validated:1:7:3:x|validated:1:7/0:3:x", false),
        ("effect|rejected:1:7:3:403:X|rejected:1:7:3:403:Y", false),
        ("effect|rejected:1:7:3:403:X|rejected:1:7:4:403:X", false),
        ("effect|rejected:1:7:3:403:X|rejected:2:7:3:403:X", false),
    ]);
}

#[test]
fn overlapping_slots_route_out_of_order_payloads_by_token() {
    verify(&[
        ("flow|read:7:0,check:7/0:2,state:1:5:unread=3,ack:0:0007|push:0:7:0,validate:1:7/0,validated:2:7/0:5:unread=3,pushed:3:7:0:0007", true),
        ("flow|check:9:2,state:0:3:雪,ack:1:late,stale:1|validate:0:9,validated:1:9:3:雪", true),
        ("flow|read:1:8,ack:0:001|push:0:1:8,pushed:1:1:8:1", false),
        ("flow|read:1:8,ack:0:001|pushed:1:1:8:001,push:0:1:8", false),
    ]);
}

#[test]
fn retry_drop_and_rejection_do_not_leak_retired_answers() {
    verify(&[
        ("flow|read:5:4,fail:0,timer:1,ack:0:old,ack:2:new|push:0:5:4,timer:1:200,push:2:5:4,pushed:3:5:4:new", true),
        ("flow|check:5/0:8,drop:5/0,read:5/0:9,state:0:99:old,deny:1:403:FORBIDDEN|validate:0:5/0,cancel:0,push:1:5/0:9,rejected:2:5/0:9:403:FORBIDDEN", true),
        ("flow|check:1:18446744073709551616,state:0:2:discard,ack:1:ok|validate:0:1,push:1:1:18446744073709551616,pushed:2:1:18446744073709551616:ok", true),
    ]);
}
