import type { JSX } from "@solidjs/web";
import { Show } from "solid-js";
import { paths } from "../../router";
import { Button } from "../../ui/Button";

/** A failure no field takes, read out when it appears. */
export function FormError(props: { message: string | null }) {
  return (
    <Show when={props.message}>
      <p role="alert" class="st-eq m-0 text-sm">
        {props.message}
      </p>
    </Show>
  );
}

/** A native form, so Enter submits. */
export function AuthForm(props: { onSubmit: () => void; children: JSX.Element }) {
  return (
    <form
      class="flex flex-col gap-4 max-md:gap-3.5"
      novalidate
      onSubmit={(event) => {
        event.preventDefault();
        props.onSubmit();
      }}
    >
      {props.children}
    </form>
  );
}

export function SubmitButton(props: { pending: boolean; pendingText?: string; children: string }) {
  return (
    <Button
      variant="cta"
      color="secondary"
      type="submit"
      disabled={props.pending}
      class="mt-2.5 mb-2.5 !h-[54px] w-full !text-base max-md:mt-1.5"
    >
      {props.pending && props.pendingText ? props.pendingText : props.children}
    </Button>
  );
}

export function SignInFooter() {
  return (
    <p class="m-0 text-center text-[15px]">
      <a href={paths["sign-in"]()} class="lk inline-block p-3">
        Back to sign in
      </a>
    </p>
  );
}
