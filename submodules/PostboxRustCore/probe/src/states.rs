use postbox_core::entry_table::{ChatStateView, NoticeView};
use postbox_core::ids::PeerId;
use postbox_core::key::Key;
use postbox_core::postbox::{Error, Tables, Transaction, ViewId};
use postbox_core::view::View;
use serde_json::{json, Value};

use crate::fixtures::{object, value};
use crate::{bytes, hex, list, long, text, Probe, Samples};

fn peer(value: &Value) -> PeerId {
    PeerId::from_i64(long(value))
}

fn notice_key(value: &[Value]) -> Key {
    Key::from([bytes(&value[0]), bytes(&value[1])].concat())
}

fn step(tx: &mut Transaction, a: &[Value], reads: &mut Vec<Value>) {
    match text(&a[0]) {
        "setChat" => {
            tx.set_chat_state(peer(&a[1]), &object(&json!([a[2], a[3]])));
        }
        "chat" => reads.push(json!(tx.tables().chat_state(peer(&a[1])).as_deref().map(value))),
        "setNotice" => {
            tx.set_notice(notice_key(&a[1..]), a[3].as_str().map(|_| bytes(&a[3])));
        }
        "notice" => reads.push(json!(tx.tables().notices.get(&notice_key(&a[1..])).as_deref().map(hex))),
        "allNotices" => {
            let notices = tx.tables().notices.stored();
            reads.push(notices.iter().map(|(key, value)| (hex(key), json!(hex(value)))).collect());
        }
        "clearNotices" => tx.clear_notices(),
        "setKeychain" => tx.set_keychain_entry(text(&a[1]), Some(&bytes(&a[2]))),
        "keychain" => reads.push(json!(tx.tables().keychain_entry(text(&a[1])).as_deref().map(hex))),
        name => crate::unsupported(&format!("states {name}")),
    }
}

fn transact(tx: &mut Transaction, actions: &[Value]) -> Vec<Value> {
    let mut reads = Vec::new();
    actions.iter().for_each(|a| step(tx, list(a), &mut reads));
    reads
}

impl Probe {
    fn sample<V: View>(
        &mut self,
        view: impl FnOnce(&Tables) -> V,
        snapshot: impl Fn(&V) -> Value + 'static,
    ) -> Result<(ViewId, Samples), Error> {
        let samples = Samples::default();
        let taken = samples.clone();
        Ok((self.postbox.watch(view, move |view| taken.push(snapshot(view)))?, samples))
    }

    fn sample_state(&mut self, selector: &[Value]) -> Result<(ViewId, Samples), Error> {
        match text(&selector[0]) {
            "chat" => self
                .sample(|tables| ChatStateView::new(tables, peer(&selector[1])), |view| json!(view.state().map(value))),
            "notice" => self.sample(
                |tables| NoticeView::new(tables, notice_key(&selector[1..])),
                |view| json!(view.value().map(hex)),
            ),
            name => crate::unsupported(&format!("states {name}")),
        }
    }

    pub fn states(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "tx" => self.postbox.transaction(|tx| transact(tx, &op[2..])),
            "getKeychain" => {
                Ok(vec![json!(self.postbox.read(|tables| tables.keychain_entry(text(&op[2])))?.as_deref().map(hex))])
            }
            name @ ("setKeychain" | "removeKeychain") => {
                let value = (name == "setKeychain").then(|| bytes(&op[3]));
                self.postbox.transaction(|tx| tx.set_keychain_entry(text(&op[2]), value.as_deref()))?;
                Ok(Vec::new())
            }
            "watch" => {
                let (id, samples) = self.sample_state(list(&op[2]))?;
                let mut output = vec![Value::from(samples.take())];
                for actions in &op[3..] {
                    let reads = self.postbox.transaction(|tx| transact(tx, list(actions)))?;
                    output.push(json!([reads, samples.take()]));
                }
                self.postbox.unwatch(id);
                Ok(output)
            }
            name => crate::unsupported(&format!("states {name}")),
        }
    }
}
