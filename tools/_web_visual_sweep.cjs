'use strict';

const assert = require('node:assert/strict');

const VIEWPORT = { width: 1280, height: 720 };
// Normalized left/top/right/bottom. Avoid the HUD and interaction prompt so a
// healthy overlay cannot hide a blank 3D scene from the image checks.
const SCENE_REGION = [0.31, 0.32, 0.78, 0.75];
// x, y, z, yaw, pitch. Pair weather variants at the same camera pose.
const FLORIDA_POSE = [-17.4, 0.05, -8.5, 38, -8];
const OFFWORLD_POSE = [-1.5, 0.05, -5.5, 6, -8];
const EARTH = 'earth_underground_fl';
const MARS = 'martian_lava_tube';
const ORBITAL = 'orbital_spin_ring';
// A loose directional check on the 0-255 luma scale, not a golden image.
const MIN_WEATHER_LUMA_DROP = 8;
const MIN_WEATHER_LUMA_RISE = 4;
const SCENES = [
  { id: 'florida-clear', biome: EARTH, weather: 'clear', pose: FLORIDA_POSE },
  { id: 'florida-squall', biome: EARTH, weather: 'hurricane_squall', pose: FLORIDA_POSE, reference: 'florida-clear' },
  { id: 'lunar-clear', biome: 'lunar_south_pole', weather: 'clear', pose: OFFWORLD_POSE },
  { id: 'mars-clear', biome: MARS, weather: 'clear', pose: OFFWORLD_POSE },
  { id: 'mars-dust', biome: MARS, weather: 'cloudy', sequence: 'mars_dust_72h', pose: OFFWORLD_POSE, reference: 'mars-clear' },
  { id: 'orbital-clear', biome: ORBITAL, weather: 'clear', pose: OFFWORLD_POSE },
  { id: 'orbital-solar-storm', biome: ORBITAL, weather: 'clear', sequence: 'orbital_solar_storm_48h', pose: OFFWORLD_POSE, reference: 'orbital-clear', expect: 'brighter' },
];

function measureMeanLumaDelta(captures, referenceScene, capture) {
  const clear = captures.find((c) => c.scene === referenceScene && c.tier === capture.tier);
  assert.ok(clear, `Missing ${referenceScene}/${capture.tier} reference capture`);
  const delta = Math.round((clear.stats.meanLuma - capture.stats.meanLuma) * 100) / 100;
  assert.ok(Number.isFinite(delta), `Invalid luma for ${capture.scene}/${capture.tier}`);
  return delta === 0 ? 0 : delta;
}

function compareWeatherDimming(captures, referenceScene, capture) {
  const meanLumaDrop = measureMeanLumaDelta(captures, referenceScene, capture);
  return {
    referenceScene,
    meanLumaDrop,
    minMeanLumaDrop: MIN_WEATHER_LUMA_DROP,
    passed: meanLumaDrop >= MIN_WEATHER_LUMA_DROP,
  };
}

function compareWeatherBrightening(captures, referenceScene, capture) {
  const drop = measureMeanLumaDelta(captures, referenceScene, capture);
  const meanLumaRise = drop === 0 ? 0 : -drop;
  return {
    referenceScene,
    meanLumaRise,
    minMeanLumaRise: MIN_WEATHER_LUMA_RISE,
    passed: meanLumaRise >= MIN_WEATHER_LUMA_RISE,
  };
}

async function waitForRenderFrames(page, timeoutMs) {
  // Playwright owns the deadline, so missing animation frames cannot hang this wait.
  const ready = await page.waitForFunction(
    () => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(() => resolve(true)))),
    undefined,
    { timeout: timeoutMs },
  );
  await ready.dispose();
}

async function sampleFrameIntervals(page, timeoutMs) {
  const limitMs = Math.min(timeoutMs, 1500);
  const handle = await page.waitForFunction(
    (maxMs) => new Promise((resolve) => {
      const samples = [];
      let previous;
      let frame;
      function finish() {
        clearTimeout(deadline);
        cancelAnimationFrame(frame);
        resolve(samples);
      }
      const deadline = setTimeout(finish, maxMs);
      function tick(now) {
        if (previous !== undefined) samples.push(now - previous);
        previous = now;
        if (samples.length === 5) {
          finish();
        } else {
          frame = requestAnimationFrame(tick);
        }
      }
      frame = requestAnimationFrame(tick);
    }),
    limitMs,
    { timeout: timeoutMs },
  );
  let intervals = [];
  try {
    intervals = await handle.jsonValue();
  } finally {
    await handle.dispose();
  }
  intervals.sort((a, b) => a - b);
  const count = intervals.length;
  const median = count ? (intervals[Math.floor((count - 1) / 2)] + intervals[Math.floor(count / 2)]) / 2 : 0;
  return {
    samples: count,
    medianMs: count ? Number(median.toFixed(2)) : null,
    maxMs: count ? Number(intervals[count - 1].toFixed(2)) : null,
  };
}

async function runVisualSweep(browser, port, opts, helpers) {
  const { attachPageGuards, waitForSimulationReady, captureAndVerify } = helpers;
  const origin = `http://127.0.0.1:${port}/`;
  const report = {
    schema: 'living-settlement-sim/biome-visual-sweep/1',
    status: 'failed',
    browser: `Chromium ${browser.version()}`,
    viewport: VIEWPORT,
    sceneSampleRegion: SCENE_REGION,
    captures: [],
  };
  const context = await browser.newContext({ viewport: VIEWPORT, serviceWorkers: 'block' });
  let step = 'boot';
  let guards;
  try {
    const page = await context.newPage();
    guards = attachPageGuards(page, origin);
    await guards.ready;
    await page.goto(`${origin}?mode=mt`, { waitUntil: 'domcontentloaded', timeout: opts.timeoutMs });
    await waitForSimulationReady(page, opts.timeoutMs);
    const boot = await page.evaluate(() => ({
      mode: window.__LIVING_SETTLEMENT_BOOT__.mode,
      isolated: window.crossOriginIsolated,
      simSha: window.__LIVING_SETTLEMENT_BUILD__?.simSha || null,
    }));
    assert.equal(boot.mode, 'mt', 'Expected the desktop multithreaded export');
    assert.equal(boot.isolated, true, 'Expected cross-origin isolation without a service worker');
    assert.equal(guards.getNavigationCount(), 1, 'Expected a single browser navigation');
    report.boot = boot;

    step = 'pause simulation';
    await page.locator('#canvas').press('p', { timeout: opts.timeoutMs });
    // Let Godot process the key before reading back the pause state.
    await waitForRenderFrames(page, opts.timeoutMs);
    const clock = await page.evaluate(() => JSON.parse(window.__LIVING_SETTLEMENT__.exportSaveJson()).clock);
    assert.equal(clock.paused, true, 'Simulation must be paused for matched tier captures');
    report.simHours = clock.sim_hours;

    for (const tier of ['tier0', 'tier1']) {
      step = `switch tier ${tier}`;
      const tierRes = await page.evaluate((id) => window.__LIVING_SETTLEMENT__.setVisualAssetTier(id), tier);
      assert.equal(tierRes?.ok, true, `Could not switch asset tier: ${JSON.stringify(tierRes)}`);

      for (const scene of SCENES) {
        step = `${scene.id}/${tier}`;
        const setup = await page.evaluate(({ biome, weather, sequence, pose }) => {
          const sim = window.__LIVING_SETTLEMENT__;
          return {
            biome: sim.setBiomeScenario(biome),
            weather: sequence ? sim.startWeatherSequence(sequence) : sim.setWeather(weather),
            pose: sim.setPlayerPose(...pose),
          };
        }, scene);
        assert.equal(setup.biome?.ok, true, `Biome switch failed: ${JSON.stringify(setup.biome)}`);
        assert.equal(setup.pose?.ok, true, `Camera placement failed: ${JSON.stringify(setup.pose)}`);
        if (scene.sequence) assert.equal(setup.weather?.ok, true, `Could not start ${scene.sequence}`);
        else assert.equal(setup.weather, scene.weather, 'Could not set the requested weather');
        await waitForRenderFrames(page, opts.timeoutMs);
        await page.waitForTimeout(250);

        // Timing is informational: CI uses software WebGL and has no FPS gate.
        const animationFrameIntervals = await sampleFrameIntervals(page, opts.timeoutMs);
        const state = await page.evaluate(() => window.__LIVING_SETTLEMENT__.getState());
        assert.equal(state.biomeId, scene.biome, 'Wrong biome in capture');
        assert.equal(state.biomeState?.offworldRigVisible, scene.biome !== EARTH, 'Off-world set visibility mismatch');
        assert.equal(state.weatherRegime, scene.weather, 'Wrong weather regime in capture');
        assert.equal(state.weatherSequence, scene.sequence || '', 'Unexpected weather sequence in capture');
        assert.equal(state.activePanel, '', 'A modal obscures the scene');
        assert.equal(state.cameraMode, 'third_person', 'Wrong camera mode in capture');
        assert.ok(Math.abs(state.simHours - clock.sim_hours) < 1e-6, 'Simulation time drifted during the sweep');
        assert.ok(state.playerPosition?.length === 3 && state.playerPosition.every(
          (axis, idx) => Math.abs(axis - scene.pose[idx]) < 0.35
        ), `Player drifted from surface pose: ${JSON.stringify(state.playerPosition)}`);
        assert.equal(state.visualAssetTier, tier, 'Wrong asset tier in capture');
        assert.equal(state.pbrTextureSetsApplied, tier === 'tier1' ? 4 : 0, 'Unexpected PBR set count');
        if (tier === 'tier1') assert.ok(state.tier1LoadedCount >= 30, 'Tier 1 models were not loaded');
        else assert.equal(state.tier1LoadedCount, 0, 'Tier 1 models survived the Tier 0 toggle');

        const filename = `${scene.id}-${tier}.png`;
        const { stats } = await captureAndVerify(page, opts.shotsDir, filename, SCENE_REGION);
        const capture = {
          scene: scene.id,
          biome: state.biomeId,
          weather: state.weatherRegime,
          weatherSequence: state.weatherSequence,
          pose: scene.pose,
          tier: state.visualAssetTier,
          tier1LoadedCount: state.tier1LoadedCount,
          pbrTextureSetsApplied: state.pbrTextureSetsApplied,
          screenshot: opts.shotsDir ? filename : null,
          stats,
          animationFrameIntervals,
        };
        report.captures.push(capture);
        if (scene.expect === 'brighter') {
          const brightening = compareWeatherBrightening(report.captures, scene.reference, capture);
          capture.weatherBrightening = brightening;
          assert.ok(brightening.passed,
            `${step}: scene luma rise ${brightening.meanLumaRise} vs ${scene.reference} is below ${brightening.minMeanLumaRise}`);
        } else if (scene.reference) {
          const dimming = compareWeatherDimming(report.captures, scene.reference, capture);
          capture.weatherDimming = dimming;
          assert.ok(dimming.passed,
            `${step}: scene luma drop ${dimming.meanLumaDrop} vs ${scene.reference} is below ${dimming.minMeanLumaDrop}`);
        }
        guards.assertClean(step);
      }
    }
    report.status = 'ok';
  } catch (error) {
    report.failure = { step, message: error.message || String(error) };
  } finally {
    if (guards) {
      report.browserErrors = guards.counts();
      if (typeof guards.details === 'function') {
        const details = guards.details();
        if (Object.keys(details).length > 0) report.browserErrorDetails = details;
      }
    }
    await context.close().catch(() => {});
  }
  return report;
}

module.exports = {
  SCENE_REGION,
  compareWeatherBrightening,
  compareWeatherDimming,
  runVisualSweep,
  sampleFrameIntervals,
  waitForRenderFrames,
};
