# Unit voice clips

One mp3 per clip: `<unit>.<action>.<number>.mp3`. `<unit>` is a Unit profile id, except that both
Novas are `nova`. `<action>` is `select`, `move`, `attack` or `death`. `<number>` counts from 1,
without leading zeros. A unit or action with no file is silent.

Add only audio this project has the right to publish. Copy your own files in with
`node web/scripts/import-unit-voices.mjs <folder>` (Node 22.18 or later): it takes the folder's mp3
files, each already named as above except that capitals and leading zeros in the number are allowed
(it lower-cases the name and strips the zeros), and checks every name before it writes anything. It
refuses a clip that differs from the one already here under that name until you delete the old one.
It downloads nothing. Rebuild the web app (`pnpm --dir web build`) afterwards.
