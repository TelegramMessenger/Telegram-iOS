use postbox_core::entry_table::AccountStateView;
use postbox_core::postbox::{Error, Transaction};
use serde_json::{json, Value};

use crate::fixtures::title;
use crate::objects::{value, PEER, RECORD};
use crate::{hex, key, list, long, text, unsupported, Probe};

fn step(tx: &mut Transaction, a: &[Value], reads: &mut Vec<Value>) {
    let imports = &tx.tables().contact_imports;
    match text(&a[0]) {
        "setImport" => {
            let import = a[2].as_str().map(|_| RECORD.object(&a[2]));
            imports.set(&key(&a[1]), import.as_deref());
        }
        "import" => reads.push(json!(imports.get(&key(&a[1])).as_deref().map(value))),
        "importIds" => reads.push(imports.contacts().iter().map(|contact| hex(contact)).collect()),
        "importVersion" => reads.push(json!(imports.version())),
        "imports" => {
            let limit = long(&a[1]) as usize;
            let mut rows = Vec::new();
            imports.enumerate(|contact, import| {
                rows.push(json!([hex(contact), value(import)]));
                rows.len() < limit
            });
            reads.push(rows.into());
        }
        "clearImports" => imports.clear(),
        name => unsupported(&format!("maintenance tx {name}")),
    }
}

impl Probe {
    pub fn maintenance(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "tx" => self.postbox.transaction(|tx| {
                let mut reads = Vec::new();
                op[2..].iter().for_each(|a| step(tx, list(a), &mut reads));
                reads
            }),
            name => unsupported(&format!("maintenance {name}")),
        }
    }

    pub fn account_states(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let (id, samples) =
            self.sample(AccountStateView::new, |view| json!(title(view.state().map(<[u8]>::to_vec).as_ref())))?;
        for batch in &op[2..] {
            self.postbox.transaction(|tx| {
                for name in list(batch) {
                    tx.set_account_state(PEER.object(&json!([91, name])));
                }
            })?;
        }
        self.postbox.unwatch(id);
        Ok(samples.take())
    }
}
