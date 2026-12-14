//! The schema, one file per version, in order. Never edit a shipped file: add the next one.

pub const all = [_][:0]const u8{
    @embedFile("0001_init.sql"),
    @embedFile("0002_game_setup.sql"),
    @embedFile("0003_no_save_no_play_on.sql"),
};
