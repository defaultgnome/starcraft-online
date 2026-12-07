//! Work waiting on a decision (server only: not in `GameView`, not hashed).

pub const Resolution = struct {
    /// The decision stack length at which it waits; below that, it resumes.
    waits_on_depth: u8,
};
