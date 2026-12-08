import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Button } from "../ui/Button";
import { Panel } from "../ui/Panel";
import { EmptyState } from "../ui/states";

export default function NotFound() {
  useTitle("Not found");
  return (
    <main class="mx-auto w-full max-w-xl flex-1 p-4 md:p-8">
      <Panel>
        <EmptyState
          title="Page not found"
          body="Nothing is at this address."
          action={
            <Button variant="cta" href={paths.play()}>
              Back to Play
            </Button>
          }
        />
      </Panel>
    </main>
  );
}
