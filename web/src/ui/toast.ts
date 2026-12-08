import { createSignal } from "solid-js";

// Soft limit: a burst of actions can reach it; the oldest toast is evicted.
export const toasts_visible_max = 3;
export const toast_lifetime_ms = 4000;

export type ToastKind = "ok" | "error";
export interface Toast {
  id: number;
  message: string;
  kind: ToastKind;
}

const [toasts, setToasts] = createSignal<readonly Toast[]>([], { ownedWrite: true });
let next_id = 0;

export { toasts };

export function toast(message: string, kind: ToastKind = "ok"): void {
  const id = next_id++;
  setToasts((list) => [...list, { id, message, kind }].slice(-toasts_visible_max));
  setTimeout(() => setToasts((list) => list.filter((entry) => entry.id !== id)), toast_lifetime_ms);
}
