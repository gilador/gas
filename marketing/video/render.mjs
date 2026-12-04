import { spawn } from 'node:child_process';
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const SIZES = { square: [1080, 1080], wide: [1920, 1080] };
const FPS = 30;
const DURATION_MS = 20000;
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';

const name = process.argv[2];
if (!SIZES[name]) {
  console.error(`usage: node render.mjs <${Object.keys(SIZES).join('|')}>`);
  process.exit(1);
}
const [width, height] = SIZES[name];
const here = dirname(fileURLToPath(import.meta.url));
const atIdx = process.argv.indexOf('--at');
const previewTimes = atIdx > 0 ? process.argv[atIdx + 1].split(',').map(Number) : null;
const outDir = join(here, 'out', previewTimes ? `preview-${name}` : `frames-${name}`);
rmSync(outDir, { recursive: true, force: true });
mkdirSync(outDir, { recursive: true });

const freePort = () =>
  new Promise((resolve, reject) => {
    const srv = createServer();
    srv.on('error', reject);
    srv.listen(0, '127.0.0.1', () => {
      const { port } = srv.address();
      srv.close(() => resolve(port));
    });
  });

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const port = await freePort();
const profile = mkdtempSync(join(tmpdir(), 'gas-video-'));
const chrome = spawn(
  CHROME,
  [
    '--headless=new',
    `--remote-debugging-port=${port}`,
    `--user-data-dir=${profile}`,
    '--hide-scrollbars',
    '--disable-gpu',
    '--force-device-scale-factor=1',
    '--no-first-run',
    '--no-default-browser-check',
    '--use-mock-keychain',
    '--password-store=basic',
    '--disable-extensions',
    '--allow-file-access-from-files',
    'about:blank',
  ],
  { stdio: 'ignore' },
);

let ws;
const cleanup = () => {
  try { ws?.close(); } catch {}
  try { chrome.kill('SIGKILL'); } catch {}
  try { rmSync(profile, { recursive: true, force: true }); } catch {}
};
process.on('SIGINT', () => { cleanup(); process.exit(130); });

try {
  let target;
  for (let i = 0; i < 100 && !target; i++) {
    try {
      const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
      target = list.find((t) => t.type === 'page');
    } catch {}
    if (!target) await sleep(100);
  }
  if (!target) throw new Error('Chrome did not start');

  ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => {
    ws.onopen = resolve;
    ws.onerror = () => reject(new Error('CDP connection failed'));
  });

  let nextId = 1;
  const pending = new Map();
  const waiters = [];
  ws.onmessage = (ev) => {
    const msg = JSON.parse(ev.data);
    if (msg.id && pending.has(msg.id)) {
      const { resolve, reject } = pending.get(msg.id);
      pending.delete(msg.id);
      msg.error ? reject(new Error(msg.error.message)) : resolve(msg.result);
    } else if (msg.method) {
      for (const w of waiters.splice(0)) (w.method === msg.method ? w.resolve(msg.params) : waiters.push(w));
    }
  };
  const send = (method, params = {}) =>
    new Promise((resolve, reject) => {
      const id = nextId++;
      pending.set(id, { resolve, reject });
      ws.send(JSON.stringify({ id, method, params }));
    });
  const once = (method) => new Promise((resolve) => waiters.push({ method, resolve }));
  const evaluate = async (expression) => {
    const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
    return r.result.value;
  };

  await send('Page.enable');
  await send('Runtime.enable');
  await send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: false });
  await send('Emulation.setDefaultBackgroundColorOverride', { color: { r: 8, g: 9, b: 12, a: 1 } });
  const url = pathToFileURL(join(here, 'video.html')).href + `?w=${width}&h=${height}`;
  const loaded = once('Page.loadEventFired');
  await send('Page.navigate', { url });
  await loaded;
  await evaluate('document.fonts.ready.then(() => window.ready === true)');

  if (previewTimes) {
    for (const ms of previewTimes) {
      await evaluate(`seek(${ms})`);
      const { data } = await send('Page.captureScreenshot', { format: 'png', fromSurface: true });
      writeFileSync(join(outDir, `${String(ms).padStart(5, '0')}.png`), Buffer.from(data, 'base64'));
    }
    console.log(`${name}: previews in ${outDir}`);
  }
  const frames = previewTimes ? 0 : Math.round((DURATION_MS / 1000) * FPS);
  for (let f = 0; f < frames; f++) {
    await evaluate(`seek(${(f * 1000) / FPS})`);
    const { data } = await send('Page.captureScreenshot', { format: 'png', fromSurface: true });
    writeFileSync(join(outDir, `${String(f + 1).padStart(6, '0')}.png`), Buffer.from(data, 'base64'));
    if ((f + 1) % 100 === 0) console.log(`${name}: ${f + 1}/${frames}`);
  }
  if (!previewTimes) console.log(`${name}: ${frames} frames in ${outDir}`);
} finally {
  cleanup();
}
