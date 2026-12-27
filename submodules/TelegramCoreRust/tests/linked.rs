#[path = "linked/accounts.rs"]
mod accounts;
#[path = "linked/admin_logs.rs"]
mod admin_logs;
#[path = "linked/attach_bots.rs"]
mod attach_bots;
#[path = "linked/auctions.rs"]
mod auctions;
#[path = "linked/authorization.rs"]
mod authorization;
#[path = "linked/boosts.rs"]
mod boosts;
#[path = "linked/browser.rs"]
mod browser;
#[path = "linked/cached_channels.rs"]
mod cached_channels;
#[path = "linked/cached_peers.rs"]
mod cached_peers;
#[path = "linked/cached_users.rs"]
mod cached_users;
#[path = "linked/call_broadcast.rs"]
mod call_broadcast;
#[path = "linked/call_context.rs"]
mod call_context;
#[path = "linked/channels.rs"]
mod channels;
mod common;
#[path = "linked/communities.rs"]
mod communities;
#[path = "linked/contact_requests.rs"]
mod contact_requests;
#[path = "linked/engine_peer_data.rs"]
mod engine_peer_data;
#[path = "linked/enqueue.rs"]
mod enqueue;
#[path = "linked/entities.rs"]
mod entities;
#[path = "linked/ephemeral.rs"]
mod ephemeral;
#[path = "linked/feed.rs"]
mod feed;
#[path = "linked/files.rs"]
mod files;
#[path = "linked/folders.rs"]
mod folders;
#[path = "linked/forums_rpc.rs"]
mod forums_rpc;
#[path = "linked/gift_mutations.rs"]
mod gift_mutations;
#[path = "linked/gifts.rs"]
mod gifts;
#[path = "linked/group_calls.rs"]
mod group_calls;
#[path = "linked/groups.rs"]
mod groups;
#[path = "linked/history_import.rs"]
mod history_import;
#[path = "linked/input_pages.rs"]
mod input_pages;
#[path = "linked/interactive_reads.rs"]
mod interactive_reads;
#[path = "linked/invitations.rs"]
mod invitations;
#[path = "linked/message_actions.rs"]
mod message_actions;
#[path = "linked/message_facade.rs"]
mod message_facade;
#[path = "linked/message_search.rs"]
mod message_search;
#[path = "linked/payments.rs"]
mod payments;
#[path = "linked/peer_facade.rs"]
mod peer_facade;
#[path = "linked/peer_membership.rs"]
mod peer_membership;
#[path = "linked/peer_photos.rs"]
mod peer_photos;
#[path = "linked/peer_reports.rs"]
mod peer_reports;
#[path = "linked/pending_content.rs"]
mod pending_content;
#[path = "linked/pending_manager.rs"]
mod pending_manager;
#[path = "linked/pins.rs"]
mod pins;
#[path = "linked/poll_requests.rs"]
mod poll_requests;
#[path = "linked/polls.rs"]
mod polls;
#[path = "linked/quick_replies.rs"]
mod quick_replies;
#[path = "linked/reactions_rpc.rs"]
mod reactions_rpc;
#[path = "linked/reply_threads.rs"]
mod reply_threads;
#[path = "linked/sparse_lists.rs"]
mod sparse_lists;
#[path = "linked/standalone.rs"]
mod standalone;
#[path = "linked/stars.rs"]
mod stars;
#[path = "linked/statistics_requests.rs"]
mod statistics_requests;
#[path = "linked/sticker_installs.rs"]
mod sticker_installs;
#[path = "linked/sticker_requests.rs"]
mod sticker_requests;
#[path = "linked/store_payments.rs"]
mod store_payments;
#[path = "linked/stories.rs"]
mod stories;
#[path = "linked/story_lists.rs"]
mod story_lists;
#[path = "linked/story_viewers.rs"]
mod story_viewers;
#[path = "linked/sync_hosts.rs"]
mod sync_hosts;
#[path = "linked/themes.rs"]
mod themes;
#[path = "linked/translations.rs"]
mod translations;
#[path = "linked/uploads.rs"]
mod uploads;
#[path = "linked/users.rs"]
mod users;
#[path = "linked/view_tracker.rs"]
mod view_tracker;
#[path = "linked/web_previews.rs"]
mod web_previews;
#[path = "linked/web_views.rs"]
mod web_views;

fn reference_platform() -> &'static str {
    if cfg!(target_os = "ios")
        || std::env::var_os("TELEGRAM_CORE_SIMULATOR").is_some_and(|id| !id.is_empty())
    {
        "ios"
    } else {
        "macos"
    }
}

fn require_linked_backend() {
    assert!(
        std::env::var_os("TELEGRAM_CORE_CANDIDATE").is_some()
            || std::env::var_os("TELEGRAM_CORE_LINKED_BUNDLE").is_some(),
        "Set TELEGRAM_CORE_LINKED_BUNDLE or TELEGRAM_CORE_CANDIDATE"
    );
}

use serde_json::Value;
use std::collections::HashSet;
use std::path::Path;

fn supported(suite: &str, input: &Value) -> bool {
    let operation = input["operation"].as_str();
    match suite {
        "auth" => matches!(operation, Some("code" | "simCheckRequired")),
        "reference" => matches!(input["op"].as_str(), None | Some("equality" | "postbox")),
        "json" => !matches!(operation, Some("apiIn" | "apiOut" | "protocolContainers")),
        "login-keys" => input["cipher"] != "sealFails",
        "proxy-settings" => operation != Some("update"),
        "session-review" => matches!(operation, Some("codec" | "compare" | "key")),
        "settings-defaults" => operation != Some("api"),
        "stars" => !matches!(input["op"].as_str(), Some("flatBuffers")),
        _ => true,
    }
}

fn replay(suite: &str, expected_count: usize) {
    require_linked_backend();
    let root =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("SwiftTests/TelegramCoreRustTests/Fixtures");
    let records = std::fs::read_to_string(root.join(suite).join("cases.jsonl")).unwrap();
    let rows: Vec<Value> = records
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .filter(|row: &Value| supported(suite, &row["input"]))
        .collect();
    assert_eq!(rows.len(), expected_count, "{suite}");
    let inputs: Vec<_> = rows.iter().map(|row| row["input"].clone()).collect();
    let observations = common::batch(suite, &inputs);
    let mut ids = HashSet::new();
    for (row, observation) in rows.into_iter().zip(observations) {
        let id = row["id"].as_str().unwrap();
        assert!(ids.insert(id.to_owned()), "duplicate {id}");
        assert_eq!(observation, *row.get("expected").unwrap(), "{id}");
    }
}

macro_rules! linked_suite {
    ($test:ident, $suite:literal, $count:literal) => {
        #[test]
        fn $test() {
            replay($suite, $count);
        }
    };
}

linked_suite!(account_session, "account-session", 12);
linked_suite!(admin_errors, "admin-errors", 19);
linked_suite!(admin_rights, "admin-rights", 40);
linked_suite!(contacts, "contacts", 8);
linked_suite!(contact_settings, "contact-settings", 29);
linked_suite!(app_log, "app-log", 21);
linked_suite!(auth, "auth", 18);
linked_suite!(batches, "batches", 12);
linked_suite!(billing, "billing", 14);
linked_suite!(cache_settings, "cache-settings", 16);
linked_suite!(calls, "calls", 8);
linked_suite!(
    chat_list_filter_include_peers,
    "chat-list-filter-include-peers",
    16
);
linked_suite!(chat_list_filter_sync, "chat-list-filter-sync", 31);
linked_suite!(composer, "composer", 12);
linked_suite!(drafts, "drafts", 48);
linked_suite!(feed, "feed", 27);
linked_suite!(fetch, "fetch", 15);
linked_suite!(giveaway, "giveaway", 25);
linked_suite!(global_privacy, "global-privacy", 23);
linked_suite!(gram_transfer, "gram-transfer", 61);
linked_suite!(image_representations, "image-representations", 15);
linked_suite!(invoice, "invoice", 18);
linked_suite!(json, "json", 42);
linked_suite!(localization, "localization", 19);
linked_suite!(login_keys, "login-keys", 27);
linked_suite!(message_rules, "message-rules", 31);
linked_suite!(namespaces, "namespaces", 14);
linked_suite!(network_rules, "network-rules", 6);
linked_suite!(network_telemetry, "network-telemetry", 9);
linked_suite!(notification_sounds, "notification-sounds", 98);
linked_suite!(peer_rules, "peer-rules", 26);
linked_suite!(pending_references, "pending-references", 9);
linked_suite!(policy, "policy", 15);
linked_suite!(proxy_settings, "proxy-settings", 25);
linked_suite!(reference, "reference", 20);
linked_suite!(removechat, "removechat", 15);
linked_suite!(replay_batching, "replay-batching", 16);
linked_suite!(reply_quote, "reply-quote", 19);
linked_suite!(reply_record, "reply-record", 7);
linked_suite!(replypeer, "replypeer", 11);
linked_suite!(saved_tags, "saved-tags", 12);
linked_suite!(secret_state, "secret-state", 21);
linked_suite!(sequence, "sequence", 42);
linked_suite!(session_review, "session-review", 8);
linked_suite!(settings_defaults, "settings-defaults", 12);
linked_suite!(sparse_calendar, "sparse-calendar", 28);
linked_suite!(sparse_list, "sparse-list", 61);
linked_suite!(speed_limit, "speed-limit", 6);
linked_suite!(stars, "stars", 40);
linked_suite!(statequeue, "statequeue", 34);
linked_suite!(statistics, "statistics", 14);
linked_suite!(stickers, "stickers", 7);
linked_suite!(strings, "strings", 13);
linked_suite!(suggested_post, "suggested-post", 8);
linked_suite!(thread, "thread", 75);
linked_suite!(throughput, "throughput", 10);
linked_suite!(utils_text, "utils-text", 15);
linked_suite!(video_metadata, "video-metadata", 9);
linked_suite!(widget_polling, "widget-polling", 13);

#[test]
fn replacing_across_a_collapsed_quote_keeps_the_original_utf16_caret() {
    require_linked_backend();
    let input = serde_json::json!({
        "blocks":[["body","A🪐"],["closed","hidden"]],
        "at":3,"length":2,"insert":["new"]
    });
    let result = common::invoke("composer", input);
    assert_eq!(
        result,
        serde_json::json!([
            "A🪐\n ",
            3,
            [["body", "=A🪐"], ["closed", true, [["body", "=hidden"]]]],
            "====--",
            true
        ])
    );
}
