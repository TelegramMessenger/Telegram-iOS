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
