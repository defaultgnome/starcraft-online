// "Back to your table": the way back to the table from the lists.
import { useLocation } from "@solidjs/router";
import { Show } from "solid-js";
import { paths } from "../router";
import { BackBanner } from "./BackBanner";
import { offersTableOn } from "./my-table";
import { useMyTable } from "./use-my-table";

export function TableBanner() {
  const location = useLocation();
  const table = useMyTable();
  return (
    <Show when={offersTableOn(location.pathname) && table()}>
      <BackBanner
        notice="You are at a table."
        href={paths.play.table()}
        action="Back to your table"
      />
    </Show>
  );
}
