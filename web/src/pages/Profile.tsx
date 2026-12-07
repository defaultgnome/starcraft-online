import { useTitle } from "../shell/title";
import { Panel } from "../ui/Panel";

export default function Profile() {
  useTitle("Profile");
  return (
    <main class="mx-auto w-full max-w-[1320px] flex-1 p-4 md:p-8">
      <Panel head={<h1 class="h2">Profile</h1>}>
        <p class="tl p-6">Lands in W6.</p>
      </Panel>
    </main>
  );
}
