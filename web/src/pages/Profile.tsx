import { useParams } from "@solidjs/router";
import { Show } from "solid-js";
import { Async } from "../data/Async";
import { parseId } from "../data/ids";
import { useProfile } from "../data/queries";
import { useSession } from "../data/session";
import { useTitle } from "../shell/title";
import NotFound from "./NotFound";
import { GuestProfile } from "./profile/GuestProfile";
import { Achievements } from "./profile/Achievements";
import { Hero } from "./profile/Hero";
import { Season } from "./profile/Season";

/** `/profile` is your own; `/users/:id` is anyone's, read-only. */
export default function Profile() {
  const params = useParams();
  // `/users/abc` has no user: it asks the server nothing.
  return (
    <Show when={params.id === undefined || parseId(params.id) !== null} fallback={<NotFound />}>
      <ProfileView />
    </Show>
  );
}

function ProfileView() {
  const params = useParams();
  const session = useSession();
  const my_id = () => session.user()?.id ?? null;
  // A guest's own page: it has no profile on the server, so nothing is asked.
  const guest = () => (params.id === undefined && session.user()?.guest ? session.user() : null);
  const id = () => {
    if (params.id !== undefined) return parseId(params.id);
    return guest() ? null : my_id();
  };
  const profile = useProfile(id);
  useTitle(() => (profile.isSuccess ? profile.data.user.username : "Profile"));
  return (
    <main
      class={[
        "mx-auto flex w-full max-w-[1320px] flex-1 flex-col",
        "gap-4.5 p-4 md:gap-5.5 md:px-8 md:pt-7 md:pb-11",
      ]}
    >
      <Show
        when={guest()}
        fallback={
          <Async query={profile}>
            {(data) => (
              <>
                <Hero profile={data()} mine={data().user.id === my_id()} />
                <Season profile={data()} mine={data().user.id === my_id()} />
                <Achievements />
              </>
            )}
          </Async>
        }
      >
        {(user) => <GuestProfile username={user().username} />}
      </Show>
    </main>
  );
}
