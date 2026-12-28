use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}

fn api_user(id: i64) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text("U"),
    ])
}

fn api_channel(id: i64) -> Bytes {
    join(&[
        words(&[0x7ad15240, (1 << 8) | (1 << 13), 0]),
        long(id),
        long(id + 2000),
        text("Ch"),
        words(&[0x37c1011c, 100]),
    ])
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z7_peers_a", &[input])
        .pop()
        .unwrap()
}

#[test]
fn add_peer_member_covers_missing_group_participants_creator_admin_and_invalid_peers() {
    let msg = join(&[
        words(&[0xf901a47e, 0, 0, 50, 0x36c6019a]),
        long(20),
        words(&[100]),
        text("joined"),
    ]);
    let upd_msg = join(&[words(&[0x1f2b0afd]), msg, words(&[1, 1])]);
    let updates_with_msg = join(&[
        words(&[0x74ae4240]),
        vector(&[upd_msg]),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]);
    let invited = join(&[words(&[0x7f5defa6]), updates_with_msg, vector(&[])]);
    let admin_rights = words(&[0x5fb224d5, 0]);
    let creator_part = join(&[
        words(&[0xdfb80317, 0x2fe601d3, 0]),
        long(5),
        admin_rights.clone(),
        vector(&[]),
        vector(&[]),
    ]);
    let admin_part = join(&[
        words(&[0xdfb80317, 0x34c3bb53, 0]),
        long(7),
        long(6),
        words(&[100]),
        admin_rights,
        vector(&[]),
        vector(&[]),
    ]);
    let actual = run(json!({
        "kind": "add_peer_member",
        "invitedUsers": invited,
        "creatorParticipant": creator_part,
        "adminParticipant": admin_part
    }));
    assert_eq!(
        actual,
        json!({
            "grpForbidden": true,
            "chCreator": [true, [5]],
            "chAdminPeers": [6, 7],
            "nonChannelErr": "generic",
            "missingErr": "generic",
            "memberCount": 6
        })
    );
}

#[test]
fn address_names_reorders_channel_usernames() {
    let actual = run(json!({
        "kind": "address_names",
        "boolTrue": words(&[0x997275b5])
    }));
    assert_eq!(
        actual,
        json!({
            "reorderOk": true,
            "savedUsernames": ["beta", "alpha"]
        })
    );
}

#[test]
fn join_call_link_and_invitation_extract_top_participants() {
    let gcall = join(&[
        words(&[0xefb2b617, 0]),
        long(900),
        long(901),
        words(&[2, 0, 1]),
    ]);
    let part5 = join(&[
        words(&[0x2a3dc7ac, 0, 0x59511722]),
        long(5),
        words(&[100, 11]),
    ]);
    let part_self = join(&[
        words(&[0x2a3dc7ac, 0, 0x59511722]),
        long(1000),
        words(&[101, 12]),
    ]);
    let call_reply = join(&[
        words(&[0x9e727aad]),
        gcall,
        vector(&[part5, part_self]),
        text(""),
        vector(&[]),
        vector(&[api_user(5), api_user(1000)]),
    ]);
    let actual = run(json!({
        "kind": "invitations_and_join",
        "callReply": call_reply
    }));
    assert_eq!(
        actual,
        json!({
            "callBySlug": [5, 1000],
            "callByMsg": [5]
        })
    );
}

#[test]
fn admin_logs_thread_and_wallpapers_and_peer_photos_merges_and_skips_mismatched_photo() {
    let reply_header = words(&[0xddb5ab75, (1 << 3) | (1 << 4) | (1 << 1), 12, 12]);
    let msg_in_topic = join(&[
        words(&[0xf901a47e, 1 << 3, 0, 101, 0xa2a5371e]),
        long(60),
        reply_header,
        words(&[200]),
        text("hello"),
    ]);
    let ev1 = join(&[
        words(&[0x1fad68cd]),
        long(1),
        words(&[200]),
        long(5),
        words(&[0x42e047bb]),
        msg_in_topic,
    ]);
    let wp_nofile_empty_settings = join(&[
        words(&[0xe0804116]),
        long(1),
        words(&[1 << 2, 0x372efcd0, 0]),
    ]);
    let wp_nofile_nil_settings = join(&[words(&[0xe0804116]), long(2), words(&[0])]);
    let ev2 = join(&[
        words(&[0x1fad68cd]),
        long(2),
        words(&[201]),
        long(5),
        words(&[0x31bb5d52]),
        wp_nofile_empty_settings,
        wp_nofile_nil_settings,
    ]);
    let wp_file = join(&[
        words(&[0xa437c3ed]),
        long(3),
        words(&[0]),
        long(4),
        text("wp3"),
        words(&[0x36f8c871]),
        long(5),
    ]);
    let ev3 = join(&[
        words(&[0x1fad68cd]),
        long(3),
        words(&[202]),
        long(5),
        words(&[0x31bb5d52]),
        wp_file.clone(),
        wp_file,
    ]);
    let admin_log_reply = join(&[
        words(&[0xed8af74d]),
        vector(&[ev1, ev2, ev3]),
        vector(&[]),
        vector(&[api_user(5)]),
    ]);
    let search_photos_reply = join(&[
        words(&[0x1d73e7ea]),
        vector(&[]),
        vector(&[]),
        vector(&[api_channel(60)]),
        vector(&[api_user(5)]),
    ]);
    let photo_size_a = join(&[words(&[0x75c78e60]), text("a"), words(&[160, 160, 4])]);
    let api_photo = join(&[
        words(&[0xfb197a65, 0]),
        long(500),
        long(501),
        text(""),
        words(&[300]),
        vector(&[photo_size_a]),
        words(&[2]),
    ]);
    let existing_photo_reply = join(&[words(&[0x20212ca8]), api_photo, vector(&[])]);
    let actual = run(json!({
        "kind": "admin_logs_and_photos",
        "adminLogReply": admin_log_reply,
        "searchPhotosReply": search_photos_reply,
        "existingPhotoReply": existing_photo_reply
    }));
    assert_eq!(
        actual,
        json!({
            "events": [
                ["delete", 12, "Topic12"],
                ["wallpaper", false, false],
                ["wallpaper", true, true]
            ],
            "photoCount": 0,
            "updatedImgId": 500
        })
    );
}
