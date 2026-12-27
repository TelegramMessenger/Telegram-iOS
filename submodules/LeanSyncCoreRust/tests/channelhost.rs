mod common;

#[test]
fn channel_host_initializes_each_policy_with_no_pending_context_or_tokens() {
    let actual = common::run("ChannelHost", &["main|17|19|-", "extension|3|19|-"]);
    assert_eq!(
        actual,
        [
            "-|0|main:17|stored=-:wait=-:timer=-:watch=0:excluded=false:next=0",
            "-|0|extension:3|stored=-:wait=-:timer=-:watch=0:excluded=false:next=0",
        ]
    );
}

#[test]
fn channel_host_rejects_stale_reads_and_answers_with_the_wrong_request_limit() {
    let actual = common::run(
        "ChannelHost",
        &["main|37|19|open:19,read:0:50:14,read:0:51:20,fail:1:19:50:100,fail:1:19:50:37,timer:2"],
    );
    assert_eq!(
        actual,
        ["read:0:19;diff:1:19:50:37;timer:2:200;diff:3:19:50:37|0000000|main:37|stored=50/14:wait=3:timer=-:watch=0:excluded=false:next=4"]
    );
}

#[test]
fn channel_host_exposes_pending_context_until_the_last_excluded_channel_settles() {
    let actual = common::run(
        "ChannelHost",
        &["main|13|19|reset:19+23+19:account,read:0:-:-,read:1:81:12,denyDialog:3:23,denyDialog:2:19,sight:19,read:4:-:-"],
    );
    assert_eq!(
        actual,
        ["read:0:19;read:1:23;dialog:2:19;dialog:3:23;settled;read:4:19;diff:5:19:1:13|01111000|main:13|stored=-:wait=5:timer=-:watch=0:excluded=false:next=6"]
    );
}

#[test]
fn channel_host_ignores_view_inputs_on_extension_but_polls_after_store_changes() {
    let actual = common::run(
        "ChannelHost",
        &[
            "main|100|19|watch:19,watch:19,unwatch:19,timer:0,read:1:70:-,unwatch:19,fail:2:19:70:100",
            "extension|8|19|watch:19,open:19,timer:0,store:19:70:3,read:0:70:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "timer:0:1000;read:1:19;diff:2:19:70:100|00000000|main:100|stored=70/-:wait=-:timer=-:watch=0:excluded=false:next=3",
            "read:0:19;diff:1:19:70:8|000000|extension:8|stored=70/3:wait=1:timer=-:watch=0:excluded=false:next=2",
        ]
    );
}

#[test]
fn launch_reset_does_not_open_account_context_and_excluded_resets_settle_immediately() {
    let actual = common::run(
        "ChannelHost",
        &["extension|12|19|reset:19:launch,read:0:30:-,denyDialog:1:19,reset:19:account"],
    );
    assert_eq!(
        actual,
        ["read:0:19;dialog:1:19;settled|00000|extension:12|stored=30/-:wait=-:timer=-:watch=0:excluded=true:next=2"]
    );
}
