import type { PublicUser } from "../../gen/api";

/** Whether a name links to a profile: a guest and a deleted account have none. */
export const hasProfile = (user: PublicUser): boolean => !user.deleted && !user.guest;
