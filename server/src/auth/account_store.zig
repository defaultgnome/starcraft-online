//! Accounts, for handlers: their one door to the user and email-token stores.

const email_tokens = @import("../store/email_tokens.zig");
const users = @import("../store/users.zig");

pub const NewUser = users.NewUser;
pub const UserRow = users.UserRow;
pub const insert = users.insert;
pub const findById = users.findById;
pub const findByLogin = users.findByLogin;
pub const findIdByDiscord = users.findIdByDiscord;
pub const linkDiscord = users.linkDiscord;
pub const unlinkDiscord = users.unlinkDiscord;
pub const updateProfile = users.updateProfile;
pub const deleteAccount = users.deleteAccount;
pub const changePassword = users.changePassword;
pub const replacePasswordHash = users.replacePasswordHash;
pub const resetPassword = users.resetPassword;
pub const markEmailVerified = users.markEmailVerified;
/// Spends an emailed link: null when it is unknown, used, expired or of the other kind.
pub const consumeLink = email_tokens.consume;
