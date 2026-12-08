import { Panel } from "../../ui/Panel";

/** Gap: the API has no achievements yet (#19); one locked medal stands in. */
export function Achievements() {
  return (
    <Panel class="flex flex-wrap items-center gap-5 px-4 py-5 md:gap-7.5 md:px-7 md:py-5.5">
      <h2 class="h2 w-full text-[15px] md:w-47.5 md:text-lg">Achievements</h2>
      <div class="flex items-center gap-4">
        <span class="medal off" aria-hidden="true">
          ?
        </span>
        <span class="td text-[15px]">Achievements arrive later</span>
      </div>
    </Panel>
  );
}
