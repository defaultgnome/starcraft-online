// Turns images the user supplies into board images. See src/game/board/unit-images/README.md.
import { execFileSync } from "node:child_process";
import { readdirSync } from "node:fs";
import { extname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const size_px = 256;
const quality_percent = 85;
const source_extensions = [".png", ".jpg", ".jpeg", ".webp"];
const output = fileURLToPath(new URL("../src/game/board/unit-images/", import.meta.url));

const source = process.argv[2];
if (!source) throw new Error("usage: node web/scripts/import-unit-images.mjs <folder>");

for (const file of readdirSync(source)) {
  const extension = extname(file);
  if (!source_extensions.includes(extension.toLowerCase())) continue;
  const name = `${file.slice(0, -extension.length)}.webp`;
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
