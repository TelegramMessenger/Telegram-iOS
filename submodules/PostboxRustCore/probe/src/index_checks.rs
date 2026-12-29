use std::collections::BTreeSet;

use postbox_core::complete_history::CompleteHistory;
use postbox_core::history_holes::{HistoryPart, MessageNamespaces};
use postbox_core::holes::{HolePlace, HoleSpace, ALL_IDS};
use postbox_core::id_ranges::IdRanges;
use postbox_core::ids::{IdRange, MessageId, PeerId};
use postbox_core::message::StoreMessage;
use postbox_core::postbox::{Error, Postbox, Transaction};
use postbox_core::seed::Seed;
use serde_json::{json, Value};

use crate::convert::ranges;
use crate::fixtures::text_message;
use crate::objects::TAG;
use crate::{hex, open_kept, unsupported, Probe};

const PEER: PeerId = PeerId { namespace: 0, id: 1 };
const MEDIA: u32 = 2;
const PINNED: u32 = 4;
const CUSTOM: &[u8] = b"a";
const THREAD: i64 = 5;
const SHOWN: IdRange = 1..=60;
const TOPIC_TAGS: [u32; 3] = [1, 2, 4];

fn seed(tags: &[u32]) -> Seed {
    let tags: BTreeSet<_> = tags.iter().copied().collect();
    Seed {
        chat_namespaces: [0].into(),
        holes: [(0, [(0, tags)].into())].into(),
        thread_holes: Box::new(|_, _| vec![0]),
        tracked_histories: [(0, [0].into())].into(),
        ..Seed::default()
    }
}

fn everywhere(thread: Option<i64>) -> HolePlace {
    HolePlace::everywhere(PEER, 0, thread)
}

fn tagged(thread: Option<i64>, tag: u32) -> HolePlace {
    HolePlace::new(PEER, 0, thread, HoleSpace::Tag(tag))
}

fn custom(thread: Option<i64>, tag: Option<u32>) -> HolePlace {
    HolePlace::new(PEER, 0, thread, HoleSpace::Custom(CUSTOM.to_vec(), tag))
}

fn message(id: i32) -> StoreMessage {
    text_message(MessageId { peer: PEER, namespace: 0, id }, id, "")
}

fn with_tags(id: i32, tags: u32) -> StoreMessage {
    let mut message = message(id);
    message.data.tags = tags;
    message
}

fn with_custom_tag(id: i32, tags: u32) -> StoreMessage {
    let mut message = with_tags(id, tags);
    message.data.attributes = vec![TAG.object(&json!(hex(CUSTOM)))];
    message
}

fn in_thread(thread: i64, mut message: StoreMessage) -> StoreMessage {
    message.data.thread = Some(thread);
    message
}

fn shown(holes: &IdRanges) -> Value {
    let range = |range: IdRange| match (range.start(), range.end()) {
        (low, high) if low == high => low.to_string(),
        (low, high) => format!("{low}-{high}"),
    };
    json!(format!("[{}]", holes.iter().map(range).collect::<Vec<_>>().join(",")))
}

struct Chat(Postbox);

impl Chat {
    fn start(&mut self, complete: CompleteHistory) -> Result<(), Error> {
        self.edit(|tx| {
            tx.set_complete_history(PEER, 0, complete);
            tx.close_history_range(&everywhere(None), &ALL_IDS);
        })
    }

    fn edit(&mut self, change: impl FnOnce(&mut Transaction)) -> Result<(), Error> {
        self.0.transaction(change)
    }

    fn store(&mut self, messages: Vec<StoreMessage>) -> Result<(), Error> {
        self.edit(|tx| drop(tx.add_messages(messages)))
    }

    fn deliver(&mut self, messages: Vec<StoreMessage>) -> Result<(), Error> {
        self.edit(|tx| drop(tx.add_messages_in_order(messages)))
    }

    fn close(&mut self, place: &HolePlace, range: &IdRange) -> Result<(), Error> {
        self.edit(|tx| tx.close_history_range(place, range))
    }

    fn holes_in(&mut self, place: &HolePlace, range: &IdRange) -> Result<IdRanges, Error> {
        self.0.transaction(|tx| tx.holes(place, range))
    }

    fn holes(&mut self, place: &HolePlace) -> Result<Value, Error> {
        Ok(shown(&self.holes_in(place, &SHOWN)?))
    }

    fn is_missing(&mut self, place: &HolePlace, range: &IdRange) -> Result<Value, Error> {
        Ok(json!(self.holes_in(place, &SHOWN)?.contains_all(range)))
    }

    fn is_prepared(&mut self, place: &HolePlace) -> Result<Value, Error> {
        self.0.transaction(|tx| json!(tx.tables().history.holes.is_prepared(place)))
    }

    fn complete(&mut self) -> Result<Value, Error> {
        self.0.transaction(|tx| match tx.complete_history(PEER, 0) {
            None => json!("missing"),
            Some(CompleteHistory::Unknown) => json!("none"),
            Some(CompleteHistory::Through(id)) => json!(id),
        })
    }

    fn clear(&mut self, thread: Option<i64>, timestamps: Option<(i32, i32)>) -> Result<(), Error> {
        let part = HistoryPart { peer: PEER, thread, timestamps, namespaces: MessageNamespaces::All };
        self.edit(|tx| tx.clear_history(&part, |_| {}))
    }

    fn are_stored<const N: usize>(&mut self, ids: [i32; N]) -> Result<[Value; N], Error> {
        let is_stored = |tx: &Transaction, id| tx.message(MessageId { peer: PEER, namespace: 0, id }).is_some();
        self.0.transaction(|tx| ids.map(|id| json!(is_stored(tx, id))))
    }
}

fn stored_again(chat: &mut Chat, name: &str) -> Result<Vec<Value>, Error> {
    let (main, media, pinned) = (everywhere(None), tagged(None, MEDIA), tagged(None, PINNED));
    chat.start(CompleteHistory::Through(10))?;
    match name {
        "pinned" => {
            chat.store(vec![message(20)])?;
            let before = chat.holes(&pinned)?;
            chat.store(vec![with_tags(20, PINNED)])?;
            Ok(vec![before, chat.holes(&pinned)?, chat.holes(&media)?, chat.holes(&main)?])
        }
        "custom" => {
            chat.close(&custom(None, None), &ALL_IDS)?;
            chat.store(vec![message(20)])?;
            let before = chat.holes(&custom(None, None))?;
            chat.store(vec![with_custom_tag(20, 0)])?;
            Ok(vec![before, chat.holes(&custom(None, None))?])
        }
        "main-fill" => {
            chat.store(vec![message(30)])?;
            let before = [chat.holes(&pinned)?, chat.holes(&main)?];
            chat.edit(|tx| {
                tx.fill_history(vec![with_tags(30, PINNED)], &main, &(25..=*ALL_IDS.end()));
                tx.close_history_range(&main, &(25..=*ALL_IDS.end()));
            })?;
            let after = [chat.holes(&pinned)?, chat.holes(&media)?, chat.holes(&main)?];
            Ok(before.into_iter().chain(after).collect())
        }
        "dialog-top" => {
            chat.store(vec![message(20)])?;
            chat.edit(|tx| drop(tx.add_newest_messages(vec![with_tags(20, PINNED)])))?;
            Ok(vec![chat.holes(&pinned)?, chat.holes(&main)?])
        }
        "in-order-or-unpinned" => {
            chat.store(vec![message(20)])?;
            chat.deliver((11..=20).map(|id| with_tags(id, if id == 20 { PINNED } else { 0 })).collect())?;
            let delivered = [chat.holes(&pinned)?, chat.holes(&main)?];
            chat.store(vec![with_tags(30, PINNED)])?;
            chat.close(&pinned, &(21..=29))?;
            chat.store(vec![message(30)])?;
            Ok(delivered.into_iter().chain([chat.holes(&pinned)?]).collect())
        }
        name => unsupported(&format!("storing a message again: {name}")),
    }
}

fn custom_tags(chat: &mut Chat, name: &str) -> Result<Vec<Value>, Error> {
    let (all, media) = (custom(None, None), custom(None, Some(MEDIA)));
    chat.start(CompleteHistory::Through(10))?;
    match name {
        "im-custom-tag-holes-below-random" => {
            let places = [all, custom(Some(7), None), media];
            for place in &places {
                chat.close(place, &ALL_IDS)?;
            }
            chat.store(vec![in_thread(7, with_custom_tag(20, MEDIA))])?;
            let mut reads = places.iter().map(|place| chat.holes(place)).collect::<Result<Vec<_>, _>>()?;
            reads.push(chat.is_prepared(&custom(Some(7), Some(MEDIA)))?);
            Ok(reads)
        }
        "im-custom-tag-seeded-once-after-upgrade" => {
            let before = chat.is_prepared(&all)?;
            chat.store(vec![with_custom_tag(20, 0)])?;
            let after = [chat.is_prepared(&all)?, chat.holes(&all)?];
            chat.close(&all, &ALL_IDS)?;
            chat.store(vec![with_custom_tag(30, 0)])?;
            Ok([before].into_iter().chain(after).chain([chat.holes(&all)?]).collect())
        }
        "im-in-order-clears-custom-space" => {
            let before = chat.holes(&media)?;
            chat.deliver(vec![with_custom_tag(11, MEDIA), with_custom_tag(12, MEDIA)])?;
            Ok(vec![before, chat.is_prepared(&all)?, chat.holes(&all)?, chat.holes(&media)?])
        }
        name => unsupported(name),
    }
}

fn cleared(chat: &mut Chat, name: &str) -> Result<Vec<Value>, Error> {
    let (main, media, pinned) = (everywhere(None), tagged(None, MEDIA), tagged(None, PINNED));
    let thread = everywhere(Some(THREAD));
    match name {
        "im-interactive-clear-to-top" => {
            chat.start(CompleteHistory::Through(10))?;
            chat.store(vec![in_thread(THREAD, with_custom_tag(15, MEDIA))])?;
            chat.store(vec![message(20)])?;
            chat.edit(|tx| tx.add_hole(&main, &(25..=30)))?;
            let custom = custom(None, None);
            let holes = |chat: &mut Chat, place| Ok::<_, Error>(ranges(&chat.holes_in(place, &SHOWN)?));
            let before = [holes(chat, &thread)?, holes(chat, &custom)?];
            chat.edit(|tx| tx.clear_history_through(MessageId { peer: PEER, namespace: 0, id: 20 }, |_| {}))?;
            let below = shown(&chat.holes_in(&thread, &(1..=20))?);
            let after = [chat.holes(&main)?, chat.holes(&media)?, below, holes(chat, &custom)?];
            let rest = [chat.complete()?].into_iter().chain(chat.are_stored([15, 20])?);
            Ok(before.into_iter().chain(after).chain(rest).collect())
        }
        "im-deleting-chat-holes-whole-history" => {
            chat.start(CompleteHistory::Through(10))?;
            chat.store(vec![in_thread(THREAD, message(12))])?;
            chat.store(vec![with_tags(15, MEDIA)])?;
            chat.store(vec![with_custom_tag(18, 0)])?;
            let before = chat.complete()?;
            chat.clear(None, None)?;
            let mut reads = vec![chat.holes(&main)?, chat.holes(&media)?, chat.holes(&pinned)?];
            reads.push(chat.is_missing(&thread, &(1..=18))?);
            reads.push(chat.is_missing(&custom(None, None), &(1..=18))?);
            reads.extend([before, chat.complete()?]);
            reads.extend(chat.are_stored([12, 15, 18])?);
            Ok(reads)
        }
        "im-thread-clear-holes-deleted-range" => {
            chat.start(CompleteHistory::Through(10))?;
            chat.deliver(vec![message(11), message(12)])?;
            chat.deliver(vec![in_thread(THREAD, message(13))])?;
            chat.deliver((14..=16).map(message).collect())?;
            chat.deliver(vec![in_thread(THREAD, with_tags(17, MEDIA))])?;
            chat.deliver(vec![message(18)])?;
            let before = shown(&chat.holes_in(&main, &(11..=18))?);
            chat.clear(Some(THREAD), None)?;
            let mut reads = vec![before, shown(&chat.holes_in(&main, &(1..=30))?)];
            for place in [&media, &pinned] {
                reads.push(shown(&chat.holes_in(place, &(11..=30))?));
            }
            reads.push(chat.is_missing(&thread, &(13..=17))?);
            reads.extend(chat.are_stored([14, 15, 16, 13, 17])?);
            Ok(reads)
        }
        "im-date-range-clear-holes-deleted-range" => {
            chat.start(CompleteHistory::Through(10))?;
            chat.deliver((11..=16).map(message).collect())?;
            chat.clear(None, Some((13, 15)))?;
            let holes = shown(&chat.holes_in(&main, &(1..=30))?);
            Ok([holes].into_iter().chain(chat.are_stored([12, 13, 14, 15, 16])?).collect())
        }
        "im-group-created-removes-every-hole-below" => {
            chat.start(CompleteHistory::Unknown)?;
            chat.edit(|tx| {
                tx.add_hole(&main, &(1..=40));
                tx.add_hole(&thread, &ALL_IDS);
            })?;
            chat.edit(|tx| tx.mark_history_start(MessageId { peer: PEER, namespace: 0, id: 20 }, None))?;
            [&main, &media, &thread].into_iter().map(|place| chat.holes(place)).collect()
        }
        name => unsupported(name),
    }
}

fn topic_tags(chat: &mut Chat, name: &str) -> Result<Vec<Value>, Error> {
    let all = everywhere(Some(THREAD));
    let [a, b, c] = TOPIC_TAGS.map(|tag| tagged(Some(THREAD), tag));
    let holes = |chat: &mut Chat, place| Ok::<_, Error>(shown(&chat.holes_in(place, &(1..=100))?));
    match name {
        "seeded-at-first-read" => Ok(vec![
            holes(chat, &all)?,
            chat.is_prepared(&a)?,
            holes(chat, &a)?,
            chat.is_prepared(&a)?,
            chat.is_prepared(&b)?,
        ]),
        "thread-hole-reaches-only-seeded" => {
            holes(chat, &a)?;
            chat.close(&all, &ALL_IDS)?;
            let closed = holes(chat, &a)?;
            chat.edit(|tx| {
                tx.add_hole(&all, &(10..=20));
                tx.close_history_range(&all, &(12..=14));
            })?;
            Ok(vec![closed, holes(chat, &all)?, holes(chat, &a)?, chat.is_prepared(&b)?, holes(chat, &b)?])
        }
        "out-of-order-holes-only-seeded" => {
            holes(chat, &b)?;
            holes(chat, &c)?;
            chat.close(&all, &ALL_IDS)?;
            chat.edit(|tx| {
                tx.set_complete_history(PEER, 0, CompleteHistory::Through(10));
                tx.add_messages(vec![in_thread(THREAD, with_tags(30, TOPIC_TAGS[0] | TOPIC_TAGS[1]))]);
            })?;
            Ok(vec![holes(chat, &all)?, holes(chat, &b)?, holes(chat, &c)?, chat.is_prepared(&a)?, holes(chat, &a)?])
        }
        "gap-reaches-only-seeded" => {
            holes(chat, &a)?;
            chat.close(&all, &ALL_IDS)?;
            chat.edit(|tx| tx.add_hole_everywhere(PEER, 0, &(10..=20)))?;
            Ok(vec![holes(chat, &all)?, holes(chat, &a)?, chat.is_prepared(&b)?])
        }
        "write-naming-tag-seeds-first" => {
            let before = [holes(chat, &all)?, chat.is_prepared(&a)?];
            chat.edit(|tx| {
                tx.close_history_range(&a, &(1..=50));
                tx.add_hole(&b, &(60..=70));
            })?;
            let after = [chat.is_prepared(&a)?, holes(chat, &a)?, chat.is_prepared(&b)?, holes(chat, &b)?];
            Ok(before.into_iter().chain(after).collect())
        }
        name => unsupported(&format!("tths-{name}")),
    }
}

impl Probe {
    pub fn index_checks(&mut self, name: &str) -> Result<Vec<Value>, Error> {
        let tags = [MEDIA, PINNED];
        let modes = match name {
            _ if name.starts_with("im-restore-held-") => 3,
            "im-custom-tag-holes-below-random"
            | "im-custom-tag-seeded-once-after-upgrade"
            | "im-in-order-clears-custom-space" => 2,
            _ => 0,
        };
        if modes > 0 {
            let run = |_| {
                let mut chat = Chat(self.own(seed(&tags))?);
                let mut reads = match name.strip_prefix("im-restore-held-") {
                    Some(name) => stored_again(&mut chat, name)?,
                    None => custom_tags(&mut chat, name)?,
                };
                reads.push(json!(0));
                Ok(Value::Array(reads))
            };
            return (0..modes).map(run).collect();
        }
        match name.strip_prefix("tths-") {
            None => cleared(&mut Chat(self.own(seed(&tags))?), name),
            Some("seeded-once-upgrade-reopen") => self.topic_tags_after_upgrade(),
            Some(name) => topic_tags(&mut Chat(self.own(seed(&TOPIC_TAGS))?), name),
        }
    }

    fn topic_tags_after_upgrade(&self) -> Result<Vec<Value>, Error> {
        let open = |tags| Ok::<_, Error>(Chat(open_kept(&self.directory, "topic-tags", seed(tags))?));
        let (all, tag) = (everywhere(Some(THREAD)), tagged(Some(THREAD), TOPIC_TAGS[0]));
        let holes = |chat: &mut Chat, place| Ok::<_, Error>(shown(&chat.holes_in(place, &(1..=100))?));
        let first = holes(&mut open(&[])?, &all)?;
        let mut chat = open(&TOPIC_TAGS[..2])?;
        let mut reads = vec![first, holes(&mut chat, &all)?, chat.is_prepared(&tag)?, holes(&mut chat, &tag)?];
        chat.close(&tag, &(1..=100))?;
        reads.push(holes(&mut chat, &tag)?);
        drop(chat);
        reads.push(holes(&mut open(&TOPIC_TAGS[..2])?, &tag)?);
        Ok(reads)
    }
}
