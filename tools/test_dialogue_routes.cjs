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
