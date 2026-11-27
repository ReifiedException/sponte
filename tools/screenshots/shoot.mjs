// The frames for the READMEs (task 042). Run by run.sh, which starts the
// screenshot server first:
//
//   SHOTS_BASE=http://127.0.0.1:4020 SHOTS_IN_JSON=/tmp/x.json \
//     SHOTS_OUT_DIR=../../docs/images node shoot.mjs
//
// Explicit frame: window 1280 wide, light theme, a fixed browser time
// zone, no scrollbars, no caret, no flash messages; the picture is the
// page's content column, not the empty space around and below it.
import { chromium } from "playwright";
import fs from "node:fs";
import path from "node:path";

const BASE = process.env.SHOTS_BASE;
const worlds = JSON.parse(fs.readFileSync(process.env.SHOTS_IN_JSON, "utf8"));
const OUT = process.env.SHOTS_OUT_DIR;
const SCALE = Number(process.env.SHOTS_SCALE ?? 2);
const MAX_BYTES = 400 * 1024;

const LOCALES = { en: "en-US", uk: "uk-UA", ru: "ru-RU" };

// What each frame shows, and who looks at it.
const frames = [
  { file: "board-en.png", lang: "en", who: "viewer", path: () => "/" },
  // The action bar is sticky: in a window shorter than the page it lies
  // over the last rows of the history (follow-up 26). A window taller
  // than the page leaves it in its place after the history.
  {
    file: "task-en.png",
    lang: "en",
    who: "viewer",
    path: (w) => `/tasks/${w.task}`,
    height: 2400,
    until: ".actions",
  },
  { file: "graph-en.png", lang: "en", who: "graph_viewer", path: () => "/overview/graph" },
  { file: "board-uk.png", lang: "uk", who: "viewer", path: () => "/" },
  { file: "board-ru.png", lang: "ru", who: "viewer", path: () => "/" },
];

const FRAME_CSS = `
  ::-webkit-scrollbar { display: none !important; }
  html { scrollbar-width: none !important; }
  * { caret-color: transparent !important; }
  #flash-group, [id^="flash-"], .toast { display: none !important; }
`;

async function signIn(browser, lang, token) {
  const ctx = await browser.newContext({
    viewport: { width: 1280, height: 900 },
    deviceScaleFactor: SCALE,
    colorScheme: "light",
    timezoneId: "Etc/UTC",
    locale: LOCALES[lang],
    // The frame style below is an inline <style>; the app's CSP rightly
    // forbids that, so the shooting browser alone skips the CSP.
    bypassCSP: true,
  });

  // The theme explicitly, not "as the system has it".
  await ctx.addInitScript(() => localStorage.setItem("phx:theme", "light"));

  const page = await ctx.newPage();
  await page.goto(`${BASE}/users/log-in/${token}`);
  await page.waitForSelector(".phx-connected");
  await page.locator("#login_form button, #confirmation_form button").first().click();
  await page.waitForURL(`${BASE}/`);
  return page;
}

// A full load, off camera: drops the sign-in flash.
async function open(page, urlPath) {
  await page.goto(BASE + urlPath);
  await page.waitForSelector("[data-phx-main].phx-connected");
  await page.addStyleTag({ content: FRAME_CSS });
  await page.evaluate(() => document.fonts.ready);
  await page.mouse.move(0, 0);
  await page.waitForTimeout(400);
}

// The content column; with `until`, only down to that block's end.
async function shoot(page, frame, target) {
  const main = page.locator("main").first();
  if (!frame.until) {
    await main.screenshot({ path: target, animations: "disabled" });
    return;
  }

  const box = await main.boundingBox();
  const end = await page.locator(frame.until).first().boundingBox();
  const clip = { x: box.x, y: box.y, width: box.width, height: end.y + end.height - box.y };
  await page.screenshot({ path: target, clip, animations: "disabled" });
}

const browser = await chromium.launch();
const pages = {};

try {
  for (const frame of frames) {
    const world = worlds[frame.lang];
    const key = `${frame.lang}:${frame.who}`;
    pages[key] ??= await signIn(browser, frame.lang, world[frame.who]);
    const page = pages[key];

    await page.setViewportSize({ width: 1280, height: frame.height ?? 900 });
    await open(page, frame.path(world));
    const target = path.join(OUT, frame.file);
    await shoot(page, frame, target);

    const size = fs.statSync(target).size;
    console.log(`${frame.file}: ${Math.round(size / 1024)} KB`);
    if (size > MAX_BYTES) {
      throw new Error(`${frame.file} is ${size} bytes, over ${MAX_BYTES}: lower SHOTS_SCALE`);
    }
  }
} finally {
  await browser.close();
}
