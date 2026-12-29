use std::sync::mpsc::{channel, Sender};
use std::thread;

type Job<T> = Box<dyn FnOnce(&mut T) + Send>;

pub struct Worker<T> {
    jobs: Sender<Job<T>>,
}

impl<T: 'static> Worker<T> {
    pub fn start(create: impl FnOnce() -> T + Send + 'static) -> Self {
        let (jobs, queue) = channel::<Job<T>>();
        thread::spawn(move || {
            let mut state = create();
            queue.into_iter().for_each(|job| job(&mut state));
        });
        Self { jobs }
    }

    pub fn later(&self, job: impl FnOnce(&mut T) + Send + 'static) {
        let _ = self.jobs.send(Box::new(job));
    }

    pub fn wait<R: Send + 'static>(&self, job: impl FnOnce(&mut T) -> R + Send + 'static) -> Option<R> {
        let (sender, result) = channel();
        self.later(move |state| drop(sender.send(job(state))));
        result.recv().ok()
    }
}
