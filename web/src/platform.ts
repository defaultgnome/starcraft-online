// The shortcut modifier the player's platform uses.
const platform =
  (navigator as Navigator & { userAgentData?: { platform?: string } }).userAgentData?.platform ??
  navigator.platform;

export const isMac = /mac/i.test(platform);
export const mod_label = isMac ? "⌘" : "Ctrl";
