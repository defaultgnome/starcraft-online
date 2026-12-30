// Copies voice clips the user supplies into the game. See src/game/voice/clips/README.md.
import { copyFileSync, existsSync, readdirSync, readFileSync } from "node:fs";
import { basename, extname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { clipNameError, voiceNames } from "../src/game/voice/clip-name.ts";

const output = fileURLToPath(new URL("../src/game/voice/clips/", import.meta.url));
const data_folder = new URL("../public/data/", import.meta.url);

const source = process.argv[2];
if (!source) throw new Error("usage: node web/scripts/import-unit-voices.mjs <folder>");

const profiles = readdirSync(data_folder)
  .filter((file) => /^data-.*\.json$/.test(file))
  .flatMap((file) => JSON.parse(readFileSync(new URL(file, data_folder), "utf8")).units)
  .map((unit) => unit.id);
const voices = voiceNames(profiles);

/** The name written to the file it comes from. */
const copies = new Map();
const errors = [];
for (const file of readdirSync(source)) {
  if (extname(file).toLowerCase() !== ".mp3") continue;
  const name = file.toLowerCase().replace(/\.0+(?=\d+\.mp3$)/, ".");
  const error = clipNameError(name, voices) ?? collision(name, join(source, file));
  if (error) errors.push(`${file}: ${error}`);
  copies.set(name, join(source, file));
}
if (errors.length > 0) {
  console.error(`nothing copied:\n${errors.join("\n")}`);
  process.exit(1);
}
for (const [name, from] of copies) copyFileSync(from, join(output, name));
console.log(`${copies.size} clips copied`);

/** Two files for one name, or a different clip already there under it. */
function collision(name, from) {
  const other = copies.get(name);
  if (other) return `same clip as ${basename(other)}`;
  const target = join(output, name);
  if (existsSync(target) && !readFileSync(target).equals(readFileSync(from))) {
    return `a different ${name} is already there`;
  }
  return null;
}
