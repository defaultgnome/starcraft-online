import { useLocation } from "@solidjs/router";
import { createSignal } from "solid-js";
import { fieldError, formError } from "../data/errors";
import { useRegister } from "../data/mutations";
import { updateSettings } from "../data/settings";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { faction } from "../theme";
import { TextField } from "../ui/TextField";
import { AuthLayout } from "./auth/AuthLayout";
import { AuthForm, FormError, SubmitButton } from "./auth/parts";

export default function Register() {
  useTitle("Create account");
  const location = useLocation();
  const register = useRegister();
  const [username, setUsername] = createSignal("");
  const [email, setEmail] = createSignal("");
  const [password, setPassword] = createSignal("");

  function submit() {
    // Read before the new account's default theme arrives and replaces it.
    const theme = faction();
    // A refusal rejects here and shows through `register.error`.
    register
      .mutate({ username: username().trim(), email: email().trim(), password: password() })
      .then(() => updateSettings({ theme }))
      .catch(() => {});
  }

  return (
    <AuthLayout
      title="Create account"
      blurb="Pick a callsign and your allegiance. We send one email to confirm the address."
      footer={
        <p class="text-t2 m-0 text-center text-[15px] md:text-right">
          Already enlisted?{" "}
          <a
            href={paths["sign-in"]() + location.search}
            class="lk !text-t0 inline-block py-2.5 font-semibold"
          >
            Sign in
          </a>
        </p>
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
          value={username()}
          onInput={setUsername}
          error={fieldError(register.error, "username")}
          size="tall"
        />
        <TextField
          label="Email"
          type="email"
          placeholder="you@example.com"
          autocomplete="email"
          value={email()}
          onInput={setEmail}
          error={fieldError(register.error, "email")}
          size="tall"
        />
        <TextField
          label="Password"
          type="password"
          placeholder="••••••••"
          autocomplete="new-password"
          value={password()}
          onInput={setPassword}
          error={fieldError(register.error, "password")}
          size="tall"
        />
        <FormError message={formError(register.error, ["username", "email", "password"])} />
        <SubmitButton pending={register.isPending}>Create account</SubmitButton>
      </AuthForm>
    </AuthLayout>
  );
}
