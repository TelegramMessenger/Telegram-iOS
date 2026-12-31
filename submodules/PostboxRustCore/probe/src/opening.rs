use std::path::Path;
use std::rc::Rc;

use postbox_core::postbox::{copy_database, Postbox};
use postbox_core::value_box::Options;

use crate::upgrades::Progress;
use crate::{fixtures, main_options, unsupported, Fixtures};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Owner,
    NonOwner,
    Temporary,
    Reader,
    Copy,
}

impl Mode {
    pub fn named(name: &str) -> Self {
        match name {
            "owner" => Self::Owner,
            "non-owner" => Self::NonOwner,
            "temporary" => Self::Temporary,
            "reader" => Self::Reader,
            "copy" => Self::Copy,
            _ => unsupported(name),
        }
    }

    pub fn is_main(self) -> bool {
        matches!(self, Self::Owner | Self::Copy)
    }
}

pub fn options(mode: Mode, force_encryption: bool) -> Options {
    let mut options = Options {
        is_temporary: matches!(mode, Mode::Temporary | Mode::Reader),
        is_read_only: mode == Mode::Reader,
        use_caches: false,
        ..main_options(mode == Mode::Owner)
    };
    options.encryption.iter_mut().for_each(|encryption| encryption.force_if_not_set = force_encryption);
    options
}

pub fn open(path: &str, mode: Mode, force_encryption: bool, progress: &mut Progress) -> Option<Postbox> {
    let mut path = path.to_owned();
    if mode == Mode::Copy {
        let mut names = (0..).map(|number| format!("{path}/copy-{number}"));
        let copy = names.find(|copy| !Path::new(copy).exists()).expect("a free name");
        copy_database(&path, &copy).ok()?;
        path = copy;
    }
    let options = options(mode, force_encryption);
    Postbox::open_observed(&path, options, Rc::<Fixtures>::default(), fixtures::seed(), progress).ok()
}
