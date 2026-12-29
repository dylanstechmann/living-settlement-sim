#!/usr/bin/env node
'use strict';

const fs = require('fs');
const http = require('http');
const net = require('net');
const os = require('os');
const path = require('path');
const { execFileSync, spawn } = require('child_process');
const zlib = require('zlib');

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
        'Usage: node tools/verify_hub.cjs [--dist DIR] [--shots-dir DIR | --no-shots] [--timeout-ms MS]'
      );
      process.exit(0);
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  return opts;
}

function parseTimeoutScale(rawValue) {
  if (rawValue === undefined || rawValue === null) {
    return 1;
  }
  const trimmed = String(rawValue).trim();
  if (trimmed === '') {
    return 1;
  }
  const parsed = Number(trimmed);
  if (!Number.isFinite(parsed) || parsed < 1 || parsed > 10) {
    throw new Error(
      `Invalid VERIFY_HUB_TIMEOUT_SCALE=${JSON.stringify(rawValue)}: must be a finite number between 1 and 10`
    );
  }
  return parsed;
}

function assert(cond, msg) {
  if (!cond) {
    throw new Error(`Assertion failed: ${msg}`);
  }
}

function resolvePlaywright() {
  const candidates = [];
  if (process.env.PLAYWRIGHT_PATH) candidates.push(process.env.PLAYWRIGHT_PATH);
  if (process.env.PLAYWRIGHT_NODE_PATH) candidates.push(process.env.PLAYWRIGHT_NODE_PATH);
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
  const cacheDirs = [];
  if (process.env.PLAYWRIGHT_BROWSERS_PATH && process.env.PLAYWRIGHT_BROWSERS_PATH !== '0') {
    cacheDirs.push(process.env.PLAYWRIGHT_BROWSERS_PATH);
  }
  cacheDirs.push(path.join(os.homedir(), '.cache', 'ms-playwright'));
  for (const cacheDir of cacheDirs) {
    if (!fs.existsSync(cacheDir)) {
      continue;
    }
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

function resolveHubCommand(repoRoot, hubArgs) {
  const hubScript = path.join(repoRoot, 'hub', 'settlement_hub.py');
  if (process.env.SETTLEMENT_HUB_PYTHON) {
    return {
      bin: process.env.SETTLEMENT_HUB_PYTHON,
      args: ['-B', hubScript, ...hubArgs],
    };
  }
  try {
    execFileSync('uv', ['--version'], { stdio: 'ignore' });
    return {
      bin: 'uv',
      args: ['run', '--no-project', hubScript, ...hubArgs],
    };
  } catch (_) {
    return {
      bin: 'python3',
      args: ['-B', hubScript, ...hubArgs],
    };
  }
}

function allocateFreePorts(count) {
  return new Promise((resolve, reject) => {
    const servers = [];
    const ports = [];
    function openNext() {
      if (ports.length >= count) {
        let pending = servers.length;
        for (const s of servers) {
          s.close(() => {
            pending -= 1;
            if (pending === 0) {
              resolve(ports);
            }
          });
        }
        return;
      }
      const srv = net.createServer();
      srv.unref();
      srv.on('error', (err) => {
        for (const s of servers) {
          try {
            s.close();
          } catch (_) {
            // Ignore cleanup errors.
          }
        }
        reject(err);
      });
      srv.listen(0, '127.0.0.1', () => {
        const addr = srv.address();
        servers.push(srv);
        ports.push(addr.port);
        openNext();
      });
    }
    openNext();
  });
}

function gitRun(cwd, args) {
  const userHome = process.env.HOME || '';
  return execFileSync('git', ['-C', cwd, ...args], {
    encoding: 'utf8',
    env: {
      PATH: process.env.PATH || '',
      HOME: userHome,
      LC_ALL: 'C',
      GIT_TERMINAL_PROMPT: '0',
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  }).trim();
}

function initTempGitRepo(wsDir, repoName, files) {
  const repoDir = path.join(wsDir, repoName);
  fs.mkdirSync(repoDir, { recursive: true });
  gitRun(repoDir, ['init', '-b', 'main']);
  gitRun(repoDir, ['config', 'user.name', 'Hub E2E Test']);
  gitRun(repoDir, ['config', 'user.email', 'hub-e2e@localhost.invalid']);
  gitRun(repoDir, ['config', 'commit.gpgsign', 'false']);

  for (const [relPath, content] of Object.entries(files)) {
    const full = path.join(repoDir, relPath);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, content, 'utf8');
  }
  gitRun(repoDir, ['add', '-A']);
  gitRun(repoDir, ['commit', '-m', `Initial commit for ${repoName}`]);
  return repoDir;
}

function commitTempFile(repoDir, relPath, content, msg) {
  const full = path.join(repoDir, relPath);
  fs.mkdirSync(path.dirname(full), { recursive: true });
  fs.writeFileSync(full, content, 'utf8');
  gitRun(repoDir, ['add', relPath]);
  gitRun(repoDir, ['commit', '-m', msg]);
  return gitRun(repoDir, ['rev-parse', 'HEAD']);
}

function httpRequest(urlStr, opts = {}) {
  return new Promise((resolve, reject) => {
    const parsed = new URL(urlStr);
    const method = opts.method || 'GET';
    const headers = { ...(opts.headers || {}) };
    let bodyBuf = null;
    if (opts.body !== undefined && opts.body !== null) {
      bodyBuf = Buffer.isBuffer(opts.body) ? opts.body : Buffer.from(String(opts.body), 'utf8');
      if (!headers['Content-Length'] && !headers['content-length']) {
        headers['Content-Length'] = bodyBuf.length;
      }
    }
    const req = http.request(
      {
        hostname: parsed.hostname,
        port: parsed.port || 80,
        path: parsed.pathname + parsed.search,
        method,
        headers,
      },
      (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          const text = Buffer.concat(chunks).toString('utf8');
          let body = null;
          try {
            body = JSON.parse(text);
          } catch (_) {
            body = text;
          }
          resolve({ status: res.statusCode || 0, headers: res.headers || {}, text, body });
        });
      }
    );
    req.on('error', reject);
    req.setTimeout(opts.timeoutMs || 5000, () => {
      req.destroy(new Error(`HTTP request timeout: ${method} ${urlStr}`));
    });
    if (bodyBuf) {
      req.write(bodyBuf);
    }
    req.end();
  });
}

function httpGetJson(urlStr) {
  return httpRequest(urlStr, { method: 'GET', timeoutMs: 3000 }).then((res) => ({
    status: res.status,
    body: res.body,
  }));
}

async function waitForHubHealth(hubPort, proc, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  const url = `http://127.0.0.1:${hubPort}/api/health`;
  while (Date.now() < deadline) {
    if (proc.exitCode !== null) {
      throw new Error(`Hub process exited prematurely with code ${proc.exitCode}`);
    }
    try {
      const res = await httpGetJson(url);
      if (res.status === 200 && res.body && res.body.ok === true) {
        return;
      }
    } catch (_) {
      // Hub still starting.
    }
    await new Promise((r) => setTimeout(r, 150));
  }
  throw new Error(`Timed out waiting for Local Settlement Hub health at ${url}`);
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

async function captureAndVerify(page, shotsDir, filename, screenshotTimeoutMs = 90000) {
  const buf = await page.screenshot({ type: 'png', timeout: screenshotTimeoutMs });
  const stats = analyzePngBuffer(buf);
  assert(
    stats.distinctBuckets >= 8,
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
  return stats;
}

async function waitForCondition(page, fn, arg, timeoutMs, label) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const val = await page.evaluate(fn, arg);
    if (val) return val;
    await page.waitForTimeout(150);
  }
  throw new Error(`Timed out after ${timeoutMs}ms waiting for: ${label}`);
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  const timeoutScale = parseTimeoutScale(process.env.VERIFY_HUB_TIMEOUT_SCALE);
  function scaleTimeout(ms) {
    return Math.round(ms * timeoutScale);
  }
  const repoRoot = path.resolve(__dirname, '..');
  assert(
    fs.existsSync(path.join(opts.distDir, 'index.html')),
    `Exported dist/web missing at ${opts.distDir}; run bash tools/export_all.sh --target web first`
  );

  const pw = resolvePlaywright();
  const chromiumExec = resolveChromiumExecutable(pw);

  const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'lss-hub-e2e-'));
  const tmpWs = path.join(tmpRoot, 'ws');
  const tmpData = path.join(tmpRoot, 'hub-data');
  const tmpReg = path.join(tmpRoot, 'registry.json');
  fs.mkdirSync(tmpWs, { recursive: true });

  let hubProc = null;
  let spectatorHubProc = null;
  let browser = null;
  let page = null;
  const consoleErrors = [];
  const pageErrors = [];
  const httpErrors = [];
  const requestFailures = [];
  const externalRequests = [];
  const hubStdoutLines = [];
  const hubStderrLines = [];
  let cleanupPromise = null;

  function pushBoundedLog(arr, chunk) {
    arr.push(chunk.toString('utf8'));
    if (arr.length > 200) {
      arr.splice(0, arr.length - 200);
    }
  }

  function killHubProcessTree(proc, sig) {
    if (!proc || proc.exitCode !== null || typeof proc.pid !== 'number') {
      return;
    }
    if (process.platform !== 'win32') {
      try {
        process.kill(-proc.pid, sig);
        return;
      } catch (_) {
        // Fallback to direct child signal if process group already exited.
      }
    }
    try {
      proc.kill(sig);
    } catch (_) {
      // Ignore already-exited child errors.
    }
  }

  async function cleanup() {
    if (cleanupPromise) {
      return cleanupPromise;
    }
    cleanupPromise = (async () => {
      if (browser) {
        const b = browser;
        browser = null;
        try {
          await b.close();
        } catch (_) {
          // Ignore browser close errors.
        }
      }
      async function stopChildProc(proc) {
        if (!proc || proc.exitCode !== null) {
          return;
        }
        killHubProcessTree(proc, 'SIGTERM');
        await new Promise((resolve) => {
          const timer = setTimeout(() => {
            killHubProcessTree(proc, 'SIGKILL');
            resolve();
          }, 4000);
          proc.once('exit', () => {
            clearTimeout(timer);
            resolve();
          });
        });
      }
      if (spectatorHubProc) {
        const sp = spectatorHubProc;
        spectatorHubProc = null;
        await stopChildProc(sp);
      }
      if (hubProc) {
        const hp = hubProc;
        hubProc = null;
        await stopChildProc(hp);
      }
      try {
        fs.rmSync(tmpRoot, { recursive: true, force: true });
      } catch (_) {
        // Ignore temp cleanup errors.
      }
    })();
    return cleanupPromise;
  }

  let signalHandled = false;
  function makeSignalHandler(exitCode) {
    return () => {
      if (signalHandled) return;
      signalHandled = true;
      cleanup().finally(() => {
        process.exit(exitCode);
      });
    };
  }
  const onSigInt = makeSignalHandler(130);
  const onSigTerm = makeSignalHandler(143);
  process.on('SIGINT', onSigInt);
  process.on('SIGTERM', onSigTerm);

  try {
    const [
      hubPort,
      staticLabPort,
      cliLabPort,
      gcaLabPort,
      unistemLabPort,
      dcmLabPort,
      spectatorHubPort,
      spectatorLabPort,
    ] = await allocateFreePorts(8);

    // Create 5 fresh temporary git repos strictly inside os.tmpdir() (NEVER touching sibling repos).
    const staticRepoDir = initTempGitRepo(tmpWs, 'demo-static-lab', {
      'README.md': '# Demo Static Lab\n\nTemporary E2E repository.\n',
      'site/index.html':
        '<!DOCTYPE html>\n' +
        '<html lang="en"><head><meta charset="utf-8"><title>Demo Static Lab</title>' +
        '<style>body{margin:0;padding:28px;background:#0f172a;color:#e2e8f0;font-family:system-ui,sans-serif;}' +
        '.card{max-width:560px;padding:20px;border-radius:10px;background:#162233;border:1px solid #38bdf8;}' +
        '#static-lab-ready{display:inline-block;margin-top:10px;padding:6px 12px;border-radius:999px;background:#14532d;color:#bbf7d0;font-weight:700;}</style>' +
        '</head><body><div class="card"><h1>Demo Static Lab Workbench</h1>' +
        '<p>Served on dedicated per-lab loopback port under COEP: credentialless + CORP: cross-origin.</p>' +
        '<div id="static-lab-ready">STATIC_LAB_LOADED_OK</div></div></body></html>\n',
    });

    initTempGitRepo(tmpWs, 'demo-cli-lab', {
      'README.md': '# Demo CLI Lab\n\nTemporary E2E CLI repository with vendored xterm.js and file viewer.\n',
      'notes/protocol.txt': 'Simulated protocol notes for CLI workbench.\n',
    });

    initTempGitRepo(tmpWs, 'geroscience-compound-atlas', {
      'README.md': '# Temporary Geroscience Compound Atlas E2E Fixture\n',
      'site/index.html': '<!DOCTYPE html><html><body><h1>GCA Fixture</h1></body></html>\n',
      'site/research-catalog.json':
        JSON.stringify(
          {
            schema_version: 1,
            status: 'review_navigation_and_decision_branches_not_drug_or_evidence_ranking',
            snapshot_date: '2026-10-09',
            programs: [
              { id: 'prog-longevity-review', title: 'Longevity Review Branch' },
              { id: 'prog-epigenetic-check', title: 'Epigenetic Audit Branch' },
            ],
            records: [
              { id: 'rec-001', dataset_id: 'ds-alpha', graph_role: 'candidate_branch' },
              { id: 'rec-002', dataset_id: 'ds-alpha', graph_role: 'candidate_branch' },
              { id: 'rec-003', dataset_id: 'ds-beta', graph_role: 'control_boundary' },
            ],
            role_counts: {
              candidate_branch: 2,
              control_boundary: 1,
            },
            role_definitions: {
              candidate_branch: 'Review-navigation branch only; not drug ranking.',
              control_boundary: 'Negative boundary reference; not clinical advice.',
            },
            input_provenance: [
              {
                path: 'data/snapshot-alpha.json',
                sha256: 'a'.repeat(64),
                archive_limits: ['Synthetic E2E fixture archive; non-clinical.'],
              },
            ],
            limits: [
              'Review navigation only; not drug or evidence ranking.',
              'No compound in this catalog is selected for human administration.',
            ],
          },
          null,
          2
        ) + '\n',
    });

    initTempGitRepo(tmpWs, 'uniStemCourseSimulators', {
      'README.md': '# Temporary uniStemCourseSimulators E2E Fixture\n',
      'content/curriculum-map.json':
        JSON.stringify(
          {
            schema_version: '1.0',
            description: 'Temporary E2E self-study planning map; non-credential only.',
            pathways: [
              { id: 'pw-foundations', title: 'Foundations', course_ids: ['stem-101', 'stem-102'] },
              { id: 'pw-bio', title: 'Bio Systems', course_ids: ['bio-201', 'bio-202'] },
            ],
            alignment_maps: [{ id: 'map-e2e-01', title: 'E2E Topic Alignment' }],
            degree_tracks: [
              {
                id: 'track-mission-core',
                title: 'Mission Core',
                track_group: 'mission',
                non_credential_disclaimer: 'Self-study planning only; no academic credit or degree.',
                foundation_course_ids: ['stem-101'],
                core_course_ids: ['bio-201'],
                advanced_or_queued_course_ids: ['lab-301'],
              },
              {
                id: 'track-disc-ee',
                title: 'Discipline EE',
                track_group: 'discipline',
                non_credential_disclaimer: 'Self-study planning only; no academic credit or degree.',
                foundation_course_ids: ['stem-102'],
                core_course_ids: ['ee-201'],
                advanced_or_queued_course_ids: [],
              },
              {
                id: 'track-disc-bio',
                title: 'Discipline Bio',
                track_group: 'discipline',
                non_credential_disclaimer: 'Self-study planning only; no academic credit or degree.',
                foundation_course_ids: ['stem-101'],
                core_course_ids: ['bio-202'],
                advanced_or_queued_course_ids: [],
              },
            ],
          },
          null,
          2
        ) + '\n',
    });

    initTempGitRepo(tmpWs, 'diaper-changing-machines', {
      'README.md': '# Temporary diaper-changing-machines E2E Fixture\n',
      'machines/home-fit-summary.json':
        JSON.stringify(
          {
            schema: 'diaper-changing-machines/home-fit/1',
            status_boundary: {
              simulation_only: true,
              physical_operation_authorized: false,
              manufacturing_release: false,
              human_review_required: true,
              ordinary_task_benchmarks_accepted_as_proof: false,
            },
            machines: Array.from({ length: 14 }, (_, idx) => ({
              code: `M${String(idx + 1).padStart(2, '0')}`,
            })),
            track_summary: {
              tier_a_automated_home: ['M01', 'M02', 'M03', 'M04', 'M05'],
              tier_a_zero_electronics_home: ['M06', 'M07'],
              tier_b_conditional_home: ['M08', 'M09', 'M10'],
              tier_c_not_home_class: ['M11', 'M12', 'M13', 'M14'],
              doorway_pass_count: 10,
              single_person_carryable_count: 3,
              home_stability_tested_count: 11,
            },
          },
          null,
          2
        ) + '\n',
      'machines/btp-test-rig-summary.json':
        JSON.stringify(
          {
            schema: 'diaper-changing-machines/btp-test-rig-summary/1',
            status_boundary: {
              simulation_only: true,
              physical_operation_authorized: false,
              manufacturing_release: false,
              human_review_required: true,
              ordinary_task_benchmarks_accepted_as_proof: false,
            },
            hardware_status: 'unmeasured',
            simulation_rehearsal_only: true,
            mujoco_version: '4.1.0',
            mujoco_virtual_rehearsals: {
              simulation_rehearsal_only: true,
              hardware_status: 'unmeasured',
              passed_checks: 30,
              total_checks: 30,
            },
            rig_cad_summary: {
              part_count: 76,
              subassembly_count: 6,
              floor_clip_count: 0,
              interference_count: 0,
            },
          },
          null,
          2
        ) + '\n',
      'machines/closed-loop-sim-summary.json':
        JSON.stringify(
          {
            schema: 'diaper-changing-machines/closed-loop-sim-summary/1',
            status_boundary: {
              simulation_only: true,
              physical_operation_authorized: false,
              manufacturing_release: false,
              human_review_required: true,
              ordinary_task_benchmarks_accepted_as_proof: false,
            },
            hardware_status: 'unmeasured',
            software_safety_reliance: false,
            bench_measurements: [],
            mujoco_version: '4.1.0',
            overall_status: 'pass',
            active_faults: {
              fault_stuck_blower_on: { passed: true },
              fault_motor_stall: Array.from({ length: 8 }, (_, idx) => ({ id: `m${idx}` })),
            },
          },
          null,
          2
        ) + '\n',
    });

    const registryDoc = {
      schema: 'living-settlement-hub/registry/1',
      repos: [
        {
          id: 'demo-static-lab',
          title: 'Demo Static Lab',
          rel_path: 'demo-static-lab',
          zone_id: 'robot_workshop',
          description: 'Temporary static lab for COEP cross-port iframe and action verification.',
          feed_adapter: 'generic',
          ui: {
            kind: 'static',
            hub_port: staticLabPort,
            static_dir: 'site',
          },
          actions: [
            {
              id: 'record_probe',
              label: 'Run Static Probe',
              description: 'Run deterministic probe action inside isolated worktree.',
              argv: ['python3', '-B', '-c', "print('STATIC_ACTION_OK')"],
              params: {},
              timeout_sec: 30,
            },
          ],
        },
        {
          id: 'demo-cli-lab',
          title: 'Demo CLI Lab',
          rel_path: 'demo-cli-lab',
          zone_id: 'grow_room',
          description: 'Temporary CLI lab for vendored xterm.js terminal and file viewer verification.',
          feed_adapter: 'generic',
          ui: {
            kind: 'cli',
            hub_port: cliLabPort,
          },
          actions: [
            {
              id: 'record_cli',
              label: 'Run CLI Probe',
              description: 'Run deterministic CLI action inside isolated worktree.',
              argv: ['python3', '-B', '-c', "print('CLI_ACTION_OK')"],
              params: {},
              timeout_sec: 30,
            },
          ],
        },
        {
          id: 'geroscience-compound-atlas',
          title: 'Geroscience Compound Atlas (E2E Fixture)',
          rel_path: 'geroscience-compound-atlas',
          zone_id: 'bio_wing',
          description: 'Temporary isolated GCA fixture for live HTTP feed and sync-status verification.',
          feed_adapter: 'geroscience_compound_atlas',
          ui: {
            kind: 'static',
            hub_port: gcaLabPort,
            static_dir: 'site',
          },
          actions: [],
        },
        {
          id: 'uniStemCourseSimulators',
          title: 'uniStem Course Simulators (E2E Fixture)',
          rel_path: 'uniStemCourseSimulators',
          zone_id: 'satellite_desk',
          description: 'Temporary isolated uniStem fixture for live HTTP feed and sync-status verification.',
          feed_adapter: 'unistem_course_simulators',
          ui: {
            kind: 'cli',
            hub_port: unistemLabPort,
          },
          actions: [],
        },
        {
          id: 'diaper-changing-machines',
          title: 'Diaper-Changing Machines (E2E Fixture)',
          rel_path: 'diaper-changing-machines',
          zone_id: 'bio_wing',
          description: 'Temporary isolated diaper-changing-machines fixture for live HTTP feed and sync-status verification.',
          feed_adapter: 'diaper_changing_machines',
          ui: {
            kind: 'cli',
            hub_port: dcmLabPort,
          },
          actions: [],
        },
      ],
    };
    fs.writeFileSync(tmpReg, JSON.stringify(registryDoc, null, 2) + '\n', 'utf8');

    const hubCmd = resolveHubCommand(repoRoot, [
      '--workspace',
      tmpWs,
      '--registry',
      tmpReg,
      '--data-dir',
      tmpData,
      '--web-dir',
      opts.distDir,
      '--host',
      '127.0.0.1',
      '--port',
      String(hubPort),
      '--watch-interval',
      '0.5',
    ]);

    hubProc = spawn(hubCmd.bin, hubCmd.args, {
      cwd: repoRoot,
      detached: process.platform !== 'win32',
      stdio: ['ignore', 'pipe', 'pipe'],
      env: { ...process.env, PYTHONDONTWRITEBYTECODE: '1' },
    });
    hubProc.stdout.on('data', (chunk) => {
      pushBoundedLog(hubStdoutLines, chunk);
    });
    hubProc.stderr.on('data', (chunk) => {
      pushBoundedLog(hubStderrLines, chunk);
    });

    await waitForHubHealth(hubPort, hubProc, scaleTimeout(30000));

    const tokenPath = path.join(tmpData, 'owner.token');
    assert(fs.existsSync(tokenPath), 'owner.token created in temporary data dir');
    const ownerToken = fs.readFileSync(tokenPath, 'ascii').trim();
    assert(ownerToken.length >= 32, 'owner.token has sufficient entropy');

    const allowedOrigins = [
      `http://127.0.0.1:${hubPort}`,
      `http://127.0.0.1:${staticLabPort}`,
      `http://127.0.0.1:${cliLabPort}`,
      `http://127.0.0.1:${gcaLabPort}`,
      `http://127.0.0.1:${unistemLabPort}`,
      `http://127.0.0.1:${dcmLabPort}`,
      `ws://127.0.0.1:${hubPort}`,
      `ws://127.0.0.1:${staticLabPort}`,
      `ws://127.0.0.1:${cliLabPort}`,
      `ws://127.0.0.1:${gcaLabPort}`,
      `ws://127.0.0.1:${unistemLabPort}`,
      `ws://127.0.0.1:${dcmLabPort}`,
    ];

    browser = await pw.chromium.launch({
      executablePath: chromiumExec,
      headless: true,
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

    const context = await browser.newContext({
      viewport: { width: 1280, height: 720 },
    });
    page = await context.newPage();
    page.setDefaultTimeout(scaleTimeout(30000));

    page.on('pageerror', (err) => pageErrors.push(err.message || String(err)));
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
    await page.route('**/*', (route) => {
      const url = route.request().url();
      const allowed =
        url.startsWith('data:') ||
        url.startsWith('blob:') ||
        url === 'about:blank' ||
        allowedOrigins.some((prefix) => url === prefix || url.startsWith(prefix + '/'));
      if (allowed) {
        return route.continue();
      }
      externalRequests.push(url);
      return route.abort();
    });

    const hubUrl = `http://127.0.0.1:${hubPort}/`;
    await page.goto(hubUrl, { waitUntil: 'domcontentloaded', timeout: scaleTimeout(opts.timeoutMs) });

    // Wait for initial Godot boot cleanly so reload never aborts in-flight WASM fetches.
    await waitForCondition(
      page,
      () =>
        Boolean(
          window.__SETTLEMENT_HUB__ &&
            window.__LIVING_SETTLEMENT_HUB__ &&
            window.__LIVING_SETTLEMENT__ &&
            window.__LIVING_SETTLEMENT__.ready === true
        ),
      null,
      scaleTimeout(opts.timeoutMs),
      'initial unauthenticated Godot + Hub descriptor boot'
    );

    // Authenticate via in-page POST /api/auth/login (cookie!)
    const loginRes = await page.evaluate(async (tok) => {
      const resp = await fetch('/api/auth/login', {
        method: 'POST',
        credentials: 'same-origin',
        headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
        body: JSON.stringify({ token: tok }),
      });
      return { status: resp.status, body: await resp.json() };
    }, ownerToken);
    assert(
      loginRes.status === 200 && loginRes.body && loginRes.body.authenticated === true,
      `in-page cookie login failed: ${JSON.stringify(loginRes)}`
    );

    // Reload page with authenticated HttpOnly cookie
    await page.reload({ waitUntil: 'domcontentloaded', timeout: scaleTimeout(opts.timeoutMs) });

    // Assert COOP/COEP MT isolation intact and Godot boots cleanly with hub connected
    const bootCheck = await waitForCondition(
      page,
      () => {
        const s = window.__LIVING_SETTLEMENT__;
        const h = window.__LIVING_SETTLEMENT_HUB__;
        if (!s || !s.ready || !h) return null;
        if (s.hubState !== 'connected' || s.hubRepoCount !== 5 || Number(s.hubLiveAnchors) !== 25) return null;
        return {
          crossOriginIsolated: Boolean(window.crossOriginIsolated),
          bootMode: window.__LIVING_SETTLEMENT_BOOT__ ? window.__LIVING_SETTLEMENT_BOOT__.mode : '',
          hubState: s.hubState,
          hubRepoCount: s.hubRepoCount,
          hubLiveAnchors: Number(s.hubLiveAnchors),
        };
      },
      null,
      scaleTimeout(opts.timeoutMs),
      'post-reload Godot ready + hubState === connected + hubRepoCount === 5 + hubLiveAnchors === 25'
    );
    assert(bootCheck.crossOriginIsolated === true, 'window.crossOriginIsolated must remain true');
    assert(bootCheck.bootMode === 'mt', `expected MT boot under hub COOP/COEP, got ${bootCheck.bootMode}`);
    assert(bootCheck.hubLiveAnchors === 25, `expected 25 live GCA+uniStem+DCM anchors in Godot, got ${bootCheck.hubLiveAnchors}`);

    // Open demo-static-lab workbench overlay
    const openRes = await page.evaluate(() =>
      window.__LIVING_SETTLEMENT__.openLabWorkbench('demo-static-lab')
    );
    assert(openRes && openRes.ok === true, `openLabWorkbench failed: ${JSON.stringify(openRes)}`);

    await page.locator('#hub-workbench-overlay.open').waitFor({ state: 'visible', timeout: scaleTimeout(10000) });
    const iframeSrcStatic = await page.locator('#hub-workbench-iframe').getAttribute('src');
    assert(
      iframeSrcStatic && iframeSrcStatic.startsWith(`http://127.0.0.1:${staticLabPort}/`),
      `expected static lab iframe src on port ${staticLabPort}, got ${iframeSrcStatic}`
    );

    // Evaluate inside the cross-port iframe under COEP: credentialless!
    const staticReadyLoc = page.frameLocator('#hub-workbench-iframe').locator('#static-lab-ready');
    await staticReadyLoc.waitFor({ state: 'visible', timeout: scaleTimeout(15000) });
    const staticReadyText = (await staticReadyLoc.textContent()).trim();
    assert(
      staticReadyText === 'STATIC_LAB_LOADED_OK',
      `expected STATIC_LAB_LOADED_OK inside cross-port iframe, got ${JSON.stringify(staticReadyText)}`
    );

    // Capture user checkout HEAD & status BEFORE clicking action
    const userHeadBefore = gitRun(staticRepoDir, ['rev-parse', 'HEAD']);
    const userStatusBefore = gitRun(staticRepoDir, ['status', '--porcelain']);

    // Click allowlisted action button (record_probe)
    await page.locator('#hub-wb-actions button[data-action-id="record_probe"]').click();
    await waitForCondition(
      page,
      () => {
        const out = document.getElementById('hub-wb-action-output');
        const h = window.__LIVING_SETTLEMENT_HUB__;
        const r = h && h.reposById ? h.reposById['demo-static-lab'] : null;
        return (
          out &&
          out.textContent.includes('STATIC_ACTION_OK') &&
          r &&
          r.ahead === 1
        );
      },
      null,
      scaleTimeout(20000),
      'record_probe action completion and ahead === 1'
    );

    // Assert worktree branch settlement-sim/live committed settlement-sim/runs/... while user checkout untouched!
    const wtDir = path.join(tmpData, 'worktrees', 'demo-static-lab');
    const wtFiles = gitRun(wtDir, ['show', '--name-only', '--pretty=format:', 'HEAD']);
    assert(
      wtFiles.includes('settlement-sim/runs/'),
      `expected settlement-sim/runs/ artifact in worktree HEAD commit, got:\n${wtFiles}`
    );
    const userHeadAfterAction = gitRun(staticRepoDir, ['rev-parse', 'HEAD']);
    const userStatusAfterAction = gitRun(staticRepoDir, ['status', '--porcelain']);
    assert(
      userHeadAfterAction === userHeadBefore,
      `user checkout HEAD mutated by action (${userHeadBefore} -> ${userHeadAfterAction})`
    );
    assert(
      userStatusAfterAction === userStatusBefore,
      `user checkout status mutated by action (${userStatusAfterAction})`
    );

    // Commit directly in temp user checkout -> watcher detects within <= 6s -> WS repo.updated updates sidebar HEAD!
    const newUserHead = commitTempFile(
      staticRepoDir,
      'live_user_note.txt',
      'Direct commit in temp user checkout.\n',
      'user live commit for watcher e2e'
    );
    const newUserShort = newUserHead.slice(0, 8);
    await waitForCondition(
      page,
      (expectedShort) => {
        const h = window.__LIVING_SETTLEMENT_HUB__;
        const gitBox = document.getElementById('hub-wb-git-status');
        const headBadge = document.getElementById('hub-wb-head');
        const hasEvent =
          h &&
          Array.isArray(h.recentEvents) &&
          h.recentEvents.some((e) => e.type === 'repo.updated' && e.repo_id === 'demo-static-lab');
        const sidebarHasSha = gitBox && gitBox.textContent.includes(expectedShort);
        const topHasSha = headBadge && headBadge.textContent.includes(expectedShort);
        return Boolean(hasEvent && sidebarHasSha && topHasSha);
      },
      newUserShort,
      scaleTimeout(6000),
      `watcher repo.updated WS event and sidebar HEAD ${newUserShort}`
    );

    const shot1Stats = await captureAndVerify(
      page,
      opts.shotsDir,
      'hub-01-static-lab-overlay.png',
      Math.max(90000, scaleTimeout(30000))
    );

    // Switch to demo-cli-lab workbench (vendored xterm.js terminal + file viewer)
    await page.locator('#hub-wb-repo-select').selectOption('demo-cli-lab');
    await waitForCondition(
      page,
      (port) => {
        const ifr = document.getElementById('hub-workbench-iframe');
        return Boolean(ifr && String(ifr.getAttribute('src') || '').startsWith(`http://127.0.0.1:${port}/`));
      },
      cliLabPort,
      scaleTimeout(10000),
      `switch iframe to demo-cli-lab on port ${cliLabPort}`
    );

    const cliFrame = page.frameLocator('#hub-workbench-iframe');
    // Verify both embedded terminal iframe (vendored xterm.js) and read-only files iframe load cleanly
    const termFrame = cliFrame.frameLocator('iframe[title="Terminal"]');
    await termFrame.locator('.xterm').waitFor({ state: 'visible', timeout: Math.max(35000, scaleTimeout(15000)) });
    const filesFrame = cliFrame.frameLocator('iframe[title="Worktree Files"]');
    await filesFrame
      .locator('a', { hasText: 'README.md' })
      .waitFor({ state: 'visible', timeout: Math.max(35000, scaleTimeout(15000)) });
    await page.waitForTimeout(500);

    const shot2Stats = await captureAndVerify(
      page,
      opts.shotsDir,
      'hub-02-cli-lab-overlay.png',
      Math.max(90000, scaleTimeout(30000))
    );

    // Verify iframe/Pop Out URL validator rejects unsafe schemes, credentials, external hosts, and path traversal
    const urlGuardCheck = await page.evaluate((sPort) => {
      const h = window.__LIVING_SETTLEMENT_HUB__;
      if (!h || typeof h._validateWorkbenchUrl !== 'function') {
        return { ok: false, reason: 'missing_validator' };
      }
      const badCases = [
        'javascript:alert(1)',
        'data:text/html,<h1>x</h1>',
        'file:///etc/passwd',
        'https://evil.example/',
        'http://user:pass@127.0.0.1:' + String(sPort) + '/',
        '//evil.example/files/demo-cli-lab',
        '/files/../etc/passwd',
        '/files/demo-cli-lab\\..\\secret',
        '/api/auth/status',
      ];
      for (let i = 0; i < badCases.length; i += 1) {
        const res = h._validateWorkbenchUrl(badCases[i]);
        if (res !== 'about:blank') {
          return { ok: false, reason: 'accepted_bad_' + badCases[i] + '_as_' + res };
        }
      }
      const goodCases = [
        '/term/demo-cli-lab',
        '/files/demo-cli-lab',
        'http://127.0.0.1:' + String(sPort) + '/',
        'http://localhost:' + String(sPort) + '/',
      ];
      for (let i = 0; i < goodCases.length; i += 1) {
        const res = h._validateWorkbenchUrl(goodCases[i]);
        if (!res || res === 'about:blank') {
          return { ok: false, reason: 'rejected_good_' + goodCases[i] };
        }
      }
      return { ok: true };
    }, staticLabPort);
    assert(
      urlGuardCheck && urlGuardCheck.ok === true,
      `workbench URL validation check failed: ${JSON.stringify(urlGuardCheck)}`
    );

    // Focus overlay shell and close cleanly via Escape key
    await page.locator('#hub-workbench-overlay').focus();
    await page.keyboard.press('Escape');
    await page.locator('#hub-workbench-overlay').waitFor({ state: 'hidden', timeout: scaleTimeout(10000) });

    const afterClose = await waitForCondition(
      page,
      () => {
        const s = window.__LIVING_SETTLEMENT__;
        const h = window.__LIVING_SETTLEMENT_HUB__;
        if (!s || !h) return null;
        if (s.workbenchOpen !== false || h.workbenchOpen !== false) return null;
        return {
          ready: s.ready,
          activePanel: s.activePanel,
          hubState: s.hubState,
          workbenchOpen: s.workbenchOpen,
        };
      },
      null,
      scaleTimeout(5000),
      'workbench overlay closed and Godot resumed'
    );
    assert(afterClose.ready === true && afterClose.activePanel === '', `unexpected post-close state: ${JSON.stringify(afterClose)}`);

    // Milestone 9 Hub Capability 1: Owner-only POST /api/repos/<id>/artifacts -> isolated worktree commit + traversal 400
    const userHeadBeforeArtifact = gitRun(staticRepoDir, ['rev-parse', 'HEAD']);
    const userStatusBeforeArtifact = gitRun(staticRepoDir, ['status', '--porcelain']);
    const artifactRes = await page.evaluate(async () => {
      const payloadText = JSON.stringify(
        {
          schema: 'living-settlement-sim/experiment-runs/1',
          simulation_only: true,
          physical_operation_authorized: false,
          runs: [{ run_id: 'exp-0001', experiment_id: 'locomotion_benchmark', robot_id: 'atlas-01' }],
        },
        null,
        2
      );
      const resp = await fetch('/api/repos/demo-static-lab/artifacts', {
        method: 'POST',
        credentials: 'same-origin',
        headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
        body: JSON.stringify({
          filename: 'e2e_m9_run.json',
          content: payloadText,
          auto_commit: true,
        }),
      });
      return { status: resp.status, body: await resp.json() };
    });
    assert(
      artifactRes.status === 200 &&
        artifactRes.body &&
        artifactRes.body.ok === true &&
        artifactRes.body.committed === true &&
        artifactRes.body.relpath === 'experiments/settlement_artifacts/e2e_m9_run.json' &&
        typeof artifactRes.body.commit_sha === 'string' &&
        /^[0-9a-f]{40}$/.test(artifactRes.body.commit_sha),
      `M9 artifact POST failed: ${JSON.stringify(artifactRes)}`
    );
    const artifactDiskPath = path.join(wtDir, 'experiments', 'settlement_artifacts', 'e2e_m9_run.json');
    assert(
      fs.existsSync(artifactDiskPath),
      `expected committed artifact file in isolated worktree: ${artifactDiskPath}`
    );
    const wtArtifactFiles = gitRun(wtDir, ['show', '--name-only', '--pretty=format:', 'HEAD']);
    assert(
      wtArtifactFiles.includes('experiments/settlement_artifacts/e2e_m9_run.json'),
      `expected experiments/settlement_artifacts/e2e_m9_run.json in worktree HEAD commit, got:\n${wtArtifactFiles}`
    );
    const userHeadAfterArtifact = gitRun(staticRepoDir, ['rev-parse', 'HEAD']);
    const userStatusAfterArtifact = gitRun(staticRepoDir, ['status', '--porcelain']);
    assert(
      userHeadAfterArtifact === userHeadBeforeArtifact &&
        userStatusAfterArtifact === userStatusBeforeArtifact,
      `user checkout mutated by M9 artifact save (head ${userHeadBeforeArtifact} -> ${userHeadAfterArtifact}, status=${userStatusAfterArtifact})`
    );

    const traversalRes = await httpRequest(
      `http://127.0.0.1:${hubPort}/api/repos/demo-static-lab/artifacts`,
      {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${ownerToken}`,
          'Content-Type': 'application/json',
          Accept: 'application/json',
        },
        body: JSON.stringify({
          filename: '../escape.json',
          content: '{"escape":true}',
          auto_commit: true,
        }),
      }
    );
    assert(
      traversalRes.status === 400 &&
        traversalRes.body &&
        typeof traversalRes.body.error === 'string' &&
        !fs.existsSync(path.join(wtDir, 'experiments', 'escape.json')) &&
        !fs.existsSync(path.join(wtDir, 'escape.json')),
      `M9 artifact path-traversal must reject HTTP 400 cleanly, got ${JSON.stringify(traversalRes)}`
    );

    // Milestone 10 Hub Promotion: owner-only POST /api/repos/<id>/promote -> worktree commit + zero-SHA rejection
    const hubSimShaCheck = await page.evaluate(() => ({
      hubSimSha: window.__SETTLEMENT_HUB__ ? window.__SETTLEMENT_HUB__.simSha : '',
      hasPromoteFn: Boolean(window.__LIVING_SETTLEMENT_HUB__ && typeof window.__LIVING_SETTLEMENT_HUB__.promoteContribution === 'function'),
    }));
    assert(
      hubSimShaCheck.hasPromoteFn &&
        typeof hubSimShaCheck.hubSimSha === 'string' &&
        /^[0-9a-f]{40}$/.test(hubSimShaCheck.hubSimSha) &&
        hubSimShaCheck.hubSimSha !== '0000000000000000000000000000000000000000',
      `M10 window.__SETTLEMENT_HUB__.simSha / window.__LIVING_SETTLEMENT_HUB__.promoteContribution missing or zero: ${JSON.stringify(hubSimShaCheck)}`
    );

    const zeroShaPromoteRes = await httpRequest(
      `http://127.0.0.1:${hubPort}/api/repos/demo-static-lab/promote`,
      {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${ownerToken}`,
          'Content-Type': 'application/json',
          Accept: 'application/json',
        },
        body: JSON.stringify({
          schema: 'settlement-sim/contribution/1',
          contribution_id: 'e2e-m10-bad-zero-sha',
          created_at: '2026-12-06T00:00:00Z',
          save_id: 'save7-e2e-001',
          sim_sha: '0000000000000000000000000000000000000000',
          repo_sha: 'auto',
          author: { handle: 'verifier', mode: 'single_user' },
          direction: 'benchmark_run',
          metrics: { run_count: 1, sim_hours: 1.0 },
          notes: 'Should be rejected for 40-zero sim_sha',
          simulation_only: true,
          physical_operation_authorized: false,
          manufacturing_release: false,
          human_review_required: true,
        }),
      }
    );
    assert(
      zeroShaPromoteRes.status === 400 &&
        zeroShaPromoteRes.body &&
        typeof zeroShaPromoteRes.body.error === 'string',
      `M10 40-zero sim_sha must return HTTP 400, got ${JSON.stringify(zeroShaPromoteRes)}`
    );

    const userHeadBeforePromote = gitRun(staticRepoDir, ['rev-parse', 'HEAD']);
    const userStatusBeforePromote = gitRun(staticRepoDir, ['status', '--porcelain']);
    const promoteRes = await page.evaluate(async () => {
      const built = window.__LIVING_SETTLEMENT__.buildPromotionBundle(
        'workshop_experiments',
        'e2e-owner',
        'M10 Playwright hub promote E2E verification',
        'benchmark_run',
        'auto',
        'auto'
      );
      if (!built || built.ok !== true || !built.bundle) {
        return { bridgeError: 'buildPromotionBundle_failed', built };
      }
      const bundle = Object.assign({}, built.bundle, {
        contribution_id: 'e2e-m10-promo-001',
        sim_sha: 'auto',
        repo_sha: 'auto',
      });
      const resp = await fetch('/api/repos/demo-static-lab/promote', {
        method: 'POST',
        credentials: 'same-origin',
        headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
        body: JSON.stringify(bundle),
      });
      return { status: resp.status, body: await resp.json() };
    });
    assert(
      promoteRes.status === 200 &&
        promoteRes.body &&
        promoteRes.body.ok === true &&
        promoteRes.body.committed === true &&
        promoteRes.body.relpath === 'experiments/settlement_runs/e2e-m10-promo-001.json' &&
        promoteRes.body.branch === 'settlement-sim/live' &&
        /^[0-9a-f]{40}$/.test(String(promoteRes.body.commit_sha || '')) &&
        /^[0-9a-f]{40}$/.test(String(promoteRes.body.sim_sha || '')) &&
        promoteRes.body.sim_sha !== '0000000000000000000000000000000000000000',
      `M10 promote POST failed: ${JSON.stringify(promoteRes)}`
    );
    const promoDiskPath = path.join(wtDir, 'experiments', 'settlement_runs', 'e2e-m10-promo-001.json');
    assert(
      fs.existsSync(promoDiskPath),
      `expected promoted bundle in isolated worktree: ${promoDiskPath}`
    );
    const wtPromoFiles = gitRun(wtDir, ['show', '--name-only', '--pretty=format:', 'HEAD']);
    assert(
      wtPromoFiles.includes('experiments/settlement_runs/e2e-m10-promo-001.json'),
      `expected promoted bundle in worktree HEAD commit, got:\n${wtPromoFiles}`
    );
    const userHeadAfterPromote = gitRun(staticRepoDir, ['rev-parse', 'HEAD']);
    const userStatusAfterPromote = gitRun(staticRepoDir, ['status', '--porcelain']);
    assert(
      userHeadAfterPromote === userHeadBeforePromote &&
        userStatusAfterPromote === userStatusBeforePromote,
      `user checkout mutated by M10 promote (head ${userHeadBeforePromote} -> ${userHeadAfterPromote}, status=${userStatusAfterPromote})`
    );

    // Milestone 11, 17 & 19 Hub Sync Status, Ledger, /api/sync-status, /api/promotions, /api/saves & Live GCA/uniStem/DCM Feeds
    const m11Apis = await page.evaluate(async () => {
      const [rSync, rPromos, rSaves, rGcaFeed, rUniFeed, rDcmFeed] = await Promise.all([
        fetch('/api/sync-status', { credentials: 'same-origin', headers: { Accept: 'application/json' } }),
        fetch('/api/promotions?limit=20', { credentials: 'same-origin', headers: { Accept: 'application/json' } }),
        fetch('/api/saves', { credentials: 'same-origin', headers: { Accept: 'application/json' } }),
        fetch('/api/repos/geroscience-compound-atlas/feed', {
          credentials: 'same-origin',
          headers: { Accept: 'application/json' },
        }),
        fetch('/api/repos/uniStemCourseSimulators/feed', {
          credentials: 'same-origin',
          headers: { Accept: 'application/json' },
        }),
        fetch('/api/repos/diaper-changing-machines/feed', {
          credentials: 'same-origin',
          headers: { Accept: 'application/json' },
        }),
      ]);
      return {
        syncStatus: rSync.status,
        syncBody: await rSync.json(),
        promosStatus: rPromos.status,
        promosBody: await rPromos.json(),
        savesStatus: rSaves.status,
        savesBody: await rSaves.json(),
        gcaFeedStatus: rGcaFeed.status,
        gcaFeedBody: await rGcaFeed.json(),
        uniFeedStatus: rUniFeed.status,
        uniFeedBody: await rUniFeed.json(),
        dcmFeedStatus: rDcmFeed.status,
        dcmFeedBody: await rDcmFeed.json(),
      };
    });
    assert(
      m11Apis.syncStatus === 200 &&
        m11Apis.syncBody &&
        m11Apis.syncBody.ok === true &&
        Array.isArray(m11Apis.syncBody.repos) &&
        m11Apis.syncBody.repos.length === 5 &&
        m11Apis.syncBody.repos.some((r) => r && r.repo_id === 'geroscience-compound-atlas' && r.pinned === true) &&
        m11Apis.syncBody.repos.some((r) => r && r.repo_id === 'uniStemCourseSimulators' && r.pinned === true) &&
        m11Apis.syncBody.repos.some((r) => r && r.repo_id === 'diaper-changing-machines' && r.pinned === true) &&
        m11Apis.syncBody.summary &&
        Number(m11Apis.syncBody.summary.total_promotions) >= 1,
      `M11/M19 GET /api/sync-status failed: ${JSON.stringify(m11Apis.syncBody)}`
    );
    assert(
      m11Apis.gcaFeedStatus === 200 &&
        m11Apis.gcaFeedBody &&
        m11Apis.gcaFeedBody.available === true &&
        Array.isArray(m11Apis.gcaFeedBody.errors) &&
        m11Apis.gcaFeedBody.errors.length === 0 &&
        m11Apis.gcaFeedBody.verified_anchors &&
        m11Apis.gcaFeedBody.verified_anchors.gca_record_count === 3 &&
        m11Apis.gcaFeedBody.verified_anchors.gca_program_count === 2 &&
        m11Apis.gcaFeedBody.verified_anchors.gca_dataset_count === 2 &&
        m11Apis.gcaFeedBody.verified_anchors.gca_role_category_count === 2 &&
        m11Apis.gcaFeedBody.data &&
        m11Apis.gcaFeedBody.data.human_administration_selected === false &&
        m11Apis.gcaFeedBody.data.drug_or_evidence_ranking === false &&
        m11Apis.gcaFeedBody.data.clinical_or_therapeutic_authorized === false &&
        m11Apis.gcaFeedBody.data.simulation_only === true,
      `M17 GET /api/repos/geroscience-compound-atlas/feed failed: ${JSON.stringify(m11Apis.gcaFeedBody)}`
    );
    assert(
      m11Apis.uniFeedStatus === 200 &&
        m11Apis.uniFeedBody &&
        m11Apis.uniFeedBody.available === true &&
        Array.isArray(m11Apis.uniFeedBody.errors) &&
        m11Apis.uniFeedBody.errors.length === 0 &&
        m11Apis.uniFeedBody.verified_anchors &&
        m11Apis.uniFeedBody.verified_anchors.unistem_degree_track_count === 3 &&
        m11Apis.uniFeedBody.verified_anchors.unistem_pathway_count === 2 &&
        m11Apis.uniFeedBody.verified_anchors.unistem_alignment_map_count === 1 &&
        m11Apis.uniFeedBody.verified_anchors.unistem_mapped_course_count === 6 &&
        m11Apis.uniFeedBody.data &&
        m11Apis.uniFeedBody.data.non_credential_planning_only === true &&
        m11Apis.uniFeedBody.data.academic_credit_or_equivalency_claimed === false &&
        m11Apis.uniFeedBody.data.track_group_counts &&
        m11Apis.uniFeedBody.data.track_group_counts.mission === 1 &&
        m11Apis.uniFeedBody.data.track_group_counts.discipline === 2,
      `M17 GET /api/repos/uniStemCourseSimulators/feed failed: ${JSON.stringify(m11Apis.uniFeedBody)}`
    );
    assert(
      m11Apis.dcmFeedStatus === 200 &&
        m11Apis.dcmFeedBody &&
        m11Apis.dcmFeedBody.available === true &&
        Array.isArray(m11Apis.dcmFeedBody.errors) &&
        m11Apis.dcmFeedBody.errors.length === 0 &&
        m11Apis.dcmFeedBody.verified_anchors &&
        m11Apis.dcmFeedBody.verified_anchors.dcm_machine_count === 14 &&
        m11Apis.dcmFeedBody.verified_anchors.dcm_btp_rehearsal_passed === 30 &&
        m11Apis.dcmFeedBody.verified_anchors.dcm_btp_rehearsal_total === 30 &&
        m11Apis.dcmFeedBody.verified_anchors.dcm_closed_loop_fault_scenario_count === 9 &&
        m11Apis.dcmFeedBody.data &&
        m11Apis.dcmFeedBody.data.hardware_status === 'unmeasured' &&
        m11Apis.dcmFeedBody.data.simulation_only === true &&
        m11Apis.dcmFeedBody.data.physical_operation_authorized === false &&
        m11Apis.dcmFeedBody.data.manufacturing_release === false,
      `M19 GET /api/repos/diaper-changing-machines/feed failed: ${JSON.stringify(m11Apis.dcmFeedBody)}`
    );
    assert(
      m11Apis.promosStatus === 200 &&
        m11Apis.promosBody &&
        m11Apis.promosBody.ok === true &&
        Array.isArray(m11Apis.promosBody.promotions) &&
        m11Apis.promosBody.promotions.some((p) => p && p.contribution_id === 'e2e-m10-promo-001'),
      `M11 GET /api/promotions missing promoted record: ${JSON.stringify(m11Apis.promosBody)}`
    );
    assert(
      m11Apis.savesStatus === 200 &&
        m11Apis.savesBody &&
        m11Apis.savesBody.ok === true &&
        Array.isArray(m11Apis.savesBody.slots),
      `M11 GET /api/saves failed: ${JSON.stringify(m11Apis.savesBody)}`
    );

    await page.evaluate(async () => {
      window.__LIVING_SETTLEMENT_HUB__.openWorkbench('demo-static-lab', 'sync');
      await window.__LIVING_SETTLEMENT_HUB__.fetchSyncStatus();
    });
    await page.waitForFunction(
      () => {
        const p = document.getElementById('hub-wb-sync-panel');
        const tb = document.getElementById('hub-sync-table-body');
        const lb = document.getElementById('hub-promo-ledger-body');
        return (
          Boolean(p) &&
          window.getComputedStyle(p).display !== 'none' &&
          Boolean(tb) &&
          tb.querySelectorAll('tr').length === 5 &&
          tb.textContent.includes('geroscience-compound-atlas') &&
          tb.textContent.includes('uniStemCourseSimulators') &&
          tb.textContent.includes('diaper-changing-machines') &&
          Boolean(lb) &&
          lb.textContent.includes('e2e-m10-promo-001')
        );
      },
      null,
      { timeout: scaleTimeout(10000) }
    );
    await page.evaluate(() => {
      window.__LIVING_SETTLEMENT_HUB__.closeWorkbench();
    });

    // Milestone 9 Hub Capability 2: GET /api/anthro/policies -> HTTP 200 + CORP: cross-origin + valid JSON array
    const anthroPoliciesRes = await page.evaluate(async () => {
      const resp = await fetch('/api/anthro/policies', {
        credentials: 'same-origin',
        headers: { Accept: 'application/json' },
      });
      return {
        status: resp.status,
        corp: resp.headers.get('cross-origin-resource-policy'),
        body: await resp.json(),
      };
    });
    assert(
      anthroPoliciesRes.status === 200 &&
        anthroPoliciesRes.corp === 'cross-origin' &&
        anthroPoliciesRes.body &&
        anthroPoliciesRes.body.ok === true &&
        Array.isArray(anthroPoliciesRes.body.policies),
      `M9 GET /api/anthro/policies failed: ${JSON.stringify(anthroPoliciesRes)}`
    );

    // Milestone 9 Hub Capability 3: Opt-In /spectator Gallery Guard (403 by default, 200 read-only with --spectators)
    const defaultSpectatorPageRes = await httpRequest(`http://127.0.0.1:${hubPort}/spectator`);
    const defaultSpectatorSummaryRes = await httpRequest(
      `http://127.0.0.1:${hubPort}/api/spectator/summary`
    );
    assert(
      defaultSpectatorPageRes.status === 403 &&
        defaultSpectatorPageRes.body &&
        defaultSpectatorPageRes.body.error === 'spectators_disabled',
      `default hub without --spectators must return 403 spectators_disabled on /spectator, got ${JSON.stringify({
        status: defaultSpectatorPageRes.status,
        body: defaultSpectatorPageRes.body,
      })}`
    );
    assert(
      defaultSpectatorSummaryRes.status === 403 &&
        defaultSpectatorSummaryRes.body &&
        defaultSpectatorSummaryRes.body.error === 'spectators_disabled',
      `default hub without --spectators must return 403 spectators_disabled on /api/spectator/summary, got ${JSON.stringify({
        status: defaultSpectatorSummaryRes.status,
        body: defaultSpectatorSummaryRes.body,
      })}`
    );

    // Brief opt-in --spectators check on an isolated single-repo secondary hub instance (< 1s)
    const tmpSpecWs = path.join(tmpRoot, 'spectator-ws');
    const tmpSpecData = path.join(tmpRoot, 'spectator-data');
    const tmpSpecReg = path.join(tmpRoot, 'spectator-registry.json');
    fs.mkdirSync(tmpSpecWs, { recursive: true });
    initTempGitRepo(tmpSpecWs, 'demo-spectator-lab', {
      'README.md': '# Demo Spectator Lab\n\nTemporary read-only spectator verification repository.\n',
    });
    fs.writeFileSync(
      tmpSpecReg,
      JSON.stringify(
        {
          schema: 'living-settlement-hub/registry/1',
          repos: [
            {
              id: 'demo-spectator-lab',
              title: 'Demo Spectator Lab',
              rel_path: 'demo-spectator-lab',
              zone_id: 'robot_workshop',
              description: 'Temporary repository for opt-in --spectators read-only gallery verification.',
              feed_adapter: 'generic',
              ui: {
                kind: 'cli',
                hub_port: spectatorLabPort,
              },
              actions: [],
            },
          ],
        },
        null,
        2
      ) + '\n',
      'utf8'
    );
    const specHubCmd = resolveHubCommand(repoRoot, [
      '--workspace',
      tmpSpecWs,
      '--registry',
      tmpSpecReg,
      '--data-dir',
      tmpSpecData,
      '--web-dir',
      opts.distDir,
      '--host',
      '127.0.0.1',
      '--port',
      String(spectatorHubPort),
      '--watch-interval',
      '30',
      '--spectators',
    ]);
    spectatorHubProc = spawn(specHubCmd.bin, specHubCmd.args, {
      cwd: repoRoot,
      detached: process.platform !== 'win32',
      stdio: ['ignore', 'pipe', 'pipe'],
      env: { ...process.env, PYTHONDONTWRITEBYTECODE: '1' },
    });
    spectatorHubProc.stdout.on('data', (chunk) => {
      pushBoundedLog(hubStdoutLines, chunk);
    });
    spectatorHubProc.stderr.on('data', (chunk) => {
      pushBoundedLog(hubStderrLines, chunk);
    });
    await waitForHubHealth(spectatorHubPort, spectatorHubProc, scaleTimeout(15000));
    const optInSpectatorPageRes = await httpRequest(`http://127.0.0.1:${spectatorHubPort}/spectator`);
    const optInSpectatorSummaryRes = await httpRequest(
      `http://127.0.0.1:${spectatorHubPort}/api/spectator/summary`
    );
    const specOwnerToken = fs.readFileSync(path.join(tmpSpecData, 'owner.token'), 'ascii').trim();
    assert(
      optInSpectatorPageRes.status === 200 &&
        String(optInSpectatorPageRes.headers['content-type'] || '').includes('text/html') &&
        Boolean(optInSpectatorPageRes.headers['content-security-policy']) &&
        String(optInSpectatorPageRes.headers['x-frame-options'] || '').toUpperCase() === 'DENY' &&
        optInSpectatorPageRes.text.includes('/static/spectator.js') &&
        !optInSpectatorPageRes.text.includes(specOwnerToken),
      `opt-in --spectators GET /spectator invalid: status=${optInSpectatorPageRes.status}, headers=${JSON.stringify(optInSpectatorPageRes.headers)}`
    );
    assert(
      optInSpectatorSummaryRes.status === 200 &&
        optInSpectatorSummaryRes.body &&
        optInSpectatorSummaryRes.body.ok === true &&
        optInSpectatorSummaryRes.body.mode === 'spectator_read_only' &&
        Array.isArray(optInSpectatorSummaryRes.body.repos) &&
        optInSpectatorSummaryRes.body.repos.length === 1 &&
        optInSpectatorSummaryRes.body.repos[0].id === 'demo-spectator-lab' &&
        typeof optInSpectatorSummaryRes.body.repos[0].drift_state === 'string' &&
        typeof optInSpectatorSummaryRes.body.repos[0].intake_ready === 'boolean' &&
        Boolean(optInSpectatorSummaryRes.body.sync_summary) &&
        Array.isArray(optInSpectatorSummaryRes.body.recent_promotions) &&
        Array.isArray(optInSpectatorSummaryRes.body.anthro_policies) &&
        !optInSpectatorSummaryRes.text.includes(specOwnerToken),
      `opt-in --spectators GET /api/spectator/summary invalid: ${JSON.stringify({
        status: optInSpectatorSummaryRes.status,
        body: optInSpectatorSummaryRes.body,
      })}`
    );

    assert(externalRequests.length === 0, `external requests detected: ${externalRequests.join(', ')}`);
    assert(pageErrors.length === 0, `page errors recorded:\n${pageErrors.join('\n')}`);
    assert(consoleErrors.length === 0, `console.error recorded:\n${consoleErrors.join('\n')}`);
    assert(httpErrors.length === 0, `HTTP >= 400 responses:\n${httpErrors.join('\n')}`);
    assert(requestFailures.length === 0, `failed requests:\n${requestFailures.join('\n')}`);

    const summary = {
      ok: true,
      timeoutScale,
      crossOriginIsolated: bootCheck.crossOriginIsolated,
      bootMode: bootCheck.bootMode,
      hubState: bootCheck.hubState,
      hubRepoCount: bootCheck.hubRepoCount,
      staticLabIframeText: staticReadyText,
      actionCommittedOnWorktree: true,
      userCheckoutUntouchedAfterAction: true,
      watcherDetectedUserCommitSha: newUserShort,
      cliLabXtermAndFilesLoaded: true,
      escapeClosedOverlay: true,
      milestone9HubChecks: {
        artifactCommittedSha: artifactRes.body.commit_sha.slice(0, 8),
        artifactRelpath: artifactRes.body.relpath,
        artifactUserCheckoutUntouched: true,
        artifactPathTraversalStatus: traversalRes.status,
        anthroPoliciesStatus: anthroPoliciesRes.status,
        anthroPoliciesCorp: anthroPoliciesRes.corp,
        anthroPoliciesCount: anthroPoliciesRes.body.policies.length,
        defaultSpectatorPageStatus: defaultSpectatorPageRes.status,
        defaultSpectatorSummaryStatus: defaultSpectatorSummaryRes.status,
        optInSpectatorPageStatus: optInSpectatorPageRes.status,
        optInSpectatorSummaryMode: optInSpectatorSummaryRes.body.mode,
      },
      milestone10HubChecks: {
        hubBridgeSimSha: hubSimShaCheck.hubSimSha,
        promotedContributionId: promoteRes.body.contribution_id,
        promotedRelpath: promoteRes.body.relpath,
        promotedCommittedSha: promoteRes.body.commit_sha.slice(0, 8),
        promotedSimSha: promoteRes.body.sim_sha.slice(0, 8),
        zeroShaRejectedStatus: zeroShaPromoteRes.status,
        promoteUserCheckoutUntouched: true,
      },
      milestone17LiveFeedChecks: {
        syncStatusRepoCount: m11Apis.syncBody.repos.length,
        gcaFeedStatus: m11Apis.gcaFeedStatus,
        gcaRecordCount: m11Apis.gcaFeedBody.verified_anchors.gca_record_count,
        gcaHumanAdminSelected: m11Apis.gcaFeedBody.data.human_administration_selected,
        unistemFeedStatus: m11Apis.uniFeedStatus,
        unistemDegreeTrackCount: m11Apis.uniFeedBody.verified_anchors.unistem_degree_track_count,
        unistemMappedCourseCount: m11Apis.uniFeedBody.verified_anchors.unistem_mapped_course_count,
        unistemTrackGroups: m11Apis.uniFeedBody.data.track_group_counts,
        dcmFeedStatus: m11Apis.dcmFeedStatus,
        dcmMachineCount: m11Apis.dcmFeedBody.verified_anchors.dcm_machine_count,
        dcmBtpRehearsalPassed: m11Apis.dcmFeedBody.verified_anchors.dcm_btp_rehearsal_passed,
        dcmHardwareStatus: m11Apis.dcmFeedBody.data.hardware_status,
      },
      screenshots: {
        staticLab: shot1Stats,
        cliLab: shot2Stats,
      },
      errors: {
        consoleErrors: consoleErrors.length,
        pageErrors: pageErrors.length,
        httpErrors: httpErrors.length,
        requestFailures: requestFailures.length,
        externalRequests: externalRequests.length,
      },
    };
    console.log(JSON.stringify(summary, null, 2));
  } catch (err) {
    const diagnostics = {
      timeoutScale,
      consoleErrors,
      pageErrors,
      httpErrors,
      requestFailures,
      externalRequests,
      frames: [],
    };
    if (page) {
      try {
        diagnostics.frames = page.frames().map((f) => ({ name: f.name(), url: f.url() }));
      } catch (frameErr) {
        diagnostics.framesError = frameErr && frameErr.message ? frameErr.message : String(frameErr);
      }
      if (opts.shotsDir) {
        try {
          fs.mkdirSync(opts.shotsDir, { recursive: true });
          const failShotPath = path.join(opts.shotsDir, 'hub-99-failure.png');
          await page.screenshot({ path: failShotPath, timeout: 10000 });
          console.error(`--- Failure screenshot saved: ${failShotPath} ---`);
        } catch (shotErr) {
          console.error(
            `--- Failure screenshot capture failed: ${shotErr && shotErr.message ? shotErr.message : String(shotErr)} ---`
          );
        }
      }
    }
    console.error('--- Browser diagnostics ---\n' + JSON.stringify(diagnostics, null, 2));
    if (hubStdoutLines.length > 0) {
      console.error('--- Hub stdout ---\n' + hubStdoutLines.join(''));
    }
    if (hubStderrLines.length > 0) {
      console.error('--- Hub stderr ---\n' + hubStderrLines.join(''));
    }
    throw err;
  } finally {
    process.off('SIGINT', onSigInt);
    process.off('SIGTERM', onSigTerm);
    await cleanup();
  }
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(1);
});
