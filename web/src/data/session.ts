import type { Me } from "../gen/api";
import { useMe } from "./queries";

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
