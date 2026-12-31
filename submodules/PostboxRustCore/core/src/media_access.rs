use std::collections::{BTreeSet, HashMap};
use std::path::{Path, PathBuf};
use std::sync::{Condvar, Mutex, MutexGuard, PoisonError};
use std::thread::{self, ThreadId};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AccessTicket {
    id: String,
    generation: u64,
}

impl AccessTicket {
    pub fn id(&self) -> &str {
        &self.id
    }
}

#[derive(Default)]
struct Resource {
    generation: u64,
    is_suspended: bool,
    purges: usize,
    is_tracked: bool,
    paths: BTreeSet<PathBuf>,
}

struct Writer {
    number: u64,
    id: String,
    generation: u64,
    thread: ThreadId,
}

#[derive(Default)]
struct State {
    resources: HashMap<String, Resource>,
    writers: Vec<Writer>,
    next_writer: u64,
}

#[derive(Default)]
pub struct MediaAccess {
    state: Mutex<State>,
    changed: Condvar,
}

struct WriterGuard<'a>(&'a MediaAccess, u64);

impl Drop for WriterGuard<'_> {
    fn drop(&mut self) {
        self.0.state().writers.retain(|writer| writer.number != self.1);
        self.0.changed.notify_all();
    }
}

struct PurgeGuard<'a>(&'a MediaAccess, &'a str);

impl Drop for PurgeGuard<'_> {
    fn drop(&mut self) {
        self.0.state().resources.entry(self.1.to_owned()).and_modify(|resource| resource.purges -= 1);
        self.0.changed.notify_all();
    }
}

impl MediaAccess {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn wait_while(&self, condition: impl Fn(&State) -> bool) -> MutexGuard<'_, State> {
        self.changed.wait_while(self.state(), |state| condition(state)).unwrap_or_else(PoisonError::into_inner)
    }

    pub fn ticket(&self, id: &str) -> Option<AccessTicket> {
        let state = self.state();
        let resource = state.resources.get(id);
        let is_open = resource.is_none_or(|resource| !resource.is_suspended);
        let generation = resource.map_or(0, |resource| resource.generation);
        is_open.then(|| AccessTicket { id: id.to_owned(), generation })
    }

    pub fn is_valid(&self, ticket: &AccessTicket) -> bool {
        self.ticket(&ticket.id).as_ref() == Some(ticket)
    }

    pub fn is_suspended(&self, id: &str) -> bool {
        self.ticket(id).is_none()
    }

    pub fn track(&self, id: &str) -> bool {
        let mut state = self.state();
        !std::mem::replace(&mut state.resources.entry(id.to_owned()).or_default().is_tracked, true)
    }

    pub fn is_purged(&self, id: &str, generation: u64) -> bool {
        let is_purged =
            |resource: &Resource| resource.is_suspended && resource.generation == generation && !resource.is_tracked;
        self.state().resources.get(id).is_some_and(is_purged)
    }

    pub fn invalidate(&self, ids: &BTreeSet<String>) -> HashMap<String, u64> {
        let mut state = self.state();
        let mut invalidate = |id: &String| {
            let resource = state.resources.entry(id.clone()).or_default();
            resource.generation += 1;
            resource.is_suspended = true;
            (id.clone(), resource.generation)
        };
        ids.iter().map(&mut invalidate).collect()
    }

    pub fn wait_for_writers(&self, generations: &HashMap<String, u64>) {
        let thread = thread::current().id();
        let is_awaited = |writer: &Writer| {
            writer.thread != thread && generations.get(&writer.id).is_some_and(|current| writer.generation < *current)
        };
        drop(self.wait_while(|state| state.writers.iter().any(is_awaited)));
    }

    pub fn suspend(&self, ids: &BTreeSet<String>) {
        self.wait_for_writers(&self.invalidate(ids));
    }

    pub fn resume(&self, id: &str) {
        let is_purging = |state: &State| state.resources.get(id).is_some_and(|resource| resource.purges > 0);
        if let Some(resource) = self.wait_while(is_purging).resources.get_mut(id) {
            resource.is_suspended = false;
        }
    }

    pub fn purge(&self, id: &str, generation: u64, remove: impl FnOnce(BTreeSet<PathBuf>)) -> bool {
        let mut state = self.state();
        let is_current = |resource: &&mut Resource| resource.is_suspended && resource.generation == generation;
        let Some(resource) = state.resources.get_mut(id).filter(is_current) else { return false };
        let paths = std::mem::take(&mut resource.paths);
        resource.is_tracked = false;
        resource.purges += 1;
        drop(state);
        let _guard = PurgeGuard(self, id);
        remove(paths);
        true
    }

    pub fn write<T>(&self, ticket: &AccessTicket, paths: &[&Path], write: impl FnOnce() -> T) -> Option<T> {
        let mut state = self.state();
        let current = state.resources.get_mut(&ticket.id);
        if current.as_ref().is_some_and(|resource| resource.is_suspended)
            || current.as_ref().map_or(0, |resource| resource.generation) != ticket.generation
        {
            return None;
        }
        if let Some(resource) = current.filter(|resource| resource.is_tracked) {
            resource.paths.extend(paths.iter().map(PathBuf::from));
        }
        let AccessTicket { id, generation } = ticket.clone();
        let number = state.next_writer;
        state.next_writer += 1;
        state.writers.push(Writer { number, id, generation, thread: thread::current().id() });
        drop(state);
        let _guard = WriterGuard(self, number);
        Some(write())
    }
}
