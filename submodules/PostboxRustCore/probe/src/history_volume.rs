use std::collections::BTreeSet;

use postbox_core::complete_history::CompleteHistory;
use postbox_core::holes::{HolePlace, HoleSpace};
use postbox_core::ids::{IdRange, MessageId, PeerId};
use postbox_core::message::StoreMessage;
use postbox_core::postbox::{Error, Postbox};
use postbox_core::seed::Seed;
use serde_json::{json, Value};

use crate::convert::ranges;
use crate::fixtures::text_message;
use crate::{open_kept, Probe};

const PEER: PeerId = PeerId { namespace: 0, id: 1 };
const TAG: u32 = 4;
const STORED: i32 = 400;
const TOPICS: i64 = 30;
const HOLE_TAGS: [u32; 13] = [1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384];

fn seed(tags: &[u32], tracks_history: bool, has_thread_holes: bool) -> Seed {
    let tags: BTreeSet<_> = tags.iter().copied().collect();
    Seed {
        chat_namespaces: [0].into(),
        holes: [(0, [(0, tags)].into())].into(),
        thread_holes: Box::new(move |_, _| if has_thread_holes { vec![0] } else { Vec::new() }),
        tracked_histories: tracks_history.then(|| (0, [0].into())).into_iter().collect(),
        ..Seed::default()
    }
}

fn message(id: i32, timestamp: i32, tags: u32, thread: Option<i64>) -> StoreMessage {
    let mut message = text_message(MessageId { peer: PEER, namespace: 0, id }, timestamp, "");
    message.data.tags = tags;
    message.data.thread = thread;
    message
}

struct Workload {
    tagged: i32,
    imported: i32,
    complete: Option<i32>,
    page: IdRange,
}

fn newest_ids(directory: &str, name: &str, workload: Workload) -> Result<Value, Error> {
    let Workload { tagged, imported, complete, page } = workload;
    let place = HolePlace::new(PEER, 0, None, HoleSpace::Tag(TAG));
    let date = |id: i32| 1_000_000 + id * 10;
    let stored = (1..=STORED).map(|id| message(id, date(id), if id <= tagged { TAG } else { 0 }, None));
    let late = (0..imported).map(|place| message(STORED + 1 + place, date(tagged) - 1 - place % 5, 0, None));
    let mut postbox = open_kept(directory, name, seed(&[TAG], false, false))?;
    postbox.transaction(|tx| tx.add_messages(stored.chain(late).collect()))?;
    drop(postbox);
    let mut postbox = open_kept(directory, name, seed(&[TAG], true, false))?;
    if let Some(id) = complete {
        postbox.transaction(|tx| tx.set_complete_history(PEER, 0, CompleteHistory::Through(id)))?;
    }
    let floor = complete.unwrap_or(0);
    let (mut before, mut after) = (Vec::new(), Vec::new());
    for _ in 0..3 {
        before.push(postbox.transaction(|tx| tx.newest_message_id(&place, floor))?);
        after.push(postbox.transaction(|tx| {
            tx.fill_history(page.clone().map(|id| message(id, date(id), TAG, None)).collect(), &place, &page);
            tx.newest_message_id(&place, floor)
        })?);
    }
    Ok(json!([before, after]))
}

fn forum(directory: &str, name: &str, tags: &[u32]) -> Result<Postbox, Error> {
    let mut postbox = open_kept(directory, name, seed(tags, true, true))?;
    postbox.transaction(|tx| {
        tx.set_complete_history(PEER, 0, CompleteHistory::Through(1));
        for topic in 1..=TOPICS {
            let id = 1 + topic as i32;
            tx.add_messages(vec![message(id, id, 0, Some(topic))]);
            tx.holes(&HolePlace::everywhere(PEER, 0, Some(topic)), &(1..=10));
        }
    })?;
    Ok(postbox)
}

fn topic_holes(postbox: &mut Postbox, tag_range: &IdRange) -> Result<Value, Error> {
    postbox.transaction(|tx| {
        let topic = |topic| {
            let place = HolePlace::everywhere(PEER, 0, Some(topic));
            let tagged = |tag| json!([tag, ranges(&tx.holes(&place.with_space(HoleSpace::Tag(tag)), tag_range))]);
            json!([topic, ranges(&tx.holes(&place, &(10_000..=10_050))), HOLE_TAGS.map(tagged)])
        };
        json!([1, 15, TOPICS].map(topic))
    })
}

impl Probe {
    pub fn newest_ids_in_long_history(&self) -> Result<Vec<Value>, Error> {
        let workloads = [
            Workload { tagged: 300, imported: 0, complete: Some(STORED), page: 251..=300 },
            Workload { tagged: 10, imported: 0, complete: None, page: 1..=10 },
            Workload { tagged: 10, imported: 100, complete: None, page: 1..=10 },
            Workload { tagged: 200, imported: 0, complete: None, page: 151..=200 },
        ];
        let run = |(place, workload)| newest_ids(&self.directory, &format!("newest-ids-{place}"), workload);
        workloads.into_iter().enumerate().map(run).collect()
    }

    pub fn holes_of_many_topics(&self) -> Result<Vec<Value>, Error> {
        let directory = &self.directory;
        let mut warm = forum(directory, "topics-warm", &HOLE_TAGS)?;
        for start in [10_000, 10_100, 10_200] {
            warm.transaction(|tx| tx.add_hole_everywhere(PEER, 0, &(start..=start + 50)))?;
        }
        let warm = topic_holes(&mut warm, &(10_200..=10_250))?;

        drop(forum(directory, "topics-upgraded", &[])?);
        let mut upgraded = open_kept(directory, "topics-upgraded", seed(&HOLE_TAGS, true, true))?;
        upgraded.transaction(|tx| tx.add_hole_everywhere(PEER, 0, &(10_000..=10_050)))?;
        let upgraded = topic_holes(&mut upgraded, &(10_000..=10_050))?;

        let mut channel = open_kept(directory, "topics-in-order", seed(&HOLE_TAGS, true, true))?;
        channel.transaction(|tx| tx.set_complete_history(PEER, 0, CompleteHistory::Through(1)))?;
        for id in 2..=21 {
            channel.transaction(|tx| tx.add_messages_in_order(vec![message(id, id, 1, Some(1))]))?;
        }
        let in_order = channel.transaction(|tx| {
            let is_stored = |id: &i32| tx.message(MessageId { peer: PEER, namespace: 0, id: *id }).is_some();
            let place = HolePlace::everywhere(PEER, 0, Some(1));
            let holes = |place: &HolePlace| ranges(&tx.holes(place, &(2..=21)));
            let stored: Vec<_> = (2..=21).filter(is_stored).collect();
            json!([stored, holes(&place), holes(&place.with_space(HoleSpace::Tag(1)))])
        })?;
        Ok(vec![warm, upgraded, in_order])
    }
}
