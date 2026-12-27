mod common;

#[test]
fn first_launch_retries_a_nonwriting_commit_and_polls_after_installation() {
    let actual = common::run("AccountHost", &[
        "app,launch,read:0:-:9,page:1:11/12/13/14,reset:2:-,timer:2,timer:3,page:4:21/22/23/24,reset:5:21/22/23/24",
        "ext,launch,read:0:-:9,page:1:11/12/13/14",
    ]);
    assert_eq!(actual, [
        "read0,page1:50/32,install2/1:11/12/13/14,timer3:200,page4:50/32,install5/4:21/22/23/24,read6|21/22/23/24|catching|1|7|0",
        "read0,idle|-|idle|0|1|0",
    ]);
}

#[test]
fn too_long_counts_consecutive_main_resets_and_ends_extension_poll() {
    let actual = common::run("AccountHost", &[
        "app,launch,read:0:10/20/30/40:7,too:1:80,timer:2,reset:3:80/20/31/41,read:4:80/20/31/41:-,too:5:90",
        "ext,launch,read:0:10/20/30/40:7,too:1:80,timer:2",
    ]);
    assert_eq!(actual, [
        "read0,diff1:10/20/30/40:7,wait2:1,reset3:80,read4,diff5:80/20/31/41:-,wait6:2|80/20/31/41|catching|1|7|2",
        "read0,diff1:10/20/30/40:7,idle|10/20/30/40|idle|0|2|0",
    ]);
}

#[test]
fn barrier_reprobes_after_custom_work_and_passes_only_remaining_subscribers() {
    let actual = common::run(
        "AccountHost",
        &["app,bar:7,bar:8,unbar:7,custom:9,probe:0,done:0,done:1,bar:9,probe:2"],
    );
    assert_eq!(
        actual,
        ["probe0,custom1:9,probe2,pass:8+9:0|-|catching|0|3|0"]
    );
}

#[test]
fn sequencing_orders_components_retains_duplicate_web_pages_and_stabilizes_date_ties() {
    let actual = common::run("AccountHost", &[
        "seq,10/20/99/30,q:22:1:202:72,p:12:1:102:62,web:10:1:100:60,date:130:302:82,q:21:1:201:71,p:11:1:101:61,seq:31:1:101:401:91,date:120:301:81,date:120:303:83",
    ]);
    assert_eq!(actual, ["12/22/101/31|100+101+102+201+202+401+301+303+302|61+62+71+72+91+81+83+82|120|true|false|apply"]);
}

#[test]
fn signed_cursors_gap_and_only_an_uncovered_reset_overrides_gap_follow_up() {
    let actual = common::run("AccountHost", &[
        "seq,10/2147483648/99/2147483648,q:21:1:201:71,seq:31:1:101:401:91,date:120:301:81,covered",
        "seq,10/2147483648/99/2147483648,q:21:1:201:71,seq:31:1:101:401:91,date:120:301:81,reset",
    ]);
    assert_eq!(
        actual,
        [
            "10/2147483648/99/2147483648|301|81|120|false|true|gap",
            "10/2147483648/99/2147483648|301|81|120|false|true|poll",
        ]
    );
}
