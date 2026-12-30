// Turns images the user supplies into board images. See src/game/board/unit-images/README.md.
import { execFileSync } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import { extname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { imageNameProblems } from "../src/game/board/unit-image-names.ts";

const size_px = 256;
const quality_percent = 85;
const source_extensions = [".png", ".jpg", ".jpeg", ".webp"];
const data = fileURLToPath(new URL("../public/data/", import.meta.url));
const output = fileURLToPath(new URL("../src/game/board/unit-images/", import.meta.url));

const source = process.argv[2];
if (!source) throw new Error("usage: node web/scripts/import-unit-images.mjs <folder>");

const files = readdirSync(source).filter((file) =>
  source_extensions.includes(extname(file).toLowerCase()),
);
const releases = readdirSync(data)
  .filter((file) => /^data-.*\.json$/.test(file))
  .map((file) => JSON.parse(readFileSync(join(data, file), "utf8")));

// Checked before the first write: one bad file refuses the whole folder.
const problems = imageNameProblems(files, releases);
if (problems.length > 0) {
  console.error(problems.join("\n"));
  process.exit(1);
}

for (const file of files) {
  const name = `${file.slice(0, -extname(file).length)}.webp`;
  execFileSync("magick", [
    resolve(source, file),
    "-auto-orient",
    "-resize",
    `${size_px}x${size_px}^`,
    "-gravity",
    "center",
    "-extent",
    `${size_px}x${size_px}`,
    "-strip",
    "-quality",
    `${quality_percent}`,
    join(output, name),
  ]);
  console.log(name);
}
