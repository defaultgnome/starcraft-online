import { useNavigate } from "@solidjs/router";
import { createSignal, flush, onSettled } from "solid-js";
import { reported, useCreateList, useDeleteList, useUpdateList } from "../../data/mutations";
import type { ArmyList, ListInput } from "../../gen/api";
import { paths } from "../../router";
import { type SavePlan, savePlan } from "./save-plan";

/**
 * Saving the draft: asks before overriding a list of the same name, then returns to Lists.
 * `onSaved` is given the draft that is now stored, before the navigation.
 */
export function useSaveList(
  draft: () => ListInput,
  id: number | undefined,
  lists: () => readonly ArmyList[],
  onSaved: (sent: ListInput) => void,
) {
  const [pending, setPending] = createSignal<SavePlan | null>(null);
  const navigate = useNavigate();
  const create = useCreateList();
  const update = useUpdateList();
  const remove = useDeleteList();
  // A save can land after the player discarded and left.
  let mounted = true;
  onSettled(() => () => {
    mounted = false;
  });

  // Not atomic: a failed delete leaves both lists, and saving again removes the other.
  const write = async (plan: SavePlan) => {
    const sent = draft();
    const input = { ...sent, name: plan.name };
    if (plan.target === undefined) await create.mutate(input);
    else await update.mutate({ id: plan.target, input });
    for (const doomed of plan.doomed) await remove.mutate(doomed);
    if (!mounted) return;
    onSaved(sent);
    flush(); // the leave guard must see the draft as saved before we navigate
    navigate(paths.lists());
  };

  return {
    asking: () => pending() !== null,
    busy: () => create.isPending || update.isPending || remove.isPending,
    save: () => {
      const plan = savePlan(draft().name, id, lists());
      if (plan.asks) setPending(plan);
      else write(plan).catch(reported);
    },
    cancel: () => setPending(null),
    confirm: () => {
      const plan = pending();
      setPending(null);
      if (plan) write(plan).catch(reported);
    },
  };
}
