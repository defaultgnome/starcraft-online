import { useLocation } from "@solidjs/router";
import { createSignal } from "solid-js";
import { fieldError, formError } from "../data/errors";
import { useGuest, useLogin } from "../data/mutations";
import { paths } from "../router";
import { rememberNext } from "../shell/guard";
import { useTitle } from "../shell/title";
import { Button } from "../ui/Button";
import { Icon } from "../ui/Icon";
import { TextField } from "../ui/TextField";
import { AuthLayout } from "./auth/AuthLayout";
import { discordFailure } from "./auth/auth-errors";
import { AuthForm, FormError, SubmitButton } from "./auth/parts";

export default function SignIn() {
  useTitle("Sign in");
  const location = useLocation();
  const login = useLogin();
  const guest = useGuest();
  const [name, setName] = createSignal("");
  const [password, setPassword] = createSignal("");
  // The shell's guard moves on to `?next=` once there is a session.
  // Each attempt clears the other's failure, so only the last one shows.
  const submit = () => {
    guest.reset();
    login.mutate({ login: name().trim(), password: password() });
  };
  const playAsGuest = () => {
    login.reset();
    guest.mutate();
  };
  const failure = () => {
    if (guest.error) return formError(guest.error, []);
    if (login.error) return formError(login.error, ["login", "password"]);
    return discordFailure(location.search);
  };

  return (
    <AuthLayout
      title="Sign in"
      blurb={
        "Choose a faction, make a list, play a game. " +
        "A full rules engine runs every match, and there is nothing to install."
      }
      phoneBlurb="Choose a faction, make a list, play a game. Nothing to install."
      footer={
        <Footer
          search={location.search}
          // The guard follows `?next=`, so an invite link lands in its seat.
          onGuest={playAsGuest}
          guestPending={guest.isPending}
        />
      }
    >
      <AuthForm onSubmit={submit}>
        <TextField
          label="Username"
          placeholder="Callsign"
          autocomplete="username"
          value={name()}
          onInput={setName}
          error={fieldError(login.error, "login")}
          size="tall"
        />
        <TextField
          label="Password"
          type="password"
          placeholder="••••••••"
          autocomplete="current-password"
          value={password()}
          onInput={setPassword}
          error={fieldError(login.error, "password")}
          size="tall"
          labelExtra={
            <a href={paths.reset()} class="lk text-[13px] font-medium max-md:hidden">
              Forgot your password?
            </a>
          }
        />
        <FormError message={failure()} />
        <SubmitButton pending={login.isPending}>Sign in</SubmitButton>
        <Button
          variant="cta"
          class="w-full gap-3 !text-[13px]"
          // A full page load: this URL belongs to the server, not the router.
          onClick={() => {
            rememberNext(sessionStorage, location.search);
            window.location.assign("/api/auth/discord/start?intent=login");
          }}
        >
          <Icon name="discord" size={20} />
          <span>
            <span class="max-md:hidden">Sign in with </span>Discord
          </span>
        </Button>
      </AuthForm>
    </AuthLayout>
  );
}

function Footer(props: { search: string; onGuest: () => void; guestPending: boolean }) {
  return (
    <div
      class={[
        "flex flex-col items-center gap-1 text-[15px]",
        "md:mt-1 md:flex-row md:justify-between md:gap-3",
      ]}
    >
      <button
        type="button"
        disabled={props.guestPending}
        onClick={() => props.onGuest()}
        class={[
          "lk x border-0 bg-transparent p-0",
          "text-[13px] font-bold tracking-[.06em] max-md:min-h-11",
        ]}
      >
        Play as a guest ›
      </button>
      <div class="text-t2 flex items-center gap-[18px]">
        <a href={paths.reset()} class="lk py-2.5 md:hidden">
          Forgot password?
        </a>
        <span>
          <span class="max-md:hidden">New here? </span>
          <a
            href={paths.register() + props.search}
            class="lk !text-t0 inline-block font-semibold max-md:py-2.5"
          >
            Create <span class="max-md:hidden">an </span>account
          </a>
        </span>
      </div>
    </div>
  );
}
