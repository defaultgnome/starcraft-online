/** The ladder badge from the handoff. Needs the shell's `gg` and `gd` gradients. */
export function RankEmblem() {
  return (
    <svg
      viewBox="0 0 160 178"
      class="h-[87px] w-[78px] drop-shadow-[0_0_16px_var(--glow)] md:h-[189px] md:w-[170px]"
      aria-hidden="true"
    >
      <path d="M42 72H118V146L80 174L42 146Z" fill="url(#gd)" stroke-width="2" class="stroke-e2" />
      <path d="M50 80H110V142L80 166L50 142Z" fill="none" class="stroke-e1" />
      <polygon points="80,6 136,38 136,102 80,134 24,102 24,38" fill="url(#gg)" />
      <polygon points="80,13 130,42 130,98 80,127 30,98 30,42" fill="url(#gd)" />
      <polygon
        points="80,30 89.4,57.1 118,57.6 95.2,74.9 103.5,102.4
          80,86 56.5,102.4 64.8,74.9 42,57.6 70.6,57.1"
        fill="url(#gg)"
        class="stroke-ehi"
        stroke-width=".8"
      />
      <polygon points="80,102 99,113 99,133 80,144 61,133 61,113" fill="url(#gg)" />
      <polygon points="80,107 95,115.5 95,130.5 80,139 65,130.5 65,115.5" fill="url(#gd)" />
    </svg>
  );
}
