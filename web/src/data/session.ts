import type { Me } from "../gen/api";
import { useMe } from "./queries";

// Tells Sign out (and account deletion) apart from a session that just ended. Not reactive:
// it is set just before the user goes, and read when that change arrives.
let on_purpose = false;

export const signOutMark = {
  set: (value: boolean) => {
    on_purpose = value;
  },
  get: () => on_purpose,
};

export function useSession() {
  const me = useMe();
  return {
    /** `null` while pending, signed out, or unreachable. */
    user: (): Me | null => (me.isPending || me.isLoadingError ? null : (me.data ?? null)),
    pending: (): boolean => me.isPending,
    /** The server could not say who this is: not the same as signed out. */
    failed: (): boolean => me.isLoadingError,
    retry: () => me.refetch(),
  };
}
