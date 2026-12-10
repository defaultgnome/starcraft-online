import { useLocation, useNavigate } from "@solidjs/router";
import { createEffect, createSignal } from "solid-js";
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

/** The Discord round trip's failure: kept once, then out of the address bar (`?next=` stays). */
function useDiscordFailure() {
  const location = useLocation();
  const navigate = useNavigate();
  const [discord, setDiscord] = createSignal<string | null>(null);
  createEffect(
    () => location.search,
    (search) => {
      const message = discordFailure(search);
      if (!message) return;
      setDiscord(message);
      const query = new URLSearchParams(search);
      query.delete("failure");
      const rest = query.toString();
      navigate(location.pathname + (rest ? `?${rest}` : ""), { replace: true });
    },
  );
  return [discord, setDiscord] as const;
}

export default function SignIn() {
  useTitle("Sign in");
  const location = useLocation();
  const login = useLogin();
  const guest = useGuest();
  const [name, setName] = createSignal("");
  const [password, setPassword] = createSignal("");
  const [discord, setDiscord] = useDiscordFailure();
  // Typing clears the last failure, but never mid-request (reset drops the busy state).
  const edit = (set: (value: string) => void) => (value: string) => {
    if (!login.isPending && !guest.isPending) {
      login.reset();
      guest.reset();
      setDiscord(null);
    }
    set(value);
  };
  // The shell's guard moves on to `?next=` once there is a session.
  // Each attempt clears the other's failure, so only the last one shows.
  const submit = () => {
    guest.reset();
    setDiscord(null);
    login.mutate({ login: name().trim(), password: password() });
  };
  const playAsGuest = () => {
    login.reset();
    setDiscord(null);
    guest.mutate();
  };
  const failure = () => {
    if (guest.error) return formError(guest.error, []);
    if (login.error) return formError(login.error, ["login", "password"]);
    return discord();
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
          autofocus
          autocapitalize="off"
          spellcheck={false}
          autocorrect="off"
          value={name()}
          onInput={edit(setName)}
          error={fieldError(login.error, "login")}
          size="tall"
        />
        <TextField
          label="Password"
          type="password"
          placeholder="••••••••"
          autocomplete="current-password"
          value={password()}
          onInput={edit(setPassword)}
          error={fieldError(login.error, "password")}
          size="tall"
          labelExtra={
            <a href={paths.reset()} class="lk text-[13px] font-medium max-md:hidden">
              Forgot your password?
            </a>
          }
        />
        <FormError message={failure()} />
        <SubmitButton pending={login.isPending} pendingText="Signing in…">
          Sign in
        </SubmitButton>
        <DiscordButton search={location.search} />
      </AuthForm>
    </AuthLayout>
  );
}

function DiscordButton(props: { search: string }) {
  return (
    <Button
      variant="cta"
      class="w-full gap-3 !text-[13px]"
      // A full page load: this URL belongs to the server, not the router.
      onClick={() => {
        rememberNext(sessionStorage, props.search);
        window.location.assign("/api/auth/discord/start?intent=login");
      }}
    >
      <Icon name="discord" size={20} />
      <span>
        <span class="max-md:hidden">Sign in with </span>Discord
      </span>
    </Button>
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
          "lk x border-0 bg-transparent p-0 disabled:opacity-50",
          "text-[13px] font-bold tracking-[.06em] max-md:min-h-11",
        ]}
      >
        {props.guestPending ? "Starting…" : "Play as a guest ›"}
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
