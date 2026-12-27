mod common;

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|x| x.0).collect();
    for ((input, expected), actual) in cases
        .iter()
        .zip(common::run("AccountBoundaryCalls", &inputs))
    {
        assert_eq!(actual, *expected, "{input}");
    }
}

#[test]
fn absent_store_converts_a_coalesced_push_to_a_poll_before_the_policy_selects_bootstrap() {
    check(&[
        ("app 17 push:6:p/1/1/9 push:7:reset join:81 custom:5 timer:0 state read:1:-:44 flood:2:999 page:2:1.2.3.4 timer:3 page:4:5.6.7.8 reset:4:- await:5 reset:5:5.6.7.8 state",
         "0:timer/0 1:read [1/2/catch/0/-/-:poll(),bar(81/),custom(5)] 2:page/50/32 3:timer/200 4:page/50/32 5:install/4/5.6.7.8 true 6:read [6/7/catch/0/-/5.6.7.8:poll(),bar(81/),custom(5)]"),
        ("ext 17 store:1.2.3.4 custom:2 push:9:d/40/7 store:- join:5 done:0 timer:1 state read:2:-:0 timer:1 probe:3 state",
         "0:custom/2 1:timer/0 2:read [2/3/catch/0/-/-:poll(),bar(5/)] -:idle 3:probe -:pass/5/ [-/4/idle/0/-/-:]"),
        ("app 17 push:3:p/4/1/91 store:3.2.1.0 timer:0 apply:1:6:0 receipt:2:- state",
         "0:timer/0 1:batch/3.2.1.0>4.2.1.0/3/91/- 2:dispatch/6 [-/3/catch/0/-/4.2.1.0:]"),
    ]);
}

#[test]
fn retry_keeps_the_original_basis_until_a_rejected_slice_rebases_the_next_read() {
    check(&[
        (concat!("app 30 launch read:0:1.2.3.4:5 slice:1:2.3.4.5:71 apply:2:91:1 read:3:2.3.4.5:0 ",
          "join:8 replay:21 custom:40 push:55:reset flood:4:60 store:9.9.9.9 timer:5 full:4:6.6.6.6:0 await:6 ",
          "slice:6:4.5.6.7:72 reject:7:7.8.9.0 state apply:7:99:0 read:8:7.8.9.0:- rpc:9:406:AUTH_KEY_DUPLICATED ",
          "chain:10:0 state apply:11:92:0 receipt:12:41 receipt:13:42 done:14 probe:15 state"),
         concat!("0:read 1:diff/1.2.3.4/5 2:write/1.2.3.4>2.3.4.5/71//- 3:read 4:diff/2.3.4.5/0 ",
          "5:timer/200 6:diff/2.3.4.5/0 true 7:write/2.3.4.5>4.5.6.7/72//- 8:read ",
          "[8/9/catch/0/-/7.8.9.0:poll(),bar(8/),replay(21),send(91),custom(40)] 9:diff/7.8.9.0/- 10:end/ ",
          "-:idle 11:replay/21 [11/12/idle/0/-/7.8.9.0:replay(21),send(91),custom(40),bar(8/)] ",
          "12:dispatch/91 13:dispatch/92 14:custom/40 15:probe -:pass/8/41+42 [-/16/idle/0/-/7.8.9.0:]")),
    ]);
}

#[test]
fn forced_gap_poll_delivers_new_chain_before_queued_batch_then_reprobes_after_custom_work() {
    check(&[
        (concat!("app 73 store:2.1.4.3 push:41:p/5/1/31 timer:0 join:8 join:9 apply:1:51:1 state ",
          "read:2:2.1.4.3:- full:3:5.1.9.3:11 apply:4:52:0 chain:5:0 receipt:6:61 state ",
          "receipt:7:62 leave:8 custom:80 probe:8 await:8 await:9 done:9 probe:8 probe:10 state"),
         concat!("0:timer/0 1:batch/*>-/41//- 2:read [2/3/catch/0/-/2.1.4.3:poll(),bar(8+9/),send(51)] ",
          "3:diff/2.1.4.3/- 4:write/2.1.4.3>5.1.9.3/11//- 5:end/52 -:idle 6:dispatch/52 ",
          "7:dispatch/51 [7/8/idle/0/-/5.1.9.3:send(51),bar(8+9/61)] 8:probe 9:custom/80 false true ",
          "10:probe -:pass/9/61+62 [-/11/idle/0/-/5.1.9.3:]")),
    ]);
}

#[test]
fn removing_the_last_subscriber_keeps_delivered_ids_across_queue_replacement() {
    check(&[
        ("ext 0 replay:31 join:4 custom:8 apply:0:20:0 receipt:1:0 leave:4 launch state join:9 done:2 read:3:-:- probe:4 state",
         "0:replay/31 1:dispatch/20 2:custom/8 [2/3/catch/0/-/-:custom(8),poll(),bar(/0)] 3:read -:idle 4:probe -:pass/9/0 [-/5/idle/0/-/-:]"),
        ("ext 0 replay:31 join:4 custom:8 apply:0:20:0 receipt:1:- leave:4 launch state done:2 read:3:-:- state",
         "0:replay/31 1:dispatch/20 2:custom/8 [2/3/catch/0/-/-:custom(8),poll()] 3:read -:idle [-/4/idle/0/-/-:]"),
    ]);
}

#[test]
fn late_channel_completion_queues_behind_running_delivery_and_ahead_of_replays() {
    check(&[
        ("app 1 launch read:0:2.3.4.5:- full:1:4.5.6.7:41 apply:2:0:0 replay:80 join:3 chain:3:1 state channels:70 channels:71 receipt:4:1 state receipt:5:2 apply:6:90:0 receipt:7:3 probe:8 state",
         "0:read 1:diff/2.3.4.5/- 2:write/2.3.4.5>4.5.6.7/41//- 3:end/0 4:dispatch/0 [4/5/catch/0/await/4.5.6.7:send(0),replay(80),bar(3/)] -:idle 5:dispatch/70 [5/6/idle/0/-/4.5.6.7:send(70),replay(80),bar(3/1)] 6:replay/80 7:dispatch/90 8:probe -:pass/3/1+2+3 [-/9/idle/0/-/4.5.6.7:]"),
    ]);
}

#[test]
fn reset_to_no_state_keeps_gathered_events_through_first_page_backoff_and_auth_end() {
    check(&[
        (concat!("app 1 launch read:0:1.2.3.4:- slice:1:3.4.5.6:21 apply:2:81:0 read:3:3.4.5.6:9 long:4:55 ",
            "timer:5 reset:6:- read:7:-:- page:8:8.9.1.2 reset:9:- state timer:10 rpc:11:406:AUTH_KEY_DUPLICATED ",
            "timer:12 page:13:9.0.3.4 reset:14:9.0.3.4 read:15:9.0.3.4:0 rpc:16:406:AUTH_KEY_DUPLICATED channels:82 chain:17:1 receipt:18:- state"),
         concat!("0:read 1:diff/1.2.3.4/- 2:write/1.2.3.4>3.4.5.6/21//- 3:read 4:diff/3.4.5.6/9 5:wait/1 6:reset/55 ",
            "7:read 8:page/50/32 9:install/8/8.9.1.2 10:timer/200 [10/11/catch/1/-/-:poll(81)] 11:page/50/32 ",
            "12:timer/400 13:page/50/32 14:install/13/9.0.3.4 15:read 16:diff/9.0.3.4/0 17:end/81 -:idle 18:dispatch/81+82 [-/19/idle/0/-/9.0.3.4:]")),
    ]);
}

#[test]
fn signed_seq_gap_waits_for_delivery_and_trailing_reset_push_is_absorbed_until_timeout() {
    check(&[
        (concat!("app 73 store:2.1.4.2147483648 push:71:s/1/1/9/11:covered push:72:p/3/1/12:d/5/13 timer:0 ",
            "apply:1:21:0 push:73:reset state receipt:2:19 timer:2 await:3 push:74:reset timer:3 state"),
         concat!("0:timer/0 1:batch/2.1.4.2147483648>3.1.4.2147483648/71+72/12+13/5 2:dispatch/21 ",
            "[2/3/catch/0/-/3.1.4.2147483648:send(21),gap] 3:timer/73 true 4:read [4/5/catch/0/-/3.1.4.2147483648:poll()]")),
        ("app 73 store:2.1.4.2147483648 push:71:s/1/1/9/11:reset push:72:p/3/1/12:d/5/13 timer:0 apply:1:21:0 state",
         "0:timer/0 1:batch/2.1.4.2147483648>3.1.4.2147483648/71+72/12+13/5 2:read [2/3/catch/0/-/3.1.4.2147483648:poll(),send(21)]"),
    ]);
}

#[test]
fn extension_retry_pins_date_and_seq_until_the_following_read_and_drops_difference_events() {
    check(&[
        (concat!("ext 9 launch read:0:1.2.3.4:77 rpc:1:406:OTHER store:5.6.7.8 timer:2 ",
          "rpc:3:400:AUTH_KEY_DUPLICATED timer:4 slice:5:9.10.11.12:51 apply:6:100:1 state ",
          "read:7:9.10.21.22:- flood:8:42 timer:9 full:10:11.12.31.32:52 replay:77 join:45 ",
          "apply:11:101:1 state apply:12:102:0 receipt:13:9 probe:14 state"),
         concat!("0:read 1:diff/1.2.3.4/77 2:timer/200 3:diff/1.2.3.4/77 4:timer/400 5:diff/1.2.3.4/77 ",
          "6:write/1.2.3.4>9.10.3.4/51//- 7:read [7/8/catch/0/-/9.10.3.4:poll()] ",
          "8:diff/9.10.21.22/- 9:timer/200 10:diff/9.10.21.22/- 11:write/9.10.21.22>11.12.21.22/52//- ",
          "-:idle 12:replay/77 [12/13/idle/0/-/11.12.21.22:replay(77),bar(45/)] ",
          "13:dispatch/102 14:probe -:pass/45/9 [-/15/idle/0/-/11.12.21.22:]")),
    ]);
}

#[test]
fn discarded_batch_restarts_with_a_fresh_read_after_the_store_disappears() {
    check(&[
        ("app 5 store:1.2.3.4 push:41:s/5/1/8/71 timer:0 custom:90 push:42:covered store:- drop:1 state read:2:-:- reset:3:1.2.3.4 await:3 page:3:6.7.8.9 reset:4:7.8.9.0 state",
         "0:timer/0 1:batch/1.2.3.4>1.2.8.5/41/71/- 2:read [2/3/catch/0/-/-:poll(),custom(90)] 3:page/50/32 true 4:install/3/6.7.8.9 5:read [5/6/catch/0/-/7.8.9.0:poll(),custom(90)]"),
    ]);
}
