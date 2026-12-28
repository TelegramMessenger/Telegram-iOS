#[path = "linked/accounts.rs"]
mod accounts;
#[path = "linked/acct_account.rs"]
mod acct_account;
#[path = "linked/acct_contacts.rs"]
mod acct_contacts;
#[path = "linked/acct_keys.rs"]
mod acct_keys;
#[path = "linked/acct_lean.rs"]
mod acct_lean;
#[path = "linked/acct_legacy.rs"]
mod acct_legacy;
#[path = "linked/acct_login.rs"]
mod acct_login;
#[path = "linked/acct_login_keys.rs"]
mod acct_login_keys;
#[path = "linked/acct_manager.rs"]
mod acct_manager;
#[path = "linked/acct_message_utils.rs"]
mod acct_message_utils;
#[path = "linked/acct_notify.rs"]
mod acct_notify;
#[path = "linked/acct_poll.rs"]
mod acct_poll;
#[path = "linked/acct_sessions.rs"]
mod acct_sessions;
#[path = "linked/acct_state.rs"]
mod acct_state;
#[path = "linked/acct_sync.rs"]
mod acct_sync;
#[path = "linked/acct_tasks.rs"]
mod acct_tasks;
#[path = "linked/acct_update_utils.rs"]
mod acct_update_utils;
#[path = "linked/address_names.rs"]
mod address_names;
#[path = "linked/admin_logs.rs"]
mod admin_logs;
#[path = "linked/attach_bots.rs"]
mod attach_bots;
#[path = "linked/auctions.rs"]
mod auctions;
#[path = "linked/auth_blocked.rs"]
mod auth_blocked;
#[path = "linked/auth_privacy.rs"]
mod auth_privacy;
#[path = "linked/auth_sessions.rs"]
mod auth_sessions;
#[path = "linked/authorization.rs"]
mod authorization;
#[path = "linked/boosts.rs"]
mod boosts;
#[path = "linked/botweb_opens.rs"]
mod botweb_opens;
#[path = "linked/botweb_threads.rs"]
mod botweb_threads;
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
#[path = "linked/calls_accepting.rs"]
mod calls_accepting;
#[path = "linked/calls_confirming.rs"]
mod calls_confirming;
#[path = "linked/calls_dialing.rs"]
mod calls_dialing;
#[path = "linked/calls_e2e.rs"]
mod calls_e2e;
#[path = "linked/calls_engine.rs"]
mod calls_engine;
#[path = "linked/calls_invites.rs"]
mod calls_invites;
#[path = "linked/calls_join.rs"]
mod calls_join;
#[path = "linked/calls_lifecycle.rs"]
mod calls_lifecycle;
#[path = "linked/calls_message_crypto.rs"]
mod calls_message_crypto;
#[path = "linked/calls_messages.rs"]
mod calls_messages;
#[path = "linked/calls_participants.rs"]
mod calls_participants;
#[path = "linked/calls_ringing.rs"]
mod calls_ringing;
#[path = "linked/calls_switching.rs"]
mod calls_switching;
#[path = "linked/calls_updates.rs"]
mod calls_updates;
#[path = "linked/channels.rs"]
mod channels;
#[path = "linked/codec_action_gifts.rs"]
mod codec_action_gifts;
#[path = "linked/codec_actions.rs"]
mod codec_actions;
#[path = "linked/codec_attributes.rs"]
mod codec_attributes;
#[path = "linked/codec_blocks.rs"]
mod codec_blocks;
#[path = "linked/codec_bots.rs"]
mod codec_bots;
#[path = "linked/codec_cached_values.rs"]
mod codec_cached_values;
#[path = "linked/codec_channels.rs"]
mod codec_channels;
#[path = "linked/codec_downloads.rs"]
mod codec_downloads;
#[path = "linked/codec_file_attributes.rs"]
mod codec_file_attributes;
#[path = "linked/codec_files.rs"]
mod codec_files;
#[path = "linked/codec_groups.rs"]
mod codec_groups;
#[path = "linked/codec_images.rs"]
mod codec_images;
#[path = "linked/codec_media_items.rs"]
mod codec_media_items;
#[path = "linked/codec_media_places.rs"]
mod codec_media_places;
#[path = "linked/codec_namespaces.rs"]
mod codec_namespaces;
#[path = "linked/codec_operations.rs"]
mod codec_operations;
#[path = "linked/codec_packs.rs"]
mod codec_packs;
#[path = "linked/codec_pages.rs"]
mod codec_pages;
#[path = "linked/codec_peers.rs"]
mod codec_peers;
#[path = "linked/codec_reaction_attributes.rs"]
mod codec_reaction_attributes;
#[path = "linked/codec_recent_items.rs"]
mod codec_recent_items;
#[path = "linked/codec_references.rs"]
mod codec_references;
#[path = "linked/codec_reply_markup.rs"]
mod codec_reply_markup;
#[path = "linked/codec_resources.rs"]
mod codec_resources;
#[path = "linked/codec_reviews.rs"]
mod codec_reviews;
#[path = "linked/codec_rich_text.rs"]
mod codec_rich_text;
#[path = "linked/codec_seed.rs"]
mod codec_seed;
#[path = "linked/codec_settings.rs"]
mod codec_settings;
#[path = "linked/codec_states.rs"]
mod codec_states;
#[path = "linked/codec_themes.rs"]
mod codec_themes;
#[path = "linked/codec_timers.rs"]
mod codec_timers;
#[path = "linked/codec_webpages.rs"]
mod codec_webpages;
mod common;
#[path = "linked/communities.rs"]
mod communities;
#[path = "linked/contact_requests.rs"]
mod contact_requests;
#[path = "linked/core_chan.rs"]
mod core_chan;
#[path = "linked/core_chan_batch.rs"]
mod core_chan_batch;
#[path = "linked/core_exec.rs"]
mod core_exec;
#[path = "linked/core_exec_counters.rs"]
mod core_exec_counters;
#[path = "linked/core_exec_history.rs"]
mod core_exec_history;
#[path = "linked/core_exec_lists.rs"]
mod core_exec_lists;
#[path = "linked/core_exec_outbox.rs"]
mod core_exec_outbox;
#[path = "linked/core_exec_reads.rs"]
mod core_exec_reads;
#[path = "linked/core_exec_refresh.rs"]
mod core_exec_refresh;
#[path = "linked/core_exec_refs.rs"]
mod core_exec_refs;
#[path = "linked/core_host_account.rs"]
mod core_host_account;
#[path = "linked/core_host_boundary.rs"]
mod core_host_boundary;
#[path = "linked/core_host_services.rs"]
mod core_host_services;
#[path = "linked/core_host_views.rs"]
mod core_host_views;
#[path = "linked/engine_account_data.rs"]
mod engine_account_data;
#[path = "linked/engine_account_phone.rs"]
mod engine_account_phone;
#[path = "linked/engine_admin_actions.rs"]
mod engine_admin_actions;
#[path = "linked/engine_admin_log.rs"]
mod engine_admin_log;
#[path = "linked/engine_bot_edits.rs"]
mod engine_bot_edits;
#[path = "linked/engine_bot_photos.rs"]
mod engine_bot_photos;
#[path = "linked/engine_channel_admin.rs"]
mod engine_channel_admin;
#[path = "linked/engine_channel_members.rs"]
mod engine_channel_members;
#[path = "linked/engine_channel_ownership.rs"]
mod engine_channel_ownership;
#[path = "linked/engine_contacts.rs"]
mod engine_contacts;
#[path = "linked/engine_data_config.rs"]
mod engine_data_config;
#[path = "linked/engine_data_lists.rs"]
mod engine_data_lists;
#[path = "linked/engine_data_messages.rs"]
mod engine_data_messages;
#[path = "linked/engine_data_views.rs"]
mod engine_data_views;
#[path = "linked/engine_group_lifecycle.rs"]
mod engine_group_lifecycle;
#[path = "linked/engine_group_settings.rs"]
mod engine_group_settings;
#[path = "linked/engine_invite_edges.rs"]
mod engine_invite_edges;
#[path = "linked/engine_join_links.rs"]
mod engine_join_links;
#[path = "linked/engine_notify_settings.rs"]
mod engine_notify_settings;
#[path = "linked/engine_peer_data.rs"]
mod engine_peer_data;
#[path = "linked/engine_peer_items.rs"]
mod engine_peer_items;
#[path = "linked/engine_peer_lookup.rs"]
mod engine_peer_lookup;
#[path = "linked/engine_peer_odds.rs"]
mod engine_peer_odds;
#[path = "linked/engine_peer_removal.rs"]
mod engine_peer_removal;
#[path = "linked/engine_peer_values.rs"]
mod engine_peer_values;
#[path = "linked/engine_small_flows.rs"]
mod engine_small_flows;
#[path = "linked/engine_small_replies.rs"]
mod engine_small_replies;
#[path = "linked/enginemore_import.rs"]
mod enginemore_import;
#[path = "linked/enginemore_residue.rs"]
mod enginemore_residue;
#[path = "linked/enginemore_storage.rs"]
mod enginemore_storage;
#[path = "linked/enqueue.rs"]
mod enqueue;
#[path = "linked/entities.rs"]
mod entities;
#[path = "linked/ephemeral.rs"]
mod ephemeral;
#[path = "linked/feed.rs"]
mod feed;
#[path = "linked/feed_added.rs"]
mod feed_added;
#[path = "linked/feed_events.rs"]
mod feed_events;
#[path = "linked/feed_more_foryou.rs"]
mod feed_more_foryou;
#[path = "linked/feed_settings.rs"]
mod feed_settings;
#[path = "linked/feed_sponsored.rs"]
mod feed_sponsored;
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
#[path = "linked/history_ads.rs"]
mod history_ads;
#[path = "linked/history_chat_list.rs"]
mod history_chat_list;
#[path = "linked/history_fill.rs"]
mod history_fill;
#[path = "linked/history_fill_pages.rs"]
mod history_fill_pages;
#[path = "linked/history_fill_refs.rs"]
mod history_fill_refs;
#[path = "linked/history_import.rs"]
mod history_import;
#[path = "linked/history_more_chat_list.rs"]
mod history_more_chat_list;
#[path = "linked/history_more_fill.rs"]
mod history_more_fill;
#[path = "linked/history_more_resolve.rs"]
mod history_more_resolve;
#[path = "linked/history_more_validation.rs"]
mod history_more_validation;
#[path = "linked/history_more_validation_core.rs"]
mod history_more_validation_core;
#[path = "linked/history_preload.rs"]
mod history_preload;
#[path = "linked/history_reset.rs"]
mod history_reset;
#[path = "linked/history_validation.rs"]
mod history_validation;
#[path = "linked/history_validation_answers.rs"]
mod history_validation_answers;
#[path = "linked/history_validation_core.rs"]
mod history_validation_core;
#[path = "linked/history_validation_views.rs"]
mod history_validation_views;
#[path = "linked/input_cache_eviction.rs"]
mod input_cache_eviction;
#[path = "linked/input_content.rs"]
mod input_content;
#[path = "linked/input_content_pages.rs"]
mod input_content_pages;
#[path = "linked/input_json.rs"]
mod input_json;
#[path = "linked/input_metrics.rs"]
mod input_metrics;
#[path = "linked/input_pages.rs"]
mod input_pages;
#[path = "linked/input_rich_quote.rs"]
mod input_rich_quote;
#[path = "linked/input_store.rs"]
mod input_store;
#[path = "linked/input_utils.rs"]
mod input_utils;
#[path = "linked/interactive_reads.rs"]
mod interactive_reads;
#[path = "linked/invitations.rs"]
mod invitations;
#[path = "linked/lasta_preupload.rs"]
mod lasta_preupload;
#[path = "linked/lastb_account.rs"]
mod lastb_account;
#[path = "linked/laste_crash.rs"]
mod laste_crash;
#[path = "linked/laste_sim.rs"]
mod laste_sim;
#[path = "linked/login_email.rs"]
mod login_email;
#[path = "linked/login_engine.rs"]
mod login_engine;
#[path = "linked/login_flows.rs"]
mod login_flows;
#[path = "linked/login_settings.rs"]
mod login_settings;
#[path = "linked/login_transfer.rs"]
mod login_transfer;
#[path = "linked/managed_activities.rs"]
mod managed_activities;
#[path = "linked/managed_cloud_removal.rs"]
mod managed_cloud_removal;
#[path = "linked/managed_consume_actions.rs"]
mod managed_consume_actions;
#[path = "linked/managed_expiry.rs"]
mod managed_expiry;
#[path = "linked/managed_holes.rs"]
mod managed_holes;
#[path = "linked/archive_recovery.rs"]
mod archive_recovery;
#[path = "linked/managed_installed_stickers.rs"]
mod managed_installed_stickers;
#[path = "linked/managed_notification_settings.rs"]
mod managed_notification_settings;
#[path = "linked/managed_peer_colors.rs"]
mod managed_peer_colors;
#[path = "linked/managed_pinned_chats.rs"]
mod managed_pinned_chats;
#[path = "linked/managed_promo.rs"]
mod managed_promo;
#[path = "linked/managed_read_states.rs"]
mod managed_read_states;
#[path = "linked/managed_recent_media.rs"]
mod managed_recent_media;
#[path = "linked/managed_refreshers.rs"]
mod managed_refreshers;
#[path = "linked/managed_saved_media.rs"]
mod managed_saved_media;
#[path = "linked/managed_server_config.rs"]
mod managed_server_config;
#[path = "linked/message_actions.rs"]
mod message_actions;
#[path = "linked/message_facade.rs"]
mod message_facade;
#[path = "linked/message_search.rs"]
mod message_search;
#[path = "linked/messages_ads.rs"]
mod messages_ads;
#[path = "linked/messages_bot_requests.rs"]
mod messages_bot_requests;
#[path = "linked/messages_chat_list.rs"]
mod messages_chat_list;
#[path = "linked/messages_community.rs"]
mod messages_community;
#[path = "linked/messages_delete.rs"]
mod messages_delete;
#[path = "linked/messages_factcheck.rs"]
mod messages_factcheck;
#[path = "linked/messages_live_locations.rs"]
mod messages_live_locations;
#[path = "linked/messages_message_requests.rs"]
mod messages_message_requests;
#[path = "linked/messages_outgoing.rs"]
mod messages_outgoing;
#[path = "linked/messages_read.rs"]
mod messages_read;
#[path = "linked/messages_read_stats.rs"]
mod messages_read_stats;
#[path = "linked/msg_actions.rs"]
mod msg_actions;
#[path = "linked/msg_apimisc.rs"]
mod msg_apimisc;
#[path = "linked/msg_apiutils.rs"]
mod msg_apiutils;
#[path = "linked/msg_apply.rs"]
mod msg_apply;
#[path = "linked/msg_areas.rs"]
mod msg_areas;
#[path = "linked/msg_inputs.rs"]
mod msg_inputs;
#[path = "linked/msg_leftovers.rs"]
mod msg_leftovers;
#[path = "linked/msg_media.rs"]
mod msg_media;
#[path = "linked/msg_merge.rs"]
mod msg_merge;
#[path = "linked/msg_outgoing.rs"]
mod msg_outgoing;
#[path = "linked/msg_pages.rs"]
mod msg_pages;
#[path = "linked/msg_peers.rs"]
mod msg_peers;
#[path = "linked/msg_rendered.rs"]
mod msg_rendered;
#[path = "linked/msg_resources.rs"]
mod msg_resources;
#[path = "linked/msg_results.rs"]
mod msg_results;
#[path = "linked/msg_rich.rs"]
mod msg_rich;
#[path = "linked/msg_service.rs"]
mod msg_service;
#[path = "linked/msg_store.rs"]
mod msg_store;
#[path = "linked/msg_tags.rs"]
mod msg_tags;
#[path = "linked/msg_texts.rs"]
mod msg_texts;
#[path = "linked/msg_utils.rs"]
mod msg_utils;
#[path = "linked/msgfacade_ai.rs"]
mod msgfacade_ai;
#[path = "linked/msgfacade_bots.rs"]
mod msgfacade_bots;
#[path = "linked/msgfacade_content.rs"]
mod msgfacade_content;
#[path = "linked/msgfacade_local.rs"]
mod msgfacade_local;
#[path = "linked/msgfacade_rpc.rs"]
mod msgfacade_rpc;
#[path = "linked/msgfacade_send.rs"]
mod msgfacade_send;
#[path = "linked/msgfacade_stories.rs"]
mod msgfacade_stories;
#[path = "linked/msgfacade_storyops.rs"]
mod msgfacade_storyops;
#[path = "linked/msgfacade_text.rs"]
mod msgfacade_text;
#[path = "linked/msglast_attach.rs"]
mod msglast_attach;
#[path = "linked/msglast_bots.rs"]
mod msglast_bots;
#[path = "linked/msglast_compose.rs"]
mod msglast_compose;
#[path = "linked/msglast_ephemeral.rs"]
mod msglast_ephemeral;
#[path = "linked/msglast_reports.rs"]
mod msglast_reports;
#[path = "linked/msglast_sparse.rs"]
mod msglast_sparse;
#[path = "linked/msglast_summary.rs"]
mod msglast_summary;
#[path = "linked/msglast_topics.rs"]
mod msglast_topics;
#[path = "linked/msglast_values.rs"]
mod msglast_values;
#[path = "linked/msgmore_debug_reset.rs"]
mod msgmore_debug_reset;
#[path = "linked/msgmore_media.rs"]
mod msgmore_media;
#[path = "linked/msgmore_quick_replies.rs"]
mod msgmore_quick_replies;
#[path = "linked/msgmore_scheduled.rs"]
mod msgmore_scheduled;
#[path = "linked/msgmore_search.rs"]
mod msgmore_search;
#[path = "linked/msgmore_search_pages.rs"]
mod msgmore_search_pages;
#[path = "linked/msgmore_transcription.rs"]
mod msgmore_transcription;
#[path = "linked/msgmore_translate.rs"]
mod msgmore_translate;
#[path = "linked/msgmore_web_view.rs"]
mod msgmore_web_view;
#[path = "linked/net_backup.rs"]
mod net_backup;
#[path = "linked/net_context.rs"]
mod net_context;
#[path = "linked/net_download.rs"]
mod net_download;
#[path = "linked/net_engine.rs"]
mod net_engine;
#[path = "linked/net_fetch.rs"]
mod net_fetch;
#[path = "linked/net_fetch_box.rs"]
mod net_fetch_box;
#[path = "linked/net_gate.rs"]
mod net_gate;
#[path = "linked/net_log.rs"]
mod net_log;
#[path = "linked/net_misc.rs"]
mod net_misc;
#[path = "linked/net_multipart.rs"]
mod net_multipart;
#[path = "linked/net_network.rs"]
mod net_network;
#[path = "linked/net_proxy.rs"]
mod net_proxy;
#[path = "linked/net_revalidate.rs"]
mod net_revalidate;
#[path = "linked/net_revalidate_media.rs"]
mod net_revalidate_media;
#[path = "linked/net_revalidate_peers.rs"]
mod net_revalidate_peers;
#[path = "linked/net_shaper.rs"]
mod net_shaper;
#[path = "linked/net_sim_bind.rs"]
mod net_sim_bind;
#[path = "linked/net_sim_diagnostics.rs"]
mod net_sim_diagnostics;
#[path = "linked/net_sim_flows.rs"]
mod net_sim_flows;
#[path = "linked/net_sim_reports.rs"]
mod net_sim_reports;
#[path = "linked/net_telemetry.rs"]
mod net_telemetry;
#[path = "linked/net_telemetry_store.rs"]
mod net_telemetry_store;
#[path = "linked/netmore_fetch.rs"]
mod netmore_fetch;
#[path = "linked/netmore_legacy.rs"]
mod netmore_legacy;
#[path = "linked/netmore_manager.rs"]
mod netmore_manager;
#[path = "linked/netmore_revalidate.rs"]
mod netmore_revalidate;
#[path = "linked/netmore_upload.rs"]
mod netmore_upload;
#[path = "linked/packs_cached.rs"]
mod packs_cached;
#[path = "linked/packs_effects.rs"]
mod packs_effects;
#[path = "linked/packs_engine.rs"]
mod packs_engine;
#[path = "linked/packs_management.rs"]
mod packs_management;
#[path = "linked/packs_reactions.rs"]
mod packs_reactions;
#[path = "linked/packs_recent.rs"]
mod packs_recent;
#[path = "linked/packs_remote.rs"]
mod packs_remote;
#[path = "linked/packs_themes.rs"]
mod packs_themes;
#[path = "linked/packs_transcription.rs"]
mod packs_transcription;
#[path = "linked/pay_auction_manager.rs"]
mod pay_auction_manager;
#[path = "linked/pay_codes.rs"]
mod pay_codes;
#[path = "linked/pay_craft.rs"]
mod pay_craft;
#[path = "linked/pay_gift_codecs.rs"]
mod pay_gift_codecs;
#[path = "linked/pay_gift_model.rs"]
mod pay_gift_model;
#[path = "linked/pay_gift_unique.rs"]
mod pay_gift_unique;
#[path = "linked/pay_onchain.rs"]
mod pay_onchain;
#[path = "linked/pay_password.rs"]
mod pay_password;
#[path = "linked/pay_profile.rs"]
mod pay_profile;
#[path = "linked/pay_profile_actions.rs"]
mod pay_profile_actions;
#[path = "linked/pay_profile_edges.rs"]
mod pay_profile_edges;
#[path = "linked/pay_profile_filtered.rs"]
mod pay_profile_filtered;
#[path = "linked/pay_profile_pins.rs"]
mod pay_profile_pins;
#[path = "linked/pay_profile_released.rs"]
mod pay_profile_released;
#[path = "linked/pay_resale.rs"]
mod pay_resale;
#[path = "linked/pay_resale_market.rs"]
mod pay_resale_market;
#[path = "linked/pay_resale_released.rs"]
mod pay_resale_released;
#[path = "linked/pay_withdraw.rs"]
mod pay_withdraw;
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
#[path = "linked/peers_engine_peer.rs"]
mod peers_engine_peer;
#[path = "linked/peers_facade_calls.rs"]
mod peers_facade_calls;
#[path = "linked/peers_facade_local.rs"]
mod peers_facade_local;
#[path = "linked/peers_filter_sync.rs"]
mod peers_filter_sync;
#[path = "linked/peers_folder_links.rs"]
mod peers_folder_links;
#[path = "linked/peers_notification_sounds.rs"]
mod peers_notification_sounds;
#[path = "linked/peers_recent.rs"]
mod peers_recent;
#[path = "linked/peers_saved_music.rs"]
mod peers_saved_music;
#[path = "linked/peers_share_widget.rs"]
mod peers_share_widget;
#[path = "linked/peersmore_cached.rs"]
mod peersmore_cached;
#[path = "linked/peersmore_filters.rs"]
mod peersmore_filters;
#[path = "linked/peersmore_photos.rs"]
mod peersmore_photos;
#[path = "linked/peersmore_share.rs"]
mod peersmore_share;
#[path = "linked/pending_content.rs"]
mod pending_content;
#[path = "linked/pending_manager.rs"]
mod pending_manager;
#[path = "linked/pending_send_content.rs"]
mod pending_send_content;
#[path = "linked/pending_send_edit.rs"]
mod pending_send_edit;
#[path = "linked/pending_send_files.rs"]
mod pending_send_files;
#[path = "linked/pending_send_manager.rs"]
mod pending_send_manager;
#[path = "linked/pending_send_manager_flow.rs"]
mod pending_send_manager_flow;
#[path = "linked/pending_send_manager_outcomes.rs"]
mod pending_send_manager_outcomes;
#[path = "linked/pending_send_manager_topic.rs"]
mod pending_send_manager_topic;
#[path = "linked/pending_send_peer_media.rs"]
mod pending_send_peer_media;
#[path = "linked/pending_send_standalone.rs"]
mod pending_send_standalone;
#[path = "linked/pending_send_updates.rs"]
mod pending_send_updates;
#[path = "linked/pending_send_upload.rs"]
mod pending_send_upload;
#[path = "linked/pendmore_apply.rs"]
mod pendmore_apply;
#[path = "linked/pendmore_events.rs"]
mod pendmore_events;
#[path = "linked/pendmore_media.rs"]
mod pendmore_media;
#[path = "linked/pendmore_secret.rs"]
mod pendmore_secret;
#[path = "linked/pins.rs"]
mod pins;
#[path = "linked/poll_requests.rs"]
mod poll_requests;
#[path = "linked/polls.rs"]
mod polls;
#[path = "linked/quick_replies.rs"]
mod quick_replies;
#[path = "linked/r1a_exec.rs"]
mod r1a_exec;
#[path = "linked/r1a_released.rs"]
mod r1a_released;
#[path = "linked/r1a_teardown.rs"]
mod r1a_teardown;
#[path = "linked/r1b_host2.rs"]
mod r1b_host2;
#[path = "linked/r2_history.rs"]
mod r2_history;
#[path = "linked/r2_operations.rs"]
mod r2_operations;
#[path = "linked/r2_release.rs"]
mod r2_release;
#[path = "linked/r2_replay.rs"]
mod r2_replay;
#[path = "linked/r5_review.rs"]
mod r5_review;
#[path = "linked/r5_secret_prime.rs"]
mod r5_secret_prime;
#[path = "linked/r7_calls.rs"]
mod r7_calls;
#[path = "linked/r7_folders.rs"]
mod r7_folders;
#[path = "linked/r7_peers.rs"]
mod r7_peers;
#[path = "linked/r7_viewing.rs"]
mod r7_viewing;
#[path = "linked/r8_account.rs"]
mod r8_account;
#[path = "linked/r8_release.rs"]
mod r8_release;
#[path = "linked/r8_values.rs"]
mod r8_values;
#[path = "linked/r9_leftovers.rs"]
mod r9_leftovers;
#[path = "linked/reactions_rpc.rs"]
mod reactions_rpc;
#[path = "linked/reply_threads.rs"]
mod reply_threads;
#[path = "linked/resources_agent.rs"]
mod resources_agent;
#[path = "linked/resources_cache_usage.rs"]
mod resources_cache_usage;
#[path = "linked/resources_engine.rs"]
mod resources_engine;
#[path = "linked/resources_localization.rs"]
mod resources_localization;
#[path = "linked/resources_themes.rs"]
mod resources_themes;
#[path = "linked/restmore_fills.rs"]
mod restmore_fills;
#[path = "linked/restmore_preupload.rs"]
mod restmore_preupload;
#[path = "linked/restmore_replay.rs"]
mod restmore_replay;
#[path = "linked/secret_in_chat.rs"]
mod secret_in_chat;
#[path = "linked/secret_in_crypto.rs"]
mod secret_in_crypto;
#[path = "linked/secret_in_layers.rs"]
mod secret_in_layers;
#[path = "linked/secret_in_media.rs"]
mod secret_in_media;
#[path = "linked/secret_in_rekey.rs"]
mod secret_in_rekey;
#[path = "linked/secret_in_service.rs"]
mod secret_in_service;
#[path = "linked/secret_out_actions.rs"]
mod secret_out_actions;
#[path = "linked/secret_out_codec.rs"]
mod secret_out_codec;
#[path = "linked/secret_out_documents.rs"]
mod secret_out_documents;
#[path = "linked/secret_out_handshake.rs"]
mod secret_out_handshake;
#[path = "linked/secret_out_lifecycle.rs"]
mod secret_out_lifecycle;
#[path = "linked/secret_out_messages.rs"]
mod secret_out_messages;
#[path = "linked/secret_out_standalone.rs"]
mod secret_out_standalone;
#[path = "linked/secret_out_updates.rs"]
mod secret_out_updates;
#[path = "linked/secureid_files.rs"]
mod secureid_files;
#[path = "linked/secureid_form.rs"]
mod secureid_form;
#[path = "linked/secureid_grant.rs"]
mod secureid_grant;
#[path = "linked/secureid_save.rs"]
mod secureid_save;
#[path = "linked/sendmore_enqueue.rs"]
mod sendmore_enqueue;
#[path = "linked/sendmore_ephemeral.rs"]
mod sendmore_ephemeral;
#[path = "linked/sendmore_forward.rs"]
mod sendmore_forward;
#[path = "linked/sendmore_reply.rs"]
mod sendmore_reply;
#[path = "linked/sendmore_resend.rs"]
mod sendmore_resend;
#[path = "linked/sendmore_secret.rs"]
mod sendmore_secret;
#[path = "linked/sendmore_single.rs"]
mod sendmore_single;
#[path = "linked/sendmore_standalone.rs"]
mod sendmore_standalone;
#[path = "linked/sendmore_webpage.rs"]
mod sendmore_webpage;
#[path = "linked/sparse_lists.rs"]
mod sparse_lists;
#[path = "linked/standalone.rs"]
mod standalone;
#[path = "linked/stars.rs"]
mod stars;
#[path = "linked/stars_contexts.rs"]
mod stars_contexts;
#[path = "linked/stars_facade.rs"]
mod stars_facade;
#[path = "linked/stars_message_stats.rs"]
mod stars_message_stats;
#[path = "linked/stars_payments.rs"]
mod stars_payments;
#[path = "linked/stars_revenue.rs"]
mod stars_revenue;
#[path = "linked/stars_subscriptions.rs"]
mod stars_subscriptions;
#[path = "linked/stars_values.rs"]
mod stars_values;
#[path = "linked/stars_withdraw.rs"]
mod stars_withdraw;
#[path = "linked/state_channel_reset.rs"]
mod state_channel_reset;
#[path = "linked/state_counter_screens.rs"]
mod state_counter_screens;
#[path = "linked/state_forum_topics.rs"]
mod state_forum_topics;
#[path = "linked/state_loaded_peers.rs"]
mod state_loaded_peers;
#[path = "linked/state_mac.rs"]
mod state_mac;
#[path = "linked/state_message_stats.rs"]
mod state_message_stats;
#[path = "linked/state_root_small.rs"]
mod state_root_small;
#[path = "linked/state_typing.rs"]
mod state_typing;
#[path = "linked/state_update_peers.rs"]
mod state_update_peers;
#[path = "linked/state_wallpapers.rs"]
mod state_wallpapers;
#[path = "linked/statemore_confirm.rs"]
mod statemore_confirm;
#[path = "linked/statemore_drafts.rs"]
mod statemore_drafts;
#[path = "linked/statemore_emoji.rs"]
mod statemore_emoji;
#[path = "linked/statemore_fetch.rs"]
mod statemore_fetch;
#[path = "linked/statemore_forum.rs"]
mod statemore_forum;
#[path = "linked/statemore_hub.rs"]
mod statemore_hub;
#[path = "linked/statemore_merge.rs"]
mod statemore_merge;
#[path = "linked/statemore_outbox.rs"]
mod statemore_outbox;
#[path = "linked/statemore_premium.rs"]
mod statemore_premium;
#[path = "linked/statemore_read_all.rs"]
mod statemore_read_all;
#[path = "linked/statemore_switches.rs"]
mod statemore_switches;
#[path = "linked/statemore_tags.rs"]
mod statemore_tags;
#[path = "linked/statemore_tally.rs"]
mod statemore_tally;
#[path = "linked/statemore_timeline.rs"]
mod statemore_timeline;
#[path = "linked/statemore_widget.rs"]
mod statemore_widget;
#[path = "linked/statistics_requests.rs"]
mod statistics_requests;
#[path = "linked/sticker_categories.rs"]
mod sticker_categories;
#[path = "linked/sticker_imports.rs"]
mod sticker_imports;
#[path = "linked/sticker_installs.rs"]
mod sticker_installs;
#[path = "linked/sticker_queries.rs"]
mod sticker_queries;
#[path = "linked/sticker_requests.rs"]
mod sticker_requests;
#[path = "linked/sticker_search.rs"]
mod sticker_search;
#[path = "linked/store_payments.rs"]
mod store_payments;
#[path = "linked/stories.rs"]
mod stories;
#[path = "linked/story_actions.rs"]
mod story_actions;
#[path = "linked/story_expiring.rs"]
mod story_expiring;
#[path = "linked/story_folders.rs"]
mod story_folders;
#[path = "linked/story_lists.rs"]
mod story_lists;
#[path = "linked/story_model.rs"]
mod story_model;
#[path = "linked/story_more_lists.rs"]
mod story_more_lists;
#[path = "linked/story_more_previews.rs"]
mod story_more_previews;
#[path = "linked/story_more_state.rs"]
mod story_more_state;
#[path = "linked/story_more_uploads.rs"]
mod story_more_uploads;
#[path = "linked/story_more_viewers.rs"]
mod story_more_viewers;
#[path = "linked/story_mutations.rs"]
mod story_mutations;
#[path = "linked/story_parsing.rs"]
mod story_parsing;
#[path = "linked/story_previews.rs"]
mod story_previews;
#[path = "linked/story_reactions.rs"]
mod story_reactions;
#[path = "linked/story_statistics.rs"]
mod story_statistics;
#[path = "linked/story_stats_edges.rs"]
mod story_stats_edges;
#[path = "linked/story_subscriptions.rs"]
mod story_subscriptions;
#[path = "linked/story_uploads.rs"]
mod story_uploads;
#[path = "linked/story_viewers.rs"]
mod story_viewers;
#[path = "linked/sync_hosts.rs"]
mod sync_hosts;
#[path = "linked/sync_replay_channels.rs"]
mod sync_replay_channels;
#[path = "linked/sync_replay_content.rs"]
mod sync_replay_content;
#[path = "linked/sync_replay_dialogs.rs"]
mod sync_replay_dialogs;
#[path = "linked/sync_replay_difference.rs"]
mod sync_replay_difference;
#[path = "linked/sync_replay_events.rs"]
mod sync_replay_events;
#[path = "linked/sync_replay_fills.rs"]
mod sync_replay_fills;
#[path = "linked/sync_replay_finalize.rs"]
mod sync_replay_finalize;
#[path = "linked/sync_replay_holes.rs"]
mod sync_replay_holes;
#[path = "linked/sync_replay_media.rs"]
mod sync_replay_media;
#[path = "linked/sync_replay_messages.rs"]
mod sync_replay_messages;
#[path = "linked/sync_replay_peers.rs"]
mod sync_replay_peers;
#[path = "linked/sync_replay_polling.rs"]
mod sync_replay_polling;
#[path = "linked/sync_replay_reads.rs"]
mod sync_replay_reads;
#[path = "linked/sync_replay_recovery.rs"]
mod sync_replay_recovery;
#[path = "linked/sync_replay_resets.rs"]
mod sync_replay_resets;
#[path = "linked/sync_replay_resolve.rs"]
mod sync_replay_resolve;
#[path = "linked/sync_replay_restarts.rs"]
mod sync_replay_restarts;
#[path = "linked/sync_replay_services.rs"]
mod sync_replay_services;
#[path = "linked/sync_replay_settings.rs"]
mod sync_replay_settings;
#[path = "linked/sync_replay_snapshot.rs"]
mod sync_replay_snapshot;
#[path = "linked/sync_replay_updates.rs"]
mod sync_replay_updates;
#[path = "linked/synch_app_log.rs"]
mod synch_app_log;
#[path = "linked/synch_drafts.rs"]
mod synch_drafts;
#[path = "linked/synch_emoji.rs"]
mod synch_emoji;
#[path = "linked/synch_outbox.rs"]
mod synch_outbox;
#[path = "linked/synch_read_all.rs"]
mod synch_read_all;
#[path = "linked/synch_stats.rs"]
mod synch_stats;
#[path = "linked/synch_stories.rs"]
mod synch_stories;
#[path = "linked/syncmore_coordinator.rs"]
mod syncmore_coordinator;
#[path = "linked/syncmore_recovery.rs"]
mod syncmore_recovery;
#[path = "linked/syncmore_snapshot.rs"]
mod syncmore_snapshot;
#[path = "linked/syncmore_threads.rs"]
mod syncmore_threads;
#[path = "linked/themes.rs"]
mod themes;
#[path = "linked/translations.rs"]
mod translations;
#[path = "linked/twostep_reset.rs"]
mod twostep_reset;
#[path = "linked/twostep_srp.rs"]
mod twostep_srp;
#[path = "linked/uploads.rs"]
mod uploads;
#[path = "linked/users.rs"]
mod users;
#[path = "linked/view_tracker.rs"]
mod view_tracker;
#[path = "linked/viewing_counters.rs"]
mod viewing_counters;
#[path = "linked/viewing_paid_messages.rs"]
mod viewing_paid_messages;
#[path = "linked/viewing_reactions.rs"]
mod viewing_reactions;
#[path = "linked/viewing_serialization.rs"]
mod viewing_serialization;
#[path = "linked/viewing_sync_switch.rs"]
mod viewing_sync_switch;
#[path = "linked/viewing_tracker_chats.rs"]
mod viewing_tracker_chats;
#[path = "linked/viewing_tracker_feed.rs"]
mod viewing_tracker_feed;
#[path = "linked/viewing_tracker_media.rs"]
mod viewing_tracker_media;
#[path = "linked/viewmore_calls.rs"]
mod viewmore_calls;
#[path = "linked/viewmore_polling.rs"]
mod viewmore_polling;
#[path = "linked/viewmore_refresh.rs"]
mod viewmore_refresh;
#[path = "linked/viewmore_released.rs"]
mod viewmore_released;
#[path = "linked/viewmore_threads.rs"]
mod viewmore_threads;
#[path = "linked/wallet_assets.rs"]
mod wallet_assets;
#[path = "linked/wallet_backup.rs"]
mod wallet_backup;
#[path = "linked/wallet_history.rs"]
mod wallet_history;
#[path = "linked/wallet_pending.rs"]
mod wallet_pending;
#[path = "linked/wallet_tonconnect.rs"]
mod wallet_tonconnect;
#[path = "linked/web_previews.rs"]
mod web_previews;
#[path = "linked/web_views.rs"]
mod web_views;
#[path = "linked/x1_data_traps.rs"]
mod x1_data_traps;
#[path = "linked/x2_codecs_traps.rs"]
mod x2_codecs_traps;
#[path = "linked/x2_stores_traps.rs"]
mod x2_stores_traps;
#[path = "linked/x3_holes_traps.rs"]
mod x3_holes_traps;
#[path = "linked/x3_secret_traps.rs"]
mod x3_secret_traps;
#[path = "linked/x3_state_traps.rs"]
mod x3_state_traps;
#[path = "linked/x4_state_traps.rs"]
mod x4_state_traps;
#[path = "linked/x5_exec_traps.rs"]
mod x5_exec_traps;
#[path = "linked/x5_pure_traps.rs"]
mod x5_pure_traps;
#[path = "linked/x5_sync_traps.rs"]
mod x5_sync_traps;
#[path = "linked/x6_account_traps.rs"]
mod x6_account_traps;
#[path = "linked/x6_flows.rs"]
mod x6_flows;
#[path = "linked/x6_login_traps.rs"]
mod x6_login_traps;
#[path = "linked/x6_values_traps.rs"]
mod x6_values_traps;
#[path = "linked/z1_exec_chan_acct.rs"]
mod z1_exec_chan_acct;
#[path = "linked/z1_exec_history.rs"]
mod z1_exec_history;
#[path = "linked/z1_exec_lists.rs"]
mod z1_exec_lists;
#[path = "linked/z1_exec_misc.rs"]
mod z1_exec_misc;
#[path = "linked/z1_exec_refs.rs"]
mod z1_exec_refs;
#[path = "linked/z1_host_gaps.rs"]
mod z1_host_gaps;
#[path = "linked/z2_interp_channels.rs"]
mod z2_interp_channels;
#[path = "linked/z2_interp_peers.rs"]
mod z2_interp_peers;
#[path = "linked/z2_replay_messages.rs"]
mod z2_replay_messages;
#[path = "linked/z2_replay_state.rs"]
mod z2_replay_state;
#[path = "linked/z2_resolve.rs"]
mod z2_resolve;
#[path = "linked/z3a_boost_tasks.rs"]
mod z3a_boost_tasks;
#[path = "linked/z3a_calls_contacts.rs"]
mod z3a_calls_contacts;
#[path = "linked/z3a_holes.rs"]
mod z3a_holes;
#[path = "linked/z3a_managed_ops.rs"]
mod z3a_managed_ops;
#[path = "linked/z3a_pending.rs"]
mod z3a_pending;
#[path = "linked/z3a_read_state.rs"]
mod z3a_read_state;
#[path = "linked/z3a_secret_ops.rs"]
mod z3a_secret_ops;
#[path = "linked/z3a_state_mgr.rs"]
mod z3a_state_mgr;
#[path = "linked/z3a_validation.rs"]
mod z3a_validation;
#[path = "linked/z3b_history.rs"]
mod z3b_history;
#[path = "linked/z3b_managers.rs"]
mod z3b_managers;
#[path = "linked/z3b_ops.rs"]
mod z3b_ops;
#[path = "linked/z3b_state.rs"]
mod z3b_state;
#[path = "linked/z3c_released.rs"]
mod z3c_released;
#[path = "linked/z3e_calls.rs"]
mod z3e_calls;
#[path = "linked/z3e_conference.rs"]
mod z3e_conference;
#[path = "linked/z3e_contacts.rs"]
mod z3e_contacts;
#[path = "linked/z3e_contacts_wait.rs"]
mod z3e_contacts_wait;
#[path = "linked/z3e_stories_wait.rs"]
mod z3e_stories_wait;
#[path = "linked/z3e_telemetry_wait.rs"]
mod z3e_telemetry_wait;
#[path = "linked/z3e_transcription_wait.rs"]
mod z3e_transcription_wait;
#[path = "linked/z4_engine_misc.rs"]
mod z4_engine_misc;
#[path = "linked/z4_ephemeral_consume.rs"]
mod z4_ephemeral_consume;
#[path = "linked/z4_live_counters.rs"]
mod z4_live_counters;
#[path = "linked/z4_msg_edges.rs"]
mod z4_msg_edges;
#[path = "linked/z4_read_pin_load.rs"]
mod z4_read_pin_load;
#[path = "linked/z4_sparse.rs"]
mod z4_sparse;
#[path = "linked/z4_stories_threads.rs"]
mod z4_stories_threads;
#[path = "linked/z4b_edges.rs"]
mod z4b_edges;
#[path = "linked/z4b_release.rs"]
mod z4b_release;
#[path = "linked/z5_enqueue_edit.rs"]
mod z5_enqueue_edit;
#[path = "linked/z5_standalone.rs"]
mod z5_standalone;
#[path = "linked/z5_uploaded_content.rs"]
mod z5_uploaded_content;
#[path = "linked/z5m_backup.rs"]
mod z5m_backup;
#[path = "linked/z5m_fetch.rs"]
mod z5m_fetch;
#[path = "linked/z5m_manager.rs"]
mod z5m_manager;
#[path = "linked/z5m_shaped.rs"]
mod z5m_shaped;
#[path = "linked/z5m_upload.rs"]
mod z5m_upload;
#[path = "linked/z5n_fetch.rs"]
mod z5n_fetch;
#[path = "linked/z5n_misc.rs"]
mod z5n_misc;
#[path = "linked/z5n_revalidate.rs"]
mod z5n_revalidate;
#[path = "linked/z5n_simbind.rs"]
mod z5n_simbind;
#[path = "linked/z5s_sim_debug.rs"]
mod z5s_sim_debug;
#[path = "linked/z5s_sim_released.rs"]
mod z5s_sim_released;
#[path = "linked/z5t_clocks.rs"]
mod z5t_clocks;
#[path = "linked/z5t_eviction.rs"]
mod z5t_eviction;
#[path = "linked/z5t_values.rs"]
mod z5t_values;
#[path = "linked/z6_codecs.rs"]
mod z6_codecs;
#[path = "linked/z6_postbox_codecs.rs"]
mod z6_postbox_codecs;
#[path = "linked/z7_bot_info.rs"]
mod z7_bot_info;
#[path = "linked/z7_calls.rs"]
mod z7_calls;
#[path = "linked/z7_filters.rs"]
mod z7_filters;
#[path = "linked/z7_peers_a.rs"]
mod z7_peers_a;
#[path = "linked/z7_peers_b.rs"]
mod z7_peers_b;
#[path = "linked/z7d_messages_data.rs"]
mod z7d_messages_data;
#[path = "linked/z8_account_notices.rs"]
mod z8_account_notices;
#[path = "linked/z8_account_runtime.rs"]
mod z8_account_runtime;
#[path = "linked/z8_acct_data_contacts.rs"]
mod z8_acct_data_contacts;
#[path = "linked/z8_cloud_tokens.rs"]
mod z8_cloud_tokens;
#[path = "linked/z8_device_preview.rs"]
mod z8_device_preview;
#[path = "linked/z8_media_key.rs"]
mod z8_media_key;
#[path = "linked/z8_stickers.rs"]
mod z8_stickers;
#[path = "linked/z8_web_forum.rs"]
mod z8_web_forum;
#[path = "linked/z8b_resources_mac.rs"]
mod z8b_resources_mac;
#[path = "linked/z8b_secureid_import.rs"]
mod z8b_secureid_import;
#[path = "linked/z8b_wallet_payments.rs"]
mod z8b_wallet_payments;
#[path = "linked/z8c_sticker_attached.rs"]
mod z8c_sticker_attached;
#[path = "linked/z8d_secret_keys.rs"]
mod z8d_secret_keys;
#[path = "linked/z8d_secureid_text.rs"]
mod z8d_secureid_text;
#[path = "linked/z9_transcription.rs"]
mod z9_transcription;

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

fn trap_item(input: &Value) -> String {
    let item = input["item"].as_str().unwrap();
    if input["single"] == true {
        format!("{item}.oneMachine")
    } else if item == "rekey" && input.get("session").is_some() {
        format!(
            "{item}.{}.{}.{}",
            input["session"].as_str().unwrap(),
            input["action"].as_str().unwrap(),
            input["id"]
        )
    } else {
        item.to_owned()
    }
}

fn expected_trap(suite: &str, case: &str, swift: Value) -> Value {
    if std::env::var_os("TELEGRAM_CORE_CANDIDATE").is_some() {
        serde_json::json!({"failure": format!("{suite}.{case}")})
    } else {
        swift
    }
}
