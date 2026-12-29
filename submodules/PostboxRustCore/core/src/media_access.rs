use std::collections::{HashMap, HashSet};
use std::sync::{Condvar, Mutex, MutexGuard, PoisonError};
use std::thread::{self, ThreadId};

#[derive(Default)]
struct Resource {
    generation: u64,
    is_suspended: bool,
    purges: usize,
    is_tracked: bool,
    paths: HashSet<String>,
}

struct Writer {
    id: String,
    thread: ThreadId,
    generation: u64,
}

#[derive(Default)]
struct State {
    resources: HashMap<String, Resource>,
    writers: Vec<Writer>,
}

#[derive(Default)]
pub struct MediaAccess {
    state: Mutex<State>,
    changed: Condvar,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MediaPermit {
    id: String,
    generation: u64,
}

pub type Generations = HashMap<String, u64>;

impl MediaPermit {
    pub fn id(&self) -> &str {
        &self.id
    }
}

impl MediaAccess {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn wait_while(&self, is_busy: impl Fn(&State) -> bool) -> MutexGuard<'_, State> {
        self.changed.wait_while(self.state(), |state| is_busy(state)).unwrap_or_else(PoisonError::into_inner)
    }

    pub fn permit(&self, id: &str) -> Option<MediaPermit> {
        let state = self.state();
        let resource = state.resources.get(id);
        let generation = resource.map_or(0, |resource| resource.generation);
        let is_suspended = resource.is_some_and(|resource| resource.is_suspended);
        (!is_suspended).then(|| MediaPermit { id: id.to_owned(), generation })
    }

    pub fn is_valid(&self, permit: &MediaPermit) -> bool {
        self.permit(&permit.id).as_ref() == Some(permit)
    }

    pub fn is_suspended(&self, id: &str) -> bool {
        self.permit(id).is_none()
    }

    pub fn track(&self, id: &str) -> bool {
        let mut state = self.state();
        let resource = state.resources.entry(id.to_owned()).or_default();
        !std::mem::replace(&mut resource.is_tracked, true)
    }

    pub fn is_purged(&self, id: &str, generation: u64) -> bool {
        self.state()
            .resources
            .get(id)
            .is_some_and(|resource| resource.is_suspended && resource.generation == generation && !resource.is_tracked)
    }

    pub fn suspend<'a>(&self, ids: impl IntoIterator<Item = &'a str>) {
        self.wait_for_writers(&self.invalidate(ids));
    }

    pub fn invalidate<'a>(&self, ids: impl IntoIterator<Item = &'a str>) -> Generations {
        let mut state = self.state();
        let mut invalidate = |id: &str| {
            let resource = state.resources.entry(id.to_owned()).or_default();
            resource.generation += 1;
            resource.is_suspended = true;
            (id.to_owned(), resource.generation)
        };
        ids.into_iter().map(&mut invalidate).collect()
    }

    pub fn wait_for_writers(&self, generations: &Generations) {
        let thread = thread::current().id();
        let is_older = |writer: &Writer| {
            let generation = generations.get(&writer.id);
            generation.is_some_and(|generation| writer.generation < *generation && writer.thread != thread)
        };
        drop(self.wait_while(|state| state.writers.iter().any(is_older)));
    }

    pub fn resume(&self, id: &str) {
        let mut state = self.wait_while(|state| state.resources.get(id).is_some_and(|resource| resource.purges > 0));
        if let Some(resource) = state.resources.get_mut(id) {
            resource.is_suspended = false;
        }
    }

    pub fn purge(&self, id: &str, generation: u64, remove: impl FnOnce(HashSet<String>)) -> bool {
        let paths = {
            let mut state = self.state();
            let resource = state.resources.get_mut(id);
            let is_current = |resource: &&mut Resource| resource.is_suspended && resource.generation == generation;
            let Some(resource) = resource.filter(is_current) else { return false };
            resource.is_tracked = false;
            resource.purges += 1;
            std::mem::take(&mut resource.paths)
        };
        remove(paths);
        if let Some(resource) = self.state().resources.get_mut(id) {
            resource.purges -= 1;
        }
        self.changed.notify_all();
        true
    }

    pub fn write<T>(&self, permit: &MediaPermit, paths: &[&str], write: impl FnOnce() -> T) -> Option<T> {
        self.perform(&permit.id, Some(permit.generation), paths, write)
    }

    pub fn write_now<T>(&self, id: &str, paths: &[&str], write: impl FnOnce() -> T) -> Option<T> {
        self.perform(id, None, paths, write)
    }

    fn perform<T>(&self, id: &str, generation: Option<u64>, paths: &[&str], write: impl FnOnce() -> T) -> Option<T> {
        let thread = thread::current().id();
        {
            let mut state = self.state();
            let State { resources, writers } = &mut *state;
            let resource = resources.get_mut(id);
            let current = resource.as_ref().map_or(0, |resource| resource.generation);
            if resource.as_ref().is_some_and(|resource| resource.is_suspended)
                || generation.is_some_and(|generation| generation != current)
            {
                return None;
            }
            if let Some(resource) = resource.filter(|resource| resource.is_tracked) {
                resource.paths.extend(paths.iter().map(|path| (*path).to_owned()));
            }
            writers.push(Writer { id: id.to_owned(), thread, generation: current });
        }
        let written = write();
        let mut state = self.state();
        if let Some(index) = state.writers.iter().rposition(|writer| writer.thread == thread) {
            state.writers.remove(index);
        }
        self.changed.notify_all();
        Some(written)
    }
}
