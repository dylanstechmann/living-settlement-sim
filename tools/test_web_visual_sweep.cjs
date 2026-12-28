'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');
const { crc32, deflateSync } = require('node:zlib');
const { SCENE_REGION, compareWeatherBrightening, compareWeatherDimming, waitForRenderFrames } = require('./_web_visual_sweep.cjs');
const { captureAndVerify } = require('./verify_web.cjs');

function pngChunk(type, data) {
  const chunk = Buffer.alloc(12 + data.length);
  chunk.writeUInt32BE(data.length, 0);
  chunk.write(type, 4, 'ascii');
  data.copy(chunk, 8);
  chunk.writeUInt32BE(crc32(chunk.subarray(4, -4)), chunk.length - 4);
  return chunk;
}

function blankScenePng() {
  const width = 120;
  const height = 100;
  const [left, top, right, bottom] = SCENE_REGION;
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width, 0);
  header.writeUInt32BE(height, 4);
  header[8] = 8; // Eight bits per channel.
  header[9] = 2; // RGB.
  const rowBytes = width * 3 + 1; // Each row starts with filter 0.
  const pixels = Buffer.alloc(height * rowBytes);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      if (x >= Math.floor(left * width) && x < Math.ceil(right * width) &&
          y >= Math.floor(top * height) && y < Math.ceil(bottom * height)) continue;
      const i = y * rowBytes + 1 + x * 3;
      pixels[i] = (x * 7 + y * 3) % 256;
      pixels[i + 1] = (x * 2 + y * 9) % 256;
      pixels[i + 2] = (x * 5 + y * 11) % 256;
    }
  }
  return Buffer.concat([
    Buffer.from('89504e470d0a1a0a', 'hex'),
    pngChunk('IHDR', header),
    pngChunk('IDAT', deflateSync(pixels)),
    pngChunk('IEND', Buffer.alloc(0)),
  ]);
}

test('a colorful surround cannot hide a blank scene; the failed PNG is retained', async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'lss-visual-test-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const png = blankScenePng();
  const page = { screenshot: async () => png };
  const filename = 'blank-scene.png';

  // The full-screen legacy check passes; the scene-only check must not.
  const full = await captureAndVerify(page, null, filename);
  assert.ok(full.stats.distinctBuckets >= 12);
  await assert.rejects(captureAndVerify(page, dir, filename, SCENE_REGION), /looks blank\/uniform/);
  assert.deepEqual(fs.readFileSync(path.join(dir, filename)), png);
});

const observation = (scene, tier, meanLuma) => ({ scene, tier, stats: { meanLuma } });
const clear = [observation('florida-clear', 'tier0', 180), observation('florida-clear', 'tier1', 140)];

test('weather dimming matches the clear camera scene at the same asset tier', () => {
  const storm = observation('florida-squall', 'tier1', 132);
  assert.deepEqual(compareWeatherDimming(clear, 'florida-clear', storm), {
    referenceScene: 'florida-clear', meanLumaDrop: 8, minMeanLumaDrop: 8, passed: true,
  });
});

test('weather dimming flags an unchanged or brighter scene', () => {
  for (const luma of [132.01, 140, 150]) {
    const storm = observation('florida-squall', 'tier1', luma);
    assert.equal(compareWeatherDimming(clear, 'florida-clear', storm).passed, false);
  }
});

test('weather dimming rejects missing references and non-finite observations', () => {
  assert.throws(() => compareWeatherDimming(clear.slice(0, 1), 'florida-clear',
    observation('florida-squall', 'tier1', 100)), /Missing florida-clear\/tier1 reference capture/);
  assert.throws(() => compareWeatherDimming(clear, 'florida-clear',
    observation('florida-squall', 'tier1', NaN)), /Invalid luma/);
});

test('render frame wait releases its handle and propagates the Playwright timeout', async () => {
  const timeoutMs = 321;
  let disposed = false;
  const page = {
    async waitForFunction(fn, arg, options) {
      assert.equal(typeof fn, 'function');
      assert.equal(arg, undefined);
      assert.deepEqual(options, { timeout: timeoutMs });
      return { dispose: async () => { disposed = true; } };
    },
  };
  await waitForRenderFrames(page, timeoutMs);
  assert.equal(disposed, true);
  await assert.rejects(waitForRenderFrames({
    waitForFunction: async () => { throw new Error('render deadline elapsed'); },
  }, timeoutMs), /render deadline elapsed/);
});

test('solar storm comparison requires a brighter scene', () => {
  const clear = { scene: 'orbital-clear', tier: 'tier1', stats: { meanLuma: 60 } };
  const compare = (meanLuma) => compareWeatherBrightening(
    [clear], 'orbital-clear', { scene: 'orbital-solar-storm', tier: 'tier1', stats: { meanLuma } },
  );
  assert.equal(compare(70).meanLumaRise, 10);
  assert.equal(compare(70).passed, true);
  assert.equal(Object.is(compare(60).meanLumaRise, 0), true);
  assert.equal(compare(60).passed, false);
  assert.equal(compare(40).passed, false);
  assert.throws(() => compare(NaN), /Invalid luma/);
});

test('captureAndVerify rejects malformed sample regions', async () => {
  const png = blankScenePng();
  const page = { screenshot: async () => png };
  await assert.rejects(captureAndVerify(page, null, 'bad.png', [0.8, 0.2, 0.4, 0.9]), /out of bounds/);
  await assert.rejects(captureAndVerify(page, null, 'bad.png', [0, 0, NaN, 1]), /Invalid sampleRegion/);
});
