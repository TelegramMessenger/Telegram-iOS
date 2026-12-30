use std::rc::Rc;

use postbox_core::ids::PeerId;
use postbox_core::key::Key;
use postbox_core::postbox::{Error, Transaction};
use postbox_core::stories::{
    PeerStoryState, StoryGroup, StoryId, StoryItem, StoryStateKey, StoryStateSource, StoryStats, StoryTableIds,
    StoryTables,
};
use postbox_core::value_box::{Options, TableSpec, ValueBox};
use postbox_core::view::{CombinedPart, CombinedView, ViewKey};
use serde_json::{json, Value};

use crate::{bytes, hex, int, list, long, text, Probe};

const ITEMS: i32 = 69;
pub const GROUPS: i32 = 78;
pub const PEER_STATES: i32 = 79;
pub const TOP_ITEMS: i32 = 80;

fn peer(raw: &Value) -> PeerId {
    PeerId::from_i64(long(raw))
}

fn group(raw: &Value) -> StoryGroup {
    StoryGroup::from_i32(int(raw)).expect("story group")
}

fn story_id(peer_raw: &Value, id: &Value) -> StoryId {
    StoryId { peer: peer(peer_raw), id: int(id) }
}

fn entry(raw: &Value) -> Option<Vec<u8>> {
    raw.as_str().map(|_| bytes(raw))
}

fn payload(value: Option<&[u8]>) -> Value {
    json!(value.map(hex))
}

fn ids(ids: &[StoryId]) -> Value {
    ids.iter().map(|id| json!([id.peer.to_i64(), id.id])).collect()
}

fn item(raw: &Value) -> StoryItem {
    StoryItem {
        id: int(&raw[0]),
        value: bytes(&raw[1]),
        expiration: raw[2].as_i64().map(|_| int(&raw[2])),
        is_close_friends: raw[3].as_bool().expect("flag"),
        is_live_stream: raw[4].as_bool().expect("flag"),
    }
}

fn items(items: &[StoryItem]) -> Value {
    let row = |item: &StoryItem| {
        json!([item.id, hex(&item.value), item.expiration, item.is_close_friends, item.is_live_stream])
    };
    items.iter().map(row).collect()
}

pub fn stats_row(stats: StoryStats) -> Value {
    json!([stats.total, stats.unseen, stats.has_unseen_close_friends, stats.has_live_items])
}

fn earliest_row(earliest: Option<(StoryId, i32)>) -> Value {
    json!(earliest.map(|(id, expiration)| json!([id.peer.to_i64(), id.id, expiration])))
}

fn view_key(raw: &Value) -> ViewKey {
    let general = |key| ViewKey::StoryState(StoryStateSource::General(key));
    match text(&raw[0]) {
        "group" => ViewKey::StoryGroup(group(&raw[1])),
        "groupState" => general(StoryStateKey::Group(group(&raw[1]))),
        "local" => general(StoryStateKey::Local),
        "peer" => ViewKey::StoryState(StoryStateSource::Peer(peer(&raw[1]))),
        "items" => ViewKey::StoryItems(peer(&raw[1])),
        "story" => ViewKey::Story(story_id(&raw[1], &raw[2])),
        "stats" => ViewKey::StoryStats(list(&raw[1]).iter().map(peer).collect()),
        "expiration" => ViewKey::StoryExpiration,
        name => panic!("unknown story view {name}"),
    }
}

fn part_result(part: &CombinedPart) -> Value {
    match part {
        CombinedPart::StoryGroup(view) => view.peers().iter().map(|peer| json!(peer.to_i64())).collect(),
        CombinedPart::StoryState(view) => payload(view.value()),
        CombinedPart::StoryItems(view) => items(view.items()),
        CombinedPart::Story(view) => payload(view.value()),
        CombinedPart::StoryStats(view) => {
            let mut rows: Vec<_> = view.stats().iter().map(|(peer, stats)| (peer.to_i64(), *stats)).collect();
            rows.sort_by_key(|row| row.0);
            rows.into_iter().map(|(peer, stats)| json!([peer, stats_row(stats)])).collect()
        }
        CombinedPart::StoryExpiration(view) => earliest_row(view.earliest()),
        _ => panic!("unknown story view"),
    }
}

fn snapshot(view: &CombinedView) -> Value {
    view.parts().iter().map(part_result).collect()
}

pub fn in_own_tables<T>(directory: &str, work: impl FnOnce(&ValueBox, &StoryTables) -> T) -> T {
    let options = Options {
        is_temporary: true,
        is_read_only: false,
        use_caches: false,
        remove_on_error: false,
        encryption: None,
    };
    let path = format!("{directory}/story-rows");
    let value_box = Rc::new(ValueBox::open(&path, options).unwrap_or_else(|_| panic!("the row store opens")));
    let table_ids = StoryTableIds {
        states: 65,
        items: ITEMS,
        stories: 70,
        groups: GROUPS,
        peer_states: PEER_STATES,
        top_items: TOP_ITEMS,
    };
    let tables = StoryTables::new(value_box.clone(), table_ids);
    value_box.begin().expect("begin");
    let result = work(&value_box, &tables);
    value_box.commit().expect("commit");
    value_box.close();
    let _ = std::fs::remove_dir_all(path);
    result
}

fn legacy(directory: &str, op: &[Value]) -> Vec<Value> {
    in_own_tables(directory, |value_box, tables| {
        for row in &op[5..] {
            let key = Key::from_i64(long(&row[0])).with_i32(int(&row[1]));
            value_box.set(TableSpec::binary(ITEMS), &key, &bytes(&row[2]));
        }
        let owner = peer(&op[2]);
        vec![
            items(&tables.items(owner)),
            stats_row(tables.item_stats(owner, int(&op[3]))),
            ids(&tables.expired(int(&op[4]))),
            earliest_row(tables.earliest_expiration()),
        ]
    })
}

impl Probe {
    fn stop_stories(&mut self) {
        if let Some(id) = self.stories.id.take() {
            self.postbox.unwatch(id);
        }
    }

    pub fn stories(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let samples = self.stories.samples.clone();
        let keys = || op[2..].iter().map(view_key).collect::<Vec<_>>();
        match text(&op[1]) {
            "tx" => {
                let reads = self.postbox.transaction(|transaction| {
                    let mut reads = Vec::new();
                    op[2..].iter().for_each(|action| perform(action, transaction, &mut reads));
                    reads
                })?;
                return Ok(vec![Value::Array(reads), Value::Array(samples.take())]);
            }
            "watch" => {
                self.stop_stories();
                samples.take();
                let id = self
                    .postbox
                    .watch(|tables| CombinedView::new(tables, &keys()), move |view| samples.push(snapshot(view)))?;
                self.stories.id = Some(id);
            }
            "snapshot" => {
                let view = self.postbox.read(|tables| snapshot(&CombinedView::new(tables, &keys())))?;
                return Ok(list(&view).to_vec());
            }
            "unwatch" => self.stop_stories(),
            "legacy" => return Ok(legacy(&self.directory, op)),
            name => panic!("unknown story operation {name}"),
        }
        Ok(self.stories.samples.take())
    }
}

fn perform(a: &Value, tx: &mut Transaction, reads: &mut Vec<Value>) {
    let stories = &tx.tables().stories;
    match text(&a[0]) {
        "putLocal" => tx.set_story_state(StoryStateKey::Local, entry(&a[1]).as_deref()),
        "local" => reads.push(payload(stories.state(StoryStateKey::Local).as_deref())),
        "putGroupState" => tx.set_story_state(StoryStateKey::Group(group(&a[1])), entry(&a[2]).as_deref()),
        "groupState" => reads.push(payload(stories.state(StoryStateKey::Group(group(&a[1]))).as_deref())),
        "replaceGroup" => {
            let peers: Vec<_> = list(&a[3]).iter().map(peer).collect();
            tx.replace_story_group(group(&a[1]), entry(&a[2]).as_deref(), &peers);
        }
        "group" => {
            let state = stories.state(StoryStateKey::Group(group(&a[1])));
            let peers: Vec<_> = stories.group(group(&a[1])).iter().map(|peer| peer.to_i64()).collect();
            reads.push(json!([payload(state.as_deref()), peers]));
        }
        "contains" => reads.push(json!(stories.group_contains(group(&a[1]), peer(&a[2])))),
        "putPeer" => {
            let state = entry(&a[2]).map(|entry| PeerStoryState { entry, max_seen_id: int(&a[3]) });
            tx.set_peer_story_state(peer(&a[1]), state.as_ref());
        }
        "peer" => {
            let state = stories.peer_state(peer(&a[1]));
            reads.push(json!(state.map(|state| json!([hex(&state.entry), state.max_seen_id]))));
        }
        "replaceItems" => {
            tx.replace_story_items(peer(&a[1]), &list(&a[2]).iter().map(item).collect::<Vec<_>>());
        }
        "items" => reads.push(items(&stories.items(peer(&a[1])))),
        "putStory" => tx.set_story(story_id(&a[1], &a[2]), &bytes(&a[3])),
        "story" => reads.push(payload(stories.story(story_id(&a[1], &a[2])).as_deref())),
        "inexact" => tx.set_inexact_top_story(peer(&a[1]), int(&a[2]), a[3].as_bool().expect("flag")),
        "clearInexact" => tx.clear_inexact_top_story(peer(&a[1])),
        "stats" => reads.push(json!(stories.stats(peer(&a[1])).map(stats_row))),
        "expired" => reads.push(ids(&stories.expired(int(&a[1])))),
        name => panic!("unknown story action {name}"),
    }
}
