#[allow(dead_code)]
#[path = "../tests/common/mod.rs"]
mod common;

fn require_linked_backend() {
    assert!(std::env::var_os("TELEGRAM_CORE_LINKED_BUNDLE").is_some());
    assert!(std::env::var_os("TELEGRAM_CORE_CANDIDATE").is_none());
}

fn reference_platform() -> &'static str {
    "macos"
}

mod web {
    include!("../tests/linked/web_views.rs");

    #[test]
    fn missing_suggestion_peer_preserves_the_first_reply_for_a_valid_peer() {
        let missing = json!({"op":"suggestions","peer":99,"sort":"date"});
        let valid = json!({"op":"suggestions","peer":12,"sort":"revenue"});
        let read = json!({"op":"suggestionState"});
        let item = program(11, 190, 0, vec![]);
        let reply = [words(&[0xb4d5d859, 0, 1]), vector(&[item]), vector(&[])].concat();
        let request = [words(&[0x0d6b48f7, 1]), peer(12), text(""), words(&[100])].concat();
        check(
            &[11, 12],
            "payments.getSuggestedStarRefBots",
            json!([reply]),
            json!([missing, read, valid, read]),
            json!([
                [[], 0, null],
                [[[11, 190, null, null, null, null]], 1, null]
            ]),
            json!([request]),
        );
    }
}

mod calls {
    include!("../tests/linked/call_context.rs");

    #[test]
    fn resetting_links_keeps_the_context_alive_through_a_second_server_update() {
        let edit_reply = updates(&[updated_members(
            call(),
            6,
            &[wire([wire_member(8, 891, 0x281), words(&[220])])],
        )]);
        check([contract(
            setup(&[8], vec![member(8)], true, None),
            json!({(SETTINGS):[updates(&[])],(EDIT):[edit_reply]}),
            vec![
                action("resetLinks", json!({})),
                wait_requests(SETTINGS, 1),
                change_mute(8, mute(false, true), 100),
                inspect(
                    &["participants", "version"],
                    &["source", "volume", "mute"],
                    json!({"version":6}),
                ),
            ],
            vec![
                json!(true),
                json!({"participants":[{"source":891,"volume":220,"mute":[false,true]}],"version":6}),
            ],
            json!({(SETTINGS):[setting(2,[])],(EDIT):[edit(8,3,[boolean(true),words(&[100])])],(GET):[],(PAGE):[]}),
        )]);
    }
}

mod feed {
    include!("../tests/linked/feed_settings.rs");

    #[test]
    fn a_failed_write_preserves_a_later_multi_selection_and_order() {
        let answer = [words(&[0xecb62fa0]), vector(&[]), ints(&[4])].concat();
        let set = |ids: &[u32]| [words(&[0x9f2958dc]), ints(ids)].concat();
        check(vec![(
            json!([
                ["enqueue", CATEGORIES, [answer]],
                [
                    "enqueue",
                    SET_CATEGORIES,
                    ["FIXTURE_REFUSED", words(&[YES])]
                ],
                ["refreshInterests"],
                ["interests"],
                ["setInterestsLater", [1, 2]],
                ["setInterests", [2, 1]],
                ["outcome"],
                ["interests"]
            ]),
            json!([
                ["done"],
                [[], [4]],
                ["done"],
                ["error:generic"],
                [[], [2, 1]]
            ]),
            json!({(CATEGORIES):[words(&[0xba7a1dba,0,0])],(SET_CATEGORIES):[set(&[1,2]),set(&[2,1])]}),
        )]);
    }
}
