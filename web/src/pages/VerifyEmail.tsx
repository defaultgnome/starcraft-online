import { useLocation } from "@solidjs/router";
import { Match, onSettled, Switch } from "solid-js";
import { useVerifyEmail } from "../data/mutations";
import { useSession } from "../data/session";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Button } from "../ui/Button";
import { Spinner } from "../ui/states";
import { AuthLayout } from "./auth/AuthLayout";
import { FormError } from "./auth/parts";

/** The target of the verification email: spends its `?token=` once. */
export default function VerifyEmail() {
  useTitle("Verify email");
  const location = useLocation();
  const session = useSession();
  const verify = useVerifyEmail();
  const token = () => new URLSearchParams(location.search).get("token");
  onSettled(() => {
    const value = token();
    if (value) verify.mutate({ token: value });
  });

  return (
    <AuthLayout title="Verify email" blurb="Confirming the address lets you recover your account.">
      <div class="flex flex-col items-center gap-6 text-center">
        <Switch fallback={<Spinner />}>
          <Match when={!token()}>
            <FormError message="This link is incomplete. Open it again from the email." />
          </Match>
          <Match when={verify.error}>
            <FormError message={verify.error?.message ?? null} />
          </Match>
          <Match when={verify.isSuccess}>
            <p role="status" class="st-ok m-0">
              Email verified.
            </p>
          </Match>
        </Switch>
        <Button
          variant="cta"
          color="secondary"
          href={session.user() ? paths.play() : paths["sign-in"]()}
        >
          Continue
        </Button>
      </div>
    </AuthLayout>
  );
}
