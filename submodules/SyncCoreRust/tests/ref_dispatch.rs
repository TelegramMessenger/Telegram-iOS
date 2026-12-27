mod common;

#[test]
fn stale_resolved_commit_reissues_the_new_generation_and_accepts_an_empty_result() {
    assert_eq!(
        common::run("RefDispatch", &["replay:18446744073709551616"]),
        [concat!(
        "want:reply/57@18446744073709551616:true>send0:reply/57@18446744073709551616(0:request)|",
        "answer0:found[4,2,4]>write1:resolve:reply/57@18446744073709551616[4,2,4](1:commit)|",
        "want:reply/57@18446744073709551617:false>(1:commit)|",
        "ack1:tooOld>send2:reply/57@18446744073709551617(2:request)|",
        "answer2:found[]>write3:resolve:reply/57@18446744073709551617[](3:commit)|",
        "ack3:applied>() requests=0 commits=0"
    )]
    );
}

#[test]
fn definite_rejection_settles_only_the_answered_generation_before_new_content_commits() {
    assert_eq!(
        common::run("RefDispatch", &["denied:7"]),
        [concat!(
            "want:topic/57@7:false>send0:topic/57@7(0:request)|",
            "answer0:failed:403/PRIVATE>write1:reject:topic/57@7:403/PRIVATE(1:commit)|",
            "want:topic/57@8:true>(1:commit)|",
            "ack1:applied>send2:topic/57@8(2:request)|",
            "answer2:found[13]>write3:resolve:topic/57@8[13](3:commit) requests=0 commits=1"
        )]
    );
}

#[test]
fn emoji_retry_timer_belongs_to_one_failure_and_a_drop_cancels_only_the_live_request() {
    assert_eq!(
        common::run("RefDispatch", &["retry:0"]),
        [concat!(
            "want:emoji/0@0:true>send0:emoji/0@0(0:request)|",
            "answer0:failed:flood/61>wait1:200()|fire1>send2:emoji/0@0(2:request)|",
            "answer2:failed:transient>wait3:400()|fire1>()|fire3>send4:emoji/0@0(4:request)|",
            "drop:emoji/0>cancel4() requests=0 commits=0"
        )]
    );
}

#[test]
fn same_peer_and_generation_cannot_route_a_cancelled_story_answer_to_a_message() {
    assert_eq!(
        common::run("RefDispatch", &["replace:3"]),
        [concat!(
        "want:story/57@3:false>send0:story/57@3(0:request)|",
        "drop:story/57>cancel0()|want:message/57@3:false>send1:message/57@3(1:request)|",
        "answer0:found[9]>(1:request)|answer1:found[9]>write2:resolve:message/57@3[9](2:commit)|",
        "drop:message/57>(2:commit)|ack2:applied>() requests=0 commits=0"
    )]
    );
}

#[test]
fn each_cancellation_precedes_its_replacement_and_visible_work_wins_the_first_slot() {
    assert_eq!(
        common::run("RefDispatch", &["cancel:5"]),
        [concat!(
        "want:reply/57@1:false>send0:reply/57@1(0:request)|",
        "want:message/57@2:false>send1:message/57@2(0:request,1:request)|",
        "want:story/57@3:false>send2:story/57@3(0:request,1:request,2:request)|",
        "want:topic/57@4:false>(0:request,1:request,2:request)|",
        "want:emoji/0@5:true>(0:request,1:request,2:request)|",
        "drop:message/57>cancel1+send3:emoji/0@5(0:request,2:request,3:request)|",
        "drop:story/57>cancel2+send4:topic/57@4(0:request,3:request,4:request) requests=3 commits=0"
    )]
    );
}
