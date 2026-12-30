use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::path::PathBuf;
use std::sync::Arc;
use std::thread;

use crate::files::original_name;
use crate::media_access::Generations;
use crate::media_box::MediaBox;
use crate::media_cleanup::remove_file;

const LONGEST_EXTENSION: usize = 8;

type Leftovers = HashMap<String, Vec<PathBuf>>;
type FindOwner = for<'a> fn(&'a str, &Generations) -> Option<&'a str>;

fn is_link_extension(owner: &str, extension: &str) -> bool {
    match owner.contains('.') {
        true => extension.len() <= LONGEST_EXTENSION && extension.bytes().all(|byte| byte.is_ascii_alphanumeric()),
        false => !extension.contains(char::is_whitespace),
    }
}

fn link_owner<'a>(name: &'a str, ids: &Generations) -> Option<&'a str> {
    let parts = name.match_indices('.').map(|(index, _)| (&name[..index], &name[index + 1..]));
    let mut links = parts.filter(|(_, extension)| !extension.is_empty());
    links.find(|(owner, extension)| ids.contains_key(*owner) && is_link_extension(owner, extension)).map(|(id, _)| id)
}

fn preview_owner<'a>(name: &'a str, ids: &Generations) -> Option<&'a str> {
    let owners = name.match_indices(':').map(|(index, _)| &name[..index]);
    owners.flat_map(|owner| [Some(owner), owner.strip_suffix("_partial")]).flatten().find(|id| ids.contains_key(*id))
}

fn find_leftovers(folder: &str, ids: &Generations) -> Leftovers {
    let mut leftovers = Leftovers::new();
    let folders: [(&str, FindOwner); 3] = [("", link_owner), ("cache", preview_owner), ("short-cache", preview_owner)];
    for (name, find_owner) in folders {
        for entry in fs::read_dir(format!("{folder}/{name}")).into_iter().flatten().flatten() {
            if let Some(id) = original_name(entry.file_name()).as_deref().and_then(|name| find_owner(name, ids)) {
                leftovers.entry(id.to_owned()).or_default().push(entry.path());
            }
        }
    }
    leftovers
}

impl MediaBox {
    pub fn track(&self, id: &str) {
        if self.access.track(id) {
            self.purge_journal.add([id]);
        }
    }

    pub fn purge<'a>(
        self: &Arc<Self>,
        ids: impl IntoIterator<Item = &'a str>,
        scans_folders: bool,
        done: impl FnOnce() + Send + 'static,
    ) {
        let ids = self.access.invalidate(ids);
        if ids.is_empty() {
            return done();
        }
        self.purge_journal.add(ids.keys().map(String::as_str));
        self.with_active(move |media, active| {
            active.stop(&ids);
            media.access.wait_for_writers(&ids);
            let purged = media.purge_now(&ids, &Leftovers::new());
            purged.keys().for_each(|id| active.reopen(media, id));
            if !scans_folders {
                media.finish_purge(&ids, &purged, false);
                return done();
            }
            let media = media.clone();
            thread::spawn(move || {
                let leftovers = find_leftovers(&media.folder, &ids);
                media.later(move |media| {
                    let purged = media.purge_now(&ids, &leftovers);
                    media.finish_purge(&ids, &purged, true);
                    done();
                });
            });
        });
    }

    fn purge_now(&self, ids: &Generations, leftovers: &Leftovers) -> BTreeMap<String, bool> {
        let purge = |(id, generation): (&String, &u64)| {
            let mut is_removed = false;
            let is_purged = self.access.purge(id, *generation, |recorded| {
                let leftovers = leftovers.get(id).into_iter().flatten().cloned();
                let paths = recorded.into_iter().map(PathBuf::from).chain(leftovers);
                is_removed = paths.fold(self.paths(id).remove(), |is_removed, path| remove_file(&path) && is_removed);
            });
            is_purged.then(|| (id.clone(), is_removed))
        };
        ids.iter().filter_map(purge).collect()
    }

    fn finish_purge(&self, ids: &Generations, purged: &BTreeMap<String, bool>, has_scanned: bool) {
        self.purge_journal.remove(has_scanned, |id| {
            let generation = ids.get(id).filter(|_| purged.get(id) == Some(&true));
            generation.is_some_and(|generation| self.access.is_purged(id, *generation))
        });
    }
}
