import { useLocation, useNavigate } from "@solidjs/router";
import { onSettled } from "solid-js";
import { useJoinTable } from "../data/mutations";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { FindMatch } from "./play/FindMatch";
import { Friends } from "./play/Friends";
import { OpenTables } from "./play/OpenTables";
import { parseInvite } from "./play/table-view";

export default function Play() {
  useTitle("Play");
  useInviteLink();
  return (
    <main
      class={[
        "mx-auto grid w-full max-w-[1320px] flex-1 content-start items-start",
        "grid-cols-[minmax(0,1fr)] gap-[18px] p-4",
        "md:gap-6 md:p-8 lg:grid-cols-[minmax(0,1fr)_300px] lg:grid-rows-[auto_1fr]",
      ]}
    >
      <FindMatch />
      <div class="lg:col-start-2 lg:row-span-2 lg:row-start-1">
        <Friends />
      </div>
      <OpenTables />
    </main>
  );
}

/** `/play?table=3&code=…` takes the invited seat. */
function useInviteLink(): void {
  const location = useLocation();
  const navigate = useNavigate();
  const join = useJoinTable();
  onSettled(() => {
    const invite = parseInvite(location.search);
    if (!invite) return;
    join.mutate({ id: invite.id, body: { invite_code: invite.code } }).then(
      () => navigate(paths.play.table(), { replace: true }),
      // The query client toasts the reason.
      () => navigate(paths.play(), { replace: true }),
    );
  });
}
