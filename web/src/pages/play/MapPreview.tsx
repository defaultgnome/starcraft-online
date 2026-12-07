// Placeholder art until maps are Content Data.
export function MapPreview() {
  return (
    <div class="fr h-[150px] flex-none overflow-hidden">
      <svg
        viewBox="0 0 320 180"
        preserveAspectRatio="xMidYMid slice"
        aria-hidden="true"
        class="absolute inset-0 size-full"
      >
        <rect width="320" height="180" fill="url(#gd)" />
        <rect width="320" height="180" fill="url(#hexp)" opacity=".12" />
        <rect width="320" height="34" class="fill-glow2" />
        <rect y="146" width="320" height="34" class="fill-cg2" />
        <path d="M0 34H320" class="stroke-e3" stroke-dasharray="4 4" />
        <path d="M0 146H320" class="stroke-chi" stroke-dasharray="4 4" />
        <g class="fill-e1 stroke-e2" opacity=".85">
          <path d="M40 70l30-14 26 10 6 26-22 16-34-6z" />
          <path d="M210 96l34-12 30 14-4 26-36 8-26-12z" />
        </g>
        <path d="M140 52h40l10 18-10 18h-40l-10-18z" class="fill-e0 stroke-e2" />
        <path d="M120 118l24-6 16 14-8 16-26 2-12-12z" class="fill-e0 stroke-e1" />
        <path d="M160 66l6 6-6 6-6-6zM70 120l6 6-6 6-6-6zM252 60l6 6-6 6-6-6z" class="fill-chi" />
      </svg>
      <span class="cap t1 absolute bottom-2 left-2.5">44″ × 30″ · 3 objectives</span>
    </div>
  );
}
