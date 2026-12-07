import { useTitle } from "../shell/title";
import { Panel } from "../ui/Panel";

export default function VerifyEmail() {
  useTitle("Verify email");
  return (
    <main class="mx-auto w-full max-w-[1320px] flex-1 p-4 md:p-8">
      <Panel head={<h1 class="h2">Verify email</h1>}>
        <p class="tl p-6">Lands in W4.</p>
      </Panel>
    </main>
  );
}
