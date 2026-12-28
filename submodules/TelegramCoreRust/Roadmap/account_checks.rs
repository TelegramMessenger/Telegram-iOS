#[allow(dead_code)]
#[path = "../tests/common/mod.rs"]
mod common;

fn require_linked_backend() {
    assert!(std::env::var_os("TELEGRAM_CORE_LINKED_BUNDLE").is_some());
    assert!(std::env::var_os("TELEGRAM_CORE_CANDIDATE").is_none());
}

mod payment {
    include!("../tests/linked/acct_login.rs");

    fn observe(sync: bool, existing: bool) {
        let mut steps = Vec::new();
        if existing {
            steps.push(done(
                json!({"op":"set","records":[{"id":43,"attributes":[]}],"current":43}),
            ));
        }
        let before = if existing {
            json!({"records":[[43,[],null]],"current":43,"auth":"auth"})
        } else {
            json!({"records":[],"current":null,"auth":"auth"})
        };
        let phone = if existing { "4212" } else { "155500" };
        let authorized =
            json!({"kind":"authorized","peer":4242,"dc":1,"testing":false,"contactSync":sync});
        let response = [
            word(0x2390fe44),
            word(0x2ea2c0d4),
            word(0),
            word(0xb1b8cc83),
            word(19),
            word(0),
            long(4242),
            long(1),
            string("Fixture"),
            string(phone),
        ]
        .concat();
        steps.extend([
            done(json!({"op":"createAuth"})),
            (json!({"op":"records"}),before.clone()),
            (json!({"op":"open","name":"a","auth":true}),
             json!({"kind":"unauthorized","id":"auth","path":"auth","dc":1,"testing":false,"keys":[],"timers":true,"state":"none"})),
            done(json!({"op":"contents","name":"a","number":phone,"sync":sync})),
            state("a",json!({"kind":"payment","dc":1,"testing":false,"value":[phone,"pay-hash",sync],"contactSync":null})),
            updates("a", sent_code(response)),
            awaited("a","authorized",authorized.clone()),
            (json!({"op":"records"}),before.clone()),
            state("a",authorized),
            (json!({"op":"records"}),before),
        ]);
        run(steps);
    }

    #[test]
    fn payment_keeps_the_previous_current_record_after_authorization() {
        observe(false, true);
    }

    #[test]
    fn payment_without_a_current_record_keeps_it_absent_after_authorization() {
        observe(true, false);
    }
}
