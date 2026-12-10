import { IconButton } from "../../ui/IconButton";
import { Panel } from "../../ui/Panel";
import { EmptyState } from "../../ui/states";

export function Friends() {
  return (
    <Panel
      as="aside"
      label="Friends"
      head={
        <>
          <h2 class="h2 text-base">Friends</h2>
          <IconButton icon="plus" label="Add friend" title="Coming later" disabled />
        </>
      }
    >
      <EmptyState title="Friends arrive later" />
    </Panel>
  );
}
