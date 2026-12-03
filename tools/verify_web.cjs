#!/usr/bin/env node
'use strict';

const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');
const zlib = require('zlib');

const IOS_SAFARI_UA =
  'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 ' +
  '(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.wasm': 'application/wasm',
  '.pck': 'application/octet-stream',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.css': 'text/css; charset=utf-8',
  '.ico': 'image/x-icon',
};

function parseArgs(argv) {
  const opts = {
    distDir: path.resolve(process.cwd(), 'dist/web'),
    shotsDir: path.resolve(process.cwd(), 'dist/web-verify-screenshots'),
    timeoutMs: 90000,
  };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--dist' && i + 1 < argv.length) {
      opts.distDir = path.resolve(argv[++i]);
    } else if (arg === '--shots-dir' && i + 1 < argv.length) {
      opts.shotsDir = path.resolve(argv[++i]);
    } else if (arg === '--no-shots') {
      opts.shotsDir = null;
    } else if (arg === '--timeout-ms' && i + 1 < argv.length) {
      opts.timeoutMs = Number(argv[++i]);
    } else if (arg === '-h' || arg === '--help') {
      console.log(
        'Usage: node tools/verify_web.cjs [--dist DIR] [--shots-dir DIR | --no-shots] [--timeout-ms MS]'
      );
      process.exit(0);
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  return opts;
}

function resolvePlaywright() {
  const candidates = [];
  if (process.env.PLAYWRIGHT_PATH) {
    candidates.push(process.env.PLAYWRIGHT_PATH);
  }
  if (process.env.PLAYWRIGHT_NODE_PATH) {
    candidates.push(process.env.PLAYWRIGHT_NODE_PATH);
  }
  if (process.env.NODE_PATH) {
    for (const entry of process.env.NODE_PATH.split(path.delimiter)) {
      if (entry) candidates.push(entry);
    }
  }
  candidates.push(
    path.resolve(process.cwd(), 'node_modules'),
    path.resolve(__dirname, '..', 'node_modules')
  );
  try {
    const globalRoot = execFileSync('npm', ['root', '-g'], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
    }).trim();
    if (globalRoot) candidates.push(globalRoot);
  } catch (_) {
    // Ignore npm lookup failure in restricted environments.
  }

  for (const base of candidates) {
    for (const pkg of ['playwright', 'playwright-core']) {
      const target = base.endsWith(pkg) ? base : path.join(base, pkg);
      if (fs.existsSync(target)) {
        return require(target);
      }
    }
  }
  try {
    return require('playwright');
  } catch (_) {
    return require('playwright-core');
  }
}

function resolveChromiumExecutable(pw) {
  const envExec = process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH;
  if (envExec && fs.existsSync(envExec)) {
    return envExec;
  }
  if (pw && pw.chromium && typeof pw.chromium.executablePath === 'function') {
    const defaultExec = pw.chromium.executablePath();
    if (defaultExec && fs.existsSync(defaultExec)) {
      return defaultExec;
    }
  }
  const cacheDir = path.join(os.homedir(), '.cache', 'ms-playwright');
  if (fs.existsSync(cacheDir)) {
    const entries = fs
      .readdirSync(cacheDir)
      .filter((d) => d.startsWith('chromium-'))
      .sort()
      .reverse();
    for (const entry of entries) {
      for (const rel of ['chrome-linux64/chrome', 'chrome-linux/chrome']) {
        const candidate = path.join(cacheDir, entry, rel);
        if (fs.existsSync(candidate)) {
          return candidate;
        }
      }
    }
  }
  throw new Error('Unable to locate headless Chromium executable for Playwright.');
}

function startStaticServer(distDir, { coopCoep = false } = {}) {
  const rootReal = fs.realpathSync(distDir);
  return new Promise((resolve, reject) => {
    const server = http.createServer((req, res) => {
      const rawUrl = req.url || '/';
      const urlPath = rawUrl.split('?')[0];
      let decoded;
      try {
        decoded = decodeURIComponent(urlPath);
      } catch (_) {
        res.writeHead(400, { 'Content-Type': 'text/plain' });
        res.end('Bad Request');
        return;
      }
      const relPath =
        decoded === '/' || decoded === ''
          ? 'index.html'
          : decoded.endsWith('/')
            ? `${decoded.replace(/^\/+/, '')}index.html`
            : decoded.replace(/^\/+/, '');
      const candidate = path.resolve(rootReal, relPath);
      if (candidate !== rootReal && !candidate.startsWith(rootReal + path.sep)) {
        res.writeHead(403, { 'Content-Type': 'text/plain' });
        res.end('Forbidden');
        return;
      }
      if (!fs.existsSync(candidate) || !fs.statSync(candidate).isFile()) {
        if (urlPath === '/favicon.ico') {
          res.writeHead(204, { 'Cache-Control': 'no-cache' });
          res.end();
          return;
        }
        res.writeHead(404, { 'Content-Type': 'text/plain' });
        res.end('Not found');
        return;
      }
      const ext = path.extname(candidate).toLowerCase();
      const stat = fs.statSync(candidate);
      const headers = {
        'Content-Type': MIME_TYPES[ext] || 'application/octet-stream',
        'Content-Length': stat.size,
        // Use no-cache (not no-store) with explicit Content-Length so Chromium does not
        // emit net::ERR_ABORTED when Godot's Preloader clones streaming .wasm Responses.
        'Cache-Control': 'no-cache',
      };
      if (coopCoep) {
        headers['Cross-Origin-Opener-Policy'] = 'same-origin';
        headers['Cross-Origin-Embedder-Policy'] = 'require-corp';
        headers['Cross-Origin-Resource-Policy'] = 'same-origin';
      }
      res.writeHead(200, headers);
      fs.createReadStream(candidate).pipe(res);
    });
    server.on('error', reject);
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({ server, port: addr.port });
    });
  });
}

function paethPredictor(a, b, c) {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

function analyzePngBuffer(pngBuf) {
  const sig = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  if (pngBuf.length < 32 || !pngBuf.subarray(0, 8).equals(sig)) {
    throw new Error('Buffer is not a valid PNG screenshot');
  }
  let offset = 8;
  let width = 0;
  let height = 0;
  let bitDepth = 0;
  let colorType = 0;
  const idatChunks = [];
  while (offset + 8 <= pngBuf.length) {
    const length = pngBuf.readUInt32BE(offset);
    const type = pngBuf.subarray(offset + 4, offset + 8).toString('ascii');
    const data = pngBuf.subarray(offset + 8, offset + 8 + length);
    if (type === 'IHDR') {
      width = data.readUInt32BE(0);
      height = data.readUInt32BE(4);
      bitDepth = data[8];
      colorType = data[9];
    } else if (type === 'IDAT') {
      idatChunks.push(data);
    } else if (type === 'IEND') {
      break;
    }
    offset += 12 + length;
  }
  if (bitDepth !== 8 || (colorType !== 2 && colorType !== 6)) {
    throw new Error(`Unsupported PNG format: bitDepth=${bitDepth} colorType=${colorType}`);
  }
  const bpp = colorType === 6 ? 4 : 3;
  const stride = width * bpp;
  const raw = zlib.inflateSync(Buffer.concat(idatChunks));
  const decoded = Buffer.alloc(height * stride);
  for (let y = 0; y < height; y += 1) {
    const filter = raw[y * (stride + 1)];
    const rowIn = y * (stride + 1) + 1;
    const rowOut = y * stride;
    for (let x = 0; x < stride; x += 1) {
      const val = raw[rowIn + x];
      const a = x >= bpp ? decoded[rowOut + x - bpp] : 0;
      const b = y > 0 ? decoded[rowOut - stride + x] : 0;
      const c = x >= bpp && y > 0 ? decoded[rowOut - stride + x - bpp] : 0;
      let recon = val;
      if (filter === 1) recon = (val + a) & 0xff;
      else if (filter === 2) recon = (val + b) & 0xff;
      else if (filter === 3) recon = (val + ((a + b) >> 1)) & 0xff;
      else if (filter === 4) recon = (val + paethPredictor(a, b, c)) & 0xff;
      decoded[rowOut + x] = recon;
    }
  }

  const colors = new Set();
  let minLuma = 255;
  let maxLuma = 0;
  let nonBlackCount = 0;
  let sampleCount = 0;
  const stepX = Math.max(1, Math.floor(width / 40));
  const stepY = Math.max(1, Math.floor(height / 30));
  for (let y = 0; y < height; y += stepY) {
    for (let x = 0; x < width; x += stepX) {
      const idx = y * stride + x * bpp;
      const r = decoded[idx];
      const g = decoded[idx + 1];
      const b = decoded[idx + 2];
      colors.add(`${r >> 3},${g >> 3},${b >> 3}`);
      const luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      if (luma > 8) nonBlackCount += 1;
      sampleCount += 1;
      if (luma < minLuma) minLuma = luma;
      if (luma > maxLuma) maxLuma = luma;
    }
  }
  return {
    width,
    height,
    distinctBuckets: colors.size,
    lumaSpread: Math.round((maxLuma - minLuma) * 100) / 100,
    nonBlackFraction: Math.round((nonBlackCount / Math.max(1, sampleCount)) * 1000) / 1000,
  };
}

function assert(cond, msg) {
  if (!cond) {
    throw new Error(`Assertion failed: ${msg}`);
  }
}

async function waitFrames(page, ms = 450) {
  await page.evaluate(
    () => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)))
  );
  if (ms > 0) {
    await page.waitForTimeout(ms);
  }
}

async function captureAndVerify(page, shotsDir, filename) {
  const buf = await page.screenshot({ type: 'png' });
  const stats = analyzePngBuffer(buf);
  assert(
    stats.distinctBuckets >= 12,
    `${filename} looks blank/uniform (${stats.distinctBuckets} distinct color buckets)`
  );
  assert(
    stats.lumaSpread >= 25,
    `${filename} has insufficient contrast spread (${stats.lumaSpread})`
  );
  assert(
    stats.nonBlackFraction >= 0.25,
    `${filename} appears mostly black (${stats.nonBlackFraction})`
  );
  if (shotsDir) {
    fs.mkdirSync(shotsDir, { recursive: true });
    fs.writeFileSync(path.join(shotsDir, filename), buf);
  }
  return { buf, stats };
}

function attachPageGuards(page, originPrefix) {
  const consoleErrors = [];
  const pageErrors = [];
  const httpErrors = [];
  const requestFailures = [];
  const externalRequests = [];
  let navigationCount = 0;

  page.on('framenavigated', (frame) => {
    if (frame === page.mainFrame()) {
      navigationCount += 1;
    }
  });
  page.on('pageerror', (err) => {
    pageErrors.push(err.message || String(err));
  });
  page.on('console', (msg) => {
    if (msg.type() === 'error') {
      consoleErrors.push(msg.text());
    }
  });
  page.on('requestfailed', (req) => {
    const errText = req.failure() ? req.failure().errorText : 'unknown';
    requestFailures.push(`${req.url()} (${errText})`);
  });
  page.on('response', (res) => {
    if (res.status() >= 400) {
      httpErrors.push(`http_${res.status()}: ${res.url()}`);
    }
  });

  const routePromise = page.route('**/*', (route) => {
    const url = route.request().url();
    if (
      url.startsWith(originPrefix) ||
      url.startsWith('data:') ||
      url.startsWith('blob:')
    ) {
      return route.continue();
    }
    externalRequests.push(url);
    return route.abort();
  });

  return {
    ready: routePromise,
    getNavigationCount: () => navigationCount,
    assertClean: (passLabel) => {
      assert(
        externalRequests.length === 0,
        `${passLabel}: external network requests detected: ${externalRequests.join(', ')}`
      );
      assert(
        pageErrors.length === 0,
        `${passLabel}: page errors recorded:\n${pageErrors.join('\n')}`
      );
      assert(
        consoleErrors.length === 0,
        `${passLabel}: console.error recorded:\n${consoleErrors.join('\n')}`
      );
      assert(
        httpErrors.length === 0,
        `${passLabel}: HTTP >= 400 responses:\n${httpErrors.join('\n')}`
      );
      assert(
        requestFailures.length === 0,
        `${passLabel}: failed requests:\n${requestFailures.join('\n')}`
      );
    },
    counts: () => ({
      consoleErrors: consoleErrors.length,
      pageErrors: pageErrors.length,
      httpErrors: httpErrors.length,
      requestFailures: requestFailures.length,
      externalRequests: externalRequests.length,
    }),
  };
}

async function waitForSimulationReady(page, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const status = await page.evaluate(() => {
        const boot = window.__LIVING_SETTLEMENT_BOOT__ || null;
        const sim = window.__LIVING_SETTLEMENT__ || null;
        return {
          bootError: boot ? boot.error : null,
          ready: Boolean(sim && sim.ready === true),
        };
      });
      if (status.bootError) {
        throw new Error(`Boot shell reported error: ${status.bootError}`);
      }
      if (status.ready) {
        return;
      }
    } catch (err) {
      const msg = err && err.message ? err.message : String(err);
      if (
        !msg.includes('Execution context was destroyed') &&
        !msg.includes('Cannot find context') &&
        !msg.includes('Target page, context or browser has been closed')
      ) {
        throw err;
      }
    }
    await page.waitForTimeout(250);
  }
  throw new Error(`Timed out after ${timeoutMs}ms waiting for window.__LIVING_SETTLEMENT__.ready === true`);
}

async function runPassA_iOSSafariST(browser, plainPort, opts) {
  const origin = `http://127.0.0.1:${plainPort}/`;
  const context = await browser.newContext({
    viewport: { width: 430, height: 932 },
    userAgent: IOS_SAFARI_UA,
    hasTouch: true,
    isMobile: true,
    deviceScaleFactor: 2,
  });
  try {
    const page = await context.newPage();
    const guards = attachPageGuards(page, origin);
    await guards.ready;

    await page.goto(origin, { waitUntil: 'domcontentloaded', timeout: opts.timeoutMs });

    const headers = await page.evaluate(async (url) => {
      const resp = await fetch(url);
      return {
        coop: resp.headers.get('cross-origin-opener-policy'),
        coep: resp.headers.get('cross-origin-embedder-policy'),
      };
    }, origin);
    assert(
      headers.coop === null && headers.coep === null,
      `Pass A: plain HTTP server must not send COOP/COEP headers (got ${JSON.stringify(headers)})`
    );

    await waitForSimulationReady(page, opts.timeoutMs);
    await waitFrames(page, 600);

    const navCount = guards.getNavigationCount();
    assert(navCount === 1, `Pass A: expected navigationCount === 1 (no reload loop), got ${navCount}`);

    const boot = await page.evaluate(() => ({ ...window.__LIVING_SETTLEMENT_BOOT__ }));
    const state = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(boot.mode === 'st', `Pass A: expected boot.mode === "st", got ${JSON.stringify(boot)}`);
    assert(boot.isIOS === true, `Pass A: expected boot.isIOS === true, got ${JSON.stringify(boot)}`);
    assert(
      boot.crossOriginIsolated === false,
      `Pass A: expected crossOriginIsolated === false on plain HTTP iOS, got ${boot.crossOriginIsolated}`
    );
    assert(boot.error === null, `Pass A: unexpected boot.error: ${boot.error}`);
    assert(state.ready === true, 'Pass A: expected window.__LIVING_SETTLEMENT__.ready === true');
    assert(
      state.mobileHudVisible === true,
      `Pass A: expected mobileHudVisible === true on iPhone 15 Pro Max UA, got ${state.mobileHudVisible}`
    );

    const shot = await captureAndVerify(page, opts.shotsDir, 'passA-ios-safari-st.png');
    guards.assertClean('Pass A (iOS Safari ST)');

    return {
      pass: 'A_iOS_Safari_ST',
      navigationCount: navCount,
      boot,
      mobileHudVisible: state.mobileHudVisible,
      qualityTier: state.qualityTier,
      screenshotStats: shot.stats,
      errors: guards.counts(),
    };
  } finally {
    await context.close();
  }
}

async function runPassB_PlainHttpDesktopCoiGuard(browser, plainPort, opts) {
  const origin = `http://127.0.0.1:${plainPort}/`;

  // Sub-pass B1: Fresh desktop browser on plain HTTP — registers coi-serviceworker once (<= 2 navigations)
  // and cleanly boots MT (if SW activates COI) or falls back to ST without looping.
  let b1Result;
  const ctx1 = await browser.newContext({ viewport: { width: 1280, height: 720 } });
  try {
    const page = await ctx1.newPage();
    const guards = attachPageGuards(page, origin);
    await guards.ready;

    await page.goto(origin, { waitUntil: 'domcontentloaded', timeout: opts.timeoutMs });
    await waitForSimulationReady(page, opts.timeoutMs);
    await waitFrames(page, 450);

    const navCount = guards.getNavigationCount();
    assert(
      navCount >= 1 && navCount <= 2,
      `Pass B1: expected navigationCount <= 2 (1-reload guard), got ${navCount}`
    );

    const boot = await page.evaluate(() => ({ ...window.__LIVING_SETTLEMENT_BOOT__ }));
    const state = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(boot.error === null, `Pass B1: unexpected boot.error: ${boot.error}`);
    assert(state.ready === true, 'Pass B1: expected ready === true');
    if (boot.crossOriginIsolated) {
      assert(boot.mode === 'mt', `Pass B1: crossOriginIsolated=true should boot "mt", got ${boot.mode}`);
    } else {
      assert(boot.mode === 'st', `Pass B1: crossOriginIsolated=false should boot "st", got ${boot.mode}`);
    }

    guards.assertClean('Pass B1 (Desktop Plain HTTP COI SW)');
    b1Result = {
      navigationCount: navCount,
      boot,
      errors: guards.counts(),
    };
  } finally {
    await ctx1.close();
  }

  // Sub-pass B2: Pre-set 1-reload guard flag in sessionStorage on plain HTTP — must NEVER reload again
  // and must immediately fall back to ST with navigationCount === 1.
  let b2Result;
  const ctx2 = await browser.newContext({ viewport: { width: 1280, height: 720 } });
  try {
    await ctx2.addInitScript(() => {
      try {
        window.sessionStorage.setItem('lss_coi_attempted', '1');
      } catch (_) {
        // Ignore storage restrictions.
      }
    });
    const page = await ctx2.newPage();
    const guards = attachPageGuards(page, origin);
    await guards.ready;

    await page.goto(origin, { waitUntil: 'domcontentloaded', timeout: opts.timeoutMs });
    await waitForSimulationReady(page, opts.timeoutMs);
    await waitFrames(page, 450);

    const navCount = guards.getNavigationCount();
    assert(
      navCount === 1,
      `Pass B2: 1-reload guard tripped must NOT reload again (got navigationCount=${navCount})`
    );
    const boot = await page.evaluate(() => ({ ...window.__LIVING_SETTLEMENT_BOOT__ }));
    const state = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(boot.mode === 'st', `Pass B2: expected fallback mode === "st", got ${JSON.stringify(boot)}`);
    assert(
      boot.reloadGuardTripped === true,
      `Pass B2: expected reloadGuardTripped === true, got ${JSON.stringify(boot)}`
    );
    assert(boot.error === null, `Pass B2: unexpected boot.error: ${boot.error}`);
    assert(state.ready === true, 'Pass B2: expected ready === true');

    guards.assertClean('Pass B2 (Desktop 1-Reload Guard Fallback)');
    b2Result = {
      navigationCount: navCount,
      boot,
      errors: guards.counts(),
    };
  } finally {
    await ctx2.close();
  }

  // Sub-pass B3: Blocked/throwing sessionStorage on plain HTTP — must NEVER register SW or reload,
  // must set reloadGuardTripped === true, and must boot ST cleanly with navigationCount === 1.
  let b3Result;
  const ctx3 = await browser.newContext({ viewport: { width: 1280, height: 720 } });
  try {
    const page = await ctx3.newPage();
    await page.addInitScript(() => {
      Object.defineProperty(window, 'sessionStorage', {
        configurable: true,
        get() {
          throw new DOMException('Blocked sessionStorage (hardened privacy mode)', 'SecurityError');
        },
      });
    });
    const guards = attachPageGuards(page, origin);
    await guards.ready;

    await page.goto(origin, { waitUntil: 'domcontentloaded', timeout: opts.timeoutMs });
    await waitForSimulationReady(page, opts.timeoutMs);
    await waitFrames(page, 450);

    const navCount = guards.getNavigationCount();
    assert(
      navCount === 1,
      `Pass B3: blocked sessionStorage must NOT reload (got navigationCount=${navCount})`
    );
    const boot = await page.evaluate(() => ({ ...window.__LIVING_SETTLEMENT_BOOT__ }));
    const state = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(boot.mode === 'st', `Pass B3: expected fallback mode === "st", got ${JSON.stringify(boot)}`);
    assert(
      boot.reloadGuardTripped === true,
      `Pass B3: expected reloadGuardTripped === true, got ${JSON.stringify(boot)}`
    );
    assert(boot.error === null, `Pass B3: unexpected boot.error: ${boot.error}`);
    assert(state.ready === true, 'Pass B3: expected ready === true');

    guards.assertClean('Pass B3 (Desktop Blocked sessionStorage Fallback)');
    b3Result = {
      navigationCount: navCount,
      boot,
      errors: guards.counts(),
    };
  } finally {
    await ctx3.close();
  }

  return {
    pass: 'B_Desktop_Plain_HTTP_COI_Guard',
    coiServiceWorkerUpgrade: b1Result,
    reloadGuardFallback: b2Result,
    blockedSessionStorageFallback: b3Result,
  };
}

async function runPassC_IsolatedDesktopMT(browser, isolatedPort, opts) {
  const origin = `http://127.0.0.1:${isolatedPort}/`;
  const context = await browser.newContext({ viewport: { width: 1280, height: 720 } });
  try {
    const page = await context.newPage();
    const guards = attachPageGuards(page, origin);
    await guards.ready;

    await page.goto(origin, { waitUntil: 'domcontentloaded', timeout: opts.timeoutMs });

    const headers = await page.evaluate(async (url) => {
      const resp = await fetch(url);
      return {
        coop: resp.headers.get('cross-origin-opener-policy'),
        coep: resp.headers.get('cross-origin-embedder-policy'),
      };
    }, origin);
    assert(
      headers.coop === 'same-origin' && headers.coep === 'require-corp',
      `Pass C: isolated server must send COOP/COEP headers (got ${JSON.stringify(headers)})`
    );

    await waitForSimulationReady(page, opts.timeoutMs);
    await waitFrames(page, 600);

    const navCount = guards.getNavigationCount();
    assert(navCount === 1, `Pass C: expected navigationCount === 1 on pre-isolated server, got ${navCount}`);

    const boot = await page.evaluate(() => ({ ...window.__LIVING_SETTLEMENT_BOOT__ }));
    assert(
      boot.crossOriginIsolated === true,
      `Pass C: expected crossOriginIsolated === true, got ${JSON.stringify(boot)}`
    );
    assert(boot.mode === 'mt', `Pass C: expected boot.mode === "mt", got ${JSON.stringify(boot)}`);
    assert(boot.error === null, `Pass C: unexpected boot.error: ${boot.error}`);

    const canvasBox = await page.locator('#canvas').boundingBox();
    assert(
      canvasBox && canvasBox.width >= 800 && canvasBox.height >= 500,
      `Pass C: unexpected canvas box: ${JSON.stringify(canvasBox)}`
    );

    const initialState = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(initialState.ready === true, 'Pass C: ready must be true');
    assert(initialState.cameraMode === 'third_person', `Pass C: expected third_person, got ${initialState.cameraMode}`);
    assert(initialState.mobileHudVisible === false, `Pass C: desktop mobileHudVisible must be false`);

    // 0. Client-side Web Speech bridge + Keyboard-Only boot default (Review Focus #1)
    const voiceBridgeInfo = await page.evaluate(() => {
      const v = window.__LIVING_SETTLEMENT_VOICE__;
      if (!v || typeof v !== 'object') return null;
      return {
        sttSupported: typeof v.sttSupported === 'boolean' ? v.sttSupported : null,
        ttsSupported: typeof v.ttsSupported === 'boolean' ? v.ttsSupported : null,
        isListening: v.isListening,
        isSpeaking: v.isSpeaking,
        hasStartListening: typeof v.startListening === 'function',
        hasStopListening: typeof v.stopListening === 'function',
        hasSpeak: typeof v.speak === 'function',
        hasStopSpeaking: typeof v.stopSpeaking === 'function',
      };
    });
    assert(
      voiceBridgeInfo &&
        typeof voiceBridgeInfo.sttSupported === 'boolean' &&
        typeof voiceBridgeInfo.ttsSupported === 'boolean' &&
        voiceBridgeInfo.hasStartListening &&
        voiceBridgeInfo.hasStopListening &&
        voiceBridgeInfo.hasSpeak &&
        voiceBridgeInfo.hasStopSpeaking &&
        voiceBridgeInfo.isListening === false &&
        voiceBridgeInfo.isSpeaking === false,
      `Pass C: window.__LIVING_SETTLEMENT_VOICE__ missing or invalid on boot: ${JSON.stringify(voiceBridgeInfo)}`
    );
    assert(
      initialState.voiceSettings &&
        initialState.voiceSettings.stt_enabled === false &&
        initialState.voiceSettings.tts_enabled === false &&
        initialState.ttsSpokenCount === 0,
      `Pass C: expected Keyboard-Only boot default (stt=false, tts=false, ttsSpokenCount=0), got ${JSON.stringify({
        voiceSettings: initialState.voiceSettings,
        ttsSpokenCount: initialState.ttsSpokenCount,
      })}`
    );

    const thirdPersonShot = await captureAndVerify(page, opts.shotsDir, 'passC-01-desktop-mt-third-person.png');

    // 1. Camera toggle: third_person -> first_person -> third_person
    const cam1 = await page.evaluate(() => window.__LIVING_SETTLEMENT__.toggleCamera());
    const stateAfterCam1 = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(cam1 === 'first_person' && stateAfterCam1.cameraMode === 'first_person', `Pass C: expected first_person, got ${cam1}`);
    await waitFrames(page, 400);
    const firstPersonShot = await captureAndVerify(page, opts.shotsDir, 'passC-02-first-person.png');
    assert(
      !thirdPersonShot.buf.equals(firstPersonShot.buf),
      'Pass C: 1st-person screenshot must visually differ from 3rd-person screenshot'
    );
    const cam2 = await page.evaluate(() => window.__LIVING_SETTLEMENT__.toggleCamera());
    assert(cam2 === 'third_person', `Pass C: expected third_person after 2nd toggle, got ${cam2}`);

    // 2. Grow Console extreme setting (Review Focus #3): 45 C + 4h fast-forward -> crop_heat_stress & cropHealthPct < 100
    const openedGrow = await page.evaluate(() => window.__LIVING_SETTLEMENT__.openPanel('grow'));
    assert(openedGrow === true, `Pass C: openPanel("grow") failed (${openedGrow})`);
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.setGrowTemp(45));
    const ffRes = await page.evaluate(() => window.__LIVING_SETTLEMENT__.fastForward(4, false));
    assert(
      ffRes && Number(ffRes.elapsed_hours) >= 3.9,
      `Pass C: fastForward(4, false) expected >= 3.9h, got ${JSON.stringify(ffRes)}`
    );
    const growState = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      growState.cropHealthPct < 100,
      `Pass C: expected cropHealthPct < 100 after 45 C x 4h, got ${growState.cropHealthPct}`
    );
    assert(
      Array.isArray(growState.activeHazards) &&
        growState.activeHazards.some((h) => h && h.id === 'crop_heat_stress'),
      `Pass C: expected crop_heat_stress hazard, got ${JSON.stringify(growState.activeHazards)}`
    );
    await waitFrames(page, 350);
    await captureAndVerify(page, opts.shotsDir, 'passC-03-grow-heat-stress.png');
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.closePanels());

    // 2b. Workshop modal visual verification (zero missing-glyph tofu boxes on Close & dMass/dPwr labels)
    const openedWorkshop = await page.evaluate(() => window.__LIVING_SETTLEMENT__.openPanel('workshop'));
    assert(openedWorkshop === true, `Pass C: openPanel("workshop") failed (${openedWorkshop})`);
    await waitFrames(page, 350);
    await captureAndVerify(page, opts.shotsDir, 'passC-05-workshop.png');
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.closePanels());

    // 3. Robot dialogue & live progress
    const followRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.sendRobotCommand('atlas-01', 'follow me')
    );
    assert(
      followRes && followRes.tool_called === 'follow_player',
      `Pass C: follow me expected tool_called=follow_player, got ${JSON.stringify(followRes)}`
    );
    const afterFollow = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      afterFollow.robotStates &&
        afterFollow.robotStates['atlas-01'] &&
        afterFollow.robotStates['atlas-01'].current_task === 'follow_player',
      `Pass C: expected atlas-01 current_task === "follow_player", got ${JSON.stringify(afterFollow.robotStates)}`
    );

    const fabRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.sendRobotCommand(
        'atlas-01',
        'report your progress on drone fabrication'
      )
    );
    assert(
      fabRes &&
        fabRes.tool_called === 'report_lab_metrics' &&
        fabRes.tool_args &&
        fabRes.tool_args.lab === 'drone_fab' &&
        typeof fabRes.reply === 'string' &&
        fabRes.reply.length > 10,
      `Pass C: drone fabrication query expected live DroneFabSim telemetry, got ${JSON.stringify(fabRes)}`
    );

    // 4. Build Mode placement: toggleBuildMode() -> placeBuildItem("hydro_rack_4tier", "underground", -16, -8, 2)
    const cashBeforeBuild = await page.evaluate(() => window.__LIVING_SETTLEMENT__.cashUsd);
    const buildOn = await page.evaluate(() => window.__LIVING_SETTLEMENT__.toggleBuildMode());
    assert(buildOn === true, `Pass C: toggleBuildMode() failed to activate (${buildOn})`);
    const placeRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.placeBuildItem('hydro_rack_4tier', 'underground', -16.0, -8.0, 2.0)
    );
    assert(
      placeRes && placeRes.ok === true,
      `Pass C: placeBuildItem("hydro_rack_4tier", "underground", -16, -8, 2) failed: ${JSON.stringify(placeRes)}`
    );
    const cashAfterBuild = await page.evaluate(() => window.__LIVING_SETTLEMENT__.cashUsd);
    assert(
      cashAfterBuild < cashBeforeBuild,
      `Pass C: expected cashUsd to decrease after build placement (${cashBeforeBuild} -> ${cashAfterBuild})`
    );
    await waitFrames(page, 350);
    await captureAndVerify(page, opts.shotsDir, 'passC-04-build-mode-placed.png');
    const buildOff = await page.evaluate(() => window.__LIVING_SETTLEMENT__.toggleBuildMode());
    assert(buildOff === false, `Pass C: toggleBuildMode() failed to deactivate (${buildOff})`);

    // 5. Milestone 2 Robot Chat Voice/Keyboard Toggles (Review Focus #1)
    const openedChat = await page.evaluate(() => window.__LIVING_SETTLEMENT__.openPanel('chat'));
    assert(openedChat === true, `Pass C: openPanel("chat") failed (${openedChat})`);
    await waitFrames(page, 350);
    const chatVoiceShot = await captureAndVerify(page, opts.shotsDir, 'passC-06-chat-voice-toggles.png');

    const voiceOnRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setVoiceSettings(true, true, 1.1)
    );
    const stateVoiceOn = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      voiceOnRes &&
        stateVoiceOn.voiceSettings &&
        stateVoiceOn.voiceSettings.stt_enabled === true &&
        stateVoiceOn.voiceSettings.tts_enabled === true &&
        Math.abs(Number(stateVoiceOn.voiceSettings.tts_rate) - 1.1) < 0.02,
      `Pass C: setVoiceSettings(true, true, 1.1) failed: ${JSON.stringify({
        voiceOnRes,
        voiceSettings: stateVoiceOn.voiceSettings,
      })}`
    );

    const voiceCmdRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.simulateVoiceInput('report bioprinting')
    );
    const stateAfterVoice = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      voiceCmdRes &&
        voiceCmdRes.ok === true &&
        typeof stateAfterVoice.lastTtsText === 'string' &&
        stateAfterVoice.lastTtsText.toLowerCase().includes('bioprinting') &&
        stateAfterVoice.ttsSpokenCount >= 1,
      `Pass C: simulateVoiceInput("report bioprinting") failed: ${JSON.stringify({
        voiceCmdRes,
        lastTtsText: stateAfterVoice.lastTtsText,
        ttsSpokenCount: stateAfterVoice.ttsSpokenCount,
      })}`
    );

    const kbRes = await page.evaluate(() => window.__LIVING_SETTLEMENT__.setKeyboardOnlyMode());
    const stateAfterKb = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      kbRes &&
        kbRes.ok === true &&
        stateAfterKb.voiceSettings &&
        stateAfterKb.voiceSettings.stt_enabled === false &&
        stateAfterKb.voiceSettings.tts_enabled === false,
      `Pass C: setKeyboardOnlyMode() failed: ${JSON.stringify({
        kbRes,
        voiceSettings: stateAfterKb.voiceSettings,
      })}`
    );

    const ttsCountBeforeKb = stateAfterKb.ttsSpokenCount;
    const kitchenReply = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.sendRobotCommand('atlas-01', 'kitchen status')
    );
    const stateAfterKitchenCmd = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      kitchenReply &&
        kitchenReply.tool_called === 'report_lab_metrics' &&
        kitchenReply.tool_args &&
        kitchenReply.tool_args.lab === 'kitchen' &&
        typeof kitchenReply.reply === 'string' &&
        kitchenReply.reply.toLowerCase().includes('kitchen') &&
        stateAfterKitchenCmd.ttsSpokenCount === ttsCountBeforeKb,
      `Pass C: keyboard kitchen status command failed or triggered TTS in Keyboard-Only mode: ${JSON.stringify({
        kitchenReply,
        ttsCountBeforeKb,
        ttsCountAfter: stateAfterKitchenCmd.ttsSpokenCount,
      })}`
    );
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.closePanels());

    // 6. Milestone 2 Zero Artificial Safety Lockouts on Bio/Care Labs (Review Focus #2)
    const bioCtrlRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setBioprintControls(400, 95, 200, false)
    );
    assert(
      bioCtrlRes && bioCtrlRes.ok === true && Math.abs(Number(bioCtrlRes.nozzle_pressure_kpa) - 400) < 0.1,
      `Pass C: setBioprintControls(400, 95, 200, false) failed: ${JSON.stringify(bioCtrlRes)}`
    );
    const diaperRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.runDiaperCycle(180, false)
    );
    assert(
      diaperRes && diaperRes.jammed === true,
      `Pass C: runDiaperCycle(180, false) expected jammed === true, got ${JSON.stringify(diaperRes)}`
    );
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.fastForward(1, false));
    const bioState = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    const bioHazardIds = Array.isArray(bioState.activeHazards)
      ? bioState.activeHazards.map((h) => h && h.id).filter(Boolean)
      : [];
    assert(
      bioHazardIds.includes('diaper_pinch_force_hazard') &&
        bioHazardIds.includes('bioprint_viability_collapse'),
      `Pass C: expected M2 lab hazards (diaper_pinch_force_hazard + bioprint_viability_collapse), got ${JSON.stringify(bioHazardIds)}`
    );
    const openedBioLabs = await page.evaluate(() => window.__LIVING_SETTLEMENT__.openPanel('bio_labs'));
    assert(openedBioLabs === true, `Pass C: openPanel("bio_labs") failed (${openedBioLabs})`);
    await waitFrames(page, 350);
    const bioLabsShot = await captureAndVerify(page, opts.shotsDir, 'passC-07-bio-labs.png');
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.closePanels());

    // 7. Milestone 2 Kitchen, Surface Activities & Multi-Day Storm Sequence (Review Focus #2 & #5)
    const preActState = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    const mealsBefore = Number(preActState.kitchenSummary && preActState.kitchenSummary.prepared_meals);
    const roverBefore =
      preActState.activitiesSummary &&
      Array.isArray(preActState.activitiesSummary.animals) &&
      preActState.activitiesSummary.animals.find((a) => a && a.id === 'rover-01');
    assert(Number.isFinite(mealsBefore), 'Pass C: missing kitchenSummary.prepared_meals');
    assert(Boolean(roverBefore), 'Pass C: missing rover-01 in activitiesSummary.animals');
    const obedienceBefore = Number(roverBefore.obedience_pct);

    const cookRes = await page.evaluate(() => window.__LIVING_SETTLEMENT__.cookMeals(2));
    const afterCook = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      cookRes &&
        cookRes.ok === true &&
        Number(afterCook.kitchenSummary && afterCook.kitchenSummary.prepared_meals) > mealsBefore,
      `Pass C: cookMeals(2) failed to increase prepared_meals (${mealsBefore} -> ${JSON.stringify(afterCook.kitchenSummary)})`
    );

    const trainRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.trainAnimal('rover-01', 'fetch')
    );
    const afterTrain = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    const roverAfter =
      afterTrain.activitiesSummary &&
      Array.isArray(afterTrain.activitiesSummary.animals) &&
      afterTrain.activitiesSummary.animals.find((a) => a && a.id === 'rover-01');
    assert(
      trainRes &&
        trainRes.ok === true &&
        roverAfter &&
        Number(roverAfter.obedience_pct) > obedienceBefore,
      `Pass C: trainAnimal("rover-01", "fetch") failed to increase obedience (${obedienceBefore} -> ${JSON.stringify(roverAfter)})`
    );

    const kickRes = await page.evaluate(() => window.__LIVING_SETTLEMENT__.kickBall(6.0));
    await waitFrames(page, 250);
    assert(
      kickRes &&
        kickRes.ok === true &&
        Array.isArray(kickRes.ball_position) &&
        kickRes.ball_position.length === 3 &&
        kickRes.ball_position.every((n) => typeof n === 'number' && Number.isFinite(n)) &&
        kickRes.ball_position[0] >= 10.0 &&
        kickRes.ball_position[0] <= 26.0 &&
        kickRes.ball_position[1] >= 0.0 &&
        kickRes.ball_position[1] <= 12.0 &&
        kickRes.ball_position[2] >= -20.0 &&
        kickRes.ball_position[2] <= -4.0,
      `Pass C: kickBall(6.0) returned invalid or out-of-bounds ball_position: ${JSON.stringify(kickRes)}`
    );

    const liftRes = await page.evaluate(() => window.__LIVING_SETTLEMENT__.performLift(220, 5));
    const afterLift = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      liftRes &&
        liftRes.ok === true &&
        afterLift.activitiesSummary &&
        afterLift.activitiesSummary.barbell_plate_pairs === 6 &&
        afterLift.activitiesSummary.gym &&
        afterLift.activitiesSummary.gym.strain_warning_active === true,
      `Pass C: performLift(220, 5) expected barbell_plate_pairs=6 & strain_warning_active=true, got ${JSON.stringify({
        liftRes,
        activitiesSummary: afterLift.activitiesSummary,
      })}`
    );

    const openedActivities = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.openPanel('activities')
    );
    assert(openedActivities === true, `Pass C: openPanel("activities") failed (${openedActivities})`);
    await waitFrames(page, 350);
    const activitiesShot = await captureAndVerify(page, opts.shotsDir, 'passC-08-activities.png');
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.closePanels());

    const stormRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.startWeatherSequence('storm_3d_fl')
    );
    const afterStorm = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      stormRes && stormRes.ok === true && afterStorm.weatherSequence === 'storm_3d_fl',
      `Pass C: startWeatherSequence("storm_3d_fl") failed: ${JSON.stringify({
        stormRes,
        weatherSequence: afterStorm.weatherSequence,
      })}`
    );

    // 8. Backward-Compatible save/1 + Atomic save/2 Rollback (Review Focus #4)
    const savedJson = await page.evaluate(() => window.__LIVING_SETTLEMENT__.exportSaveJson());
    let parsedSave;
    try {
      parsedSave = JSON.parse(savedJson);
    } catch (err) {
      throw new Error(`Pass C: exportSaveJson() did not return valid JSON: ${err.message}`);
    }
    assert(
      parsedSave && parsedSave.schema === 'living-settlement-sim/save/2',
      `Pass C: exportSaveJson() expected schema "living-settlement-sim/save/2", got ${parsedSave && parsedSave.schema}`
    );
    const cashAtSave = await page.evaluate(() => window.__LIVING_SETTLEMENT__.cashUsd);

    const v1Payload = JSON.parse(savedJson);
    v1Payload.schema = 'living-settlement-sim/save/1';
    for (const m2Section of [
      'weather_sequence',
      'bio_labs',
      'kitchen',
      'recreation',
      'voice_settings',
      'telemetry_cache',
    ]) {
      delete v1Payload[m2Section];
    }
    const v1Json = JSON.stringify(v1Payload);

    // Enable STT/TTS briefly before loading save/1 to prove legacy migration restores Keyboard-Only defaults
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.setVoiceSettings(true, true, 1.2));
    const v1Load = await page.evaluate((raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw), v1Json);
    const stateAfterV1 = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      v1Load &&
        v1Load.ok === true &&
        stateAfterV1.voiceSettings &&
        stateAfterV1.voiceSettings.stt_enabled === false &&
        stateAfterV1.voiceSettings.tts_enabled === false,
      `Pass C: legacy save/1 load failed or did not restore Keyboard-Only defaults: ${JSON.stringify({
        v1Load,
        voiceSettings: stateAfterV1.voiceSettings,
      })}`
    );

    const cashBeforeBadLoad = await page.evaluate(() => window.__LIVING_SETTLEMENT__.cashUsd);
    const badLoad = await page.evaluate(() => window.__LIVING_SETTLEMENT__.loadSaveJson('{corrupt'));
    assert(
      badLoad && badLoad.ok === false,
      `Pass C: corrupt JSON load must return ok === false, got ${JSON.stringify(badLoad)}`
    );
    const badV2Load = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.loadSaveJson('{"schema":"living-settlement-sim/save/2","clock":"bad"}')
    );
    assert(
      badV2Load && badV2Load.ok === false,
      `Pass C: corrupt save/2 load must return ok === false, got ${JSON.stringify(badV2Load)}`
    );
    const cashAfterBadLoad = await page.evaluate(() => window.__LIVING_SETTLEMENT__.cashUsd);
    assert(
      Math.abs(cashAfterBadLoad - cashBeforeBadLoad) < 0.01,
      `Pass C: corrupt save altered cashUsd (${cashBeforeBadLoad} -> ${cashAfterBadLoad})`
    );
    const goodLoad = await page.evaluate((raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw), savedJson);
    assert(
      goodLoad && goodLoad.ok === true,
      `Pass C: valid save/2 reload must return ok === true, got ${JSON.stringify(goodLoad)}`
    );
    const stateAfterGoodLoad = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      Math.abs(stateAfterGoodLoad.cashUsd - cashAtSave) < 0.01 &&
        stateAfterGoodLoad.weatherSequence === 'storm_3d_fl',
      `Pass C: valid save/2 restore drifted state (cash ${cashAtSave} -> ${stateAfterGoodLoad.cashUsd}, weatherSequence=${stateAfterGoodLoad.weatherSequence})`
    );

    guards.assertClean('Pass C (Desktop COOP/COEP MT)');

    return {
      pass: 'C_Desktop_COOP_COEP_MT',
      navigationCount: navCount,
      boot,
      voiceBridge: voiceBridgeInfo,
      canvasBox,
      thirdPersonStats: thirdPersonShot.stats,
      firstPersonStats: firstPersonShot.stats,
      chatVoiceStats: chatVoiceShot.stats,
      bioLabsStats: bioLabsShot.stats,
      activitiesStats: activitiesShot.stats,
      growHeatStress: {
        cropHealthPct: growState.cropHealthPct,
        activeHazardIds: growState.activeHazards.map((h) => h.id),
      },
      robotFollowTask: afterFollow.robotStates['atlas-01'].current_task,
      droneFabReply: fabRes.reply,
      buildPlacement: {
        ok: placeRes.ok,
        instanceId: placeRes.instance_id || null,
        cashDeltaUsd: Math.round((cashAfterBuild - cashBeforeBuild) * 100) / 100,
      },
      voiceControls: {
        defaultKeyboardOnly: true,
        voiceReplySpokenCount: stateAfterVoice.ttsSpokenCount,
        lastTtsText: stateAfterVoice.lastTtsText,
        keyboardOnlySilentReply: stateAfterKitchenCmd.ttsSpokenCount === ttsCountBeforeKb,
      },
      bioLabHazards: bioHazardIds,
      activities: {
        preparedMealsAfterCook: afterCook.kitchenSummary.prepared_meals,
        roverObedienceAfterFetch: roverAfter.obedience_pct,
        ballPositionAfterKick: kickRes.ball_position,
        barbellPlatePairs: afterLift.activitiesSummary.barbell_plate_pairs,
        strainWarningActive: afterLift.activitiesSummary.gym.strain_warning_active,
        weatherSequence: afterStorm.weatherSequence,
      },
      atomicSaveLoad: {
        exportedSchema: parsedSave.schema,
        v1LegacyMigrated: v1Load.ok === true,
        corruptJsonRejected: badLoad.ok === false,
        corruptV2Rejected: badV2Load.ok === false,
        validRestored: goodLoad.ok === true,
        cashPreservedUsd: stateAfterGoodLoad.cashUsd,
      },
      errors: guards.counts(),
    };
  } finally {
    await context.close();
  }
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  const entryHtml = path.join(opts.distDir, 'index.html');
  assert(fs.existsSync(entryHtml), `Missing web bundle entrypoint: ${entryHtml}`);
  for (const required of [
    'coi-serviceworker.js',
    'st/index.wasm',
    'st/index.pck',
    'mt/index.wasm',
    'mt/index.pck',
  ]) {
    const p = path.join(opts.distDir, required);
    assert(fs.existsSync(p) && fs.statSync(p).size > 0, `Missing or empty web artifact: ${p}`);
  }

  const pw = resolvePlaywright();
  const executablePath = resolveChromiumExecutable(pw);
  const plainServer = await startStaticServer(opts.distDir, { coopCoep: false });
  const isolatedServer = await startStaticServer(opts.distDir, { coopCoep: true });

  let browser;
  try {
    browser = await pw.chromium.launch({
      headless: true,
      executablePath,
      args: [
        '--no-sandbox',
        '--disable-setuid-sandbox',
        '--disable-dev-shm-usage',
        '--use-gl=angle',
        '--use-angle=swiftshader',
        '--enable-unsafe-swiftshader',
        '--enable-webgl',
        '--ignore-gpu-blocklist',
      ],
    });

    const passA = await runPassA_iOSSafariST(browser, plainServer.port, opts);
    const passB = await runPassB_PlainHttpDesktopCoiGuard(browser, plainServer.port, opts);
    const passC = await runPassC_IsolatedDesktopMT(browser, isolatedServer.port, opts);

    console.log(
      JSON.stringify(
        {
          status: 'ok',
          distDir: opts.distDir,
          shotsDir: opts.shotsDir,
          passes: { passA, passB, passC },
        },
        null,
        2
      )
    );
  } finally {
    if (browser) {
      await browser.close();
    }
    await new Promise((resolve) => plainServer.server.close(resolve));
    await new Promise((resolve) => isolatedServer.server.close(resolve));
  }
}

main().catch((err) => {
  console.error(`ERROR: ${err.stack || err.message}`);
  process.exit(1);
});
