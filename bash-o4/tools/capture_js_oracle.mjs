// Capture the jcmd JS oracle's --first-frame still in Brave + SwiftShader.
//
//   JCMD_URL=http://127.0.0.1:PORT/www/ VIEW_W=320 \
//     node capture_js_oracle.mjs OUT.ppm
//
// The page is jcmd's own shell; this types the game's --first-frame command
// into the terminal, waits for the game to say it wrote the frame, then reads
// the presented canvas through readPixels. No jcmd file is modified.
//
// Playwright-core is resolved from PW_CORE (default: the jcmd checkout's
// node_modules) and the browser from BRAVE (default /opt/brave.com/brave/brave).
import { writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const PW = process.env.PW_CORE || '/home/john/src/jcmd/node_modules/playwright-core';
const BRAVE = process.env.BRAVE || '/opt/brave.com/brave/brave';
const { chromium } = require(PW);

const OUT = process.argv[2];
const VIEW_W = parseInt(process.env.VIEW_W || '320', 10);
const URL = process.env.JCMD_URL;
if (!OUT || !URL) {
  console.error('usage: JCMD_URL=http://host:port/www/ node capture_js_oracle.mjs OUT.ppm');
  process.exit(2);
}
// The page sizes its canvas to 3/4 of the window; 4:3 keeps the frame square
// in the same aspect as the game's display ladder.
const WIN_W = Math.round(VIEW_W * 4 / 3);
const WIN_H = parseInt(process.env.WIN_H || String(VIEW_W), 10);

const browser = await chromium.launch({
  headless: true,
  executablePath: BRAVE,
  args: ['--no-sandbox', '--disable-dev-shm-usage',
         '--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader'],
});
const page = await browser.newPage({ viewport: { width: WIN_W, height: WIN_H } });
page.on('pageerror', (e) => console.error('[pageerror]', String(e).slice(0, 300)));
await page.goto(URL, { waitUntil: 'load', timeout: 60000 });
await page.waitForSelector('#hidden-input', { state: 'attached', timeout: 30000 });
await page.waitForTimeout(1500);
await page.evaluate(() => document.getElementById('hidden-input').focus());
await page.keyboard.type(`MIMEcroft.sh --first-frame /tmp/oracle.png --view ${VIEW_W}`);
await page.keyboard.press('Enter');

let wrote = false;
for (let i = 0; i < 600; i++) {
  await page.waitForTimeout(500);
  const text = await page.evaluate(() => document.getElementById('terminal')?.innerText || '');
  if (/first-frame: wrote/.test(text)) { wrote = true; break; }
}
if (!wrote) { console.error('the game never wrote its first frame'); await browser.close(); process.exit(1); }

const cap = await page.evaluate(() => {
  const c = document.querySelector('canvas');
  if (!c) return null;
  const gl = c.getContext('webgl') || c.getContext('webgl2');
  if (!gl) return null;
  const w = c.width, h = c.height;
  const px = new Uint8Array(w * h * 4);
  gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, px);
  let s = '';
  const chunk = 0x8000;
  for (let i = 0; i < px.length; i += chunk) s += String.fromCharCode.apply(null, px.subarray(i, i + chunk));
  return { w, h, b64: btoa(s), renderer: gl.getParameter(gl.RENDERER) };
});
if (!cap) { console.error('no canvas/gl after the run'); await browser.close(); process.exit(2); }
console.error(`canvas ${cap.w}x${cap.h} renderer ${cap.renderer}`);
const rgba = Buffer.from(cap.b64, 'base64');
const hdr = Buffer.from(`P6\n${cap.w} ${cap.h}\n255\n`);
const pix = Buffer.alloc(cap.w * cap.h * 3);
for (let y = 0; y < cap.h; y++)
  for (let x = 0; x < cap.w; x++) {
    const s = ((cap.h - 1 - y) * cap.w + x) * 4, d = (y * cap.w + x) * 3;
    pix[d] = rgba[s]; pix[d + 1] = rgba[s + 1]; pix[d + 2] = rgba[s + 2];
  }
writeFileSync(OUT, Buffer.concat([hdr, pix]));
console.error(`wrote ${OUT} (${cap.w}x${cap.h})`);
await browser.close();
