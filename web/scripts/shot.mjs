// Drives Chrome over the DevTools protocol: `--window-size` cannot go below ~500px, so a phone
// viewport needs device emulation.
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const SETTLE_MS = 2500;
const DEADLINE_MS = 30_000;

const [url, out, device] = process.argv.slice(2);
if (!url || !out) throw new Error("usage: shot.sh <url> <out.png> [phone]");
const phone = device === "phone";
const size = process.env.SIZE ?? (phone ? "390,1600" : "1440,900");
const [width, height] = size.split(",").map(Number);

const profile = mkdtempSync(join(tmpdir(), "shot-"));
const chrome = spawn(
  process.env.CHROME ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  ["--headless", "--hide-scrollbars", "--remote-debugging-port=0", `--user-data-dir=${profile}`],
  { stdio: ["ignore", "ignore", "pipe"] },
);
const deadline = setTimeout(() => fail("timed out"), DEADLINE_MS);

const socket = new WebSocket(await endpoint());
const pending = new Map();
socket.onmessage = ({ data }) => {
  const reply = JSON.parse(data);
  if (reply.error) fail(reply.error.message);
  pending.get(reply.id)?.(reply.result);
};
await new Promise((resolve) => {
  socket.onopen = resolve;
});

const { targetId } = await send("Target.createTarget", { url: "about:blank" });
const { sessionId } = await send("Target.attachToTarget", { targetId, flatten: true });
const metrics = { width, height, deviceScaleFactor: 1, mobile: phone };
await send("Emulation.setDeviceMetricsOverride", metrics, sessionId);
await send("Page.navigate", { url }, sessionId);
await new Promise((resolve) => setTimeout(resolve, SETTLE_MS));
const shot = await send("Page.captureScreenshot", {}, sessionId);
writeFileSync(out, Buffer.from(shot.data, "base64"));

clearTimeout(deadline);
const closed = new Promise((resolve) => chrome.once("exit", resolve));
await send("Browser.close");
await closed;
socket.close();
rmSync(profile, { recursive: true, force: true });

function send(method, params = {}, sessionId = undefined) {
  const id = pending.size + 1;
  socket.send(JSON.stringify({ id, method, params, sessionId }));
  return new Promise((resolve) => pending.set(id, resolve));
}

function endpoint() {
  return new Promise((resolve) => {
    let log = "";
    chrome.stderr.on("data", (chunk) => {
      log += chunk;
      const match = log.match(/DevTools listening on (ws:\S+)/);
      if (match) resolve(match[1]);
    });
  });
}

function fail(message) {
  console.error(`shot failed: ${message}`);
  chrome.kill();
  process.exit(1);
}
