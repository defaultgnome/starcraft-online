# StarCraft Online — UI design handoff

Design source for the web app's UI. Every screen is built from **one stylesheet** (`theme.css` + `mob.css` for phone-only bits) and HTML screen files. Rebuild these as real components; the screen files are the layout + behaviour reference.

> Stack-agnostic. Recommended: React components + CSS custom properties (the theme is already variable-driven). Tailwind works too if you map the variables into the theme config.

## Folder contents

| Path | What it is |
|---|---|
| `theme.css` | All tokens (3 faction themes) and all component classes. **The source of truth.** |
| `mob.css` | Phone-only additions (compact header, bottom tab bar, full-width tabs, mobile chips/tiles). |
| `screens/*.dc.html` | One file per screen, compiled. Open the markup inside `<x-dc>` for structure; the `<script data-dc-script>` block holds placeholder data + interaction state. |
| `source/` | How the screens were assembled: `src/` (screen templates), `parts/` (shared snippets: header logo, tab bar, side panel, match bar, icon/gradient defs), `build.py`. Useful to see which pieces repeat → those should be components. |

**About the screen file format:** they're "design component" files from the design canvas, not React. `{{name}}` = a value from the script's `renderVals()`; `<sc-for list="{{x}}" as="item">` = map/loop; `<sc-if value="{{x}}">` = conditional; `onClick="{{fn}}"` = handler. Translate directly: loops → `.map()`, ifs → conditionals, `this.state` → component state. `class="{{root}}"` on the outer div sets the theme (see below). Placeholder content (names, numbers, card/unit names) is fake.

## Theming

- The page root gets `class="sc terran" | "sc protoss" | "sc zerg"`. Every colour comes from CSS variables defined per class in `theme.css`. Switching faction = swapping that one class (the Sign-in screen and UI-states boards do this live).
- Token meaning:
  - `--bg0/1/2` backgrounds (darkest → raised); `--e0..--e3` edge/border ramp (dim → bright); `--ehi` brightest highlight
  - `--glow`, `--glow2` strong/soft glow; `--t0` white, `--t1` light text, `--t2` body text, `--tl` label colour, `--td` disabled text
  - `--ok` green, `--own` blue, `--eq` amber (status colours)
  - `--ce/--chi/--cg/--cg2/--cf0/--cf1/--ct` = the "hot" call-to-action palette (orange on Terran, cyan on Protoss, orange-red on Zerg)
- Font: **Saira** (Google Fonts, variable). Display/labels use `font-stretch:125%` (expanded), uppercase. Body is Saira at normal width. Classes: `.h1 .h2 .eb` (eyebrow) `.cap` (small caps label) `.num` (numbers).

## Visual language rules (keep these when rebuilding)

1. **Double frame:** bright 1px border + 1px black gap + faint outer line (done with layered `box-shadow`).
2. **Bottom-up inner glow** that strengthens from normal → hover → selected.
3. **Top flare:** a 1px highlight gradient on the top edge of panels; divider lines fade out at both ends.
4. **Call-to-action buttons are dark-bodied**: colour lives in the border, sheen and glow, never a flat fill. The V-notch at the bottom is part of the outline (clip-path layers on `::before/::after/<i>`), not a separate triangle.
5. **Slanted tabs** use clip-path with an outer layer (border colour) + inner layer (fill).
6. **Honeycomb texture** (`.hexp`) runs to the frame edge, fades to transparent leftward.
7. Every interactive element has 4 states: disabled (`.is-off`), normal, hover (`:hover` / `.is-hover`), selected (`.is-sel`). The Game screen uses a softer selected state: `.is-act`.

## Components (class → component)

| Class | Component | Notes |
|---|---|---|
| `.panel` + `.head` | Panel / panel header | Header has fading bottom rule |
| `.fr` | Frame (base for cards, rows, chips, icon buttons) | States as above |
| `.tile` | Faction tile | Sign-in + UI states |
| `.row` `.rt` `.idx` | List row / title / index cell | Subtitle status colours: `.st-lock .st-ok .st-own .st-eq` |
| `.cta` / `.btn` (+`<i></i>` for notch), `.sm` (small, no notch), `.danger` | Primary / secondary / danger buttons | |
| `.tabs` `.tab` | Slanted tabs (`.full` = stretch on mobile) | |
| `.chip` | Option chip (Timer/Mode/Resources, Effects…) | |
| `.inp` | Text/search input and select shell | |
| `.ib` | Square icon button | |
| `.tog` | Toggle switch | Private table |
| `.cbx` | Checkbox | Settings, pins |
| `.rng` inside `.rngw` | Slider (hex thumb); fill via inline `--v: NN%` | |
| `.kbd` | Key cap | Controls settings |
| `.medal` (`.c`, `.off`) | Round badge | Rank/achievements |
| `.ban` | Arrow-ended banner card | Ladders, commander card |
| `.av` + `.hex` | Hexagon avatar | |
| `.stat` / `.stats` | Label–value stat rows | Profile |
| `.pmenu` `.pm-i` `.pm-sep` | Account dropdown menu | Opens from avatar |
| `.top` `.nav` | Desktop header + nav | `.top.m` + `.tbar` on mobile |
| `.seg` | Segmented tool toggles | Game screen tools |
| `.side` `.vp` `.sbm` | Match bar: player side / VP box / round centre | `.side.on` = current player highlight |
| `.pill` `.abl` `.upg` | Status tag / ability button / upgrade tag | Game side panels |
| `.dz` | Danger zone box | Delete account confirm |
| `.p2` | Red opponent palette override | Currently **not used** on the Game screen (both sides blue by request) |

## Screens

Desktop (1440 wide, fluid): `Main` (Sign in) · `Play` (lobby, Find a match) · `Play-OpenTable` · `Play-ProfileMenu` (account dropdown open) · `Profile` · `Settings-{Account,Audio,Video,Controls,Gameplay}` (one screen, sections switch) · `Game-Cards` / `Game-Units` (same screen; each side panel toggles Cards ↔ Units independently).

Mobile (390 wide): `Mobile-SignIn` · `Mobile-Play` · `Mobile-OpenTable` · `Mobile-Profile` · `Mobile-Settings-*`. Bottom tab bar: Play, Lists, Ranks, History, Profile. Settings opens from Profile's edit button and has a back button.

Reference sheets: `Theme` / `Theme-Zerg` / `Theme-Protoss` show every component in every state for each faction. Use them to check your component library.

### Game screen structure
- Full-width **match bar** (2 rows): top = P1 side (name, list, avatar, VP) · centre (Round, phase, max supply) · P2 side; current player's side highlighted, other dimmed. Bottom row = game menu + turn timer (left), tools segment (right): Ruler (Tab), Line of sight (S), Grid (G), Effect bubbles (E), Starting zone of influence (Z).
- Left/right **side panels** (300px, scroll): header (avatar, list, player, fielded/available supply); Cards view (name, resource worth, status Ready/Activated/Spent, ability buttons) or Units view (Deployed/Reserved/Destroyed groups; unit name, models remaining/full e.g. `6/8` amber when injured, supply points, upgrades).
- **Map area** in the centre: placeholder; the map render is still being explored (not in this package).
- Under the map: per-player Cards/Units swap buttons.

## Open questions (placeholders in the designs)
- Real phase names, card statuses, card/unit/ability/upgrade names, round count.
- Do all 5 game tools always show, or only those pinned in Settings → Controls?
- Turn timer + game menu in the match bar were added by design; confirm.
- Mobile layout of the Game screen (not designed yet).
- "StarCraft" is a Blizzard trademark; check before going public.

## Suggested build order
1. Fonts + `theme.css` tokens + theme switching.
2. Core components (Frame, Panel, Button/CTA, Tabs, Chip, Input, Toggle, Checkbox, Slider, Avatar). Rebuild the `Theme` sheet as a component gallery page and compare.
3. App shell (desktop header + account menu; mobile header + tab bar).
4. Screens: Sign in → Play/Open table → Profile → Settings → Game shell.
