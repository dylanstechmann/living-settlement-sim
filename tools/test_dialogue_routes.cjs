'use strict';

// Runs the shared storm routing cases through the browser worker and the Python bridge.
// project/tests/test_m18_orbital_solar_storm.gd runs the same cases through the built-in router.

const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const ROOT = path.resolve(__dirname, '..');
const CASES = JSON.parse(fs.readFileSync(path.join(ROOT, 'project/tests/storm_routing_cases.json'), 'utf8'));

function check(route, { text, tool, lab }) {
  assert.equal(route.tool_called, tool, `${text} -> tool`);
  if (tool === 'report_lab_metrics') {
    assert.equal(route.tool_args.lab, lab, `${text} -> lab`);
  }
}

test('browser worker routes storm questions like the built-in router', () => {
  const source = fs.readFileSync(path.join(ROOT, 'web/llm-worker.js'), 'utf8');
  const context = vm.createContext({ self: {}, navigator: {}, console, performance, setTimeout, clearTimeout });
  const route = vm.runInContext(`${source}\n;(text) => routeIntentLocally(text, {}, buildAllowedToolsSet({}));`, context);
  for (const item of CASES) check(route(item.text), item);
});

test('browser worker buildGroundedReply formats ECLSS storm shelter & dose clauses', () => {
  const source = fs.readFileSync(path.join(ROOT, 'web/llm-worker.js'), 'utf8');
  const context = vm.createContext({ self: {}, navigator: {}, console, performance, setTimeout, clearTimeout });
  const buildReply = vm.runInContext(
    `${source}\n;(snap) => buildGroundedReply('atlas-01', 'report_lab_metrics', { lab: 'eclss' }, snap, 'Browser Local Tool Worker');`,
    context
  );
  const baseEclss = {
    arch: 'oga_sabatier_baseline',
    o2_pct: 50.0,
    o2_days: 238.1,
    kpa: 101.3,
    co2_ppm: 520,
    fission_kwe: 43.0,
    scram: false,
    rad_margin_pct: 25.0,
    shelter: false,
    dose_msv: 0.0,
  };

  // Calm Earth (unpressurized): no shelter clause
  const calmEarth = buildReply({
    robot: { name: 'Atlas-01' },
    biome: { id: 'earth_underground_fl', title: 'Earth FL', gravity_m_s2: 9.81, pressurized: false },
    eclss: baseEclss,
    weather: { rad_msv_h: 0.0 },
  });
  assert.ok(!calmEarth.includes('Storm shelter'), `Unexpected shelter clause on calm Earth: ${calmEarth}`);

  // Pre-storm orbital (pressurized): reports EMPTY shelter & 0.0 mSv
  const preStormOrbital = buildReply({
    robot: { name: 'Atlas-01' },
    biome: { id: 'orbital_spin_ring', title: 'Orbital Ring', gravity_m_s2: 6.38, pressurized: true },
    eclss: baseEclss,
    weather: { rad_msv_h: 0.0 },
  });
  assert.ok(preStormOrbital.includes('Storm shelter EMPTY (dose 0.0 mSv, outside 0.0 mSv/h).'), preStormOrbital);

  // Active storm + empty shelter
  const activeStorm = buildReply({
    robot: { name: 'Atlas-01' },
    biome: { id: 'orbital_spin_ring', title: 'Orbital Ring', gravity_m_s2: 6.38, pressurized: true },
    eclss: { ...baseEclss, shelter: false, dose_msv: 12.5 },
    weather: { rad_msv_h: 5.0 },
  });
  assert.ok(activeStorm.includes('Storm shelter EMPTY (dose 12.5 mSv, outside 5.0 mSv/h).'), activeStorm);

  // Post-storm occupied shelter + missing weather object
  const postStormNoWeather = buildReply({
    robot: { name: 'Atlas-01' },
    biome: { id: 'orbital_spin_ring', title: 'Orbital Ring', gravity_m_s2: 6.38, pressurized: true },
    eclss: { ...baseEclss, shelter: true, dose_msv: 33.2 },
  });
  assert.ok(postStormNoWeather.includes('Storm shelter OCCUPIED (dose 33.2 mSv).'), postStormNoWeather);
  assert.ok(postStormNoWeather.length <= 440);
});

test('Python bridge routes storm questions like the built-in router', () => {
  const script = [
    'import json, sys',
    'sys.path.insert(0, sys.argv[1])',
    'from local_llm_bridge import route_user_text_to_intent',
    'print(json.dumps([route_user_text_to_intent(text) for text in json.load(sys.stdin)]))',
  ].join('\n');
  const output = execFileSync('python3', ['-B', '-c', script, __dirname], {
    encoding: 'utf8',
    input: JSON.stringify(CASES.map((item) => item.text)),
  });
  JSON.parse(output).forEach((route, i) => check(route, CASES[i]));
});
