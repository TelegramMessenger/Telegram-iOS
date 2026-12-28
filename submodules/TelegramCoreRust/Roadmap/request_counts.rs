use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::env;
use std::fs;

fn inspect(directory: &str, domain: &str, cases: &[(&str, &str)]) {
    for &(case, expectation) in cases {
        let name = format!("{domain}.{case}");
        let log = fs::read_to_string(format!("{directory}/{name}")).unwrap();
        let mut expected = expectation.split('/');
        let mut observations = 0;
        for line in log.lines() {
            let (suite, inputs, outputs): (String, Vec<Value>, Vec<Value>) =
                serde_json::from_str(line).unwrap();
            assert_eq!(suite, format!("linked-{domain}"));
            assert_eq!(inputs.len(), outputs.len());
            for (input, mut output) in inputs.into_iter().zip(outputs) {
                let selected = input["methods"].as_array().unwrap();
                let mut counts: BTreeMap<_, _> = selected
                    .iter()
                    .map(|v| (v.as_str().unwrap(), 0usize))
                    .collect();
                assert_eq!(counts.len(), selected.len());
                let pattern = expected.next().expect(case);
                for token in pattern.split_whitespace() {
                    let (method, count) = token.split_once(':').unwrap();
                    let old = counts.insert(method, count.parse::<usize>().unwrap());
                    assert_eq!(old, Some(0), "{name}");
                }
                let matches = |value: &Value| {
                    value.as_object().is_some_and(|records| {
                        records.len() == counts.len()
                            && counts.iter().all(|(key, count)| {
                                records.get(*key).and_then(Value::as_array).map(Vec::len)
                                    == Some(*count)
                            })
                    })
                };
                let requests = &mut output["requests"];
                assert!(matches(requests), "{name}: {counts:?} {requests}");
                for method in counts.keys() {
                    let packets = requests[method].as_array_mut().unwrap();
                    packets.push(
                        packets
                            .first()
                            .cloned()
                            .unwrap_or_else(|| json!([0, 0, 0, 0])),
                    );
                    assert!(!matches(requests), "{name} {method}");
                    requests[method].as_array_mut().unwrap().pop();
                }
                observations += 1;
                println!(
                    "{name},{observations},{},{}",
                    counts.len(),
                    counts.values().sum::<usize>()
                );
            }
        }
        assert!(expected.next().is_none(), "{name}");
    }
}

fn main() {
    let dir = env::args().nth(1).unwrap();
    inspect(
        &dir,
        "viewing_reactions",
        &[
            ("a_complete_recent_list_is_shown_without_loading", ""),
            (
                "a_message_deleted_after_its_stars_are_forced_out_pays_nothing",
                "",
            ),
            (
                "a_message_deleted_before_its_reaction_leaves_is_not_asked_about",
                "",
            ),
            (
                "a_reaction_in_flight_is_abandoned_when_its_action_is_replaced_or_the_worker_stops",
                "messages.sendReaction:2",
            ),
            (
                "a_stars_send_carries_the_chosen_identity",
                "messages.sendPaidReaction:2",
            ),
            (
                "a_stars_send_that_cannot_reach_the_server_is_forgotten",
                "messages.sendPaidReaction:1",
            ),
            (
                "adding_over_other_peoples_reactions_without_premium_keeps_only_the_last_one",
                "",
            ),
            (
                "an_undeliverable_reaction_is_dropped_but_a_foreign_action_only_clears_itself",
                "",
            ),
            (
                "more_stars_for_the_same_message_replace_the_waiting_send",
                "messages.sendPaidReaction:1",
            ),
            (
                "queued_stars_add_up_and_the_forced_send_folds_them_into_the_message",
                "messages.sendPaidReaction:1",
            ),
            (
                "stars_queued_in_a_second_chat_duplicate_the_first_chats_waiting_send",
                "messages.sendPaidReaction:2",
            ),
            (
                "stars_queued_in_a_second_chat_pay_the_first_chat_again_under_a_new_random_id",
                "messages.sendPaidReaction:2",
            ),
            (
                "the_premium_limit_keeps_the_latest_picks_in_choice_order",
                "",
            ),
        ],
    );
    inspect(&dir, "viewing_tracker_media", &[
        ("a_forwarded_timed_poll_is_measured_from_the_original_date", "messages.getPollResults:1"),
        ("a_freshly_posted_timed_poll_is_requested_every_half_second_an_hour_before_its_deadline", "messages.getPollResults:4"),
        ("a_local_preview_without_a_result_stays_pending", "messages.getWebPagePreview:1"),
        ("a_pending_preview_on_screen_is_refetched_with_its_message_once_for_all_views", "messages.getMessages:1"),
        ("a_preview_composed_locally_is_requested_by_its_link_and_replaced", "messages.getWebPagePreview:1"),
        ("a_preview_still_pending_is_asked_again_only_after_every_view_left", "messages.getMessages:2"),
        ("a_private_conference_call_message_takes_the_finished_duration", "phone.getGroupCall:1"),
        ("a_refetched_message_without_a_preview_drops_it", "messages.getMessages:1"),
        ("a_sticker_set_that_fails_leaves_the_stored_files", "messages.getStickerSet:1"),
        ("a_timed_poll_long_since_posted_is_not_polled_quickly_yet", "messages.getPollResults:1"),
        ("animated_stickers_on_screen_are_refreshed_from_their_set_once", "messages.getStickerSet:1"),
        ("only_an_open_cloud_poll_on_screen_has_its_results_requested", "messages.getPollResults:1"),
        ("scheduled_and_quick_reply_views_refetch_only_locally_composed_previews", "messages.getQuickReplyMessages:1 messages.getWebPagePreview:2"),
        ("stories_shown_by_messages_are_requested_together_at_most_once_a_minute", "stories.getStoriesByID:1"),
    ]);
    inspect(&dir, "login_flows", &[
        ("a_confirmed_firebase_code_keeps_only_a_preceding_word_entry", "auth.sendCode:2 auth.requestFirebaseSms:1/auth.sendCode:2 auth.requestFirebaseSms:1"),
        ("a_fallback_resend_can_complete_a_second_firebase_challenge", "auth.sendCode:3 auth.requestFirebaseSms:2 auth.resendCode:3"),
        ("a_fallback_resend_remembers_entries_around_a_second_challenge", "auth.sendCode:3 auth.requestFirebaseSms:5 auth.resendCode:3"),
        ("a_matching_push_secret_confirms_a_firebase_code", "auth.sendCode:4 auth.requestFirebaseSms:3"),
        ("a_missing_or_rejected_push_secret_asks_the_server_to_resend", "auth.sendCode:2 auth.requestFirebaseSms:1 auth.resendCode:2"),
        ("a_passkey_for_another_datacenter_migrates_first", "auth.finishPasskeyLogin:1/auth.finishPasskeyLogin:1"),
        ("a_phrase_entry_stays_available_after_switching_to_sms", "auth.sendCode:2"),
        ("a_protected_passkey_login_moves_to_password_entry", "auth.finishPasskeyLogin:1 account.getPassword:1/auth.finishPasskeyLogin:1 account.getPassword:1"),
        ("a_secret_stream_that_ends_without_a_match_ends_the_login_silently", "auth.sendCode:2"),
        ("an_accepted_passkey_logs_in", "auth.finishPasskeyLogin:1/auth.finishPasskeyLogin:1"),
        ("an_already_accepted_code_logs_in_and_marks_support_accounts", "auth.sendCode:1/auth.sendCode:1/auth.sendCode:1"),
        ("an_unanswered_send_times_out", "auth.sendCode:1"),
        ("authorization_codes_keep_their_stored_form", ""),
        ("fallback_resend_failures_and_logins", "auth.sendCode:7 auth.resendCode:7"),
        ("fallback_resends_keep_word_entries_and_follow_new_firebase_challenges", "auth.sendCode:3 auth.resendCode:2/auth.sendCode:2 auth.resendCode:1"),
        ("passkey_errors_are_classified", "auth.finishPasskeyLogin:11 account.getPassword:2"),
        ("payment_and_sign_up_answers_to_the_first_request_never_finish", "auth.sendCode:1/auth.sendCode:1"),
        ("phone_migration_resends_on_the_new_datacenter", "auth.sendCode:2/auth.sendCode:2 account.getPassword:1/auth.sendCode:2"),
        ("send_errors_are_classified", "auth.sendCode:10 account.getPassword:4"),
        ("sending_a_code_serializes_settings_and_remembers_word_entries", "auth.sendCode:3"),
        ("signing_up_with_a_photo_authorizes_after_the_upload_and_stalls_when_it_is_rejected", "auth.signUp:1 photos.uploadProfilePhoto:1 upload.saveFilePart:1 users.getFullUser:1/auth.signUp:1 photos.uploadProfilePhoto:1 upload.saveFilePart:1"),
    ]);
}
