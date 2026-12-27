mod common;

#[test]
fn one_requests_the_store_once_and_interleaves_new_posts_with_kept_input() {
    let actual = common::run("One", &[
        "queue,read:10:41:3,read:11:42:5,queue,stored:no,run,queue,stored:yes,queue,run,queue,read:12:43:7,queue,run,run,queue,run",
    ]);
    assert_eq!(actual, [concat!(
        "queue:0:0:0:0:-|readStored|-|queue:0:0:2:0:-|-|-|queue:0:0:2:0:-|more|queue:1:0:2:0:posted:3|",
        "push:0:10:41+more|queue:1:0:1:0:posted:5|more|queue:1:1:1:0:posted:7|push:1:12:43+more|push:2:11:42|queue:1:0:0:0:-|-",
    )]);
}

#[test]
fn one_start_filters_chat_list_wants_using_the_stored_holes() {
    let actual = common::run(
        "One",
        &[
            "chat:21:7,chat:22:9,stored:hole:22,queue,stored:empty,queue",
            "chat:21:7,chat:22:9,stored:empty,queue,run",
        ],
    );
    assert_eq!(
        actual,
        [
            "readStored|-|more|queue:1:0:1:0:posted:9|-|queue:1:0:1:0:posted:9",
            "readStored|-|-|queue:1:0:0:0:-|-",
        ]
    );
}

#[test]
fn one_drops_early_channel_pushes_and_starts_extension_posts_immediately() {
    let actual = common::run(
        "One",
        &[
            "channel:40:9,queue,stored:yes,queue,run",
            "extension,queue,read:10:52:9,queue,run,queue",
        ],
    );
    assert_eq!(
        actual,
        [
            "-|queue:0:0:0:0:-|-|queue:1:0:0:0:-|-",
            "extension|queue:1:0:0:0:-|more|queue:1:1:0:0:posted:9|push:0:10:52|queue:1:0:0:0:-",
        ]
    );
}

#[test]
fn one_routes_read_answers_commits_and_cancellations_through_the_inbox() {
    let actual = common::run("One", &[
        "stored:yes,read:10:40:1,run,read:10:55:2,run,answer:0:400:3,run,answer:0:401:4,run,committed:1:5,run,drop:10:6,run,answer:2:500:7,run,queue",
    ]);
    assert_eq!(actual, [
        "-|more|push:0:10:40|more|-|more|commit:1:10:40:400|more|-|more|push:2:10:55|more|cancel:2|more|-|queue:1:0:0:0:-",
    ]);
}

#[test]
fn one_launches_refresh_once_when_a_main_app_has_provided_its_environment() {
    let actual = common::run(
        "One",
        &[
            "enableRefresh,launch,queue,enableRefresh,launch,queue",
            "launch,enableRefresh,enableRefresh,queue",
            "extension,enableRefresh,launch,queue,enableRefresh",
        ],
    );
    assert_eq!(actual, [
        "-|more+more+refresh:held|queue:0:2:0:0:made:priority|-|more|queue:0:3:0:0:made:priority",
        "more+more|refresh:held|-|queue:0:2:0:0:made:priority",
        "extension|-|more|queue:1:1:0:0:launched|-",
    ]);
}

#[test]
fn one_paces_page_positions_before_commit_and_gives_live_posts_precedence() {
    let actual = common::run("One", &[
        "stored:yes,pageCommit:7:41:30:42:10,queue,read:50:100:8,queue,run,run,queue,run,queue,run,queue",
        "pageCommit:7:41:30:42:10,queue,run,stored:empty,queue,run,run,run,queue",
    ]);
    assert_eq!(actual, [
        concat!(
            "-|more|queue:1:0:0:3:made:channels|more|queue:1:1:0:3:posted:8|push:0:50:100+more|",
            "channelRead:0:41+more|queue:1:0:0:2:made:channels|more|queue:1:0:0:1:posted:7|-|queue:1:0:0:0:-",
        ),
        "readStored|queue:0:0:1:0:-|-|more|queue:1:0:1:0:posted:7|-|-|-|queue:1:0:0:0:-",
    ]);
}

#[test]
fn one_owed_resets_deduplicate_across_posts_and_keep_named_resets_in_order() {
    let actual = common::run("One", &[
        "stored:yes,owed:45:46,owed:46:47,owed:45:46:47,queue,run,run,queue,named:account:47:47:44,pageState,run,queue",
    ]);
    assert_eq!(actual, [concat!(
        "-|more|more|-|queue:1:2:0:0:made:channels|channelRead:0:45+channelRead:1:46+more|channelRead:2:47|",
        "queue:1:0:0:0:-|more|page:0:47.44|channelRead:3:44|queue:1:0:0:0:-",
    )]);
}

#[test]
fn one_accepts_only_the_active_chain_generation_when_the_first_page_finishes() {
    let actual = common::run("One", &[
        "stored:yes,launch,run,run,page:42,run,pageState,pageEnd:0,queue,pageEnd:2,queue,pageEnd:1,queue,run,queue",
    ]);
    assert_eq!(
        actual,
        [concat!(
            "-|more+more|hold+more+wake:-:10000|chainStarted+firstPage+poll:0|more|-|page:1:42|",
            "-|queue:1:0:0:0:-|-|queue:1:0:0:0:-|more|queue:1:1:0:0:made:priority|",
            "chatListCurrent+release:ready+released:ready|queue:1:0:0:0:-",
        )]
    );
}

#[test]
fn one_reoffers_kept_work_in_domain_order_and_skips_withdrawn_wants() {
    let actual = common::run("One", &[
        "stored:yes,launch,run,run,preload:7:7,preload:5:8,preload:5:9,withdraw:7:10,validate:9:11,validate:3:12,validate:9:13,ref:90:14,ref:11:15,run,run,pull:71:16:17,kept,advance:0:9999,advance:0:10000,queue,run,kept",
    ]);
    assert_eq!(actual, [concat!(
        "-|more+more|hold+more+wake:-:10000|chainStarted+firstPage+poll:0|-|-|-|-|-|-|-|more|more|more|-|-|",
        "kept:1:2:2:1:0|-|more+wake:-:-|queue:1:1:0:0:fired:priority:0|",
        "release:capped+historyAgain:5+readAgain:3+readAgain:9+refAgain:11+refAgain:90+outboxAgain:16:true+released:capped|kept:0:0:0:0:0",
    )]);
}

#[test]
fn one_flushes_only_the_requested_outbox_slots_and_ignores_repeat_flushes() {
    let actual = common::run("One", &[
        "extension,draft:10:100:1,draft:20:200:2,run,run,queue,flush:30,queue,flush:20,queue,run,flush:20,flush:10,run,queue",
    ]);
    assert_eq!(actual, [concat!(
        "extension|more|more|more+wake:2000:-|-|queue:1:0:0:0:-|-|queue:1:0:0:0:-|more|",
        "queue:1:1:0:0:fired:outbox:1|outbox:2:200:200|-|more+wake:-:-|outbox:3:100:100|queue:1:0:0:0:-",
    )]);
}
