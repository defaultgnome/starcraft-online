import { useLocation, useNavigate } from "@solidjs/router";
import { createSignal, Show } from "solid-js";
import { useConfirmReset, useRequestReset } from "../data/mutations";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { TextField } from "../ui/TextField";
import { AuthLayout } from "./auth/AuthLayout";
import { fieldError, formError } from "./auth/auth-errors";
import { AuthForm, FormError, SignInFooter, SubmitButton } from "./auth/parts";

/** Without a token: ask for the email link. With one (from that link): set the new password. */
export default function ResetPassword() {
  useTitle("Reset password");
  const location = useLocation();
  const token = () => new URLSearchParams(location.search).get("token");
  return (
    <Show when={token()} fallback={<Request />}>
      {(value) => <Confirm token={value()} />}
    </Show>
  );
}

function Request() {
  const request = useRequestReset();
  const [email, setEmail] = createSignal("");
  return (
    <AuthLayout
      title="Reset password"
      blurb="Enter your email and we send you a link to set a new password."
      footer={<SignInFooter />}
    >
      <Show
        when={!request.isSuccess}
        fallback={
          // The server answers the same whether or not the account exists.
          <p role="status" class="t1 m-0 text-center md:text-left">
            If an account uses that address, a reset link is on its way. It works for one hour.
          </p>
        }
      >
        <AuthForm onSubmit={() => request.mutate({ email: email().trim() })}>
          <TextField
            label="Email"
            type="email"
            placeholder="you@example.com"
            autocomplete="email"
            value={email()}
            onInput={setEmail}
            error={fieldError(request.error, "email")}
            class="!h-[46px] max-md:!h-12"
          />
          <FormError message={formError(request.error, ["email"])} />
          <SubmitButton pending={request.isPending}>Send reset link</SubmitButton>
        </AuthForm>
      </Show>
    </AuthLayout>
  );
}

function Confirm(props: { token: string }) {
  const navigate = useNavigate();
  const confirm = useConfirmReset();
  const [password, setPassword] = createSignal("");

  const submit = () =>
    // A refusal rejects here and shows through `confirm.error`.
    confirm
      .mutate({ token: props.token, password: password() })
      .then(() => navigate(paths.play(), { replace: true }))
      .catch(() => {});

  return (
    <AuthLayout
      title="New password"
      blurb="Choose a new password. Every other session of this account is signed out."
      footer={<SignInFooter />}
    >
      <AuthForm onSubmit={submit}>
        <TextField
          label="New password"
          type="password"
          placeholder="••••••••"
          autocomplete="new-password"
          value={password()}
          onInput={setPassword}
          error={fieldError(confirm.error, "password")}
          class="!h-[46px] max-md:!h-12"
        />
        <FormError message={formError(confirm.error, ["password"])} />
        <Show when={confirm.error}>
          <a href={paths.reset()} class="lk py-2 text-sm">
            Send a new link
          </a>
        </Show>
        <SubmitButton pending={confirm.isPending}>Set password</SubmitButton>
      </AuthForm>
    </AuthLayout>
  );
}
