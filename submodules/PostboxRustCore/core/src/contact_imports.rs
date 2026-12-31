use std::cell::Cell;
use std::rc::Rc;

use crate::entry_table::EntryTable;
use crate::key::Key;
use crate::value_box::{TableSpec, ValueBox};

pub struct ContactImportTable {
    entries: EntryTable,
    version: Cell<u64>,
}

impl ContactImportTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { entries: EntryTable::new(value_box, TableSpec::compact(id)), version: Cell::default() }
    }

    pub fn version(&self) -> u64 {
        self.version.get()
    }

    pub fn get(&self, contact: &Key) -> Option<Vec<u8>> {
        self.entries.get(contact)
    }

    pub fn set(&self, contact: &Key, import: Option<&[u8]>) {
        self.version.set(self.version.get() + 1);
        self.entries.set(contact, import);
    }

    pub fn contacts(&self) -> Vec<Key> {
        self.entries.keys()
    }

    pub fn enumerate(&self, each: impl FnMut(&[u8], &[u8]) -> bool) {
        self.entries.enumerate(each);
    }

    pub fn clear(&self) {
        self.contacts().iter().for_each(|contact| self.set(contact, None));
    }
}
