import { byId } from "../data/ids";
import { useNavigate, useParams } from "@solidjs/router";
import { createMemo, Match, Show, Switch } from "solid-js";
import { useSession } from "../data/session";
import { isPhone } from "../media";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { IconButton } from "../ui/IconButton";
import { Panel } from "../ui/Panel";
import Account from "./settings/Account";
import Audio from "./settings/Audio";
import Controls from "./settings/Controls";
import Gameplay from "./settings/Gameplay";
import { sectionHead } from "./settings/section-head";
import { type Section, SectionNav, SectionTabs, sections } from "./settings/sections";
import Video from "./settings/Video";

export default function Settings() {
  const params = useParams<{ section?: string }>();
  const navigate = useNavigate();
  const session = useSession();
  const section = createMemo((): Section => byId(sections, params.section) ?? sections[0]);
  useTitle(() => `Settings: ${section().label}`);
  const head = () => sectionHead(section(), session.user()?.guest ?? false);
  return (
    <>
      <Show when={isPhone()}>
        {/* The shell leaves its header out here: the phone design has this bar instead. */}
        <header class="top m !sticky top-0 z-10">
          <IconButton icon="back" label="Back" onClick={() => navigate(paths.profile())} />
          <h1 class="h2 flex-1 text-center">Settings</h1>
          <span class="w-11" />
        </header>
      </Show>
      <main
        class={[
          "mx-auto flex w-full max-w-[1320px] flex-1 flex-col gap-4 p-4",
          "md:flex-row md:items-start md:gap-6 md:p-8",
        ]}
      >
        <Show when={isPhone()} fallback={<SectionNav current={section().id} />}>
          <SectionTabs current={section().id} />
        </Show>
        <Panel
          class="min-w-0 md:flex-1 max-md:[&>.head]:!px-4"
          head={
            <>
              <h2 class="h2">{head().title}</h2>
              <Show when={head().saves}>
                <span class="tl flex items-center gap-2 text-[13px]">
                  <span class="dot st-ok" />
                  {isPhone() ? "Auto-saved" : "Changes save automatically"}
                </span>
              </Show>
            </>
          }
        >
          <div class="px-4 pt-1 pb-6 md:px-7 md:pb-7">
            <Switch>
              <Match when={section().id === "account"}>
                <Show when={session.user()}>{(me) => <Account me={me()} />}</Show>
              </Match>
              <Match when={section().id === "audio"}>
                <Audio />
              </Match>
              <Match when={section().id === "video"}>
                <Video />
              </Match>
              <Match when={section().id === "controls"}>
                <Controls />
              </Match>
              <Match when={section().id === "gameplay"}>
                <Gameplay />
              </Match>
            </Switch>
          </div>
        </Panel>
      </main>
    </>
  );
}
