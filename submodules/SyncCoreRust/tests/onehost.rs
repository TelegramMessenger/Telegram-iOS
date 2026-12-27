mod common;

#[test]
fn one_host_initialization_reports_startup_policy_and_empty_channel_state() {
    let actual = common::run(
        "OneHost",
        &[
            "probe,head,context,resetRead:0:44,stored:no,probe,stored:yes,probe,run,head",
            "extension,probe,stored:no,head,context",
        ],
    );
    assert_eq!(actual, [
        "probe:0:catchingUp:1:0:0:0:|head:-|context:0|resetRead:0|-|probe:0:catchingUp:1:0:0:0:|-|probe:0:catchingUp:1:0:0:1:|-|head:-",
        "extension|probe:0:catchingUp:1:0:0:1:|-|head:-|context:0",
    ]);
}

#[test]
fn one_host_probe_reports_ranked_page_and_the_generated_inbox_head() {
    let actual = common::run(
        "OneHost",
        &[
            "stored:yes,page:44:10:45:30,probe,head,run,probe,head",
            "extension,page:44:10:45:30,probe,head",
        ],
    );
    assert_eq!(actual, [
        "-|more|probe:0:catchingUp:0:0:0:1:45.44|head:priority|-|probe:0:catchingUp:1:0:0:1:45.44|head:-",
        "extension|-|probe:0:catchingUp:1:0:0:1:|head:-",
    ]);
}

#[test]
fn one_host_separates_account_context_from_channel_reset_read_identity() {
    let actual = common::run("OneHost", &[
        "stored:yes,named:44,probe,head,context,run,probe,head,context,resetRead:0:44,resetRead:1:44,resetRead:0:45",
        "extension,owed:44,run,context,resetRead:0:44,owed:44,head",
    ]);
    assert_eq!(actual, [
        "-|more|probe:0:catchingUp:0:0:0:1:44|head:channels|context:0|read:0:44|probe:0:catchingUp:1:0:0:1:44|head:-|context:1|resetRead:1|resetRead:0|resetRead:0",
        "extension|more|read:0:44|context:0|resetRead:1|-|head:-",
    ]);
}

#[test]
fn one_host_settle_count_excludes_refresh_timers_and_tracks_a_fired_channel_timer() {
    let actual = common::run(
        "OneHost",
        &["stored:yes,timers,probe,advance:30,probe,head,run,probe,head"],
    );
    assert_eq!(actual, [
        "-|timers|probe:0:catchingUp:1:0:1:1:|more+wake|probe:0:catchingUp:0:0:0:1:|head:channelTimer:7|-|probe:0:catchingUp:1:0:0:1:|head:-",
    ]);
}

#[test]
fn one_host_reports_a_held_offpage_reset_until_its_channel_becomes_visible() {
    let actual = common::run("OneHost", &[
        "stored:yes,launch,head,probe,run,probe,run,probe,owed:45,head,run,probe,context,resetRead:0:45,page:45:10:44:30,probe,run,probe",
    ]);
    assert_eq!(actual, [concat!(
        "-|more+more|head:priority|probe:1:catchingUp:0:0:0:1:|hold+more+wake|probe:1:catchingUp:0:0:0:1:|",
        "chain+firstPage+poll:0|probe:1:catchingUp:1:0:0:1:|more|head:channels|-|probe:1:catchingUp:1:1:0:1:|",
        "context:0|resetRead:1|more|probe:1:catchingUp:0:1:0:1:44.45|read:0:45|probe:1:catchingUp:1:0:0:1:44.45",
    )]);
}
