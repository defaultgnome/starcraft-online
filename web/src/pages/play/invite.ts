import type { Table } from "../../gen/api";
import { paths } from "../../router";
import { toast } from "../../ui/toast";
import { inviteLink } from "./table-view";

export async function copyInvite(table: Table | null): Promise<void> {
  if (!table) return;
  const link = inviteLink(location.origin, paths.play(), table.id, table.invite_code);
  try {
    await navigator.clipboard.writeText(link);
    toast("Invite link copied");
  } catch {
    toast("Can't copy the invite link", "error");
  }
}
