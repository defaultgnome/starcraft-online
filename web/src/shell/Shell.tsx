import { useLocation, useNavigate } from "@solidjs/router";
import type { JSX } from "@solidjs/web";
import { createEffect, createMemo, Errored, Loading, Match, Show, Switch } from "solid-js";
import { signOutMark, useSession } from "../data/session";
import { useSettingsSync } from "../data/settings";
import { useLobbySocket } from "../data/ws";
import { isPhone } from "../media";
import { paths } from "../router";
import { ErrorState, Spinner } from "../ui/states";
import { SvgDefs } from "../ui/SvgDefs";
import { Toaster } from "../ui/Toaster";
import { ConnectionBanner } from "./ConnectionBanner";
import { Footer } from "./Footer";
import { chromeFor, footerFor, headerFor, isPublic, next_key, redirectFor } from "./guard";
import { Header } from "./Header";
import { TabBar } from "./TabBar";

/** The root layout: guard, header, page, tab bar, and the app's one-time wiring. */
export function Shell(props: { children: JSX.Element }) {
  const location = useLocation();
  const navigate = useNavigate();
  useSettingsSync();
  useLobbySocket((started) => navigate(paths.game(started.game_id)));
  const guard = useGuard();
  const chrome = () => chromeFor(location.pathname, isPhone()) && !guard.waiting();

  return (
    <div class="flex min-h-dvh flex-col">
      <SvgDefs />
      <Toaster />
      <Show when={chrome() && headerFor(location.pathname, isPhone())}>
        <Header />
      </Show>
      <ConnectionBanner />
      <Switch fallback={<Page>{props.children}</Page>}>
        <Match when={guard.failed()}>
          <Fill>
            <ErrorState message="Can't reach the server." onRetry={() => guard.retry()} />
          </Fill>
        </Match>
        <Match when={guard.waiting()}>
          <div class="flex flex-1 items-center justify-center">
            <Spinner />
          </div>
        </Match>
      </Switch>
      <Show when={footerFor(location.pathname)}>
        <Footer />
      </Show>
      <Show when={chrome() && isPhone()}>
        <TabBar />
      </Show>
    </div>
  );
}

/** Redirects as the session and path demand. `waiting`: the page must not render yet. */
function useGuard() {
  const location = useLocation();
  const navigate = useNavigate();
  const session = useSession();
  const redirect = createMemo(() => {
    if (session.pending() || session.failed()) return null;
    const signed_in = session.user() !== null;
    const to = redirectFor(
      location.pathname,
      location.search,
      signed_in,
      signOutMark.get(),
      sessionStorage.getItem(next_key),
    );
    // Used, or overtaken by another way in.
    if (signed_in && location.pathname !== "/") sessionStorage.removeItem(next_key);
    if (signed_in || isPublic(location.pathname)) signOutMark.set(false);
    return to;
  });
  createEffect(
    () => redirect(),
    (to) => {
      if (to !== null) navigate(to, { replace: true });
    },
  );
  // Dev pages run on fixtures: they need no session.
  const open = () => location.pathname.startsWith("/dev/");
  return {
    failed: () => !open() && session.failed(),
    waiting: () => !open() && (session.pending() || redirect() !== null),
    retry: () => session.retry(),
  };
}

function Page(props: { children: JSX.Element }) {
  return (
    <Errored
      fallback={() => (
        <Fill>
          <ErrorState
            message="This page failed to load."
            onRetry={() => window.location.reload()}
          />
        </Fill>
      )}
    >
      <Loading
        fallback={
          <Fill>
            <Spinner />
          </Fill>
        }
      >
        {props.children}
      </Loading>
    </Errored>
  );
}

/** Takes the page's height while there is no page, so the footer stays at the bottom. */
function Fill(props: { children: JSX.Element }) {
  return <div class="flex flex-1 flex-col justify-center">{props.children}</div>;
}
