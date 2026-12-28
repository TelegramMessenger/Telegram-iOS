mod messages_ads {
    include!("../../tests/linked/messages_ads.rs");

    fn fetch_actions(name: &str, late: &str, request: i32) -> [Value; 7] {
        [
            open(name, ROOM, true),
            emissions(name, 1),
            on(name, "activate", &[]),
            if request == 1 { emissions(name, 2) } else { requests(GET, request) },
            on(name, "drain", &[]),
            json!({"do": "subscribe", "context": late, "source": name}),
            emissions(late, 1),
        ]
    }

    #[test]
    fn cached_ads_survive_empty_and_failed_fetches_with_controlled_subscriptions() {
        let mut actions = Vec::new();
        actions.extend(fetch_actions("first", "firstLate", 1));
        actions.extend(fetch_actions("empty", "emptyLate", 2));
        actions.extend(fetch_actions("failed", "failedLate", 3));
        actions.extend([
            open("fresh", ROOM, true),
            emissions("fresh", 1),
            on("fresh", "drain", &[]),
        ]);
        let mut input = case(
            json!([]),
            actions,
            json!({GET: [full_answer(), empty_answer(), "CHANNEL_PRIVATE"], VIEW: [], CLICK: []}),
        );
        input["trace"] = json!(true);
        let output = run(vec![input]);
        assert_eq!(output.len(), 1);
        let observed = &output[0];
        assert_eq!(observed.as_object().map(|fields| fields.len()), Some(3));
        let stale = cached(&[rich_value(), plain_value()]);
        assert!(
            observed["timeline"]
                == json!([
                    ["subscribe", "first"],
                    ["emit", "first", 1],
                    ["activate", "first"],
                    ["request", GET],
                    ["emit", "first", 2],
                    ["drained", "first"],
                    ["subscribe", "firstLate"],
                    ["emit", "firstLate", 1],
                    ["subscribe", "empty"],
                    ["emit", "empty", 1],
                    ["activate", "empty"],
                    ["request", GET],
                    ["drained", "empty"],
                    ["subscribe", "emptyLate"],
                    ["emit", "emptyLate", 1],
                    ["subscribe", "failed"],
                    ["emit", "failed", 1],
                    ["activate", "failed"],
                    ["request", GET],
                    ["drained", "failed"],
                    ["subscribe", "failedLate"],
                    ["emit", "failedLate", 1],
                    ["subscribe", "fresh"],
                    ["emit", "fresh", 1],
                    ["drained", "fresh"]
                ]),
            "sponsored-message timeline differed: {:?}",
            observed["timeline"]
        );
        assert!(
            observed["states"]
                == json!({
                    "first": [blank(), fetched()], "firstLate": [fetched()],
                    "empty": [stale], "emptyLate": [stale],
                    "failed": [stale], "failedLate": [stale], "fresh": [stale]
                }),
            "sponsored-message states differed"
        );
        assert!(
            observed["requests"]
                == json!({GET: [get(None), get(None), get(None)], VIEW: [], CLICK: []}),
            "sponsored-message requests differed"
        );
    }
}
