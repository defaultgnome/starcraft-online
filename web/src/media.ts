import { createSignal } from "solid-js";

// Below Tailwind's `md`. One listener for the app's lifetime, so there is nothing to clean up.
const query = window.matchMedia("(max-width: 767px)");
const [isPhone, setPhone] = createSignal(query.matches);
query.addEventListener("change", (event) => setPhone(event.matches));

export { isPhone };
