# Unit voice clips

One mp3 per clip: `<unit>.<action>.<number>.mp3`. `<unit>` is a Unit profile id, except that both
Novas are `nova`. `<action>` is `select`, `move`, `attack` or `death`. `<number>` counts from 1,
without leading zeros. A unit or action with no file is silent.

Add only audio this project has the right to publish. Copy your own files in with
`node web/scripts/import-unit-voices.mjs <folder>`: it takes the folder's mp3 files, each already
named as above, and checks every name before it writes anything. It downloads nothing.
