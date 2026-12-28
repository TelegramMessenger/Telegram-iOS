use crate::common::batch;
use serde_json::{json, Value};

const PINNED: &str = "stories.getPinnedStories";
const ALBUM: &str = "stories.getAlbumStories";
const ARCHIVE: &str = "stories.getStoriesArchive";
const HEAD: u32 = 1_995_904_583;
const FOLDER: u32 = 3_082_626_179;
const STORED_ITEM: u32 = 2_679_609_736;
const ITEM: u32 = 2_797_211_233;
const VIEWS: u32 = 1_303_669_426;
const FORWARD: u32 = 1_982_761_755;
const UNSUPPORTED_MEDIA: u32 = 1_232_696_171;
const PLACEHOLDER: u32 = 760_939_481;
const PRIVACY: u32 = 361_551_060;
const CREATE: &str = "stories.createAlbum";
const UPDATE: &str = "stories.updateAlbum";

fn field(key: &str, kind: u8, payload: &[u8]) -> Vec<u8> {
    let mut bytes = vec![u8::try_from(key.len()).unwrap()];
    bytes.extend_from_slice(key.as_bytes());
    bytes.push(kind);
    bytes.extend_from_slice(payload);
    bytes
}

fn length(count: usize) -> [u8; 4] {
    u32::try_from(count).unwrap().to_le_bytes()
}

fn int(key: &str, number: i32) -> Vec<u8> {
    field(key, 0, &number.to_le_bytes())
}

fn wide(key: &str, number: i64) -> Vec<u8> {
    field(key, 1, &number.to_le_bytes())
}

fn flag(key: &str, set: bool) -> Vec<u8> {
    field(key, 2, &[u8::from(set)])
}

fn string(key: &str, text: &str) -> Vec<u8> {
    field(key, 4, &[&length(text.len()), text.as_bytes()].concat())
}

fn framed(hash: u32, fields: &[Vec<u8>]) -> Vec<u8> {
    let data = fields.concat();
    [&hash.to_le_bytes()[..], &length(data.len()), &data].concat()
}

fn object(key: &str, hash: u32, fields: &[Vec<u8>]) -> Vec<u8> {
    field(key, 5, &framed(hash, fields))
}

fn objects(key: &str, records: &[Vec<u8>]) -> Vec<u8> {
    if records.is_empty() {
        return field(key, 6, &length(0));
    }
    let mut payload = length(records.len()).to_vec();
    payload.extend(records.iter().flatten().copied());
    field(key, 8, &payload)
}

fn ints(key: &str, numbers: &[i32]) -> Vec<u8> {
    let mut payload = length(numbers.len()).to_vec();
    payload.extend(numbers.iter().flat_map(|number| number.to_le_bytes()));
    field(key, 6, &payload)
}

fn longs(key: &str, numbers: &[i64]) -> Vec<u8> {
    if numbers.is_empty() {
        return field(key, 6, &length(0));
    }
    let mut payload = length(numbers.len()).to_vec();
    payload.extend(numbers.iter().flat_map(|number| number.to_le_bytes()));
    field(key, 7, &payload)
}

#[derive(Clone, Default)]
struct Item {
    id: i32,
    pinned: bool,
    folders: Option<Vec<i64>>,
    seen: Option<i32>,
    seen_peers: Vec<i64>,
    forward: Option<i64>,
    author: Option<i64>,
    privacy: Option<(i32, Vec<i64>)>,
    bare: bool,
}

impl Item {
    fn new(id: i32) -> Self {
        Item {
            id,
            ..Item::default()
        }
    }

    fn pinned(id: i32) -> Self {
        Item {
            pinned: true,
            ..Item::new(id)
        }
    }

    fn seen(mut self, count: i32) -> Self {
        self.seen = Some(count);
        self
    }

    fn folders(mut self, ids: &[i64]) -> Self {
        self.folders = Some(ids.to_vec());
        self
    }

    fn spec(&self) -> Value {
        let mut row = json!({"id": self.id, "pinned": self.pinned, "seenPeers": self.seen_peers});
        if let Some(folders) = &self.folders {
            row["folders"] = json!(folders);
        }
        if let Some(seen) = self.seen {
            row["seen"] = json!(seen);
        }
        if let Some(forward) = self.forward {
            row["forward"] = json!(forward);
        }
        if let Some(author) = self.author {
            row["author"] = json!(author);
        }
        row
    }

    fn record(&self) -> Vec<u8> {
        let media = object("_", UNSUPPORTED_MEDIA, &[]);
        let mut fields = vec![
            int("id", self.id),
            int("timestamp", 100 + self.id),
            int("expirationTimestamp", 2_100_000_000),
        ];
        if !self.bare {
            fields.push(field(
                "media",
                10,
                &[&length(media.len())[..], &media].concat(),
            ));
        }
        fields.extend([
            field("alternativeMediaList", 6, &length(0)),
            field("mediaAreas", 6, &length(0)),
            string("text", "t"),
            field("entities", 6, &length(0)),
        ]);
        if let Some((base, peers)) = &self.privacy {
            fields.push(object(
                "privacy",
                PRIVACY,
                &[int("base", *base), longs("addPeers", peers)],
            ));
        }
        if let Some(seen) = self.seen {
            fields.push(object(
                "views",
                VIEWS,
                &[
                    int("seenCount", seen),
                    int("reactedCount", 0),
                    int("forwardCount", 0),
                    longs("seenPeerIds", &self.seen_peers),
                    field("reactions", 6, &length(0)),
                    flag("hasList", false),
                ],
            ));
        }
        fields.push(flag("isPinned", self.pinned));
        for key in [
            "isExpired",
            "isPublic",
            "isCloseFriends",
            "isContacts",
            "isSelectedContacts",
            "isForwardingDisabled",
            "isEdited",
            "isMy",
        ] {
            fields.push(flag(key, false));
        }
        if let Some(peer) = self.forward {
            fields.push(object(
                "forwardInfo",
                FORWARD,
                &[
                    int("discriminator", 0),
                    wide("authorPeerId", peer),
                    int("storyId", 1),
                    flag("isModified", false),
                ],
            ));
        }
        if let Some(author) = self.author {
            fields.push(wide("authorId", author));
        }
        if let Some(folders) = &self.folders {
            fields.push(longs("folderIds", folders));
        }
        framed(STORED_ITEM, &[int("d", 0), object("i", ITEM, &fields)])
    }
}

fn head(items: &[Item], pinned: &[i32], total: i32, folders: &[(i64, &str)]) -> Vec<u8> {
    let items: Vec<Vec<u8>> = items.iter().map(Item::record).collect();
    let folders: Vec<Vec<u8>> = folders
        .iter()
        .map(|(id, title)| framed(FOLDER, &[wide("id", *id), string("title", title)]))
        .collect();
    object(
        "_",
        HEAD,
        &[
            objects("items", &items),
            ints("pinnedIds", pinned),
            int("totalCount", total),
            objects("folders", &folders),
        ],
    )
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn input_user() -> Vec<u8> {
    [
        words(&[0xdde8_a54c]),
        7_i64.to_le_bytes().to_vec(),
        1007_i64.to_le_bytes().to_vec(),
    ]
    .concat()
}

fn main_key() -> Value {
    json!([0, null])
}

fn archive_key() -> Value {
    json!([1, null])
}

fn album_key(archived: u8, id: i64) -> Value {
    json!([archived, id])
}

fn put(key: &Value, bytes: &[u8]) -> Value {
    json!(["head", key, bytes])
}

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    batch("linked-story_folders", &[json!({"actions": actions})])
        .remove(0)
        .as_array()
        .unwrap()
        .clone()
}

#[test]
fn an_updated_story_moves_in_and_out_of_every_cached_page_it_touches() {
    let second = Item::new(2);
    let moved = Item::new(2).folders(&[4]).seen(8);
    let first = Item::pinned(1);
    let keys = [
        main_key(),
        archive_key(),
        album_key(0, 3),
        album_key(0, 4),
        album_key(0, 5),
        album_key(1, 3),
        album_key(0, 9),
    ];
    let start = [
        head(
            &[first.clone(), second.clone()],
            &[1, 2],
            5,
            &[(3, "c"), (5, "e")],
        ),
        head(std::slice::from_ref(&second), &[], 1, &[]),
        head(&[second.clone().folders(&[3, 4])], &[], 1, &[]),
        head(std::slice::from_ref(&second), &[], 1, &[]),
        head(std::slice::from_ref(&second), &[], 0, &[]),
        head(&[], &[2], 6, &[]),
        head(std::slice::from_ref(&second), &[], 1, &[]),
    ];
    let mut actions: Vec<Value> = keys
        .iter()
        .zip(&start)
        .map(|(key, bytes)| put(key, bytes))
        .collect();
    actions.extend([
        json!(["read", keys]),
        json!(["update", moved.spec()]),
        json!(["read", keys]),
        json!(["update", moved.spec()]),
        json!(["update", Item::new(7).spec()]),
        json!(["read", keys]),
    ]);
    let trace = run(actions);
    let updated = json!([
        head(std::slice::from_ref(&first), &[1], 4, &[(3, "c"), (5, "e")]),
        head(std::slice::from_ref(&moved), &[], 1, &[]),
        head(&[], &[], 0, &[]),
        head(std::slice::from_ref(&moved), &[], 1, &[]),
        head(&[], &[], 0, &[]),
        head(&[], &[], 6, &[]),
        start[6],
    ]);
    assert_eq!(trace[0], json!(start));
    assert_eq!(trace[1], updated);
    assert_eq!(trace[2], updated);
}

#[test]
fn removed_stories_leave_cached_pages_and_lower_their_totals() {
    let keys = [main_key(), archive_key(), album_key(0, 3)];
    let one = Item::new(1);
    let trace = run(vec![
        put(
            &keys[0],
            &head(
                &[one.clone(), Item::new(2), Item::new(7)],
                &[2, 1],
                2,
                &[(3, "c")],
            ),
        ),
        put(&keys[1], &head(std::slice::from_ref(&one), &[7], 3, &[])),
        put(&keys[2], &head(std::slice::from_ref(&one), &[], 1, &[])),
        json!(["remove", [2, 7]]),
        json!(["read", keys]),
        json!(["remove", []]),
        json!(["read", keys]),
        json!(["remove", [1]]),
        json!(["read", keys]),
    ]);
    let pruned = json!([
        head(std::slice::from_ref(&one), &[1], 0, &[(3, "c")]),
        head(std::slice::from_ref(&one), &[], 3, &[]),
        head(std::slice::from_ref(&one), &[], 1, &[]),
    ]);
    assert_eq!(trace[0], pruned);
    assert_eq!(trace[1], pruned);
    assert_eq!(
        trace[2],
        json!([
            head(&[], &[], 0, &[(3, "c")]),
            head(&[], &[], 2, &[]),
            head(&[], &[], 0, &[]),
        ])
    );
}

#[test]
fn new_view_counters_reach_the_list_the_stored_copies_and_cached_pages() {
    let keys = [main_key(), album_key(0, 4)];
    let listed = Item::new(1).seen(1).folders(&[4]);
    let cached = Item::new(3).seen(9);
    let trace = run(vec![
        json!(["list", [listed.spec(), {"id": 2, "placeholder": true}]]),
        json!(["store", Item::new(3).seen(2).spec()]),
        put(
            &keys[0],
            &head(&[listed.clone(), cached.clone()], &[], 2, &[]),
        ),
        put(&keys[1], &head(&[Item::new(1).seen(1)], &[], 1, &[])),
        json!(["views", [[1, 5], [3, 9]]]),
        json!(["stories", [1, 3]]),
        json!(["read", keys]),
        json!(["views", []]),
        json!(["read", keys]),
    ]);
    assert_eq!(
        trace[0],
        json!([[[1, 5], [2, "placeholder"]], [[1, 5], [3, 9]]])
    );
    let applied = json!([
        head(&[listed.clone().seen(5), cached], &[], 2, &[]),
        head(&[Item::new(1).seen(5)], &[], 1, &[]),
    ]);
    assert_eq!(trace[1], applied);
    assert_eq!(trace[2], applied);
}

#[test]
fn cached_story_lookups_search_profile_and_album_pages() {
    let keys = [main_key(), archive_key(), album_key(0, 3)];
    let trace = run(vec![
        put(
            &keys[0],
            &head(&[Item::new(1).seen(4)], &[], 1, &[(3, "c")]),
        ),
        put(&keys[2], &head(&[Item::new(2).seen(5)], &[], 1, &[])),
        json!(["cached", 2]),
        json!(["cached", 9]),
        json!(["snapshot", 1, keys]),
        json!(["snapshot", 9, keys]),
    ]);
    assert_eq!(
        trace,
        [
            json!([2, 5]),
            json!(null),
            json!([1, [[[1, 4]], null, null]]),
            json!([0, [null, null, null]]),
        ]
    );
}

#[test]
fn a_profile_page_follows_pin_and_item_updates_and_rewrites_its_cache() {
    let one = Item::pinned(1);
    let two = Item::pinned(2).folders(&[]);
    let four = Item {
        seen_peers: vec![8],
        forward: Some(8),
        author: Some(8),
        ..Item::pinned(4).seen(1)
    };
    let folders = [(3, "c")];
    let trace = run(vec![
        json!(["users", [7, 8]]),
        put(
            &main_key(),
            &head(&[one.clone(), two.clone()], &[2, 1, 9], 3, &folders),
        ),
        json!(["open", "m", false, null]),
        json!(["sent", PINNED, 1]),
        json!(["state", "m"]),
        json!(["inject", [{"op": "added", "item": Item::new(9).spec()}]]),
        json!(["sent", PINNED, 2]),
        json!(["state", "m"]),
        json!(["inject", [{"op": "added", "item": Item::new(1).spec()}]]),
        json!(["sent", PINNED, 3]),
        json!(["state", "m"]),
        json!(["inject", [{"op": "added", "item": four.spec()}]]),
        json!(["sent", PINNED, 4]),
        json!(["state", "m"]),
        json!(["read", [main_key()]]),
        json!(["inject", [{"op": "pins", "ids": [4, 2]}]]),
        json!(["sent", PINNED, 5]),
        json!(["state", "m"]),
        json!(["inject", [{"op": "membership", "album": 3, "added": [2], "removed": []}]]),
        json!(["sent", PINNED, 6]),
        json!(["state", "m"]),
        json!(["read", [main_key()]]),
        json!(["inject", [{"op": "added", "item": Item::new(7).spec()}]]),
        json!(["sent", PINNED, 7]),
        json!(["state", "m"]),
    ]);
    let request = [words(&[0x5821_a5dc]), input_user(), words(&[0, 100])].concat();
    let row = |id: i32| json!([id, null, null, null, null]);
    let untagged = json!([2, [], null, null, null]);
    let full = json!([4, null, [8], 8, 8]);
    let state = |items: Value, total: u32, pinned: Value| {
        json!({
            "items": items, "total": total, "pinned": pinned, "folders": [[3, "c"]],
            "cached": true, "hasCache": true
        })
    };
    assert_eq!(trace[0], json!([request]));
    let both = json!([untagged, row(1)]);
    assert_eq!(trace[1], state(both.clone(), 3, json!([2, 1, 9])));
    assert_eq!(trace[3], state(both, 3, json!([2, 1])));
    assert_eq!(trace[5], state(json!([untagged]), 2, json!([2])));
    assert_eq!(trace[7], state(json!([untagged, full]), 2, json!([2])));
    assert_eq!(
        trace[8],
        json!([head(&[two.clone(), four.clone()], &[2], 2, &folders)])
    );
    assert_eq!(trace[10], state(json!([full, untagged]), 2, json!([4, 2])));
    let member = json!([2, [3], null, null, null]);
    assert_eq!(trace[12], state(json!([full, member]), 2, json!([4, 2])));
    assert_eq!(
        trace[13],
        json!([head(
            &[four.clone(), two.folders(&[3])],
            &[4, 2],
            2,
            &folders
        )])
    );
    assert_eq!(trace[15], state(json!([full, member]), 2, json!([4, 2])));
    assert_eq!(trace[14].as_array().unwrap().len(), 7);
}

#[test]
fn an_album_page_reloads_when_its_membership_or_order_changes() {
    let five = Item::new(5).folders(&[3]);
    let six = Item::new(6).folders(&[3]);
    let album = album_key(0, 3);
    let trace = run(vec![
        json!(["users", [7]]),
        put(&main_key(), &head(&[], &[], 0, &[(3, "c")])),
        put(&album, &head(&[five.clone(), six.clone()], &[], 2, &[])),
        json!(["open", "f", false, 3]),
        json!(["sent", ALBUM, 1]),
        json!(["state", "f"]),
        json!(["inject", [{"op": "added", "item": Item::new(5).spec()}]]),
        json!(["sent", ALBUM, 2]),
        json!(["state", "f"]),
        json!(["read", [album]]),
        json!(["inject", [{"op": "added", "item": Item::new(5).folders(&[4]).spec()}]]),
        json!(["sent", ALBUM, 3]),
        json!(["state", "f"]),
        json!(["read", [album]]),
        json!(["inject", [{"op": "added", "item": Item::new(8).folders(&[3]).spec()}]]),
        json!(["sent", ALBUM, 4]),
        json!(["state", "f"]),
        json!(["inject", [{"op": "membership", "album": 3, "added": [], "removed": [6]}]]),
        json!(["sent", ALBUM, 5]),
        json!(["state", "f"]),
        json!(["read", [album]]),
        put(&album, &head(std::slice::from_ref(&six), &[], 1, &[])),
        json!(["inject", [{"op": "albumOrder", "album": 3}]]),
        json!(["sent", ALBUM, 6]),
        json!(["read", [album]]),
        json!(["close", "f"]),
        json!(["open", "empty", false, 3]),
        json!(["sent", ALBUM, 7]),
        json!(["state", "empty"]),
        json!(["open", "archive", true, null]),
        json!(["sent", ARCHIVE, 1]),
        json!(["state", "archive"]),
    ]);
    let request = [words(&[0xac80_6d61]), input_user(), words(&[3, 0, 100])].concat();
    let row = |id: i32, folders: Value| json!([id, folders, null, null, null]);
    let state = |items: Value, total: u32| {
        json!({
            "items": items, "total": total, "pinned": [], "folders": [[3, "c"]],
            "cached": true, "hasCache": true
        })
    };
    assert_eq!(trace[0], json!([request]));
    assert_eq!(
        trace[1],
        state(json!([row(5, json!([3])), row(6, json!([3]))]), 2)
    );
    let replaced = state(json!([row(5, json!(null)), row(6, json!([3]))]), 2);
    assert_eq!(trace[3], replaced);
    assert_eq!(
        trace[4],
        json!([head(&[Item::new(5), six.clone()], &[], 2, &[])])
    );
    assert_eq!(trace[6], state(json!([row(6, json!([3]))]), 1));
    assert_eq!(
        trace[7],
        json!([head(std::slice::from_ref(&six), &[], 1, &[])])
    );
    assert_eq!(trace[9], state(json!([row(6, json!([3]))]), 1));
    assert_eq!(trace[11], state(json!([]), 0));
    assert_eq!(trace[12], json!([null]));
    assert_eq!(trace[14], json!([null]));
    assert_eq!(trace[15].as_array().unwrap().len(), 7);
    let empty = |folders: Value, cached: bool| {
        json!({
            "items": [], "total": 0, "pinned": [], "folders": folders,
            "cached": cached, "hasCache": false
        })
    };
    assert_eq!(trace[16], empty(json!([[3, "c"]]), true));
    assert_eq!(trace[17].as_array().unwrap().len(), 1);
    assert_eq!(trace[18], empty(json!([]), true));
}

fn placeholder_record(id: i32) -> Vec<u8> {
    framed(
        STORED_ITEM,
        &[
            int("d", 1),
            object(
                "p",
                PLACEHOLDER,
                &[
                    int("id", id),
                    int("timestamp", 100 + id),
                    int("expirationTimestamp", 2_100_000_000),
                    flag("clf", false),
                    flag("liv", false),
                ],
            ),
        ],
    )
}

fn page_of(records: &[Vec<u8>], total: i32) -> Vec<u8> {
    object(
        "_",
        HEAD,
        &[
            objects("items", records),
            ints("pinnedIds", &[]),
            int("totalCount", total),
            objects("folders", &[]),
        ],
    )
}

fn tl_string(text: &str) -> Vec<u8> {
    let mut bytes = vec![u8::try_from(text.len()).unwrap()];
    bytes.extend_from_slice(text.as_bytes());
    while bytes.len() % 4 != 0 {
        bytes.push(0);
    }
    bytes
}

#[test]
fn folder_previews_show_only_a_complete_first_story_of_each_cached_album() {
    let rich = Item {
        seen: Some(2),
        seen_peers: vec![8, 99],
        forward: Some(8),
        author: Some(8),
        privacy: Some((2, vec![8])),
        ..Item::pinned(1).folders(&[3])
    };
    let strangers = Item {
        forward: Some(99),
        author: Some(99),
        ..Item::new(4)
    };
    let bare = Item {
        bare: true,
        ..Item::new(5)
    };
    let folders = [(3, "c"), (4, "d"), (5, "e"), (6, "f"), (7, "g")];
    let trace = run(vec![
        json!(["users", [7, 8]]),
        put(&main_key(), &head(&[], &[], 0, &folders)),
        put(&album_key(0, 3), &head(&[rich, Item::new(2)], &[], 9, &[])),
        put(
            &album_key(0, 4),
            &page_of(&[placeholder_record(3), Item::new(2).record()], 2),
        ),
        put(&album_key(0, 5), &head(&[bare], &[], 1, &[])),
        put(&album_key(0, 6), &head(&[strangers], &[], 1, &[])),
        json!(["previews", 7]),
        json!(["previews", 99]),
        json!(["folderState", 3]),
        json!(["folderState", 4]),
        json!(["folderState", 7]),
    ]);
    let preview = |id: i32, extra: Value| {
        let mut row = json!({
            "id": id, "unsupported": true, "seen": null, "privacy": null, "forward": null,
            "author": null, "folders": null, "pinned": false, "pending": false
        });
        for (key, value) in extra.as_object().unwrap() {
            row[key.as_str()] = value.clone();
        }
        row
    };
    let first = preview(
        1,
        json!({"seen": [2, [8]], "privacy": [2, [8]], "forward": 8, "author": 8,
            "folders": [3], "pinned": true}),
    );
    assert_eq!(
        trace[0],
        json!([
            [7, 1007],
            [
                [3, "c", first],
                [4, "d", null],
                [5, "e", null],
                [6, "f", preview(4, json!({}))],
                [7, "g", null]
            ]
        ])
    );
    assert_eq!(trace[1], json!([[99, 0], []]));
    assert_eq!(trace[2], json!([9, [1, 2]]));
    assert_eq!(trace[3], json!([2, [3, 2]]));
    assert_eq!(trace[4], json!(null));
}

#[test]
fn a_folder_created_outside_a_list_is_appended_to_the_cached_folders() {
    let album = [words(&[0x9325_705a, 0, 12]), tl_string("New")].concat();
    let trace = run(vec![
        json!(["users", [7]]),
        put(&main_key(), &head(&[Item::new(1)], &[1], 1, &[(3, "c")])),
        json!(["createFolder", 99, "New"]),
        json!(["enqueue", CREATE, ["ALBUMS_TOO_MUCH"]]),
        json!(["createFolder", 7, "New"]),
        json!(["enqueue", CREATE, [album]]),
        json!(["createFolder", 7, "New"]),
        json!(["folderState", 12]),
        json!(["read", [main_key()]]),
        json!(["sent", CREATE, 2]),
    ]);
    assert_eq!(trace[0], json!(null));
    assert_eq!(trace[1], json!(null));
    assert_eq!(trace[2], json!(12));
    assert_eq!(trace[3], json!([0, []]));
    assert_eq!(
        trace[4],
        json!([head(&[Item::new(1)], &[1], 1, &[(3, "c"), (12, "New")])])
    );
    let request = [
        words(&[0xa363_96e5]),
        input_user(),
        tl_string("New"),
        words(&[0x1cb5_c415, 0]),
    ]
    .concat();
    assert_eq!(trace[5], json!([request, request]));
}

#[test]
fn dropping_the_folder_list_during_a_rename_keeps_the_write_and_suppresses_its_callback() {
    let before = head(&[Item::new(1)], &[1], 1, &[(3, "Old"), (4, "Keep")]);
    let after = head(&[Item::new(1)], &[1], 1, &[(3, "Server title"), (4, "Keep")]);
    let packet = [
        words(&[0x5e52_59b6, 1]),
        input_user(),
        words(&[3]),
        tl_string("Requested title"),
    ]
    .concat();
    let reply = [words(&[0x9325_705a, 0, 3]), tl_string("Server title")].concat();
    for release in [false, true] {
        let trace = run(vec![
            json!(["users", [7]]),
            put(&main_key(), &before),
            json!(["renameWithGatedReply", 3, "Requested title", reply, release, main_key()]),
        ]);
        let callbacks = if release { json!([]) } else { json!([true]) };
        assert_eq!(
            trace,
            vec![json!({
                "ownerWhileGated": !release,
                "callbacksWhileGated": [],
                "callbacks": callbacks,
                "before": before,
                "after": after,
                "requests": [packet],
            })],
            "release = {release}"
        );
    }
}

#[test]
fn album_order_validates_locally_and_only_a_matching_reply_invalidates_the_album_cache() {
    let main = head(&[Item::new(1)], &[1], 1, &[(3, "Album"), (4, "Keep")]);
    let album = head(&[Item::new(1), Item::new(2)], &[], 2, &[]);
    let sibling = head(&[Item::new(3)], &[], 1, &[]);
    let keys = [main_key(), album_key(0, 3), album_key(0, 4)];
    let packet = [
        words(&[0x5e52_59b6, 8]),
        input_user(),
        words(&[3, 0x1cb5_c415, 2, 2, 1]),
    ]
    .concat();
    let reply = |id| [words(&[0x9325_705a, 0, id]), tl_string("Album")].concat();
    let mut actions = vec![
        json!(["users", [7]]),
        put(&keys[0], &main),
        put(&keys[1], &album),
        put(&keys[2], &sibling),
        json!(["open", "profile", false, null]),
        json!(["open", "invalid", false, 0]),
        json!(["open", "overflow", false, 2_147_483_648_i64]),
        json!(["open", "album", false, 3]),
        json!(["enqueue", UPDATE, [reply(4), reply(3)]]),
    ];
    let original_cache = json!([main, album, sibling]);
    let mut expected = Vec::new();
    for (context, ids, success) in [
        ("profile", &[2, 1][..], false),
        ("invalid", &[2, 1][..], false),
        ("overflow", &[2, 1][..], false),
        ("album", &[2, 0, 1][..], false),
        ("album", &[][..], true),
    ] {
        actions.extend([
            json!(["orderItems", context, ids]),
            json!(["read", keys]),
            json!(["payloads", UPDATE]),
        ]);
        expected.extend([json!(success), original_cache.clone(), json!([])]);
    }
    actions.extend([
        json!(["orderItems", "album", [2, 2, 1]]),
        json!(["read", keys]),
        json!(["payloads", UPDATE]),
        json!(["orderItems", "album", [2, 2, 1]]),
        json!(["read", keys]),
        json!(["payloads", UPDATE]),
    ]);
    expected.extend([
        json!(false),
        original_cache,
        json!([packet]),
        json!(true),
        json!([main, null, sibling]),
        json!([packet, packet]),
    ]);
    assert_eq!(run(actions), expected);
}
