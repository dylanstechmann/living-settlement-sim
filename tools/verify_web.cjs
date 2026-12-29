#!/usr/bin/env node
'use strict';

const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');
const zlib = require('zlib');
const { runVisualSweep } = require('./_web_visual_sweep.cjs');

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
  '.xml': 'application/xml; charset=utf-8',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.css': 'text/css; charset=utf-8',
  '.ico': 'image/x-icon',
};

const DEFAULT_SCREENSHOT_TIMEOUT_MS = 90000;

function parseScreenshotTimeoutMs(rawValue) {
  if (rawValue === undefined || rawValue === null) {
    return DEFAULT_SCREENSHOT_TIMEOUT_MS;
  }
  const trimmed = String(rawValue).trim();
  if (trimmed === '') {
    return DEFAULT_SCREENSHOT_TIMEOUT_MS;
  }
  const parsed = Number(trimmed);
  if (!(Number.isInteger(parsed) && parsed >= 30000 && parsed <= 300000)) {
    throw new Error(
      `Invalid VERIFY_WEB_SCREENSHOT_TIMEOUT_MS=${JSON.stringify(rawValue)}: must be an integer between 30000 and 300000`
    );
  }
  return parsed;
}

const SCREENSHOT_TIMEOUT_MS = parseScreenshotTimeoutMs(process.env.VERIFY_WEB_SCREENSHOT_TIMEOUT_MS);

function parseArgs(argv) {
  const opts = {
    distDir: path.resolve(process.cwd(), 'dist/web'),
    shotsDir: undefined,
    timeoutMs: 90000,
    visualSweep: false,
  };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--dist' && i + 1 < argv.length) {
      opts.distDir = path.resolve(argv[++i]);
    } else if (arg === '--shots-dir' && i + 1 < argv.length) {
      opts.shotsDir = path.resolve(argv[++i]);
    } else if (arg === '--no-shots') {
      opts.shotsDir = null;
    } else if (arg === '--visual-sweep') {
      opts.visualSweep = true;
    } else if (arg === '--timeout-ms' && i + 1 < argv.length) {
      opts.timeoutMs = Number(argv[++i]);
    } else if (arg === '-h' || arg === '--help') {
      console.log(
        'Usage: node tools/verify_web.cjs [--visual-sweep] [--dist DIR] [--shots-dir DIR | --no-shots] [--timeout-ms MS]'
      );
      process.exit(0);
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  if (!Number.isSafeInteger(opts.timeoutMs) || opts.timeoutMs <= 0) {
    throw new Error('--timeout-ms must be a positive integer');
  }
  if (opts.shotsDir === undefined) {
    opts.shotsDir = path.resolve('dist/web-verify-screenshots', opts.visualSweep ? 'biome-sweep' : '.');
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

function analyzePngBuffer(pngBuf, sampleRegion = [0, 0, 1, 1]) {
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
  let totalLuma = 0;
  if (
    !Array.isArray(sampleRegion) ||
    sampleRegion.length !== 4 ||
    sampleRegion.some((v) => typeof v !== 'number' || !Number.isFinite(v))
  ) {
    throw new Error(`Invalid sampleRegion: ${JSON.stringify(sampleRegion)}`);
  }
  const [left, top, right, bottom] = sampleRegion;
  if (left < 0 || top < 0 || right > 1 || bottom > 1 || left >= right || top >= bottom) {
    throw new Error(`sampleRegion out of bounds: ${JSON.stringify(sampleRegion)}`);
  }
  const stepX = Math.max(1, Math.floor((right - left) * width / 40));
  const stepY = Math.max(1, Math.floor((bottom - top) * height / 30));
  for (let y = Math.floor(top * height); y < Math.ceil(bottom * height); y += stepY) {
    for (let x = Math.floor(left * width); x < Math.ceil(right * width); x += stepX) {
      const idx = y * stride + x * bpp;
      const r = decoded[idx];
      const g = decoded[idx + 1];
      const b = decoded[idx + 2];
      colors.add(`${r >> 3},${g >> 3},${b >> 3}`);
      const luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      if (luma > 8) nonBlackCount += 1;
      sampleCount += 1;
      totalLuma += luma;
      if (luma < minLuma) minLuma = luma;
      if (luma > maxLuma) maxLuma = luma;
    }
  }
  return {
    width,
    height,
    distinctBuckets: colors.size,
    lumaSpread: Math.round((maxLuma - minLuma) * 100) / 100,
    meanLuma: Math.round((totalLuma / Math.max(1, sampleCount)) * 100) / 100,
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

async function captureAndVerify(page, shotsDir, filename, sampleRegion) {
  const buf = await page.screenshot({ type: 'png', timeout: SCREENSHOT_TIMEOUT_MS });
  // Keep the frame even when its rendering check fails, so CI can show the problem.
  if (shotsDir) {
    fs.mkdirSync(shotsDir, { recursive: true });
    fs.writeFileSync(path.join(shotsDir, filename), buf);
  }
  const stats = analyzePngBuffer(buf, sampleRegion);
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
    details: (maxPerType = 20) => {
      const cap = (items) => items.slice(0, maxPerType).map((entry) => String(entry).slice(0, 300));
      const out = {};
      if (consoleErrors.length) out.consoleErrors = cap(consoleErrors);
      if (pageErrors.length) out.pageErrors = cap(pageErrors);
      if (httpErrors.length) out.httpErrors = cap(httpErrors);
      if (requestFailures.length) out.requestFailures = cap(requestFailures);
      if (externalRequests.length) out.externalRequests = cap(externalRequests);
      return out;
    },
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
    const mujocoLazyPassA = await page.evaluate(() => {
      const m = window.__LIVING_SETTLEMENT_MUJOCO__;
      return m && typeof m === 'object' ? { available: Boolean(m.available), workerStarted: Boolean(m.workerStarted) } : null;
    });
    const anthroLazyPassA = await page.evaluate(() => {
      const a = window.__LIVING_SETTLEMENT_ANTHRO__;
      return a && typeof a === 'object'
        ? {
            available: Boolean(a.available),
            workerStarted: Boolean(a.workerStarted),
            anthroLoaded: Boolean(a.anthroLoaded),
            workerFailed: Boolean(a.workerFailed),
          }
        : null;
    });
    const llmLazyPassA = await page.evaluate(() => {
      const l = window.__LIVING_SETTLEMENT_LLM__;
      return l && typeof l === 'object'
        ? {
            available: Boolean(l.available),
            workerStarted: Boolean(l.workerStarted),
            webgpuSupported: typeof l.webgpuSupported === 'boolean' ? l.webgpuSupported : null,
            browserAiSupported: typeof l.browserAiSupported === 'boolean' ? l.browserAiSupported : null,
          }
        : null;
    });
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
    assert(
      mujocoLazyPassA && mujocoLazyPassA.workerStarted === false,
      `Pass A: MuJoCo WASM worker must remain lazy/idle on iOS boot, got ${JSON.stringify(mujocoLazyPassA)}`
    );
    assert(
      anthroLazyPassA &&
        anthroLazyPassA.workerStarted === false &&
        anthroLazyPassA.anthroLoaded === false,
      `Pass A: Anthro-01 MuJoCo bridge must remain lazy/idle on iOS boot, got ${JSON.stringify(anthroLazyPassA)}`
    );
    assert(
      llmLazyPassA &&
        llmLazyPassA.available === true &&
        llmLazyPassA.workerStarted === false &&
        typeof llmLazyPassA.webgpuSupported === 'boolean' &&
        typeof llmLazyPassA.browserAiSupported === 'boolean',
      `Pass A: LLM Web Worker must remain lazy/idle on iOS boot, got ${JSON.stringify(llmLazyPassA)}`
    );
    assert(
      state.biomeId === 'earth_underground_fl' &&
        state.dialogueProviderState &&
        state.dialogueProviderState.providerMode === 'offline_deterministic' &&
        state.dialogueProviderState.workerStarted === false,
      `Pass A: expected Earth default biome and idle offline_deterministic dialogue provider, got ${JSON.stringify({
        biomeId: state.biomeId,
        dialogueProviderState: state.dialogueProviderState,
      })}`
    );
    assert(
      state.visualAssetTier === 'tier1' &&
        Number(state.tier1LoadedCount) >= 30 &&
        Number(state.pbrTextureSetsApplied) === 4,
      `Pass A: expected Milestone 5 Tier-1 PBR + 4 PBR surface texture sets active on iOS ST boot, got ${JSON.stringify({
        visualAssetTier: state.visualAssetTier,
        tier1LoadedCount: state.tier1LoadedCount,
        pbrTextureSetsApplied: state.pbrTextureSetsApplied,
      })}`
    );

    const shot = await captureAndVerify(page, opts.shotsDir, 'passA-ios-safari-st.png');
    guards.assertClean('Pass A (iOS Safari ST)');

    return {
      pass: 'A_iOS_Safari_ST',
      navigationCount: navCount,
      boot,
      mobileHudVisible: state.mobileHudVisible,
      qualityTier: state.qualityTier,
      visualAssetTier: state.visualAssetTier,
      tier1LoadedCount: state.tier1LoadedCount,
      pbrTextureSetsApplied: state.pbrTextureSetsApplied,
      screenshotStats: shot.stats,
      errors: guards.counts(),
    };
  } finally {
    await context.close();
  }
}

async function runPassB_PlainHttpDesktopCoiGuard(browser, plainPort, opts) {
  const origin = `http://127.0.0.1:${plainPort}/`;

  // Sub-pass B1: Fresh desktop browser on plain HTTP -- registers coi-serviceworker once (<= 2 navigations)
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

  // Sub-pass B2: Pre-set 1-reload guard flag in sessionStorage on plain HTTP -- must NEVER reload again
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

  // Sub-pass B3: Blocked/throwing sessionStorage on plain HTTP -- must NEVER register SW or reload,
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

    const canvasBox = await page.locator('#canvas').boundingBox({ timeout: opts.timeoutMs });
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

    // 0b. Milestone 3 Lazy MuJoCo WASM Worker & Default Tier-1 PBR Verification on Initial Boot
    const mujocoBootBridge = await page.evaluate(() => {
      const m = window.__LIVING_SETTLEMENT_MUJOCO__;
      if (!m || typeof m !== 'object') return null;
      return {
        available: typeof m.available === 'boolean' ? m.available : null,
        workerStarted: typeof m.workerStarted === 'boolean' ? m.workerStarted : null,
        backendMode: m.backendMode || null,
        hasLoadBench: typeof m.loadBench === 'function',
        hasSetCommand: typeof m.setCommand === 'function',
        hasStepBench: typeof m.stepBench === 'function',
        hasResetBench: typeof m.resetBench === 'function',
        hasDispose: typeof m.dispose === 'function',
      };
    });
    assert(
      mujocoBootBridge &&
        mujocoBootBridge.available === true &&
        mujocoBootBridge.workerStarted === false &&
        mujocoBootBridge.hasLoadBench &&
        mujocoBootBridge.hasSetCommand &&
        mujocoBootBridge.hasStepBench &&
        mujocoBootBridge.hasResetBench &&
        mujocoBootBridge.hasDispose,
      `Pass C: window.__LIVING_SETTLEMENT_MUJOCO__ missing or eagerly started on boot: ${JSON.stringify(mujocoBootBridge)}`
    );
    assert(
      initialState.softContactState && initialState.softContactState.workerStarted === false,
      `Pass C: expected initial softContactState.workerStarted === false (lazy worker), got ${JSON.stringify(initialState.softContactState)}`
    );
    assert(
      initialState.visualAssetTier === 'tier1' &&
        Number(initialState.tier1LoadedCount) >= 30 &&
        Number(initialState.pbrTextureSetsApplied) === 4,
      `Pass C: expected default Milestone 5 Tier-1 PBR + 4 PBR texture sets active (visualAssetTier="tier1", tier1LoadedCount>=30, pbrTextureSetsApplied===4), got ${JSON.stringify({
        visualAssetTier: initialState.visualAssetTier,
        tier1LoadedCount: initialState.tier1LoadedCount,
        pbrTextureSetsApplied: initialState.pbrTextureSetsApplied,
      })}`
    );
    assert(
      initialState.robotCoverings &&
        initialState.robotCoverings['atlas-01'] === 'none' &&
        initialState.robotCoverings['pocketpal-02'] === 'none' &&
        initialState.fleetSummary &&
        Number(initialState.fleetSummary.count) === 2,
      `Pass C: expected default 2 uncovered Anthro-01 robots (covering="none"), got ${JSON.stringify({
        robotCoverings: initialState.robotCoverings,
        fleetSummary: initialState.fleetSummary,
      })}`
    );
    const cleanBootSaveJson = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.exportSaveJson()
    );
    const parsedBootSave = JSON.parse(cleanBootSaveJson);
    assert(
      parsedBootSave && parsedBootSave.schema === 'living-settlement-sim/save/7',
      `Pass C: initial clean boot exportSaveJson() expected schema "living-settlement-sim/save/7", got ${parsedBootSave && parsedBootSave.schema}`
    );
    const anthroBootBridge = await page.evaluate(() => {
      const a = window.__LIVING_SETTLEMENT_ANTHRO__;
      if (!a || typeof a !== 'object') return null;
      return {
        available: typeof a.available === 'boolean' ? a.available : null,
        workerStarted: typeof a.workerStarted === 'boolean' ? a.workerStarted : null,
        anthroLoaded: typeof a.anthroLoaded === 'boolean' ? a.anthroLoaded : null,
        hasLoadAnthro: typeof a.loadAnthro === 'function',
        hasAnthroKinematics: typeof a.anthroKinematics === 'function',
        hasAnthroPhysics: typeof a.anthroPhysics === 'function',
        hasLoadPolicy: typeof a.loadPolicy === 'function',
        hasRunPolicyCheck: typeof a.runPolicyCheck === 'function',
      };
    });
    assert(
      anthroBootBridge &&
        anthroBootBridge.available === true &&
        anthroBootBridge.workerStarted === false &&
        anthroBootBridge.anthroLoaded === false &&
        anthroBootBridge.hasLoadAnthro &&
        anthroBootBridge.hasAnthroKinematics &&
        anthroBootBridge.hasAnthroPhysics &&
        anthroBootBridge.hasLoadPolicy &&
        anthroBootBridge.hasRunPolicyCheck &&
        initialState.anthroLoaded === false &&
        initialState.anthroMode === 'kinematic_preview' &&
        initialState.motorLabOpen === false,
      `Pass C: window.__LIVING_SETTLEMENT_ANTHRO__ missing or eagerly started on boot: ${JSON.stringify({
        anthroBootBridge,
        anthroLoaded: initialState.anthroLoaded,
        anthroMode: initialState.anthroMode,
        motorLabOpen: initialState.motorLabOpen,
      })}`
    );

    // 0c. Milestone 4 Lazy Browser WebGPU / Tool-Calling LLM Worker & Default Earth Biome Verification
    const llmBootBridge = await page.evaluate(() => {
      const l = window.__LIVING_SETTLEMENT_LLM__;
      if (!l || typeof l !== 'object') return null;
      return {
        available: typeof l.available === 'boolean' ? l.available : null,
        workerStarted: typeof l.workerStarted === 'boolean' ? l.workerStarted : null,
        webgpuSupported: typeof l.webgpuSupported === 'boolean' ? l.webgpuSupported : null,
        browserAiSupported: typeof l.browserAiSupported === 'boolean' ? l.browserAiSupported : null,
        backendLabel: l.backendLabel || null,
        hasSetCallbacks: typeof l.setCallbacks === 'function',
        hasRouteIntent: typeof l.routeIntent === 'function',
        hasDispose: typeof l.dispose === 'function',
      };
    });
    assert(
      llmBootBridge &&
        llmBootBridge.available === true &&
        llmBootBridge.workerStarted === false &&
        typeof llmBootBridge.webgpuSupported === 'boolean' &&
        typeof llmBootBridge.browserAiSupported === 'boolean' &&
        llmBootBridge.hasSetCallbacks &&
        llmBootBridge.hasRouteIntent &&
        llmBootBridge.hasDispose,
      `Pass C: window.__LIVING_SETTLEMENT_LLM__ missing or eagerly started on boot: ${JSON.stringify(llmBootBridge)}`
    );
    assert(
      initialState.biomeId === 'earth_underground_fl' &&
        initialState.biomeState &&
        initialState.biomeState.pressurizedHabitat === false &&
        Math.abs(Number(initialState.biomeState.gravityScale) - 1.0) < 0.01 &&
        initialState.biomeState.offworldRigVisible === false &&
        initialState.dialogueProviderState &&
        initialState.dialogueProviderState.providerMode === 'offline_deterministic' &&
        initialState.dialogueProviderState.workerStarted === false &&
        initialState.dialogueProviderState.sttEnabled === false &&
        initialState.dialogueProviderState.ttsEnabled === false,
      `Pass C: expected Earth default biome and idle offline_deterministic Keyboard-Only boot state, got ${JSON.stringify({
        biomeId: initialState.biomeId,
        biomeState: initialState.biomeState,
        dialogueProviderState: initialState.dialogueProviderState,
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

    // 2a. Grow Room 3D visual check (unobstructed front close-up of sculpted PocketPal-02 + StatusLedMesh + PBR textures + hydro racks)
    const ppCamOn = await page.evaluate(() => window.__LIVING_SETTLEMENT__.toggleCamera());
    assert(ppCamOn === 'first_person', `Pass C: expected first_person for PocketPal-02 shot, got ${ppCamOn}`);
    const ppPoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(-16.0, -7.9, -2.1, 180.0)
    );
    assert(
      ppPoseRes && ppPoseRes.ok === true,
      `Pass C: setPlayerPose for Grow Room PocketPal-02 failed: ${JSON.stringify(ppPoseRes)}`
    );
    await waitFrames(page, 350);
    const growRoomPocketPalShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-03b-grow-room-pocketpal.png'
    );
    const ppCamOff = await page.evaluate(() => window.__LIVING_SETTLEMENT__.toggleCamera());
    assert(ppCamOff === 'third_person', `Pass C: expected third_person restored after PocketPal-02 shot, got ${ppCamOff}`);
    const ppReturnPoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(0.0, -7.9, 2.0, 0.0)
    );
    assert(
      ppReturnPoseRes && ppReturnPoseRes.ok === true,
      `Pass C: setPlayerPose return to atrium after PocketPal-02 failed: ${JSON.stringify(ppReturnPoseRes)}`
    );
    await waitFrames(page, 200);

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

    // 7b. Outdoor Florida surface yard visual audit (clear daylight BEFORE storm_3d_fl):
    //     Florida PBR grass/soil, sculpted Rover-01 & Clover-02 in Animal Pen, perimeter Florida pines, & Hatch House
    const yardPoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(-17.4, 0.05, -8.5, 38.0)
    );
    assert(
      yardPoseRes && yardPoseRes.ok === true,
      `Pass C: setPlayerPose for Florida activities yard failed: ${JSON.stringify(yardPoseRes)}`
    );
    await waitFrames(page, 400);
    const activitiesYardShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-08-activities-yard.png'
    );
    assert(
      !thirdPersonShot.buf.equals(activitiesYardShot.buf),
      'Pass C: outdoor Florida activities yard screenshot must visually differ from underground atrium'
    );
    const hatchPoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(0.0, 0.05, -0.5, 180.0)
    );
    assert(
      hatchPoseRes && hatchPoseRes.ok === true,
      `Pass C: setPlayerPose for Florida Hatch House failed: ${JSON.stringify(hatchPoseRes)}`
    );
    await waitFrames(page, 350);
    const hatchHouseShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-08b-florida-hatch-house.png'
    );
    const yardReturnPoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(0.0, -7.9, 2.0, 0.0)
    );
    assert(
      yardReturnPoseRes && yardReturnPoseRes.ok === true,
      `Pass C: setPlayerPose return to atrium after Florida yard failed: ${JSON.stringify(yardReturnPoseRes)}`
    );
    await waitFrames(page, 200);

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

    // 8. Milestone 3 Tier-1 PBR Live Toggle & Lazy @mujoco/mujoco 4.1.0 WASM Web Worker Soft-Contact Bench
    const preBenchWorkerStarted = await page.evaluate(() =>
      Boolean(window.__LIVING_SETTLEMENT_MUJOCO__ && window.__LIVING_SETTLEMENT_MUJOCO__.workerStarted)
    );
    assert(
      preBenchWorkerStarted === false,
      `Pass C: MuJoCo WASM worker started prematurely before opening Soft-Contact bench`
    );

    const tier0Res = await page.evaluate(() => window.__LIVING_SETTLEMENT__.setVisualAssetTier('tier0'));
    const stateTier0 = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      tier0Res &&
        tier0Res.ok === true &&
        stateTier0.visualAssetTier === 'tier0' &&
        Number(stateTier0.tier1LoadedCount) === 0 &&
        Number(stateTier0.pbrTextureSetsApplied) === 0,
      `Pass C: setVisualAssetTier("tier0") failed: ${JSON.stringify({
        tier0Res,
        visualAssetTier: stateTier0.visualAssetTier,
        tier1LoadedCount: stateTier0.tier1LoadedCount,
        pbrTextureSetsApplied: stateTier0.pbrTextureSetsApplied,
      })}`
    );
    await waitFrames(page, 250);

    const tier1Res = await page.evaluate(() => window.__LIVING_SETTLEMENT__.setVisualAssetTier('tier1'));
    const stateTier1 = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      tier1Res &&
        tier1Res.ok === true &&
        stateTier1.visualAssetTier === 'tier1' &&
        Number(stateTier1.tier1LoadedCount) >= 30 &&
        Number(stateTier1.pbrTextureSetsApplied) === 4,
      `Pass C: setVisualAssetTier("tier1") failed: ${JSON.stringify({
        tier1Res,
        visualAssetTier: stateTier1.visualAssetTier,
        tier1LoadedCount: stateTier1.tier1LoadedCount,
        pbrTextureSetsApplied: stateTier1.pbrTextureSetsApplied,
      })}`
    );
    await waitFrames(page, 350);
    const tier1PbrShot = await captureAndVerify(page, opts.shotsDir, 'passC-10-tier1-pbr-campus.png');

    // Open Soft-Contact panel -> lazily starts real @mujoco/mujoco@4.1.0 WASM Web Worker
    const openedSoftContact = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.openPanel('soft_contact')
    );
    assert(
      openedSoftContact === true,
      `Pass C: openPanel("soft_contact") failed (${openedSoftContact})`
    );
    const nomCmdRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setSoftContactCommand(6.0)
    );
    assert(
      nomCmdRes && nomCmdRes.ok === true,
      `Pass C: setSoftContactCommand(6.0) failed: ${JSON.stringify(nomCmdRes)}`
    );
    const nomStepRes = await page.evaluate(() => window.__LIVING_SETTLEMENT__.stepSoftContact(30));
    assert(
      nomStepRes && nomStepRes.ok === true,
      `Pass C: stepSoftContact(30) failed: ${JSON.stringify(nomStepRes)}`
    );

    const waitForSoftContactState = async (predicate, label, waitTimeoutMs = 25000) => {
      const deadline = Date.now() + waitTimeoutMs;
      let latest = null;
      while (Date.now() < deadline) {
        latest = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
        if (latest && latest.softContactState && predicate(latest)) {
          return latest;
        }
        await page.waitForTimeout(100);
      }
      throw new Error(
        `Pass C: timed out waiting for ${label}; last softContactState=${JSON.stringify(
          latest && latest.softContactState
        )} activeHazards=${JSON.stringify(latest && latest.activeHazards)}`
      );
    };

    const stateNominalMuJoCo = await waitForSoftContactState(
      (st) =>
        st.softContactState.backend === 'mujoco_wasm_worker' &&
        st.softContactState.workerStarted === true &&
        Number(st.softContactState.stepCount) >= 30 &&
        Number(st.softContactState.ncon) >= 1 &&
        Number(st.softContactState.peakForceN) > 0.25,
      'nominal MuJoCo 4.1.0 WASM Worker snapshot'
    );
    const nomSc = stateNominalMuJoCo.softContactState;
    const workerStartedAfterStep = await page.evaluate(() =>
      Boolean(window.__LIVING_SETTLEMENT_MUJOCO__ && window.__LIVING_SETTLEMENT_MUJOCO__.workerStarted)
    );
    assert(
      workerStartedAfterStep === true &&
        nomSc.backend === 'mujoco_wasm_worker' &&
        nomSc.workerStarted === true &&
        nomSc.mujocoVersion === '4.1.0' &&
        Number(nomSc.ncon) >= 1 &&
        Number(nomSc.peakForceN) > 0.25 &&
        Number(nomSc.peakForceN) < 12.0 &&
        nomSc.faultActive === false,
      `Pass C: nominal MuJoCo WASM snapshot invalid: ${JSON.stringify(nomSc)}`
    );

    // Command unsafe 90 N overload on bioprint_gripper_bench -> real MuJoCo WASM force spike > 12 N + red hazard
    const stepCountBeforeOverload = Number(nomSc.stepCount);
    const ovrCmdRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setSoftContactCommand(90.0)
    );
    assert(
      ovrCmdRes && ovrCmdRes.ok === true,
      `Pass C: setSoftContactCommand(90.0) failed: ${JSON.stringify(ovrCmdRes)}`
    );
    const ovrStepRes = await page.evaluate(() => window.__LIVING_SETTLEMENT__.stepSoftContact(60));
    assert(
      ovrStepRes && ovrStepRes.ok === true,
      `Pass C: stepSoftContact(60) failed: ${JSON.stringify(ovrStepRes)}`
    );

    const stateOverloadMuJoCo = await waitForSoftContactState(
      (st) =>
        st.softContactState.backend === 'mujoco_wasm_worker' &&
        Number(st.softContactState.stepCount) >= stepCountBeforeOverload + 60 &&
        Number(st.softContactState.peakForceN) > 12.0 &&
        st.softContactState.faultActive === true &&
        Array.isArray(st.activeHazards) &&
        st.activeHazards.some((h) => h && h.id === 'mujoco_bioprint_crush' && h.severity === 'red'),
      'overload MuJoCo 4.1.0 WASM Worker hazard snapshot'
    );
    const ovrSc = stateOverloadMuJoCo.softContactState;
    assert(
      ovrSc.backend === 'mujoco_wasm_worker' &&
        Number(ovrSc.peakForceN) > 12.0 &&
        ovrSc.faultActive === true &&
        ovrSc.hazardTriggered === true &&
        stateOverloadMuJoCo.activeHazards.some(
          (h) => h && h.id === 'mujoco_bioprint_crush' && h.severity === 'red'
        ),
      `Pass C: overload MuJoCo WASM snapshot invalid: ${JSON.stringify({
        ovrSc,
        activeHazards: stateOverloadMuJoCo.activeHazards,
      })}`
    );
    await waitFrames(page, 350);
    const mujocoSoftContactShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-09-mujoco-soft-contact.png'
    );

    // Reset soft-contact bench -> clears fault & red mujoco_bioprint_crush hazard
    const resetScRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.resetSoftContactBench()
    );
    assert(
      resetScRes && resetScRes.ok === true,
      `Pass C: resetSoftContactBench() failed: ${JSON.stringify(resetScRes)}`
    );
    const stateAfterResetSc = await waitForSoftContactState(
      (st) =>
        st.softContactState.faultActive === false &&
        Number(st.softContactState.peakForceN) < 0.05 &&
        (!Array.isArray(st.activeHazards) ||
          !st.activeHazards.some((h) => h && h.id === 'mujoco_bioprint_crush')),
      'soft-contact reset clear'
    );
    assert(
      stateAfterResetSc.softContactState.faultActive === false &&
        !stateAfterResetSc.activeHazards.some((h) => h && h.id === 'mujoco_bioprint_crush'),
      `Pass C: resetSoftContactBench() did not clear fault/hazard`
    );

    // 8b. Milestone 20: Colab-trained closed-loop neural policy live in @mujoco/mujoco@4.1.0 WASM
    const neuralModeRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setSoftContactControlMode('neural_policy')
    );
    assert(
      neuralModeRes && neuralModeRes.ok === true && neuralModeRes.control_mode === 'neural_policy',
      `Pass C: setSoftContactControlMode('neural_policy') failed: ${JSON.stringify(neuralModeRes)}`
    );
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.setSoftContactCommand(4.0, 0.5, 1.0, 0.0);
      window.__LIVING_SETTLEMENT__.stepSoftContact(200);
    });
    const stateNeuralBio = await waitForSoftContactState(
      (st) =>
        st.softContactState.backend === 'mujoco_wasm_worker' &&
        st.softContactState.controlMode === 'neural_policy' &&
        st.softContactState.policyLoaded === true &&
        st.softContactState.policyId === 'bioprint_gripper_bench_mlp_v1' &&
        Number(st.softContactState.stepCount) >= 200 &&
        Number(st.softContactState.ncon) >= 1,
      'bioprint_gripper_bench neural_policy WASM snapshot'
    );
    const bioNeurSc = stateNeuralBio.softContactState;
    assert(
      bioNeurSc.faultActive === false &&
        Number(bioNeurSc.peakForceN) > 1.0 &&
        Number(bioNeurSc.peakForceN) < 5.0,
      `Pass C: bioprint neural_policy WASM peak expected in (1.0, 5.0) N with zero fault, got ${JSON.stringify(bioNeurSc)}`
    );

    // Swap live to diaper_soft_actuator_bench (nu=2, gantry X + pad Z) while keeping neural_policy active
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.selectSoftContactBench('diaper_soft_actuator_bench');
      window.__LIVING_SETTLEMENT__.setSoftContactCommand(12.0, 0.8, 1.0, 90.0);
      window.__LIVING_SETTLEMENT__.stepSoftContact(250);
    });
    const stateNeuralDiaper = await waitForSoftContactState(
      (st) =>
        st.softContactState.backend === 'mujoco_wasm_worker' &&
        st.softContactState.benchId === 'diaper_soft_actuator_bench' &&
        st.softContactState.controlMode === 'neural_policy' &&
        st.softContactState.policyLoaded === true &&
        st.softContactState.policyId === 'diaper_soft_actuator_bench_mlp_v1' &&
        Number(st.softContactState.stepCount) >= 250 &&
        Number(st.softContactState.ncon) >= 1,
      'diaper_soft_actuator_bench neural_policy WASM snapshot'
    );
    const diaperNeurSc = stateNeuralDiaper.softContactState;
    assert(
      diaperNeurSc.faultActive === false &&
        Number(diaperNeurSc.peakForceN) > 4.0 &&
        Number(diaperNeurSc.peakForceN) < 16.0 &&
        Array.isArray(diaperNeurSc.qpos) &&
        Number(diaperNeurSc.qpos[0]) > 0.05,
      `Pass C: diaper neural_policy WASM expected safe contact & gantry tracking > 50mm, got ${JSON.stringify(diaperNeurSc)}`
    );

    // resetSoftContactBench clears worker physics state (qpos & peak) and stepping 25 substeps re-engages neural_policy cleanly
    // (direct worker resetBench mode preservation without re-sending controlMode is proven in tools/test_policy_worker_parity.cjs)
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.resetSoftContactBench();
      window.__LIVING_SETTLEMENT__.stepSoftContact(25);
    });
    const stateResetNeural = await waitForSoftContactState(
      (st) =>
        st.softContactState.backend === 'mujoco_wasm_worker' &&
        st.softContactState.benchId === 'diaper_soft_actuator_bench' &&
        st.softContactState.controlMode === 'neural_policy' &&
        st.softContactState.policyLoaded === true &&
        Number(st.softContactState.stepCount) === 25,
      'diaper_soft_actuator_bench reset + 25-step worker verification under neural_policy'
    );
    const resetNeurSc = stateResetNeural.softContactState;
    assert(
      resetNeurSc.policyLoaded === true &&
        Array.isArray(resetNeurSc.qpos) &&
        Number(resetNeurSc.qpos[0]) < Number(diaperNeurSc.qpos[0]) &&
        Number(resetNeurSc.peakForceN) < Number(diaperNeurSc.peakForceN),
      `Pass C: resetSoftContactBench + stepSoftContact(25) must reset worker physics state under neural_policy, got ${JSON.stringify(resetNeurSc)} vs pre-reset ${JSON.stringify(diaperNeurSc)}`
    );

    // Swap live to drone_fixture_assembly_bench (nu=3) while keeping neural_policy active
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.selectSoftContactBench('drone_fixture_assembly_bench');
      window.__LIVING_SETTLEMENT__.setSoftContactCommand(10.0, 0.5, 1.0, 0.0);
      window.__LIVING_SETTLEMENT__.stepSoftContact(200);
    });
    const stateNeuralDrone = await waitForSoftContactState(
      (st) =>
        st.softContactState.backend === 'mujoco_wasm_worker' &&
        st.softContactState.benchId === 'drone_fixture_assembly_bench' &&
        st.softContactState.controlMode === 'neural_policy' &&
        st.softContactState.policyLoaded === true &&
        st.softContactState.policyId === 'drone_fixture_assembly_bench_mlp_v1' &&
        Number(st.softContactState.stepCount) >= 200 &&
        Number(st.softContactState.ncon) >= 1,
      'drone_fixture_assembly_bench neural_policy WASM snapshot'
    );
    const droneNeurSc = stateNeuralDrone.softContactState;
    assert(
      droneNeurSc.faultActive === false &&
        Number(droneNeurSc.peakForceN) > 3.0 &&
        Number(droneNeurSc.peakForceN) < 12.0,
      `Pass C: drone neural_policy WASM peak expected in (3.0, 12.0) N with zero fault, got ${JSON.stringify(droneNeurSc)}`
    );

    // Non-vacuous cold-start save/7 check: zero step_count & set backend=analytical before loadSaveJson,
    // verify workerStarted === false && stepCount === 0 synchronously, then stepSoftContact(25) and wait
    // for a real worker reply (backend === 'mujoco_wasm_worker' && stepCount === 25 && neural_policy).
    const rawNeuralSave = await page.evaluate(() => window.__LIVING_SETTLEMENT__.exportSaveJson());
    const coldSaveObj = JSON.parse(rawNeuralSave);
    coldSaveObj.soft_contact.backend_mode = 'analytical_soft_contact';
    coldSaveObj.soft_contact.step_count = 0;
    coldSaveObj.soft_contact.sim_time_s = 0.0;
    coldSaveObj.soft_contact.ncon = 0;
    coldSaveObj.soft_contact.contact_force_n = 0.0;
    coldSaveObj.soft_contact.peak_force_n = 0.0;
    const coldPreState = await page.evaluate((payload) => {
      window.__LIVING_SETTLEMENT__.loadSaveJson(payload);
      return window.__LIVING_SETTLEMENT__.getState().softContactState;
    }, JSON.stringify(coldSaveObj));
    assert(
      coldPreState.workerStarted === false &&
        Number(coldPreState.stepCount) === 0 &&
        coldPreState.controlMode === 'neural_policy',
      `Pass C: cold save/7 load expected workerStarted=false stepCount=0 controlMode=neural_policy, got ${JSON.stringify(coldPreState)}`
    );
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.setSoftContactCommand(10.0, 0.5, 1.0, 0.0);
      window.__LIVING_SETTLEMENT__.stepSoftContact(25);
    });
    const stateColdNeural = await waitForSoftContactState(
      (st) =>
        st.softContactState.backend === 'mujoco_wasm_worker' &&
        st.softContactState.workerStarted === true &&
        st.softContactState.benchId === 'drone_fixture_assembly_bench' &&
        st.softContactState.controlMode === 'neural_policy' &&
        st.softContactState.policyLoaded === true &&
        st.softContactState.policyId === 'drone_fixture_assembly_bench_mlp_v1' &&
        Number(st.softContactState.stepCount) === 25,
      'cold-start stepSoftContact(25) after save/7 load in neural_policy'
    );
    assert(
      stateColdNeural.softContactState.controlMode === 'neural_policy' &&
        stateColdNeural.softContactState.policyLoaded === true &&
        Number(stateColdNeural.softContactState.stepCount) === 25,
      `Pass C: cold-start stepSoftContact after save/7 load lost neural_policy: ${JSON.stringify(stateColdNeural.softContactState)}`
    );

    // Restore bioprint_gripper_bench + manual_baseline and verify 90 N overload still faults in WASM
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.setSoftContactControlMode('manual_baseline');
      window.__LIVING_SETTLEMENT__.selectSoftContactBench('bioprint_gripper_bench');
      window.__LIVING_SETTLEMENT__.resetSoftContactBench();
      window.__LIVING_SETTLEMENT__.setSoftContactCommand(90.0, 1.0, 1.0, 0.0);
      window.__LIVING_SETTLEMENT__.stepSoftContact(25);
    });
    const stateManualReengaged = await waitForSoftContactState(
      (st) =>
        st.softContactState.backend === 'mujoco_wasm_worker' &&
        st.softContactState.benchId === 'bioprint_gripper_bench' &&
        st.softContactState.controlMode === 'manual_baseline' &&
        st.softContactState.faultActive === true &&
        Number(st.softContactState.peakForceN) > 40.0,
      'soft-contact restore bioprint manual_baseline 90 N overload verification'
    );
    assert(
      stateManualReengaged.softContactState.controlMode === 'manual_baseline' &&
        stateManualReengaged.softContactState.faultActive === true,
      `Pass C: post-restore manual_baseline 90 N overload failed to engage: ${JSON.stringify(stateManualReengaged.softContactState)}`
    );
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.resetSoftContactBench());
    await waitForSoftContactState(
      (st) =>
        st.softContactState.benchId === 'bioprint_gripper_bench' &&
        st.softContactState.controlMode === 'manual_baseline' &&
        st.softContactState.faultActive === false,
      'soft-contact final clean reset'
    );
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.closePanels());

    // 9. Milestone 4 Lazy Browser WebGPU / Tool-Calling LLM Worker Round-Trip (Review Focus #1)
    const preLlmWorkerStarted = await page.evaluate(() =>
      Boolean(window.__LIVING_SETTLEMENT_LLM__ && window.__LIVING_SETTLEMENT_LLM__.workerStarted)
    );
    assert(
      preLlmWorkerStarted === false,
      'Pass C: LLM Web Worker started prematurely before switching to browser_webgpu_llm'
    );

    const badEndpointRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setDialogueProvider('local_loopback_llm', 'https://evil.example.com/v1')
    );
    assert(
      badEndpointRes && badEndpointRes.ok === false,
      `Pass C: non-loopback endpoint URL must be rejected, got ${JSON.stringify(badEndpointRes)}`
    );

    const setWebLlmRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setDialogueProvider('browser_webgpu_llm')
    );
    const afterSetWebLlm = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    const workerStillIdleAfterSelect = await page.evaluate(() =>
      Boolean(window.__LIVING_SETTLEMENT_LLM__ && window.__LIVING_SETTLEMENT_LLM__.workerStarted)
    );
    assert(
      setWebLlmRes &&
        setWebLlmRes.ok === true &&
        afterSetWebLlm.dialogueProviderState &&
        afterSetWebLlm.dialogueProviderState.providerMode === 'browser_webgpu_llm' &&
        workerStillIdleAfterSelect === false,
      `Pass C: setDialogueProvider("browser_webgpu_llm") failed or spawned worker before routeIntent: ${JSON.stringify({
        setWebLlmRes,
        dialogueProviderState: afterSetWebLlm.dialogueProviderState,
        workerStillIdleAfterSelect,
      })}`
    );

    const asyncDispatch = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.sendRobotDialogueAsync(
        'atlas-01',
        'Atlas, report O2 closure and fission reactor metrics'
      )
    );
    assert(
      asyncDispatch &&
        asyncDispatch.ok === true &&
        asyncDispatch.async_pending === true &&
        Number(asyncDispatch.request_id) > 0,
      `Pass C: sendRobotDialogueAsync expected async_pending dispatch, got ${JSON.stringify(asyncDispatch)}`
    );

    const waitForDialogueCompletion = async (reqId, waitTimeoutMs = 15000) => {
      const deadline = Date.now() + waitTimeoutMs;
      let latest = null;
      while (Date.now() < deadline) {
        latest = await page.evaluate(() => ({
          state: window.__LIVING_SETTLEMENT__.getState(),
          llmBridge: window.__LIVING_SETTLEMENT_LLM__
            ? {
                workerStarted: Boolean(window.__LIVING_SETTLEMENT_LLM__.workerStarted),
                webgpuSupported: Boolean(window.__LIVING_SETTLEMENT_LLM__.webgpuSupported),
                webgpuActive: Boolean(window.__LIVING_SETTLEMENT_LLM__.webgpuActive),
                backendLabel: window.__LIVING_SETTLEMENT_LLM__.backendLabel || '',
                lastResult: window.__LIVING_SETTLEMENT_LLM__.lastResult || null,
              }
            : null,
        }));
        const dp = latest && latest.state ? latest.state.dialogueProviderState : null;
        if (
          dp &&
          dp.requestInFlight === false &&
          dp.lastDialogueResult &&
          Number(dp.lastDialogueResult.request_id) === Number(reqId)
        ) {
          return latest;
        }
        await page.waitForTimeout(80);
      }
      throw new Error(
        `Pass C: timed out waiting for browser_webgpu_llm request_id=${reqId}; last=${JSON.stringify(latest)}`
      );
    };

    const webLlmResolved = await waitForDialogueCompletion(asyncDispatch.request_id);
    const dpResolved = webLlmResolved.state.dialogueProviderState;
    const dlgRes = dpResolved.lastDialogueResult;
    assert(
      webLlmResolved.llmBridge &&
        webLlmResolved.llmBridge.workerStarted === true &&
        dpResolved.workerStarted === true &&
        dpResolved.lastProviderUsed === 'browser_webgpu_llm' &&
        dlgRes &&
        dlgRes.ok === true &&
        dlgRes.provider_used === 'browser_webgpu_llm' &&
        dlgRes.fallback_used === false &&
        dlgRes.tool_called === 'report_lab_metrics' &&
        dlgRes.tool_args &&
        dlgRes.tool_args.lab === 'eclss' &&
        typeof dlgRes.reply === 'string' &&
        dlgRes.reply.toLowerCase().includes('o2') &&
        dlgRes.reply.toLowerCase().includes('fission'),
      `Pass C: browser_webgpu_llm worker round-trip invalid: ${JSON.stringify({
        llmBridge: webLlmResolved.llmBridge,
        dialogueProviderState: dpResolved,
      })}`
    );

    // Return dialogue provider cleanly to offline_deterministic
    const backOfflineRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setDialogueProvider('offline_deterministic')
    );
    assert(
      backOfflineRes && backOfflineRes.ok === true,
      `Pass C: failed to restore offline_deterministic provider: ${JSON.stringify(backOfflineRes)}`
    );

    // 10. Milestone 4 Off-World Biomes & ECLSS Verification (Lunar, Mars, Orbital, Return to Earth)
    const openedBiomePanel = await page.evaluate(() => window.__LIVING_SETTLEMENT__.openPanel('biome'));
    assert(openedBiomePanel === true, `Pass C: openPanel("biome") failed (${openedBiomePanel})`);

    const lunarRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setBiomeScenario('lunar_south_pole')
    );
    const ppaRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setEclssArchitecture('sabatier_plus_ppa')
    );
    const overheatCtrlRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setEclssControls({
        target_o2_recovery_pct: 78.0,
        radiator_area_m2: 15.0,
      })
    );
    const lunarState = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      lunarRes &&
        lunarRes.ok === true &&
        ppaRes &&
        ppaRes.ok === true &&
        overheatCtrlRes &&
        overheatCtrlRes.ok === true &&
        lunarState.biomeId === 'lunar_south_pole' &&
        lunarState.biomeState &&
        lunarState.biomeState.pressurizedHabitat === true &&
        lunarState.biomeState.offworldRigVisible === true &&
        Math.abs(Number(lunarState.biomeState.gravityScale) - 0.165) < 0.01 &&
        lunarState.eclssState &&
        lunarState.eclssState.architectureId === 'sabatier_plus_ppa' &&
        Math.abs(Number(lunarState.eclssState.effectiveO2RecoveryPct) - 78.0) < 0.25 &&
        Number(lunarState.eclssState.fissionOutputKwe) >= 42.5 &&
        Number(lunarState.eclssState.radiatorMarginPct) < 0 &&
        Array.isArray(lunarState.activeHazards) &&
        lunarState.activeHazards.some(
          (h) => h && h.id === 'eclss_radiator_overheat' && h.severity === 'red'
        ),
      `Pass C: Lunar South Pole ECLSS overheat verification failed: ${JSON.stringify({
        lunarRes,
        ppaRes,
        overheatCtrlRes,
        biomeState: lunarState.biomeState,
        eclssState: lunarState.eclssState,
        activeHazards: lunarState.activeHazards,
      })}`
    );
    await waitFrames(page, 350);
    const lunarBiomeEclssShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-11-lunar-biome-eclss.png'
    );

    // Restore radiator & test zero-lockout cabin depressurization + recovery
    await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setEclssControls({
        radiator_area_m2: 140.0,
        vent_valve_open: true,
      })
    );
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.fastForward(1.5, false));
    const depState = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      depState.eclssState &&
        Number(depState.eclssState.cabinPressureKpa) < 88.0 &&
        Array.isArray(depState.activeHazards) &&
        depState.activeHazards.some((h) => h && h.id === 'eclss_cabin_depressurization'),
      `Pass C: expected eclss_cabin_depressurization hazard with vent open, got ${JSON.stringify({
        eclssState: depState.eclssState,
        activeHazards: depState.activeHazards,
      })}`
    );
    await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setEclssControls({ vent_valve_open: false })
    );
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.fastForward(4.0, false));
    const repressState = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      repressState.eclssState &&
        Number(repressState.eclssState.cabinPressureKpa) >= 98.0 &&
        !repressState.activeHazards.some((h) => h && h.id === 'eclss_cabin_depressurization'),
      `Pass C: cabin failed to repressurize after closing vent valve: ${JSON.stringify({
        eclssState: repressState.eclssState,
        activeHazards: repressState.activeHazards,
      })}`
    );
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.closePanels());

    // Switch to Martian Lava Tube, move outdoors to surface yard to capture Martian terrain + sky + 43 kWe Fission Pod + Radiator Wings
    const marsRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setBiomeScenario('martian_lava_tube')
    );
    const marsPoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(-1.5, 0.05, -5.5, 6.0)
    );
    await waitFrames(page, 450);
    const marsState = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      marsRes &&
        marsRes.ok === true &&
        marsPoseRes &&
        marsPoseRes.ok === true &&
        marsState.biomeId === 'martian_lava_tube' &&
        marsState.biomeState &&
        marsState.biomeState.offworldRigVisible === true &&
        Math.abs(Number(marsState.biomeState.gravityScale) - 0.379) < 0.01 &&
        marsState.eclssState &&
        Math.abs(Number(marsState.eclssState.sinkTempK) - 240.0) < 1.0 &&
        Array.isArray(marsState.playerPosition) &&
        Number(marsState.playerPosition[1]) >= -0.5,
      `Pass C: Martian Lava Tube biome or surface placement invalid: ${JSON.stringify({
        marsRes,
        marsPoseRes,
        biomeState: marsState.biomeState,
        eclssState: marsState.eclssState,
        playerPosition: marsState.playerPosition,
      })}`
    );
    const marsBiome3dShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-12-mars-biome-3d.png'
    );
    assert(
      !thirdPersonShot.buf.equals(marsBiome3dShot.buf),
      'Pass C: Martian 3D surface screenshot must visually differ from underground Earth screenshot'
    );
    assert(
      Number(marsState.pbrTextureSetsApplied) === 4 && Number(marsState.tier1LoadedCount) >= 30,
      `Pass C: expected 4 PBR texture sets & >=30 Tier-1 instances on Mars, got ${JSON.stringify({
        pbrTextureSetsApplied: marsState.pbrTextureSetsApplied,
        tier1LoadedCount: marsState.tier1LoadedCount,
      })}`
    );
    const marsAirlockPoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(0.0, 0.05, -1.5, 180.0)
    );
    assert(
      marsAirlockPoseRes && marsAirlockPoseRes.ok === true,
      `Pass C: setPlayerPose for Mars Airlock Collar failed: ${JSON.stringify(marsAirlockPoseRes)}`
    );
    await waitFrames(page, 350);
    const marsAirlockShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-12b-mars-airlock.png'
    );

    // Switch to Orbital Spin-Ring
    const orbitalRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setBiomeScenario('orbital_spin_ring')
    );
    const orbitalState = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      orbitalRes &&
        orbitalRes.ok === true &&
        orbitalState.biomeId === 'orbital_spin_ring' &&
        orbitalState.biomeState &&
        orbitalState.biomeState.offworldRigVisible === true &&
        Math.abs(Number(orbitalState.biomeState.gravityScale) - 0.65) < 0.01 &&
        orbitalState.eclssState &&
        Math.abs(Number(orbitalState.eclssState.sinkTempK) - 50.0) < 1.0,
      `Pass C: Orbital Spin-Ring biome switch invalid: ${JSON.stringify({
        orbitalRes,
        biomeState: orbitalState.biomeState,
        eclssState: orbitalState.eclssState,
      })}`
    );

    // Orbital solar storm: dose accumulates, and the storm shelter slows it down
    const solarStorm = await page.evaluate(() => {
      const sim = window.__LIVING_SETTLEMENT__;
      const started = sim.startWeatherSequence('orbital_solar_storm_48h');
      sim.fastForward(2, false);
      const exposed = sim.getState().eclssState;
      const shelter = sim.setEclssControls({ stormShelterActive: true });
      sim.fastForward(2, false);
      const state = sim.getState();
      return { started, exposed, shelter, sheltered: state.eclssState, hazards: state.activeHazards };
    });
    const exposedDose = Number(solarStorm.exposed?.radiationEventDoseMsv);
    const shelteredDose = Number(solarStorm.sheltered?.radiationEventDoseMsv) - exposedDose;
    assert(
      solarStorm.started?.ok === true &&
        solarStorm.shelter?.ok === true &&
        solarStorm.sheltered.stormShelterActive === true &&
        exposedDose >= 9.5 &&
        shelteredDose > 0 &&
        shelteredDose < exposedDose * 0.35 &&
        (solarStorm.hazards || []).some((h) => h.id === 'eclss_radiation_storm'),
      `Pass C: orbital solar storm or storm shelter invalid: ${JSON.stringify(solarStorm)}`
    );

    // Same-biome selection must preserve the shelter; reloading re-derives a missing hazard.
    const stormResume = await page.evaluate(() => {
      const sim = window.__LIVING_SETTLEMENT__;
      const wrongBiome = sim.startWeatherSequence('mars_dust_72h');
      const reselect = sim.setBiomeScenario('orbital_spin_ring');
      const before = sim.getState();
      const save = JSON.parse(sim.exportSaveJson());
      delete save.hazards.active_hazards.eclss_radiation_storm;
      const loaded = sim.loadSaveJson(JSON.stringify(save));
      const after = sim.getState();
      return {
        wrongBiome, reselect, loaded,
        before: before.eclssState, after: after.eclssState,
        sequence: after.weatherSequence, hazards: after.activeHazards,
      };
    });
    assert(
      stormResume.wrongBiome?.ok === false &&
        stormResume.wrongBiome.active_sequence_id === 'orbital_solar_storm_48h' &&
        stormResume.reselect?.ok === true &&
        stormResume.before?.stormShelterActive === true &&
        Math.abs(stormResume.before.radiationEventDoseMsv - solarStorm.sheltered.radiationEventDoseMsv) < 0.1 &&
        stormResume.loaded?.ok === true &&
        stormResume.sequence === 'orbital_solar_storm_48h' &&
        stormResume.after?.stormShelterActive === true &&
        stormResume.after.radiationRateMsvH === 5 &&
        Math.abs(stormResume.after.radiationEventDoseMsv - stormResume.before.radiationEventDoseMsv) < 1e-6 &&
        (stormResume.hazards || []).some((h) => h.id === 'eclss_radiation_storm'),
      `Pass C: cross-biome weather or orbital storm save/restore invalid: ${JSON.stringify(stormResume)}`
    );

    // Return cleanly to Earth Underground (FL) & restore underground spawn position
    const earthReturnRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setBiomeScenario('earth_underground_fl')
    );
    const earthReturnPoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(0.0, -7.9, 2.0, 0.0)
    );
    assert(
      earthReturnPoseRes && earthReturnPoseRes.ok === true,
      `Pass C: setPlayerPose return to underground spawn failed: ${JSON.stringify(earthReturnPoseRes)}`
    );
    const earthReturnState = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      earthReturnRes &&
        earthReturnRes.ok === true &&
        earthReturnState.biomeId === 'earth_underground_fl' &&
        earthReturnState.biomeState &&
        earthReturnState.biomeState.pressurizedHabitat === false &&
        earthReturnState.biomeState.offworldRigVisible === false &&
        Math.abs(Number(earthReturnState.biomeState.gravityScale) - 1.0) < 0.01,
      `Pass C: return to earth_underground_fl failed: ${JSON.stringify({
        earthReturnRes,
        biomeState: earthReturnState.biomeState,
      })}`
    );
    const earthStormRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.startWeatherSequence('orbital_solar_storm_48h')
    );
    assert(
      earthStormRes?.ok === false && earthStormRes.active_sequence_id === '',
      `Pass C: orbital solar storm must not start in Florida: ${JSON.stringify(earthStormRes)}`
    );

    // 11. Backward-Compatible save/1..save/6 -> save/7 Migration + Atomic save/7 Rollback
    // Re-activate storm_3d_fl on Earth before exporting baseline Earth save/7 for v1..v6 derivation
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.startWeatherSequence('storm_3d_fl'));
    const savedEarthJson = await page.evaluate(() => window.__LIVING_SETTLEMENT__.exportSaveJson());
    let parsedSave;
    try {
      parsedSave = JSON.parse(savedEarthJson);
    } catch (err) {
      throw new Error(`Pass C: exportSaveJson() did not return valid JSON: ${err.message}`);
    }
    assert(
      parsedSave &&
        parsedSave.schema === 'living-settlement-sim/save/7' &&
        parsedSave.biome_id === 'earth_underground_fl' &&
        parsedSave.offworld_eclss &&
        typeof parsedSave.offworld_eclss === 'object' &&
        parsedSave.robots &&
        parsedSave.robots.covering_inventory &&
        typeof parsedSave.robots.covering_inventory === 'object' &&
        parsedSave.robots.fabricated_coverings_total &&
        typeof parsedSave.robots.fabricated_coverings_total === 'object' &&
        Array.isArray(parsedSave.robots.experiment_runs) &&
        Number(parsedSave.robots.next_experiment_seq) >= 1,
      `Pass C: exportSaveJson() expected schema "living-settlement-sim/save/7" with biome_id, offworld_eclss, M8 covering inventory & M9 experiment_runs, got ${parsedSave && parsedSave.schema}`
    );
    const cashAtSave = await page.evaluate(() => window.__LIVING_SETTLEMENT__.cashUsd);

    // Also export an off-world Martian save/7 payload to verify full M4/M7/M8/M9 off-world persistence
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.setBiomeScenario('martian_lava_tube');
      window.__LIVING_SETTLEMENT__.setEclssArchitecture('sabatier_plus_ppa');
      window.__LIVING_SETTLEMENT__.setEclssControls({
        target_o2_recovery_pct: 77.5,
        radiator_area_m2: 135.0,
      });
    });
    const savedMarsJson = await page.evaluate(() => window.__LIVING_SETTLEMENT__.exportSaveJson());
    const parsedMarsSave = JSON.parse(savedMarsJson);
    assert(
      parsedMarsSave &&
        parsedMarsSave.schema === 'living-settlement-sim/save/7' &&
        parsedMarsSave.biome_id === 'martian_lava_tube',
      `Pass C: Martian save/7 export invalid: ${parsedMarsSave && parsedMarsSave.biome_id}`
    );

    const stripM9RobotFields = (payload) => {
      if (!payload.robots || typeof payload.robots !== 'object') return;
      delete payload.robots.experiment_runs;
      delete payload.robots.next_experiment_seq;
      if (payload.robots.robots && typeof payload.robots.robots === 'object') {
        for (const rObj of Object.values(payload.robots.robots)) {
          if (!rObj || typeof rObj !== 'object') continue;
          delete rObj.assigned_task;
          delete rObj.auto_assign;
          delete rObj.task_progress;
          delete rObj.iris_pigment;
          delete rObj.hair_pigment;
          delete rObj.thermal_throttle;
        }
      }
    };

    const stripM8RobotFields = (payload, alsoStripCovering) => {
      stripM9RobotFields(payload);
      if (!payload.robots || typeof payload.robots !== 'object') return;
      delete payload.robots.covering_inventory;
      delete payload.robots.fabricated_coverings_total;
      delete payload.robots.bioprinted_skin_batches;
      delete payload.robots.fabricated_coverings_history;
      if (payload.robots.robots && typeof payload.robots.robots === 'object') {
        for (const rObj of Object.values(payload.robots.robots)) {
          if (!rObj || typeof rObj !== 'object') continue;
          if (alsoStripCovering) delete rObj.covering;
          delete rObj.covering_opacity;
          delete rObj.archetype;
          delete rObj.role_focus;
          delete rObj.fabricated;
          delete rObj.skin_metrics;
        }
      }
    };

    const v1Payload = JSON.parse(savedEarthJson);
    v1Payload.schema = 'living-settlement-sim/save/1';
    for (const m234Section of [
      'weather_sequence',
      'bio_labs',
      'kitchen',
      'recreation',
      'voice_settings',
      'telemetry_cache',
      'soft_contact',
      'visual_asset_tier',
      'biome_id',
      'offworld_eclss',
    ]) {
      delete v1Payload[m234Section];
    }
    stripM8RobotFields(v1Payload, true);
    const v1Json = JSON.stringify(v1Payload);

    const v2Payload = JSON.parse(savedEarthJson);
    v2Payload.schema = 'living-settlement-sim/save/2';
    delete v2Payload.soft_contact;
    delete v2Payload.visual_asset_tier;
    delete v2Payload.biome_id;
    delete v2Payload.offworld_eclss;
    if (v2Payload.voice_settings) {
      delete v2Payload.voice_settings.llm_model;
    }
    stripM8RobotFields(v2Payload, true);
    const v2Json = JSON.stringify(v2Payload);

    const v3Payload = JSON.parse(savedEarthJson);
    v3Payload.schema = 'living-settlement-sim/save/3';
    delete v3Payload.biome_id;
    delete v3Payload.offworld_eclss;
    if (v3Payload.voice_settings) {
      delete v3Payload.voice_settings.llm_model;
    }
    stripM8RobotFields(v3Payload, true);
    const v3Json = JSON.stringify(v3Payload);

    const v4Payload = JSON.parse(savedEarthJson);
    v4Payload.schema = 'living-settlement-sim/save/4';
    stripM8RobotFields(v4Payload, true);
    const v4Json = JSON.stringify(v4Payload);

    const v5Payload = JSON.parse(savedEarthJson);
    v5Payload.schema = 'living-settlement-sim/save/5';
    stripM8RobotFields(v5Payload, false);
    const v5Json = JSON.stringify(v5Payload);

    const v6Payload = JSON.parse(savedEarthJson);
    v6Payload.schema = 'living-settlement-sim/save/6';
    stripM9RobotFields(v6Payload);
    const v6Json = JSON.stringify(v6Payload);

    // Enable STT/TTS + switch to tier0 (while on Mars) before loading save/1 to prove legacy migration restores Earth + Keyboard-Only + tier1 defaults
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.setVoiceSettings(true, true, 1.2);
      window.__LIVING_SETTLEMENT__.setVisualAssetTier('tier0');
    });
    const v1Load = await page.evaluate((raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw), v1Json);
    const stateAfterV1 = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      v1Load &&
        v1Load.ok === true &&
        stateAfterV1.biomeId === 'earth_underground_fl' &&
        stateAfterV1.voiceSettings &&
        stateAfterV1.voiceSettings.stt_enabled === false &&
        stateAfterV1.voiceSettings.tts_enabled === false &&
        stateAfterV1.visualAssetTier === 'tier1',
      `Pass C: legacy save/1 -> save/7 load failed or did not restore Earth + Keyboard-Only + tier1 defaults: ${JSON.stringify({
        v1Load,
        biomeId: stateAfterV1.biomeId,
        voiceSettings: stateAfterV1.voiceSettings,
        visualAssetTier: stateAfterV1.visualAssetTier,
      })}`
    );

    // Switch to Mars + tier0 before loading save/2 to prove save/2 -> save/7 migration preserves M2 state & defaults Earth + tier1
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.setBiomeScenario('martian_lava_tube');
      window.__LIVING_SETTLEMENT__.setVisualAssetTier('tier0');
    });
    const v2Load = await page.evaluate((raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw), v2Json);
    const stateAfterV2 = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      v2Load &&
        v2Load.ok === true &&
        stateAfterV2.biomeId === 'earth_underground_fl' &&
        stateAfterV2.visualAssetTier === 'tier1' &&
        stateAfterV2.weatherSequence === 'storm_3d_fl' &&
        stateAfterV2.softContactState &&
        stateAfterV2.softContactState.benchId === 'bioprint_gripper_bench',
      `Pass C: legacy save/2 -> save/7 load failed or did not migrate cleanly: ${JSON.stringify({
        v2Load,
        biomeId: stateAfterV2.biomeId,
        visualAssetTier: stateAfterV2.visualAssetTier,
        weatherSequence: stateAfterV2.weatherSequence,
        softContactState: stateAfterV2.softContactState,
      })}`
    );

    // Switch to Mars + tier0 before loading save/3 to prove save/3 -> save/7 migration preserves M3 state & defaults Earth biome
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.setBiomeScenario('martian_lava_tube');
      window.__LIVING_SETTLEMENT__.setVisualAssetTier('tier0');
    });
    const v3Load = await page.evaluate((raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw), v3Json);
    const stateAfterV3 = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      v3Load &&
        v3Load.ok === true &&
        stateAfterV3.biomeId === 'earth_underground_fl' &&
        stateAfterV3.biomeState &&
        stateAfterV3.biomeState.offworldRigVisible === false &&
        stateAfterV3.visualAssetTier === 'tier1' &&
        stateAfterV3.weatherSequence === 'storm_3d_fl' &&
        stateAfterV3.softContactState &&
        stateAfterV3.softContactState.benchId === 'bioprint_gripper_bench',
      `Pass C: legacy save/3 -> save/7 load failed or did not migrate cleanly: ${JSON.stringify({
        v3Load,
        biomeId: stateAfterV3.biomeId,
        visualAssetTier: stateAfterV3.visualAssetTier,
        weatherSequence: stateAfterV3.weatherSequence,
        softContactState: stateAfterV3.softContactState,
      })}`
    );

    const v4Load = await page.evaluate((raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw), v4Json);
    const stateAfterV4 = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      v4Load &&
        v4Load.ok === true &&
        stateAfterV4.biomeId === 'earth_underground_fl' &&
        stateAfterV4.robotCoverings &&
        stateAfterV4.robotCoverings['atlas-01'] === 'none' &&
        stateAfterV4.robotCoverings['pocketpal-02'] === 'none',
      `Pass C: legacy save/4 -> save/7 migration did not default missing coverings to "none": ${JSON.stringify({
        v4Load,
        robotCoverings: stateAfterV4.robotCoverings,
      })}`
    );

    // Migrate save/5 -> save/7 cleanly and verify re-export produces save/7 with empty covering inventory
    const v5Load = await page.evaluate((raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw), v5Json);
    const stateAfterV5 = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    const reexportedFromV5 = JSON.parse(
      await page.evaluate(() => window.__LIVING_SETTLEMENT__.exportSaveJson())
    );
    assert(
      v5Load &&
        v5Load.ok === true &&
        stateAfterV5.biomeId === 'earth_underground_fl' &&
        stateAfterV5.fleetSummary &&
        Number(stateAfterV5.fleetSummary.count) === 2 &&
        stateAfterV5.robotCoverings &&
        stateAfterV5.robotCoverings['atlas-01'] === 'none' &&
        stateAfterV5.robotCoverings['pocketpal-02'] === 'none' &&
        stateAfterV5.coveringInventory &&
        Number(stateAfterV5.coveringInventory.printed_polymer) === 0 &&
        reexportedFromV5 &&
        reexportedFromV5.schema === 'living-settlement-sim/save/7',
      `Pass C: legacy save/5 -> save/7 migration failed: ${JSON.stringify({
        v5Load,
        fleetSummary: stateAfterV5.fleetSummary,
        robotCoverings: stateAfterV5.robotCoverings,
        coveringInventory: stateAfterV5.coveringInventory,
        reexportedSchema: reexportedFromV5 && reexportedFromV5.schema,
      })}`
    );

    // Migrate crafted save/6 -> save/7 cleanly and verify M9 defaults + save/7 re-export (evaluated atomically before next _process tick)
    const v6Result = await page.evaluate((raw) => {
      const load = window.__LIVING_SETTLEMENT__.loadSaveJson(raw);
      const state = window.__LIVING_SETTLEMENT__.getState();
      const reexported = JSON.parse(window.__LIVING_SETTLEMENT__.exportSaveJson());
      return { load, state, reexportedSchema: reexported && reexported.schema };
    }, v6Json);
    const v6Load = v6Result.load;
    const stateAfterV6 = v6Result.state;
    assert(
      v6Load &&
        v6Load.ok === true &&
        stateAfterV6.biomeId === 'earth_underground_fl' &&
        stateAfterV6.robotTasks &&
        stateAfterV6.robotTasks['atlas-01'] === 'idle' &&
        stateAfterV6.robotAutoAssign &&
        stateAfterV6.robotAutoAssign['atlas-01'] === true &&
        stateAfterV6.robotPigments &&
        stateAfterV6.robotPigments['atlas-01'] &&
        stateAfterV6.robotPigments['atlas-01'].iris_pigment === 'cyan_sensor' &&
        stateAfterV6.robotPigments['atlas-01'].hair_pigment === 'obsidian_black' &&
        Number(stateAfterV6.experimentRunCount) === 0 &&
        v6Result.reexportedSchema === 'living-settlement-sim/save/7',
      `Pass C: legacy save/6 -> save/7 migration failed: ${JSON.stringify({
        v6Load,
        robotTasks: stateAfterV6.robotTasks,
        robotAutoAssign: stateAfterV6.robotAutoAssign,
        robotPigments: stateAfterV6.robotPigments,
        experimentRunCount: stateAfterV6.experimentRunCount,
        reexportedSchema: v6Result.reexportedSchema,
      })}`
    );

    const cashBeforeBadLoad = await page.evaluate(() => window.__LIVING_SETTLEMENT__.cashUsd);
    const biomeBeforeBadLoad = await page.evaluate(() => window.__LIVING_SETTLEMENT__.biomeId);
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
    const badV3Load = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.loadSaveJson('{"schema":"living-settlement-sim/save/3","soft_contact":"bad"}')
    );
    assert(
      badV3Load && badV3Load.ok === false,
      `Pass C: corrupt save/3 load must return ok === false, got ${JSON.stringify(badV3Load)}`
    );
    const badV4Load = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.loadSaveJson(
        '{"schema":"living-settlement-sim/save/4","biome_id":"jupiter_cloud_city","offworld_eclss":"bad"}'
      )
    );
    assert(
      badV4Load && badV4Load.ok === false,
      `Pass C: corrupt save/4 load must return ok === false, got ${JSON.stringify(badV4Load)}`
    );

    // Smuggled remote non-loopback endpoint URL inside save/7 must be rejected atomically
    const smuggledRemotePayload = JSON.parse(savedMarsJson);
    smuggledRemotePayload.voice_settings.local_endpoint_url = 'https://evil.example.com/v1';
    const smuggledRemoteLoad = await page.evaluate(
      (raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw),
      JSON.stringify(smuggledRemotePayload)
    );
    assert(
      smuggledRemoteLoad && smuggledRemoteLoad.ok === false,
      `Pass C: save/7 with smuggled remote local_endpoint_url must be rejected, got ${JSON.stringify(smuggledRemoteLoad)}`
    );

    // Smuggled unfabricated covering inside save/7 must be rejected atomically without mutating live state
    const smuggledCoveringPayload = JSON.parse(savedEarthJson);
    smuggledCoveringPayload.robots.robots['atlas-01'].covering = 'printed_polymer';
    smuggledCoveringPayload.robots.covering_inventory.printed_polymer = 0;
    smuggledCoveringPayload.robots.fabricated_coverings_total.printed_polymer = 0;
    const smuggledCoveringLoad = await page.evaluate(
      (raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw),
      JSON.stringify(smuggledCoveringPayload)
    );
    assert(
      smuggledCoveringLoad && smuggledCoveringLoad.ok === false,
      `Pass C: save/7 smuggling unfabricated printed_polymer must be rejected atomically, got ${JSON.stringify(smuggledCoveringLoad)}`
    );

    // Fail-closed save/7 bad assigned_task & bad iris/hair pigment payloads must reject atomically without mutating live state
    const badV7TaskPayload = JSON.parse(savedEarthJson);
    badV7TaskPayload.robots.robots['atlas-01'].assigned_task = 'teleport_to_pluto';
    const badV7TaskLoad = await page.evaluate(
      (raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw),
      JSON.stringify(badV7TaskPayload)
    );
    assert(
      badV7TaskLoad && badV7TaskLoad.ok === false,
      `Pass C: save/7 with invalid assigned_task must be rejected atomically, got ${JSON.stringify(badV7TaskLoad)}`
    );

    const badV7PigmentPayload = JSON.parse(savedEarthJson);
    badV7PigmentPayload.robots.robots['atlas-01'].iris_pigment = 'ultraviolet_laser';
    badV7PigmentPayload.robots.robots['atlas-01'].hair_pigment = 'neon_plasma';
    const badV7PigmentLoad = await page.evaluate(
      (raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw),
      JSON.stringify(badV7PigmentPayload)
    );
    assert(
      badV7PigmentLoad && badV7PigmentLoad.ok === false,
      `Pass C: save/7 with invalid iris/hair pigment must be rejected atomically, got ${JSON.stringify(badV7PigmentLoad)}`
    );

    const stateAfterBadLoads = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    const cashAfterBadLoad = stateAfterBadLoads.cashUsd;
    const biomeAfterBadLoad = stateAfterBadLoads.biomeId;
    assert(
      Math.abs(cashAfterBadLoad - cashBeforeBadLoad) < 0.01 &&
        biomeAfterBadLoad === biomeBeforeBadLoad &&
        stateAfterBadLoads.robotCoverings &&
        stateAfterBadLoads.robotCoverings['atlas-01'] === 'none' &&
        stateAfterBadLoads.robotTasks &&
        stateAfterBadLoads.robotTasks['atlas-01'] !== 'teleport_to_pluto' &&
        stateAfterBadLoads.robotPigments &&
        stateAfterBadLoads.robotPigments['atlas-01'] &&
        stateAfterBadLoads.robotPigments['atlas-01'].iris_pigment === 'cyan_sensor' &&
        stateAfterBadLoads.robotPigments['atlas-01'].hair_pigment === 'obsidian_black' &&
        stateAfterBadLoads.fleetSummary &&
        Number(stateAfterBadLoads.fleetSummary.count) === 2,
      `Pass C: corrupt/smuggled save altered live state (cash ${cashBeforeBadLoad} -> ${cashAfterBadLoad}, biome ${biomeBeforeBadLoad} -> ${biomeAfterBadLoad}, cov=${JSON.stringify(stateAfterBadLoads.robotCoverings)}, tasks=${JSON.stringify(stateAfterBadLoads.robotTasks)}, pigments=${JSON.stringify(stateAfterBadLoads.robotPigments)})`
    );

    // Reload valid off-world Martian save/7 and verify exact M4 restoration
    const goodMarsLoad = await page.evaluate(
      (raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw),
      savedMarsJson
    );
    const stateAfterMarsLoad = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      goodMarsLoad &&
        goodMarsLoad.ok === true &&
        stateAfterMarsLoad.biomeId === 'martian_lava_tube' &&
        stateAfterMarsLoad.eclssState &&
        stateAfterMarsLoad.eclssState.architectureId === 'sabatier_plus_ppa' &&
        Math.abs(Number(stateAfterMarsLoad.eclssState.effectiveO2RecoveryPct) - 77.5) < 0.25 &&
        stateAfterMarsLoad.biomeState &&
        stateAfterMarsLoad.biomeState.offworldRigVisible === true,
      `Pass C: valid Martian save/7 restore drifted state: ${JSON.stringify({
        goodMarsLoad,
        biomeId: stateAfterMarsLoad.biomeId,
        eclssState: stateAfterMarsLoad.eclssState,
      })}`
    );

    const goodLoad = await page.evaluate((raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw), savedEarthJson);
    assert(
      goodLoad && goodLoad.ok === true,
      `Pass C: valid Earth save/7 reload must return ok === true, got ${JSON.stringify(goodLoad)}`
    );
    const stateAfterGoodLoad = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      Math.abs(stateAfterGoodLoad.cashUsd - cashAtSave) < 0.01 &&
        stateAfterGoodLoad.biomeId === 'earth_underground_fl' &&
        stateAfterGoodLoad.weatherSequence === 'storm_3d_fl' &&
        stateAfterGoodLoad.visualAssetTier === 'tier1',
      `Pass C: valid Earth save/7 restore drifted state (cash ${cashAtSave} -> ${stateAfterGoodLoad.cashUsd}, biome=${stateAfterGoodLoad.biomeId}, weatherSequence=${stateAfterGoodLoad.weatherSequence}, visualAssetTier=${stateAfterGoodLoad.visualAssetTier})`
    );

    // 12. Milestone 7 Anthro-01 Exact Tendon Wrapping, Motor Lab 2.0s Twitch Benchmark,
    //     Pure-JS Policy Parity Check (<= 1e-4), Covering Toggle & Visual Close-Ups
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.setQuality('high'));
    await waitFrames(page, 250);

    // 12a. Pure-JS loadPolicy + 3-case deterministic parity verification inside live browser worker
    const policyPath = path.resolve(
      __dirname,
      '..',
      'project/data/anthro/policies/smoke_untrained.json'
    );
    const parityFixturePath = path.resolve(
      __dirname,
      '..',
      'project/data/anthro/policies/smoke_untrained_parity_fixture.json'
    );
    const smokePolicyRaw = fs.readFileSync(policyPath, 'utf8');
    const parityFixture = JSON.parse(fs.readFileSync(parityFixturePath, 'utf8'));
    assert(
      Array.isArray(parityFixture.cases) && parityFixture.cases.length === 3,
      `Pass C: expected 3 parity cases in smoke_untrained_parity_fixture.json`
    );

    const policyParity = await page.evaluate(
      async ({ rawPolicy, cases }) => {
        const loadRes = await window.__LIVING_SETTLEMENT_ANTHRO__.loadPolicy(rawPolicy);
        const results = [];
        let overallMaxDiff = 0;
        for (const c of cases) {
          const checkRes = await window.__LIVING_SETTLEMENT_ANTHRO__.runPolicyCheck(c.obs);
          const got = checkRes.action;
          const exp = c.expected_action;
          let caseMax = 0;
          let allFin = Boolean(got && got.length === exp.length);
          for (let i = 0; i < exp.length; i += 1) {
            const v = got[i];
            if (!Number.isFinite(v)) {
              allFin = false;
              break;
            }
            const diff = Math.abs(v - exp[i]);
            if (diff > caseMax) caseMax = diff;
          }
          if (caseMax > overallMaxDiff) overallMaxDiff = caseMax;
          results.push({
            name: c.name,
            actionDim: got ? got.length : 0,
            allFinite: allFin,
            maxAbsDiff: caseMax,
          });
        }
        return {
          ok: Boolean(loadRes && loadRes.ok),
          quality: loadRes ? loadRes.quality : '',
          trainingSteps: loadRes ? loadRes.trainingSteps : 0,
          overallMaxDiff,
          cases: results,
        };
      },
      { rawPolicy: smokePolicyRaw, cases: parityFixture.cases }
    );
    assert(
      policyParity &&
        policyParity.ok === true &&
        policyParity.quality === 'smoke_untrained' &&
        policyParity.cases.length === 3 &&
        policyParity.cases.every(
          (c) => c.allFinite === true && c.actionDim === 416 && c.maxAbsDiff <= 1e-4
        ) &&
        policyParity.overallMaxDiff <= 1e-4,
      `Pass C: pure-JS policy parity check failed (> 1e-4): ${JSON.stringify(policyParity)}`
    );

    // 12b. Open Motor Lab -> loadAnthro + 2.0s Elbow-Flexor Twitch Test (1000 steps @ dt=0.002)
    const openedMotorLab = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.openMotorLab('atlas-01')
    );
    assert(
      openedMotorLab && openedMotorLab.ok === true,
      `Pass C: openMotorLab("atlas-01") failed: ${JSON.stringify(openedMotorLab)}`
    );
    await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.focusAnthroCamera('atlas-01', 'motor_lab')
    );
    await waitFrames(page, 250);

    const twitchStartRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.runMotorLabTwitch('Elbow-Flexor', 0.85, 2.0)
    );
    assert(
      twitchStartRes && twitchStartRes.ok === true,
      `Pass C: runMotorLabTwitch failed: ${JSON.stringify(twitchStartRes)}`
    );

    const waitForAnthroState = async (predicate, label, waitTimeoutMs = 60000) => {
      const deadline = Date.now() + waitTimeoutMs;
      let latest = null;
      while (Date.now() < deadline) {
        latest = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
        if (latest && predicate(latest)) {
          return latest;
        }
        await page.waitForTimeout(100);
      }
      throw new Error(
        `Pass C: timed out waiting for ${label}; last anthroState=${JSON.stringify(
          latest && latest.anthroState
        )}`
      );
    };

    const stateAfterTwitch = await waitForAnthroState(
      (st) =>
        st.anthroLoaded === true &&
        st.anthroState &&
        st.anthroState.twitch_running === false &&
        Number(st.anthroState.twitch_steps_done) >= 1000,
      'Anthro-01 2.0s Motor Lab twitch completion (1000 steps)'
    );
    assert(
      stateAfterTwitch.anthroLoaded === true &&
        stateAfterTwitch.motorLabOpen === true &&
        stateAfterTwitch.anthroAllFinite === true &&
        Number(stateAfterTwitch.anthroPeakForceN) > 1.0 &&
        Number(stateAfterTwitch.anthroWrapPoints) > 400,
      `Pass C: Anthro-01 Motor Lab twitch metrics invalid: ${JSON.stringify(stateAfterTwitch.anthroState)}`
    );
    const measuredRealtimeRatio = Number(stateAfterTwitch.anthroRealtimeRatio);
    assert(
      Number.isFinite(measuredRealtimeRatio) && measuredRealtimeRatio >= 0.5,
      `Pass C: CRITICAL RE-PLAN TRIGGER - anthroRealtimeRatio=${measuredRealtimeRatio} < 0.5x realtime in Desktop MT Chromium! state=${JSON.stringify(stateAfterTwitch.anthroState)}`
    );
    await waitFrames(page, 350);
    const motorLabShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-14-motor-lab.png'
    );

    // 12c. Policy-driven Motor Lab step burst (usePolicy: true) + warning verification
    const setSmokeRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setAnthroPolicy('smoke_untrained')
    );
    const stateSmokePol = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      setSmokeRes &&
        setSmokeRes.ok === true &&
        stateSmokePol.anthroPolicy === 'smoke_untrained' &&
        stateSmokePol.anthroState &&
        stateSmokePol.anthroState.policy_is_untrained === true,
      `Pass C: setAnthroPolicy("smoke_untrained") failed: ${JSON.stringify(stateSmokePol.anthroState)}`
    );

    const policyBurstRes = await page.evaluate(async () => {
      const res = await window.__LIVING_SETTLEMENT_ANTHRO__.anthroPhysics({
        steps: 100,
        usePolicy: true,
        pelvisWeld: true,
        phase: 0.0,
        resetToStanding: true,
      });
      return {
        ok: Boolean(res && res.ok),
        stepsCompleted: Number(res && res.stepsCompleted),
        allFinite: Boolean(res && res.allFinite),
        peakForceN: Number(res && res.peakForceN),
        realtimeRatio: Number(res && res.realtimeRatio),
        totalWrapPoints: Number(res && res.totalWrapPoints),
      };
    });
    assert(
      policyBurstRes &&
        policyBurstRes.ok === true &&
        policyBurstRes.stepsCompleted === 100 &&
        policyBurstRes.allFinite === true &&
        policyBurstRes.peakForceN > 1.0 &&
        policyBurstRes.totalWrapPoints > 400,
      `Pass C: policy-driven Motor Lab burst invalid: ${JSON.stringify(policyBurstRes)}`
    );

    // 12c-2. Milestone 8 Motor Lab Fail-Closed Client-Side Policy Upload E2E (zero external upload, worker stays >= 0.5x RT)
    const badJsonPolRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.loadUploadedPolicyJson('bad_json', '{not valid')
    );
    assert(
      badJsonPolRes && badJsonPolRes.ok === false,
      `Pass C: malformed policy JSON must fail closed, got ${JSON.stringify(badJsonPolRes)}`
    );
    const badDimsPolRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.loadUploadedPolicyJson(
        'bad_dims',
        JSON.stringify({
          schema: 'humanoid-robotics/anthro-policy/1',
          obs_dim: 10,
          action_dim: 4,
          layers: [],
        })
      )
    );
    assert(
      badDimsPolRes && badDimsPolRes.ok === false,
      `Pass C: wrong-dimension policy JSON must fail closed, got ${JSON.stringify(badDimsPolRes)}`
    );

    const rtxDemoPolicyObj = JSON.parse(smokePolicyRaw);
    rtxDemoPolicyObj.quality = 'trained_rtx3080';
    rtxDemoPolicyObj.training_steps = 2000000;
    const rtxDemoPolicyJson = JSON.stringify(rtxDemoPolicyObj);

    const rtxUploadRes = await page.evaluate(
      (raw) => window.__LIVING_SETTLEMENT__.loadUploadedPolicyJson('rtx3080_demo', raw),
      rtxDemoPolicyJson
    );
    assert(
      rtxUploadRes &&
        rtxUploadRes.ok === true &&
        rtxUploadRes.policy_id === 'rtx3080_demo' &&
        rtxUploadRes.quality === 'trained_rtx3080' &&
        Number(rtxUploadRes.training_steps) === 2000000 &&
        rtxUploadRes.is_untrained === false,
      `Pass C: loadUploadedPolicyJson("rtx3080_demo", ...) failed: ${JSON.stringify(rtxUploadRes)}`
    );
    const motorLabPoliciesList = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getMotorLabPolicies()
    );
    const rtxPolicyEntry = Array.isArray(motorLabPoliciesList)
      ? motorLabPoliciesList.find((p) => p && p.id === 'rtx3080_demo')
      : null;
    const smokePolicyEntry = Array.isArray(motorLabPoliciesList)
      ? motorLabPoliciesList.find((p) => p && p.id === 'smoke_untrained')
      : null;
    assert(
      rtxPolicyEntry &&
        rtxPolicyEntry.quality === 'trained_rtx3080' &&
        Number(rtxPolicyEntry.training_steps) === 2000000 &&
        rtxPolicyEntry.is_untrained === false &&
        smokePolicyEntry &&
        smokePolicyEntry.is_untrained === true,
      `Pass C: getMotorLabPolicies() missing rtx3080_demo or altered smoke_untrained status: ${JSON.stringify(motorLabPoliciesList)}`
    );
    // Allow queued worker registration message to land, then step 100 physics steps with rtx3080_demo
    await waitFrames(page, 250);
    const rtxPolicyBurstRes = await page.evaluate(async () => {
      const res = await window.__LIVING_SETTLEMENT_ANTHRO__.anthroPhysics({
        steps: 100,
        usePolicy: true,
        policyId: 'rtx3080_demo',
        pelvisWeld: true,
        phase: 0.0,
        resetToStanding: true,
      });
      return {
        ok: Boolean(res && res.ok),
        policyId: res ? String(res.policyId || '') : '',
        stepsCompleted: Number(res && res.stepsCompleted),
        allFinite: Boolean(res && res.allFinite),
        peakForceN: Number(res && res.peakForceN),
        realtimeRatio: Number(res && res.realtimeRatio),
        totalWrapPoints: Number(res && res.totalWrapPoints),
      };
    });
    assert(
      rtxPolicyBurstRes &&
        rtxPolicyBurstRes.ok === true &&
        rtxPolicyBurstRes.policyId === 'rtx3080_demo' &&
        rtxPolicyBurstRes.stepsCompleted === 100 &&
        rtxPolicyBurstRes.allFinite === true &&
        rtxPolicyBurstRes.realtimeRatio >= 0.5 &&
        rtxPolicyBurstRes.peakForceN > 1.0 &&
        rtxPolicyBurstRes.totalWrapPoints > 400,
      `Pass C: uploaded policy rtx3080_demo worker health check failed: ${JSON.stringify(rtxPolicyBurstRes)}`
    );

    // Verify resetMotorLabStand() completes cleanly while Motor Lab is still OPEN (regression for handleResetAnthro)
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.setAnthroPolicy('manual');
    });
    const resetStandRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.resetMotorLabStand()
    );
    assert(
      resetStandRes && resetStandRes.ok === true,
      `Pass C: resetMotorLabStand() failed: ${JSON.stringify(resetStandRes)}`
    );
    // Wait until the worker's async anthroReset reply updates window.__LIVING_SETTLEMENT_ANTHRO__.lastPeakForceN -> 0
    const resetWorkerSnap = await (async () => {
      const deadline = Date.now() + 15000;
      let latest = null;
      while (Date.now() < deadline) {
        latest = await page.evaluate(() => {
          const a = window.__LIVING_SETTLEMENT_ANTHRO__;
          const st = window.__LIVING_SETTLEMENT__.getState();
          return {
            lastError: a ? String(a.lastError || '') : 'missing_bridge',
            lastPeakForceN: a ? Number(a.lastPeakForceN) : -1,
            lastWrapPoints: a ? Number(a.lastWrapPoints) : 0,
            lastAllFinite: Boolean(a && a.lastAllFinite),
            motorLabOpen: Boolean(st && st.motorLabOpen),
            anthroMode: st ? String(st.anthroMode || '') : '',
            anthroAllFinite: Boolean(st && st.anthroAllFinite),
            anthroPeakForceN: st ? Number(st.anthroPeakForceN) : -1,
          };
        });
        if (latest.lastError !== '') {
          return latest;
        }
        if (
          latest.motorLabOpen === true &&
          latest.lastPeakForceN === 0 &&
          latest.lastWrapPoints > 400 &&
          latest.lastAllFinite === true &&
          latest.anthroPeakForceN === 0
        ) {
          return latest;
        }
        await page.waitForTimeout(100);
      }
      throw new Error(
        `Pass C: timed out waiting for Motor Lab resetAnthro worker reply; last=${JSON.stringify(latest)}`
      );
    })();
    await waitFrames(page, 300);
    const postResetErrorCheck = await page.evaluate(() => ({
      lastError: String(
        (window.__LIVING_SETTLEMENT_ANTHRO__ && window.__LIVING_SETTLEMENT_ANTHRO__.lastError) || ''
      ),
      anthroMode: String(window.__LIVING_SETTLEMENT__.getState().anthroMode || ''),
    }));
    assert(
      resetWorkerSnap.lastError === '' &&
        postResetErrorCheck.lastError === '' &&
        postResetErrorCheck.anthroMode !== 'motor_lab_kinematic_fallback' &&
        resetWorkerSnap.lastWrapPoints > 400 &&
        resetWorkerSnap.anthroAllFinite === true,
      `Pass C: resetMotorLabStand() triggered worker error or fallback: snap=${JSON.stringify(resetWorkerSnap)}, post=${JSON.stringify(postResetErrorCheck)}`
    );
    // 12c-bis. Vendored 17-clip Anthro-01 Showcase Clip Replay E2E (hierarchical fruit_juicing_gru, pancake_cooking_gru, sapling_planting_gru, Mars modular_plastic_assembly_mars_gru)
    const showcaseClips = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getShowcaseClips()
    );
    assert(
      Array.isArray(showcaseClips) && showcaseClips.length === 17,
      `Pass C: expected 17 vendored showcase clips, got ${Array.isArray(showcaseClips) ? showcaseClips.length : typeof showcaseClips}`
    );
    const fjClipEntry = showcaseClips.find((c) => c && c.clip_id === 'fruit_juicing_gru');
    const pcClipEntry = showcaseClips.find((c) => c && c.clip_id === 'pancake_cooking_gru');
    const mpaMarsClipEntry = showcaseClips.find(
      (c) => c && c.clip_id === 'modular_plastic_assembly_mars_gru'
    );
    const spgClipEntry = showcaseClips.find((c) => c && c.clip_id === 'sapling_planting_gru');
    assert(
      fjClipEntry &&
        fjClipEntry.controller_type === 'neural_hierarchical_gru' &&
        pcClipEntry &&
        pcClipEntry.controller_type === 'neural_decoupled_gru' &&
        mpaMarsClipEntry &&
        mpaMarsClipEntry.controller_type === 'neural_decoupled_gru' &&
        spgClipEntry &&
        spgClipEntry.controller_type === 'neural_hierarchical_gru',
      `Pass C: missing expected M31/M32/M35/M37 showcase clips: fj=${JSON.stringify(fjClipEntry)}, pc=${JSON.stringify(pcClipEntry)}, mpaMars=${JSON.stringify(mpaMarsClipEntry)}, spg=${JSON.stringify(spgClipEntry)}`
    );
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.focusAnthroCamera('atlas-01', 'full');
      window.__LIVING_SETTLEMENT__.playShowcaseClip('fruit_juicing_gru', true);
      window.__LIVING_SETTLEMENT__.seekShowcaseClip(13.0);
    });
    await waitFrames(page, 350);
    const fjShowcaseState = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getAnthroState()
    );
    assert(
      fjShowcaseState &&
        fjShowcaseState.anthro_mode === 'showcase_clip_replay' &&
        fjShowcaseState.showcase &&
        fjShowcaseState.showcase.clip_id === 'fruit_juicing_gru' &&
        fjShowcaseState.showcase.simulation_only === true &&
        fjShowcaseState.showcase.physical_operation_authorized === false,
      `Pass C: unexpected fruit_juicing_gru showcase state: ${JSON.stringify(fjShowcaseState)}`
    );
    const showcaseFruitShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'motor-lab-showcase-fruit-juicing-gru.png'
    );

    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.playShowcaseClip('pancake_cooking_gru', true);
      window.__LIVING_SETTLEMENT__.seekShowcaseClip(8.2);
    });
    await waitFrames(page, 350);
    const pcShowcaseState = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getAnthroState()
    );
    assert(
      pcShowcaseState &&
        pcShowcaseState.anthro_mode === 'showcase_clip_replay' &&
        pcShowcaseState.showcase &&
        pcShowcaseState.showcase.clip_id === 'pancake_cooking_gru' &&
        pcShowcaseState.showcase.simulation_only === true,
      `Pass C: unexpected pancake_cooking_gru showcase state: ${JSON.stringify(pcShowcaseState)}`
    );
    const showcasePancakeShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'motor-lab-showcase-pancake-cooking-gru.png'
    );

    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.playShowcaseClip('sapling_planting_gru', true);
      window.__LIVING_SETTLEMENT__.seekShowcaseClip(12.5);
    });
    await waitFrames(page, 350);
    const spgShowcaseState = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getAnthroState()
    );
    assert(
      spgShowcaseState &&
        spgShowcaseState.anthro_mode === 'showcase_clip_replay' &&
        spgShowcaseState.showcase &&
        spgShowcaseState.showcase.clip_id === 'sapling_planting_gru' &&
        spgShowcaseState.showcase.simulation_only === true &&
        spgShowcaseState.showcase.physical_operation_authorized === false,
      `Pass C: unexpected sapling_planting_gru showcase state: ${JSON.stringify(spgShowcaseState)}`
    );
    const showcaseSaplingShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'motor-lab-showcase-sapling-planting-gru.png'
    );

    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.stopShowcaseClip(true);
    });
    await waitFrames(page, 250);
    const showcaseStoppedState = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getAnthroState()
    );
    assert(
      showcaseStoppedState &&
        showcaseStoppedState.showcase &&
        showcaseStoppedState.showcase.active === false,
      `Pass C: stopShowcaseClip(true) did not deactivate showcase mode: ${JSON.stringify(showcaseStoppedState)}`
    );

    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.closeMotorLab();
    });
    await waitFrames(page, 400);

    // 12d. Exact tendon wrapping active on close uncovered Anthro-01 + Atrium & 5-Finger Hand Close-Up screenshots
    const stateExactWraps = await waitForAnthroState(
      (st) =>
        st.motorLabOpen === false &&
        st.anthroLoaded === true &&
        st.anthroMode === 'wasm_exact_tendons' &&
        Number(st.anthroWrapPoints) > 400,
      'Anthro-01 live wasm_exact_tendons streaming'
    );

    await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.focusAnthroCamera('atlas-01', 'full')
    );
    await waitFrames(page, 350);
    const anthroAtriumShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-13-anthro-atrium.png'
    );

    await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.focusAnthroCamera('atlas-01', 'hand_r')
    );
    await waitFrames(page, 350);
    const anthroHandShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-15-anthro-hand-closeup.png'
    );
    assert(
      !anthroAtriumShot.buf.equals(anthroHandShot.buf),
      'Pass C: hand close-up screenshot must visually differ from atrium full-body shot'
    );

    await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.focusAnthroCamera('atlas-01', 'reset')
    );

    // 12e. Covering toggle round-trip: none -> legacy_printed_shell (drops exact wraps) -> locked reject -> none (resumes exact wraps)
    const covShellRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setRobotCovering('atlas-01', 'legacy_printed_shell')
    );
    const stateShell = await waitForAnthroState(
      (st) =>
        st.robotCoverings &&
        st.robotCoverings['atlas-01'] === 'legacy_printed_shell' &&
        st.anthroMode === 'kinematic_preview' &&
        Number(st.anthroWrapPoints) === 0,
      'Anthro-01 covering toggle disabling wasm_exact_tendons -> kinematic_preview',
      15000
    );
    assert(
      covShellRes &&
        covShellRes.ok === true &&
        stateShell.robotCoverings &&
        stateShell.robotCoverings['atlas-01'] === 'legacy_printed_shell' &&
        stateShell.anthroMode === 'kinematic_preview' &&
        Number(stateShell.anthroWrapPoints) === 0,
      `Pass C: covering toggle to legacy_printed_shell failed or kept exact wraps active: ${JSON.stringify({
        covShellRes,
        robotCoverings: stateShell.robotCoverings,
        anthroMode: stateShell.anthroMode,
        anthroWrapPoints: stateShell.anthroWrapPoints,
      })}`
    );
    const covLockedRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setRobotCovering('atlas-01', 'printed_polymer')
    );
    assert(
      covLockedRes && covLockedRes.ok === false,
      `Pass C: locked covering printed_polymer must be rejected, got ${JSON.stringify(covLockedRes)}`
    );
    const covNoneRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setRobotCovering('atlas-01', 'none')
    );
    const stateRestoredNone = await waitForAnthroState(
      (st) =>
        st.robotCoverings &&
        st.robotCoverings['atlas-01'] === 'none' &&
        st.anthroMode === 'wasm_exact_tendons' &&
        Number(st.anthroWrapPoints) > 400,
      'Anthro-01 covering restore to none re-enabling wasm_exact_tendons',
      15000
    );
    assert(
      covNoneRes &&
        covNoneRes.ok === true &&
        stateRestoredNone.robotCoverings &&
        stateRestoredNone.robotCoverings['atlas-01'] === 'none' &&
        stateRestoredNone.anthroMode === 'wasm_exact_tendons' &&
        Number(stateRestoredNone.anthroWrapPoints) > 400,
      `Pass C: covering restore to none failed or did not resume wasm_exact_tendons: ${JSON.stringify({
        covNoneRes,
        robotCoverings: stateRestoredNone.robotCoverings,
        anthroMode: stateRestoredNone.anthroMode,
        anthroWrapPoints: stateRestoredNone.anthroWrapPoints,
      })}`
    );
    // 13. Milestone 8 & 9 E2E: Offline-Safe Hub Hooks, Dynamic Multi-Humanoid Fleet, Autonomous Scheduling,
    //     Iris/Hair Pigments, Quantitative Experiments, Local 3-Slot Saves, and Wave-2/Wave-3 PBR Visuals
    // 13a. Static GitHub Pages offline-safe live hub hooks (zero outbound network calls / zero errors)
    const offlineBioExpRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.dispatchLabExperiment('bioprinting')
    );
    assert(
      offlineBioExpRes &&
        offlineBioExpRes.ok === false &&
        (offlineBioExpRes.reason === 'hub_offline' || offlineBioExpRes.error === 'hub_offline'),
      `Pass C: offline dispatchLabExperiment("bioprinting") must return ok:false/hub_offline, got ${JSON.stringify(offlineBioExpRes)}`
    );
    const offlineMlExpRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.dispatchLabExperiment('motor_lab')
    );
    assert(
      offlineMlExpRes &&
        offlineMlExpRes.ok === false &&
        (offlineMlExpRes.reason === 'hub_offline' || offlineMlExpRes.error === 'hub_offline'),
      `Pass C: offline dispatchLabExperiment("motor_lab") must return ok:false/hub_offline, got ${JSON.stringify(offlineMlExpRes)}`
    );
    const offlineArtifactRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.saveExperimentArtifact('workshop', 'test_run.json', '{}')
    );
    assert(
      offlineArtifactRes &&
        offlineArtifactRes.ok === false &&
        (offlineArtifactRes.reason === 'hub_offline' || offlineArtifactRes.error === 'hub_offline'),
      `Pass C: offline saveExperimentArtifact("workshop", ...) must return ok:false/hub_offline, got ${JSON.stringify(offlineArtifactRes)}`
    );
    const offlinePoliciesRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.refreshHubAnthroPolicies()
    );
    assert(
      offlinePoliciesRes &&
        offlinePoliciesRes.ok === false &&
        (offlinePoliciesRes.reason === 'hub_offline' || offlinePoliciesRes.error === 'hub_offline'),
      `Pass C: offline refreshHubAnthroPolicies() must return ok:false/hub_offline, got ${JSON.stringify(offlinePoliciesRes)}`
    );

    const buildMetaCheck = await page.evaluate(async () => {
      const bm = window.__LIVING_SETTLEMENT_BUILD__ || null;
      const manifestResp = await fetch('./build-manifest.json');
      const manifest = manifestResp.ok ? await manifestResp.json() : null;
      return { bm, manifest };
    });
    assert(
      buildMetaCheck &&
        buildMetaCheck.bm &&
        typeof buildMetaCheck.bm.simSha === 'string' &&
        buildMetaCheck.manifest &&
        typeof buildMetaCheck.manifest.simSha === 'string' &&
        buildMetaCheck.bm.simSha === buildMetaCheck.manifest.simSha &&
        buildMetaCheck.bm.simSha !== '0000000000000000000000000000000000000000',
      `Pass C: window.__LIVING_SETTLEMENT_BUILD__.simSha / build-manifest.json invalid: ${JSON.stringify(buildMetaCheck)}`
    );

    const offlinePromoteRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.promoteRunDirection(
        'workshop_experiments',
        'Offline fail-closed check',
        'benchmark_run'
      )
    );
    assert(
      offlinePromoteRes &&
        offlinePromoteRes.ok === false &&
        (offlinePromoteRes.reason === 'hub_offline' || offlinePromoteRes.error === 'hub_offline'),
      `Pass C: offline promoteRunDirection() must return ok:false/hub_offline, got ${JSON.stringify(offlinePromoteRes)}`
    );

    const offlineExportContribRes = await page.evaluate(() => {
      const hasDownloadFn = Boolean(
        window.__LIVING_SETTLEMENT_HUB__ &&
          typeof window.__LIVING_SETTLEMENT_HUB__.downloadContributionBundle === 'function'
      );
      const res = window.__LIVING_SETTLEMENT__.exportPromotionBundle(
        'workshop_experiments',
        'Pass C offline contribution bundle export',
        'covering_trade',
        'external-verifier'
      );
      return { hasDownloadFn, res };
    });
    assert(
      offlineExportContribRes &&
        offlineExportContribRes.hasDownloadFn === true &&
        offlineExportContribRes.res &&
        offlineExportContribRes.res.ok === true &&
        offlineExportContribRes.res.bundle &&
        offlineExportContribRes.res.bundle.schema === 'settlement-sim/contribution/1' &&
        offlineExportContribRes.res.bundle.simulation_only === true &&
        offlineExportContribRes.res.bundle.physical_operation_authorized === false &&
        offlineExportContribRes.res.bundle.manufacturing_release === false &&
        offlineExportContribRes.res.bundle.human_review_required === true &&
        offlineExportContribRes.res.bundle.sim_sha !== '0000000000000000000000000000000000000000' &&
        offlineExportContribRes.res.bundle.repo_sha !== '0000000000000000000000000000000000000000',
      `Pass C: offline exportPromotionBundle() failed schema/safety/download checks: ${JSON.stringify(offlineExportContribRes)}`
    );

    // 13b. Restore clean Earth boot state for M8 fleet fabrication, bioprinted skin growth, and Wave-2 PBR captures
    const restoreCleanBootRes = await page.evaluate(
      (raw) => window.__LIVING_SETTLEMENT__.loadSaveJson(raw),
      cleanBootSaveJson
    );
    assert(
      restoreCleanBootRes && restoreCleanBootRes.ok === true,
      `Pass C: failed to restore cleanBootSaveJson for M8 fleet/coverings E2E: ${JSON.stringify(restoreCleanBootRes)}`
    );
    await waitFrames(page, 250);

    const m8InitialFleet = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getFleetSummary()
    );
    assert(
      m8InitialFleet &&
        Number(m8InitialFleet.count) === 2 &&
        Array.isArray(m8InitialFleet.robot_visual_ids) &&
        m8InitialFleet.robot_visual_ids.length === 2 &&
        m8InitialFleet.robots &&
        m8InitialFleet.robots['atlas-01'] &&
        m8InitialFleet.robots['atlas-01'].covering === 'none' &&
        m8InitialFleet.robots['pocketpal-02'] &&
        m8InitialFleet.robots['pocketpal-02'].covering === 'none',
      `Pass C: expected clean 2-robot uncovered fleet before M8 fabrication, got ${JSON.stringify(m8InitialFleet)}`
    );

    const fabAnthro3Res = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.fabricateHumanoid('Anthro-03', 'standard_anthro', 'maintenance')
    );
    assert(
      fabAnthro3Res && fabAnthro3Res.ok === true && fabAnthro3Res.robot_id === 'anthro-03',
      `Pass C: fabricateHumanoid("Anthro-03", "standard_anthro", "maintenance") failed: ${JSON.stringify(fabAnthro3Res)}`
    );
    const fleetAfterFab3 = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getFleetSummary()
    );
    assert(
      fleetAfterFab3 &&
        Number(fleetAfterFab3.count) === 3 &&
        Array.isArray(fleetAfterFab3.robot_visual_ids) &&
        fleetAfterFab3.robot_visual_ids.length === 3 &&
        fleetAfterFab3.robots &&
        fleetAfterFab3.robots['anthro-03'] &&
        fleetAfterFab3.robots['anthro-03'].covering === 'none',
      `Pass C: expected 3 uncovered RobotVisual3D rigs after fabricating Anthro-03, got ${JSON.stringify(fleetAfterFab3)}`
    );

    // Unfabricated covering must fail closed with requires_fabrication
    const unfabEquipRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.equipRobotCovering('atlas-01', 'printed_polymer')
    );
    assert(
      unfabEquipRes &&
        unfabEquipRes.ok === false &&
        (unfabEquipRes.reason === 'requires_fabrication' ||
          unfabEquipRes.error === 'requires_fabrication'),
      `Pass C: unfabricated equipRobotCovering("atlas-01", "printed_polymer") must return requires_fabrication, got ${JSON.stringify(unfabEquipRes)}`
    );

    // Fabricate printed_polymer & printed_metal and equip printed_polymer onto anthro-03 with exact stock conservation
    const fabPolyRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.fabricateCovering('printed_polymer')
    );
    const fabMetalRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.fabricateCovering('printed_metal')
    );
    assert(
      fabPolyRes && fabPolyRes.ok === true && fabMetalRes && fabMetalRes.ok === true,
      `Pass C: fabricateCovering(printed_polymer/printed_metal) failed: ${JSON.stringify({ fabPolyRes, fabMetalRes })}`
    );
    const fleetAfterFabCov = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getFleetSummary()
    );
    assert(
      fleetAfterFabCov &&
        fleetAfterFabCov.covering_inventory &&
        Number(fleetAfterFabCov.covering_inventory.printed_polymer) === 1 &&
        Number(fleetAfterFabCov.covering_inventory.printed_metal) === 1,
      `Pass C: expected printed_polymer=1 and printed_metal=1 after fabrication, got ${JSON.stringify(fleetAfterFabCov && fleetAfterFabCov.covering_inventory)}`
    );

    const equipPolyRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.equipRobotCovering('anthro-03', 'printed_polymer')
    );
    const fleetAfterEquipPoly = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getFleetSummary()
    );
    assert(
      equipPolyRes &&
        equipPolyRes.ok === true &&
        fleetAfterEquipPoly &&
        fleetAfterEquipPoly.robots &&
        fleetAfterEquipPoly.robots['anthro-03'] &&
        fleetAfterEquipPoly.robots['anthro-03'].covering === 'printed_polymer' &&
        Number(fleetAfterEquipPoly.covering_inventory.printed_polymer) === 0 &&
        Number(fleetAfterEquipPoly.covering_inventory.printed_metal) === 1,
      `Pass C: equipping printed_polymer onto anthro-03 failed stock conservation: ${JSON.stringify({
        equipPolyRes,
        fleetAfterEquipPoly,
      })}`
    );

    // Grow vascularized bioprinted_skin construct + Anagen scalp hair and equip onto atlas-01 at 0.60 cutaway opacity
    const startSkinRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.startAnthroSkinPrint()
    );
    assert(
      startSkinRes && startSkinRes.ok === true,
      `Pass C: startAnthroSkinPrint() failed: ${JSON.stringify(startSkinRes)}`
    );
    // Advance 7.5 sim hours so the 4h vascular skin batch completes cleanly AND hour_of_day reaches ~7.5 (Grow Room LEDs ON & sunlit surface)
    const skinGrowFfRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.fastForward(7.5, false)
    );
    assert(
      skinGrowFfRes && Number(skinGrowFfRes.elapsed_hours) >= 7.4,
      `Pass C: fastForward(7.5, false) for anthro_vascular_skin failed: ${JSON.stringify(skinGrowFfRes)}`
    );
    const fleetAfterSkinGrow = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getFleetSummary()
    );
    assert(
      fleetAfterSkinGrow &&
        fleetAfterSkinGrow.covering_inventory &&
        Number(fleetAfterSkinGrow.covering_inventory.bioprinted_skin) >= 1 &&
        Number(fleetAfterSkinGrow.bioprinted_skin_batches_count) >= 1,
      `Pass C: expected completed bioprinted_skin construct in inventory, got ${JSON.stringify(fleetAfterSkinGrow)}`
    );

    const equipSkinRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.equipRobotCovering('atlas-01', 'bioprinted_skin')
    );
    const setSkinOpacityRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setCoveringOpacity('atlas-01', 0.6)
    );
    const fleetWithSkin = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getFleetSummary()
    );
    const atlasSkinEntry =
      fleetWithSkin && fleetWithSkin.robots ? fleetWithSkin.robots['atlas-01'] : null;
    assert(
      equipSkinRes &&
        equipSkinRes.ok === true &&
        setSkinOpacityRes &&
        setSkinOpacityRes.ok === true &&
        atlasSkinEntry &&
        atlasSkinEntry.covering === 'bioprinted_skin' &&
        Math.abs(Number(atlasSkinEntry.covering_opacity) - 0.6) < 0.01 &&
        Number(fleetWithSkin.covering_inventory.bioprinted_skin) === 0 &&
        atlasSkinEntry.skin_metrics &&
        Number(atlasSkinEntry.skin_metrics.vascular_perfusion_pct) >= 75.0 &&
        Number(atlasSkinEntry.skin_metrics.hair_follicle_density_per_cm2) >= 80.0,
      `Pass C: equipping bioprinted_skin with 0.60 cutaway onto atlas-01 failed: ${JSON.stringify({
        equipSkinRes,
        setSkinOpacityRes,
        atlasSkinEntry,
        inventory: fleetWithSkin && fleetWithSkin.covering_inventory,
      })}`
    );

    // Frame crisp close-up of atlas-01 wearing translucent vascularized bioprinted skin + Anagen hair over titanium endoskeleton + 5-finger hands
    await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.focusAnthroCamera('atlas-01', 'full')
    );
    await waitFrames(page, 400);
    const anthroBioprintedSkinShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-16-anthro-bioprinted-skin.png'
    );
    assert(
      !anthroAtriumShot.buf.equals(anthroBioprintedSkinShot.buf),
      'Pass C: bioprinted skin close-up must visually differ from uncovered atrium shot'
    );
    await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.focusAnthroCamera('atlas-01', 'reset')
    );

    // 13b-2. Milestone 9 Autonomous Fleet Scheduling, Iris/Hair Pigments, Quantitative Experiments & Workshop Visual
    const m9TaskRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setRobotTask('anthro-03', 'tend_crops', true)
    );
    const m9AutoRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setRobotAutoAssign('anthro-03', false)
    );
    const m9PigmentRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setRobotPigments('atlas-01', 'emerald_green', 'auburn_copper')
    );
    const m9StateAfterAssign = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      m9TaskRes &&
        m9TaskRes.ok === true &&
        m9AutoRes &&
        m9AutoRes.ok === true &&
        m9StateAfterAssign.robotTasks &&
        m9StateAfterAssign.robotTasks['anthro-03'] === 'tend_crops' &&
        m9StateAfterAssign.robotAutoAssign &&
        m9StateAfterAssign.robotAutoAssign['anthro-03'] === false,
      `Pass C: M9 setRobotTask/setRobotAutoAssign failed: ${JSON.stringify({
        m9TaskRes,
        m9AutoRes,
        robotTasks: m9StateAfterAssign.robotTasks,
        robotAutoAssign: m9StateAfterAssign.robotAutoAssign,
      })}`
    );
    assert(
      m9PigmentRes &&
        m9PigmentRes.ok === true &&
        m9StateAfterAssign.robotPigments &&
        m9StateAfterAssign.robotPigments['atlas-01'] &&
        m9StateAfterAssign.robotPigments['atlas-01'].iris_pigment === 'emerald_green' &&
        m9StateAfterAssign.robotPigments['atlas-01'].hair_pigment === 'auburn_copper',
      `Pass C: M9 setRobotPigments("atlas-01", "emerald_green", "auburn_copper") failed: ${JSON.stringify({
        m9PigmentRes,
        robotPigments: m9StateAfterAssign.robotPigments,
      })}`
    );

    const m9ExpLocoRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.runHumanoidExperiment('atlas-01', 'locomotion_benchmark')
    );
    const m9ExpSkinRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.runHumanoidExperiment('atlas-01', 'vascular_skin_flex')
    );
    const m9ExpRuns = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getExperimentRuns('atlas-01')
    );
    const m9ExpJsonStr = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.exportExperimentRunsJson('atlas-01')
    );
    const m9ExpCsvStr = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.exportExperimentRunsCsv('atlas-01')
    );
    const m9ExpJsonParsed = JSON.parse(m9ExpJsonStr);
    const m9ExpCsvLines = String(m9ExpCsvStr || '')
      .trim()
      .split(/\r?\n/)
      .filter((line) => line.length > 0);
    assert(
      m9ExpLocoRes &&
        m9ExpLocoRes.ok === true &&
        m9ExpSkinRes &&
        m9ExpSkinRes.ok === true &&
        Array.isArray(m9ExpRuns) &&
        m9ExpRuns.length >= 2 &&
        m9ExpJsonParsed &&
        m9ExpJsonParsed.schema === 'living-settlement-sim/experiment-runs/1' &&
        m9ExpJsonParsed.simulation_only === true &&
        Array.isArray(m9ExpJsonParsed.runs) &&
        m9ExpJsonParsed.runs.length >= 2 &&
        m9ExpCsvLines.length >= 3 &&
        m9ExpCsvLines[0].includes('run_id,seq,robot_id') &&
        m9ExpCsvStr.includes('locomotion_benchmark') &&
        m9ExpCsvStr.includes('vascular_skin_flex'),
      `Pass C: M9 humanoid experiments / JSON / CSV export verification failed: ${JSON.stringify({
        m9ExpLocoRes,
        m9ExpSkinRes,
        runsCount: Array.isArray(m9ExpRuns) ? m9ExpRuns.length : -1,
        jsonSchema: m9ExpJsonParsed && m9ExpJsonParsed.schema,
        simulationOnly: m9ExpJsonParsed && m9ExpJsonParsed.simulation_only,
        csvLinesCount: m9ExpCsvLines.length,
      })}`
    );

    // Dock Atlas-01 inside the upgraded Robot Workshop wearing emerald-iris + auburn-hair translucent bioprinted skin
    // beside the Wave-3 robot_charger_pad and storage_shelf for passC-20-m9-fleet-work-and-experiments.png
    await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setRobotTask('atlas-01', 'recharge_dock', true)
    );
    const m9DockCmdRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.sendRobotCommand('atlas-01', 'dock at workshop')
    );
    assert(
      m9DockCmdRes &&
        m9DockCmdRes.ok === true &&
        m9DockCmdRes.tool_called === 'dock_at_workshop' &&
        m9DockCmdRes.tool_result &&
        m9DockCmdRes.tool_result.task_type === 'dock_workshop',
      `Pass C: dock at workshop command for M9 Workshop shot failed: ${JSON.stringify(m9DockCmdRes)}`
    );
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.fastForward(0.1, false));
    const m9WorkshopCamFp = await page.evaluate(() => window.__LIVING_SETTLEMENT__.toggleCamera());
    assert(
      m9WorkshopCamFp === 'first_person',
      `Pass C: expected first_person for M9 Workshop capture, got ${m9WorkshopCamFp}`
    );
    const m9WorkshopPoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(13.8, -7.9, -1.8, -146.0, -6.0)
    );
    assert(
      m9WorkshopPoseRes && m9WorkshopPoseRes.ok === true,
      `Pass C: setPlayerPose for M9 Robot Workshop capture failed: ${JSON.stringify(m9WorkshopPoseRes)}`
    );
    await waitFrames(page, 400);
    const m9FleetWorkAndExperimentsShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-20-m9-fleet-work-and-experiments.png'
    );
    const m9WorkshopCamTp = await page.evaluate(() => window.__LIVING_SETTLEMENT__.toggleCamera());
    assert(
      m9WorkshopCamTp === 'third_person',
      `Pass C: expected third_person restored after M9 Workshop capture, got ${m9WorkshopCamTp}`
    );
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.setPlayerPose(0.0, -7.9, 2.0, 0.0, -8.0));
    await waitFrames(page, 200);

    // Unequip bioprinted_skin back to none & decommission anthro-03 cleanly (stock conservation + zero orphan RobotVisual3D nodes)
    const unequipSkinRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.equipRobotCovering('atlas-01', 'none')
    );
    const decomAnthro3Res = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.decommissionHumanoid('anthro-03')
    );
    const fleetAfterCleanup = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.getFleetSummary()
    );
    assert(
      unequipSkinRes &&
        unequipSkinRes.ok === true &&
        decomAnthro3Res &&
        decomAnthro3Res.ok === true &&
        decomAnthro3Res.returned_covering === 'printed_polymer' &&
        fleetAfterCleanup &&
        Number(fleetAfterCleanup.count) === 2 &&
        Array.isArray(fleetAfterCleanup.robot_visual_ids) &&
        fleetAfterCleanup.robot_visual_ids.length === 2 &&
        !fleetAfterCleanup.robot_visual_ids.includes('anthro-03') &&
        Number(fleetAfterCleanup.covering_inventory.bioprinted_skin) === 1 &&
        Number(fleetAfterCleanup.covering_inventory.printed_polymer) === 1 &&
        Number(fleetAfterCleanup.covering_inventory.printed_metal) === 1,
      `Pass C: M8 covering unequip / decommission cleanup failed stock conservation or left orphan visuals: ${JSON.stringify({
        unequipSkinRes,
        decomAnthro3Res,
        fleetAfterCleanup,
      })}`
    );

    // 13b-3. Milestone 9 Client-Side 3-Slot Local Save Manager (localStorage) E2E
    const localSlotSaveBundle = await page.evaluate(() => {
      const saveRes = window.__LIVING_SETTLEMENT__.saveBrowserSlot('slot_1');
      const state = window.__LIVING_SETTLEMENT__.getState();
      const slots = window.__LIVING_SETTLEMENT__.listBrowserSlots();
      return { saveRes, state, slots };
    });
    const stateBeforeLocalSlot = localSlotSaveBundle.state;
    const saveSlot1Res = localSlotSaveBundle.saveRes;
    const slotsAfterSave = localSlotSaveBundle.slots;
    const slot1AfterSave = Array.isArray(slotsAfterSave)
      ? slotsAfterSave.find((s) => s && s.slot_id === 'slot_1')
      : null;
    assert(
      saveSlot1Res &&
        saveSlot1Res.ok === true &&
        slot1AfterSave &&
        slot1AfterSave.occupied === true &&
        slot1AfterSave.meta &&
        slot1AfterSave.meta.schema === 'living-settlement-sim/save/7',
      `Pass C: saveBrowserSlot("slot_1") or listBrowserSlots() failed: ${JSON.stringify({
        saveSlot1Res,
        slot1AfterSave,
      })}`
    );

    // Mutate live state, then verify loadBrowserSlot("slot_1") restores previous state atomically
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT__.setBiomeScenario('lunar_south_pole');
      window.__LIVING_SETTLEMENT__.setRobotPigments('atlas-01', 'sapphire_blue', 'silver_platinum');
    });
    const stateMutatedBeforeSlotLoad = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      stateMutatedBeforeSlotLoad.biomeId === 'lunar_south_pole' &&
        stateMutatedBeforeSlotLoad.robotPigments &&
        stateMutatedBeforeSlotLoad.robotPigments['atlas-01'] &&
        stateMutatedBeforeSlotLoad.robotPigments['atlas-01'].iris_pigment === 'sapphire_blue',
      `Pass C: failed to mutate live state before loadBrowserSlot("slot_1")`
    );

    const localSlotLoadBundle = await page.evaluate(() => {
      const loadRes = window.__LIVING_SETTLEMENT__.loadBrowserSlot('slot_1');
      const state = window.__LIVING_SETTLEMENT__.getState();
      return { loadRes, state };
    });
    const loadSlot1Res = localSlotLoadBundle.loadRes;
    const stateAfterSlot1Load = localSlotLoadBundle.state;
    assert(
      loadSlot1Res &&
        loadSlot1Res.ok === true &&
        stateAfterSlot1Load.biomeId === stateBeforeLocalSlot.biomeId &&
        Math.abs(stateAfterSlot1Load.cashUsd - stateBeforeLocalSlot.cashUsd) < 0.01 &&
        Number(stateAfterSlot1Load.experimentRunCount) === Number(stateBeforeLocalSlot.experimentRunCount) &&
        stateAfterSlot1Load.robotPigments &&
        stateAfterSlot1Load.robotPigments['atlas-01'] &&
        stateAfterSlot1Load.robotPigments['atlas-01'].iris_pigment === 'emerald_green' &&
        stateAfterSlot1Load.robotPigments['atlas-01'].hair_pigment === 'auburn_copper',
      `Pass C: loadBrowserSlot("slot_1") did not restore state atomically: ${JSON.stringify({
        loadSlot1Res,
        beforeBiome: stateBeforeLocalSlot.biomeId,
        afterBiome: stateAfterSlot1Load.biomeId,
        beforeCash: stateBeforeLocalSlot.cashUsd,
        afterCash: stateAfterSlot1Load.cashUsd,
        afterPigments: stateAfterSlot1Load.robotPigments && stateAfterSlot1Load.robotPigments['atlas-01'],
      })}`
    );

    const badSlotSaveRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.saveBrowserSlot('../bad')
    );
    assert(
      badSlotSaveRes && badSlotSaveRes.ok === false,
      `Pass C: saveBrowserSlot("../bad") must fail closed, got ${JSON.stringify(badSlotSaveRes)}`
    );
    const deleteSlot1Res = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.deleteBrowserSlot('slot_1')
    );
    const slotsAfterDelete = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.listBrowserSlots()
    );
    const slot1AfterDelete = Array.isArray(slotsAfterDelete)
      ? slotsAfterDelete.find((s) => s && s.slot_id === 'slot_1')
      : null;
    assert(
      deleteSlot1Res &&
        deleteSlot1Res.ok === true &&
        slot1AfterDelete &&
        slot1AfterDelete.occupied === false,
      `Pass C: deleteBrowserSlot("slot_1") failed to clear slot cleanly: ${JSON.stringify({
        deleteSlot1Res,
        slot1AfterDelete,
      })}`
    );

    // 13c. Wave-2 Tripo H3.1 Hero Lab Machine Visual Captures (1st-person unobstructed high-LOD shots)
    const m8CamFp = await page.evaluate(() => window.__LIVING_SETTLEMENT__.toggleCamera());
    assert(
      m8CamFp === 'first_person',
      `Pass C: expected first_person for Wave-2 lab captures, got ${m8CamFp}`
    );

    // Bio & Regen Wing: Bioprinting Workbench + Artificial Womb Bench unobstructed view
    const bioWingPoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(-2.3, -7.9, -15.0, 90.0, -8.0)
    );
    assert(
      bioWingPoseRes && bioWingPoseRes.ok === true,
      `Pass C: setPlayerPose for upgraded Bio Wing failed: ${JSON.stringify(bioWingPoseRes)}`
    );
    await waitFrames(page, 400);
    const upgradedBioWingShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-17-upgraded-bio-wing.png'
    );

    // Grow Room: upgraded hydro_rack_4tier rows with emerald foliage + magenta grow LEDs
    const growWave2PoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(-10.2, -7.9, 0.0, 90.0, -8.0)
    );
    assert(
      growWave2PoseRes && growWave2PoseRes.ok === true,
      `Pass C: setPlayerPose for upgraded Grow Room failed: ${JSON.stringify(growWave2PoseRes)}`
    );
    await waitFrames(page, 400);
    const upgradedGrowRoomShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-18-upgraded-grow-room.png'
    );

    // Surface Yard: clear daylight view of carved open North portal on surface_hatch_house + weightlifting_rack on Gym_RubberMat
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.setWeather('clear'));
    const surfaceWave2PoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(1.5, 0.05, -1.8, -162.0, -6.0)
    );
    assert(
      surfaceWave2PoseRes && surfaceWave2PoseRes.ok === true,
      `Pass C: setPlayerPose for upgraded Surface Hatch & Gym failed: ${JSON.stringify(surfaceWave2PoseRes)}`
    );
    await waitFrames(page, 400);
    const upgradedSurfaceHatchShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-19-upgraded-surface-hatch.png'
    );

    // Wave-3 Surface Yard Panorama: clear daylight framing water_cistern_200l, battery_cabinet_20kwh,
    // solar_panel_row_5kw, animal_pen_shelter, surface_shed_module, and surface_hatch_house
    const m9SurfaceYardPoseRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.setPlayerPose(-2.5, 0.05, 22.0, 2.0, -3.0)
    );
    assert(
      m9SurfaceYardPoseRes && m9SurfaceYardPoseRes.ok === true,
      `Pass C: setPlayerPose for M9 Upgraded Surface Yard failed: ${JSON.stringify(m9SurfaceYardPoseRes)}`
    );
    await waitFrames(page, 400);
    const m9UpgradedSurfaceYardShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-21-m9-upgraded-surface-yard.png'
    );
    assert(
      !upgradedSurfaceHatchShot.buf.equals(m9UpgradedSurfaceYardShot.buf),
      'Pass C: M9 upgraded surface yard panorama must visually differ from surface hatch close-up'
    );

    const m8CamTp = await page.evaluate(() => window.__LIVING_SETTLEMENT__.toggleCamera());
    assert(
      m8CamTp === 'third_person',
      `Pass C: expected third_person restored after Wave-2 lab captures, got ${m8CamTp}`
    );
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.setPlayerPose(0.0, -7.9, 2.0, 0.0, -8.0));
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.setQuality('medium'));
    await waitFrames(page, 200);

    // 14. Milestone 14-19 Offline Pinned-Lab Evidence Cards & LabWorkbenchPanel Offline Summary
    const pinnedSnap = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getPinnedEvidenceSummary());
    assert(
      pinnedSnap &&
        pinnedSnap.pinnedLabCount === 13 &&
        pinnedSnap.cardCount === 6 &&
        pinnedSnap.allCardsPopulated === true &&
        pinnedSnap.allCardsPureAscii === true &&
        pinnedSnap.allCardsResolved === true &&
        pinnedSnap.workbenchHeaderMatchesPinnedCount === true &&
        typeof pinnedSnap.workbenchHeader === 'string' &&
        pinnedSnap.workbenchHeader.includes('13 PINNED LABS') &&
        pinnedSnap.workbenchSummaryNonEmpty === true &&
        pinnedSnap.workbenchSummaryPureAscii === true &&
        pinnedSnap.workbenchSummaryHasUnpinnedFallback === false,
      `Pass C: getPinnedEvidenceSummary() verification failed: ${JSON.stringify(pinnedSnap)}`
    );
    const requiredCardSubstrings = {
      BioprintPinnedEvidenceLabel: ['bioprinting-workbench', '4 synthetic GPU studies'],
      RegenPinnedEvidenceLabel: ['regen-workbench', 'anagen'],
      WombPinnedEvidenceLabel: [
        'artificial-womb-models',
        'reversible-iris-color-change',
        'base-editing-hub',
        'geroscience-compound-atlas',
        '28 records',
        'human_admin: false',
      ],
      DiaperPinnedEvidenceLabel: [
        'diaper-changing-machines',
        '14 concepts (M01-M14)',
        '30/30 MuJoCo 4.1.0 BTP test-rig rehearsals',
        'hardware_status: unmeasured',
        'simulation_only: true',
      ],
      AnimalPenPinnedLabel: ['dog-walk-potty-machines'],
      SatDeskPinnedLabel: [
        'uniStemCourseSimulators',
        '26 degree tracks (4 mission, 22 discipline)',
        '106 mapped courses',
        'aerial-workload-study',
        'follow-me-drone-agent',
      ],
    };
    for (const [cardLbl, needles] of Object.entries(requiredCardSubstrings)) {
      const cardMeta = pinnedSnap.cards && pinnedSnap.cards[cardLbl];
      const txt = cardMeta && typeof cardMeta.text === 'string' ? cardMeta.text : '';
      assert(
        cardMeta &&
          cardMeta.nonEmpty === true &&
          cardMeta.pureAscii === true &&
          cardMeta.hasUnavailableFallback === false &&
          Number(cardMeta.charLength) >= 40 &&
          !txt.toLowerCase().includes('offline pin unavailable'),
        `Pass C: pinned card ${cardLbl} failed check: ${JSON.stringify(cardMeta)}`
      );
      for (const needle of needles) {
        assert(
          txt.includes(needle),
          `Pass C: pinned card ${cardLbl} missing expected anchor ${JSON.stringify(needle)}: ${txt}`
        );
      }
    }
    const regenCardText = String(pinnedSnap.cards.RegenPinnedEvidenceLabel.text || '');
    assert(
      !regenCardText.toLowerCase().includes('geroscience-compound-atlas'),
      `Pass C: RegenPinnedEvidenceLabel violated anagen cross-atlas isolation: ${regenCardText}`
    );

    for (const [panelName, tabKey, expectedTab] of [
      ['bio_labs', 'bioprinting', 0],
      ['bio_labs', 'regen', 1],
      ['bio_labs', 'womb', 2],
      ['bio_labs', 'diaper', 3],
    ]) {
      const openedTab = await page.evaluate(
        ([p, t]) => window.__LIVING_SETTLEMENT__.openPanel(p, t),
        [panelName, tabKey]
      );
      assert(openedTab === true, `Pass C: openPanel(${panelName}, ${tabKey}) failed`);
      await waitFrames(page, 180);
      const stTab = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
      assert(
        stTab.activePanel === 'bio_labs' && stTab.activePanelTab === expectedTab,
        `Pass C: expected activePanel bio_labs tab ${expectedTab} for ${tabKey}, got ${stTab.activePanel}/${stTab.activePanelTab}`
      );
    }
    const m17BioWingPinnedShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-22-m17-bio-wing-pinned-cards.png'
    );

    const openedActPen = await page.evaluate(() => window.__LIVING_SETTLEMENT__.openPanel('activities', 'animals'));
    assert(openedActPen === true, 'Pass C: openPanel(activities, animals) failed');
    await waitFrames(page, 180);
    const stActPen = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      stActPen.activePanel === 'activities' && stActPen.activePanelTab === 0,
      `Pass C: expected activePanel activities tab 0, got ${stActPen.activePanel}/${stActPen.activePanelTab}`
    );

    // Exercise panel alias + "pinned" tab (scrolls SatDeskPinnedCard into view) and whitespace tab preservation
    const openedSatPin = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.openPanel('sat_desk', 'pinned')
    );
    assert(openedSatPin === true, 'Pass C: openPanel(sat_desk, pinned) failed');
    await waitFrames(page, 260);
    const stSatPin = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      stSatPin.activePanel === 'satellite_desk' && stSatPin.activePanelTab === 2,
      `Pass C: expected activePanel satellite_desk tab 2 via alias sat_desk/pinned, got ${stSatPin.activePanel}/${stSatPin.activePanelTab}`
    );
    const openedSatWs = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.openPanel('satellite_desk', '   ')
    );
    assert(openedSatWs === true, 'Pass C: openPanel(satellite_desk, whitespace) failed');
    const stSatWs = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(
      stSatWs.activePanel === 'satellite_desk' && stSatWs.activePanelTab === 2,
      `Pass C: whitespace tab unexpectedly reset satellite_desk tab to ${stSatWs.activePanelTab}`
    );
    const m17SatDeskPinnedShot = await captureAndVerify(
      page,
      opts.shotsDir,
      'passC-23-m17-satdesk-pinned-cards.png'
    );

    const openedLabWb = await page.evaluate(() => window.__LIVING_SETTLEMENT__.openPanel('lab_workbench'));
    assert(openedLabWb === true, 'Pass C: openPanel(lab_workbench) failed');
    await waitFrames(page, 180);
    const stLabWb = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    const labWbPinned = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getPinnedEvidenceSummary());
    assert(
      stLabWb.activePanel === 'lab_workbench' &&
        stLabWb.activePanelTab === -1 &&
        labWbPinned &&
        labWbPinned.workbenchHeaderMatchesPinnedCount === true &&
        labWbPinned.workbenchSummaryNonEmpty === true &&
        labWbPinned.workbenchSummaryHasUnpinnedFallback === false,
      `Pass C: lab_workbench offline summary failed: ${JSON.stringify(labWbPinned)}`
    );
    await page.evaluate(() => window.__LIVING_SETTLEMENT__.closePanels());
    await waitFrames(page, 150);
    const stAfterM17Close = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
    assert(stAfterM17Close.activePanel === '', 'Pass C: closePanels failed after M17 pinned cards check');

    guards.assertClean('Pass C (Desktop COOP/COEP MT)');

    return {
      pass: 'C_Desktop_COOP_COEP_MT',
      navigationCount: navCount,
      boot,
      voiceBridge: voiceBridgeInfo,
      mujocoBootBridge,
      llmBootBridge,
      canvasBox,
      thirdPersonStats: thirdPersonShot.stats,
      firstPersonStats: firstPersonShot.stats,
      growRoomPocketPalStats: growRoomPocketPalShot.stats,
      chatVoiceStats: chatVoiceShot.stats,
      bioLabsStats: bioLabsShot.stats,
      activitiesStats: activitiesShot.stats,
      activitiesYardStats: activitiesYardShot.stats,
      hatchHouseStats: hatchHouseShot.stats,
      tier1PbrStats: tier1PbrShot.stats,
      mujocoSoftContactStats: mujocoSoftContactShot.stats,
      lunarBiomeEclssStats: lunarBiomeEclssShot.stats,
      marsBiome3dStats: marsBiome3dShot.stats,
      marsAirlockStats: marsAirlockShot.stats,
      anthroAtriumStats: anthroAtriumShot.stats,
      motorLabStats: motorLabShot.stats,
      anthroHandStats: anthroHandShot.stats,
      anthroBioprintedSkinStats: anthroBioprintedSkinShot.stats,
      upgradedBioWingStats: upgradedBioWingShot.stats,
      upgradedGrowRoomStats: upgradedGrowRoomShot.stats,
      upgradedSurfaceHatchStats: upgradedSurfaceHatchShot.stats,
      m9FleetWorkAndExperimentsStats: m9FleetWorkAndExperimentsShot.stats,
      m9UpgradedSurfaceYardStats: m9UpgradedSurfaceYardShot.stats,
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
      tier1Pbr: {
        initialTier: initialState.visualAssetTier,
        initialLoadedCount: initialState.tier1LoadedCount,
        initialPbrTextureSetsApplied: initialState.pbrTextureSetsApplied,
        tier0LoadedCount: stateTier0.tier1LoadedCount,
        tier0PbrTextureSetsApplied: stateTier0.pbrTextureSetsApplied,
        restoredTier1LoadedCount: stateTier1.tier1LoadedCount,
        restoredPbrTextureSetsApplied: stateTier1.pbrTextureSetsApplied,
      },
      mujocoSoftContact: {
        lazyBeforePanel: preBenchWorkerStarted === false,
        workerStartedAfterStep,
        nominal: {
          backend: nomSc.backend,
          mujocoVersion: nomSc.mujocoVersion,
          ncon: nomSc.ncon,
          contactForceN: nomSc.contactForceN,
          peakForceN: nomSc.peakForceN,
          indentationMm: nomSc.indentationMm,
          contactPressureKpa: nomSc.contactPressureKpa,
          faultActive: nomSc.faultActive,
          stepCount: nomSc.stepCount,
        },
        overload: {
          backend: ovrSc.backend,
          ncon: ovrSc.ncon,
          contactForceN: ovrSc.contactForceN,
          peakForceN: ovrSc.peakForceN,
          indentationMm: ovrSc.indentationMm,
          contactPressureKpa: ovrSc.contactPressureKpa,
          faultActive: ovrSc.faultActive,
          hazardTriggered: ovrSc.hazardTriggered,
          stepCount: ovrSc.stepCount,
        },
        resetClearedFault: stateAfterResetSc.softContactState.faultActive === false,
        neuralPolicyBio: {
          controlMode: bioNeurSc.controlMode,
          policyId: bioNeurSc.policyId,
          peakForceN: bioNeurSc.peakForceN,
          contactForceN: bioNeurSc.contactForceN,
          faultActive: bioNeurSc.faultActive,
        },
        neuralPolicyDrone: {
          controlMode: droneNeurSc.controlMode,
          policyId: droneNeurSc.policyId,
          peakForceN: droneNeurSc.peakForceN,
          contactForceN: droneNeurSc.contactForceN,
          faultActive: droneNeurSc.faultActive,
        },
      },
      webgpuLlmWorker: {
        lazyBeforeUse: preLlmWorkerStarted === false && workerStillIdleAfterSelect === false,
        workerStartedAfterRoundTrip: webLlmResolved.llmBridge.workerStarted,
        webgpuSupported: webLlmResolved.llmBridge.webgpuSupported,
        webgpuActive: webLlmResolved.llmBridge.webgpuActive,
        backendLabel: dpResolved.activeBackendLabel,
        providerUsed: dlgRes.provider_used,
        fallbackUsed: dlgRes.fallback_used,
        toolCalled: dlgRes.tool_called,
        toolArgs: dlgRes.tool_args,
        reply: dlgRes.reply,
      },
      offworldBiomes: {
        initialBiome: initialState.biomeId,
        lunarOverheatVerified: true,
        depressurizationVerified: true,
        marsGravityScale: marsState.biomeState.gravityScale,
        orbitalGravityScale: orbitalState.biomeState.gravityScale,
        returnedToEarth: earthReturnState.biomeId === 'earth_underground_fl',
      },
      atomicSaveLoad: {
        exportedSchema: parsedSave.schema,
        v1LegacyMigrated: v1Load.ok === true,
        v2LegacyMigrated: v2Load.ok === true,
        v3LegacyMigrated: v3Load.ok === true,
        v4LegacyMigrated: v4Load.ok === true,
        v5LegacyMigrated: v5Load.ok === true,
        v6LegacyMigrated: v6Load.ok === true,
        corruptJsonRejected: badLoad.ok === false,
        corruptV2Rejected: badV2Load.ok === false,
        corruptV3Rejected: badV3Load.ok === false,
        corruptV4Rejected: badV4Load.ok === false,
        smuggledRemoteUrlRejected: smuggledRemoteLoad.ok === false,
        smuggledCoveringRejected: smuggledCoveringLoad.ok === false,
        badV7TaskRejected: badV7TaskLoad.ok === false,
        badV7PigmentRejected: badV7PigmentLoad.ok === false,
        marsV7Restored: goodMarsLoad.ok === true,
        validRestored: goodLoad.ok === true,
        cashPreservedUsd: stateAfterGoodLoad.cashUsd,
      },
      anthroMotorLab: {
        lazyBoot: anthroBootBridge && anthroBootBridge.anthroLoaded === false,
        defaultCoveringsUncovered: true,
        policyParity,
        twitch2s: {
          anthroLoaded: stateAfterTwitch.anthroLoaded,
          anthroAllFinite: stateAfterTwitch.anthroAllFinite,
          anthroRealtimeRatio: measuredRealtimeRatio,
          anthroPeakForceN: stateAfterTwitch.anthroPeakForceN,
          anthroWrapPoints: stateAfterTwitch.anthroWrapPoints,
          jointAngles: stateAfterTwitch.anthroState.joint_angles,
        },
        policyBurst: policyBurstRes,
        uploadedPolicy: {
          badJsonRejected: badJsonPolRes.ok === false,
          badDimsRejected: badDimsPolRes.ok === false,
          rtx3080DemoLoaded: rtxUploadRes.ok === true,
          smokeUntrainedFlagPreserved: Boolean(smokePolicyEntry && smokePolicyEntry.is_untrained),
          rtx3080Burst: rtxPolicyBurstRes,
        },
        exactTendonMode: stateExactWraps.anthroMode,
        exactTendonWrapPoints: stateExactWraps.anthroWrapPoints,
        coveringToggleVerified: true,
        showcaseClipReplay: {
          clipCount: showcaseClips.length,
          fruitJuicingController: fjClipEntry.controller_type,
          pancakeCookingController: pcClipEntry.controller_type,
          saplingPlantingController: spgClipEntry.controller_type,
          fruitJuicingShot: showcaseFruitShot.stats,
          pancakeCookingShot: showcasePancakeShot.stats,
          saplingPlantingShot: showcaseSaplingShot.stats,
          stoppedCleanly: true,
        },
      },
      milestone8FleetCoveringsAndLabDispatch: {
        offlineBioExperimentReason: offlineBioExpRes.reason || offlineBioExpRes.error,
        offlineMotorLabExperimentReason: offlineMlExpRes.reason || offlineMlExpRes.error,
        initialFleetCount: m8InitialFleet.count,
        fabricatedAnthro03Count: fleetAfterFab3.count,
        unfabricatedCoveringReason: unfabEquipRes.reason || unfabEquipRes.error,
        bioprintedSkinMetrics: atlasSkinEntry.skin_metrics,
        bioprintedSkinOpacity: atlasSkinEntry.covering_opacity,
        postCleanupFleetCount: fleetAfterCleanup.count,
        postCleanupVisualCount: fleetAfterCleanup.robot_visual_ids.length,
        postCleanupCoveringInventory: fleetAfterCleanup.covering_inventory,
      },
      milestone9AutonomyExperimentsAndSlots: {
        offlineSaveArtifactReason: offlineArtifactRes.reason || offlineArtifactRes.error,
        offlineHubPoliciesReason: offlinePoliciesRes.reason || offlinePoliciesRes.error,
        anthro03AssignedTask: m9StateAfterAssign.robotTasks['anthro-03'],
        anthro03AutoAssign: m9StateAfterAssign.robotAutoAssign['anthro-03'],
        atlas01Pigments: m9StateAfterAssign.robotPigments['atlas-01'],
        experimentRunsCount: m9ExpRuns.length,
        experimentExportSchema: m9ExpJsonParsed.schema,
        experimentSimulationOnly: m9ExpJsonParsed.simulation_only,
        experimentCsvLineCount: m9ExpCsvLines.length,
        browserSlot1SavedAndRestored: true,
        browserBadSlotRejected: badSlotSaveRes.ok === false,
        browserSlot1DeletedCleanly: slot1AfterDelete.occupied === false,
      },
      milestone10PromotionBundle: {
        buildMetaSimSha: buildMetaCheck.bm.simSha,
        offlinePromoteReason: offlinePromoteRes.reason || offlinePromoteRes.error,
        offlineExportSchema: offlineExportContribRes.res.bundle.schema,
        offlineExportSimShaPinned: Boolean(offlineExportContribRes.res.sim_sha_pinned),
        downloadFnExposed: offlineExportContribRes.hasDownloadFn,
        offlineExportSafetyFlagsOk: true,
      },
      milestone14To17PinnedCards: {
        pinnedLabCount: pinnedSnap.pinnedLabCount,
        cardCount: pinnedSnap.cardCount,
        allCardsPopulated: pinnedSnap.allCardsPopulated,
        allCardsPureAscii: pinnedSnap.allCardsPureAscii,
        allCardsResolved: pinnedSnap.allCardsResolved,
        workbenchHeaderMatchesPinnedCount: pinnedSnap.workbenchHeaderMatchesPinnedCount,
        workbenchSummaryHasUnpinnedFallback: pinnedSnap.workbenchSummaryHasUnpinnedFallback,
        bioWingPinnedShotStats: m17BioWingPinnedShot.stats,
        satDeskPinnedShotStats: m17SatDeskPinnedShot.stats,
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
    'mujoco-worker.js',
    'llm-worker.js',
    'anthro/anthro01_physics.xml',
    'vendor/mujoco/mujoco.js',
    'vendor/mujoco/mujoco.wasm',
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
  let plainServer;
  let isolatedServer;
  let browser;
  try {
    if (!opts.visualSweep) {
      plainServer = await startStaticServer(opts.distDir, { coopCoep: false });
    }
    isolatedServer = await startStaticServer(opts.distDir, { coopCoep: true });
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

    if (opts.visualSweep) {
      const report = await runVisualSweep(browser, isolatedServer.port, opts, {
        attachPageGuards, waitForSimulationReady, captureAndVerify,
      });
      const json = JSON.stringify(report, null, 2);
      if (opts.shotsDir) {
        fs.mkdirSync(opts.shotsDir, { recursive: true });
        fs.writeFileSync(path.join(opts.shotsDir, 'biome-sweep.json'), `${json}\n`);
      }
      console.log(json);
      if (report.status !== 'ok') process.exitCode = 1;
      return;
    }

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
    for (const handle of [plainServer, isolatedServer]) {
      if (handle) await new Promise((resolve) => handle.server.close(resolve));
    }
  }
}

if (require.main === module) {
  main().catch((err) => {
    console.error(`ERROR: ${err.stack || err.message}`);
    process.exit(1);
  });
}

module.exports = { attachPageGuards, captureAndVerify };
