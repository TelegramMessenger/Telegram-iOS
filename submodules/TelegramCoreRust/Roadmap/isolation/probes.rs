#[allow(dead_code)]
#[path = "../../tests/common/mod.rs"]
mod common;

fn require_linked_backend() {
    assert!(
        std::env::var_os("TELEGRAM_CORE_LINKED_BUNDLE").is_some()
            || std::env::var_os("TELEGRAM_CORE_CANDIDATE").is_some()
    );
}

mod call {
    include!("call.rs");

    #[test]
    fn immediate_confirmation_reports_every_publication() {
        let cases = [0, 1, 2, 3, 4, 5];
        let result = run(confirmation_schedule(&cases, false));
        assert_confirmation_schedule(&result, &cases);
    }
}

mod folder {
    include!("../../tests/linked/r7_folders.rs");

    #[test]
    fn startup_after_pull_queued() {
        check_folder(true, "queued");
    }

    #[test]
    fn startup_after_cleanup() {
        check_folder(true, "cleaned");
    }
}

mod serialization {
    include!("length.rs");
}

mod lifecycle {
    include!("provider.rs");
}
