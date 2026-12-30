#!/usr/bin/env node
'use strict';

/**
 * Node parity and fail-closed verification suite for web/mujoco-worker.js & web/index.html.
 *
 * Loads web/mujoco-worker.js directly in a sandboxed VM context with a minimal
 * MuJoCo WASM stub and real SubtleCrypto SHA-256 so both:
 *   1. Anthro-01 Motor Lab handlers (loadAnthro, loadPolicy, registerUploadedPolicy,
 *      anthroPhysics, resetAnthro) against project/data/anthro/policies/smoke_untrained.json
 *   2. Soft-Contact Focus Bench handlers (loadBench, setCommand, stepBench, resetBench,
 *      parseSoftContactPolicy, buildSoftContactObs, evaluateSoftContactPolicy) against
 *      project/data/soft-contact-benches.json and project/data/soft-contact-policies.json
 * are exercised end-to-end with < 1e-5 Float32 parity and fail-closed security checks.
 */

const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const REPO_ROOT = path.resolve(__dirname, '..');
const WORKER_PATH = path.join(REPO_ROOT, 'web', 'mujoco-worker.js');
const SMOKE_POLICY_PATH = path.join(
  REPO_ROOT,
  'project',
  'data',
  'anthro',
  'policies',
  'smoke_untrained.json'
);
const SOFT_CONTACT_BENCHES_PATH = path.join(
  REPO_ROOT,
  'project',
  'data',
  'soft-contact-benches.json'
);
const SOFT_CONTACT_POLICIES_PATH = path.join(
  REPO_ROOT,
  'project',
  'data',
  'soft-contact-policies.json'
);

function sha256Hex(text) {
  return crypto.createHash('sha256').update(Buffer.from(text, 'utf8')).digest('hex');
}

function createFakeMujoco() {
  const NQ = 129;
  const NV = 128;
  const NU = 416;
  const NTENDON = 416;
  const NBODY = 4;

  class FakeMjModel {
    constructor(xmlText) {
      this.xmlText = xmlText;
      const isBioprint = xmlText.includes('model="bioprint_gripper_bench"');
      const isDiaper = xmlText.includes('model="diaper_soft_actuator_bench"');
      const isDrone = xmlText.includes('model="drone_fixture_assembly_bench"');
      const isSoftBench = isBioprint || isDiaper || isDrone;
      this.nq = isDrone ? 4 : isSoftBench ? 3 : NQ;
      this.nv = isDrone ? 4 : isSoftBench ? 3 : NV;
      this.nu = isDrone ? 3 : isSoftBench ? 2 : NU;
      this.ntendon = isSoftBench ? 0 : NTENDON;
      this.nbody = isSoftBench ? 4 : NBODY;
      this.ngeom = isSoftBench ? 4 : 0;
      this.opt = { timestep: 0.002 };
      this.qpos0 = new Float64Array(this.nq);
      if (!isSoftBench) this.qpos0[3] = 1.0;
      this.body_mass = new Float64Array([0, 70, 1, 1]);
      this.geom_solref = new Float64Array(this.ngeom * 2).fill(0.02);
      this.geom_group = new Int32Array(this.ngeom).fill(3);
      this.geom_bodyid = new Int32Array(this.ngeom);
      this.dof_damping = new Float64Array(this.nv).fill(10.0);
      this.dof_bodyid = new Int32Array(this.nv);
      this.jnt_qposadr = new Int32Array(32);
      this.sensor_adr = new Int32Array(16);
      this.actuator_forcerange = new Float64Array(this.nu * 2);
      for (let i = 0; i < this.nu; i += 1) {
        this.actuator_forcerange[i * 2] = -200;
        this.actuator_forcerange[i * 2 + 1] = 200;
      }
      this.deleted = false;
    }
    delete() {
      this.deleted = true;
    }
    static from_xml_string(xmlText) {
      return new FakeMjModel(xmlText);
    }
  }

  class FakeMjData {
    constructor(m) {
      this.qpos = new Float64Array(m.nq);
      if (m.nq >= 129) this.qpos[3] = 1.0;
      this.qvel = new Float64Array(m.nv);
      this.act = new Float64Array(m.nu);
      this.ctrl = new Float64Array(m.nu);
      this.actuator_length = new Float64Array(m.nu);
      this.actuator_velocity = new Float64Array(m.nu);
      this.actuator_force = new Float64Array(m.nu);
      this.ten_wrapadr = new Int32Array(m.ntendon);
      this.ten_wrapnum = new Int32Array(m.ntendon);
      this.wrap_xpos = new Float64Array(m.ntendon * 3);
      this.subtree_com = new Float64Array(m.nbody * 3);
      this.subtree_com[5] = 0.95;
      this.xpos = new Float64Array(m.nbody * 3);
      this.xipos = new Float64Array(m.nbody * 3);
      this.cvel = new Float64Array(m.nbody * 6);
      this.sensordata = new Float64Array(400);
      this.ncon = 0;
      this.time = 0.0;
      this.deleted = false;
    }
    delete() {
      this.deleted = true;
    }
  }

  const stepCtrlLog = [];

  return {
    stepCtrlLog,
    MjModel: FakeMjModel,
    MjData: FakeMjData,
    mjtObj: {
      mjOBJ_BODY: 1,
      mjOBJ_JOINT: 3,
      mjOBJ_TENDON: 18,
      mjOBJ_ACTUATOR: 19,
      mjOBJ_SENSOR: 20,
    },
    mj_versionString() {
      return '4.1.0-stub';
    },
    mj_resetData(m, d) {
      d.qpos.set(m.qpos0);
      d.qvel.fill(0);
      d.act.fill(0);
      d.ctrl.fill(0);
      d.time = 0.0;
    },
    mj_forward(_m, _d) {},
    mj_fwdPosition(_m, _d) {},
    mj_step(m, d) {
      stepCtrlLog.push(Array.from(d.ctrl));
      for (let i = 0; i < m.nu; i += 1) {
        d.act[i] = d.ctrl[i];
        d.actuator_force[i] = -10.0 * d.act[i];
      }
      d.time += m.opt.timestep;
    },
    mj_id2name(_m, _type, id) {
      return `item_${id}`;
    },
    mj_name2id(_m, _type, _name) {
      return 1;
    },
  };
}

function createWorkerHarness(xmlMap, opts = {}) {
  const rawSrc = fs.readFileSync(WORKER_PATH, 'utf8');
  const importLine = "import loadMujoco from './vendor/mujoco/mujoco.js';";
  assert.ok(rawSrc.includes(importLine), 'mujoco-worker.js must contain expected loadMujoco import');

  const patchedSrc =
    rawSrc
      .replace(importLine, 'const loadMujoco = globalThis.__stubLoadMujoco;')
      .replace(/import\.meta\.url/g, "'http://127.0.0.1:8700/mujoco-worker.js'") +
    '\n;globalThis.__workerExports = { parseAnthroPolicy, PolicyValidationError, parseSoftContactPolicy, evaluateSoftContactPolicy, buildSoftContactObs };\n';

  const messages = [];
  const pendingReplies = new Map();
  let snapshotWaiter = null;
  let reqSeq = 1;
  const fakeMujoco = createFakeMujoco();

  const selfObj = {
    location: { href: 'http://127.0.0.1:8700/index.html', origin: 'http://127.0.0.1:8700' },
    postMessage(msg) {
      messages.push(msg);
      if (msg && msg.type === 'snapshot' && snapshotWaiter) {
        const resolveSnap = snapshotWaiter;
        snapshotWaiter = null;
        resolveSnap(msg.snapshot);
      }
      pendingReplies.get(msg.reqId)?.(msg);
    },
    onmessage: null,
  };

  const context = vm.createContext({
    self: selfObj,
    globalThis: null,
    location: selfObj.location,
    URL,
    TextEncoder,
    TextDecoder,
    atob,
    btoa,
    crypto: opts.disableSubtleCrypto ? {} : crypto.webcrypto,
    performance,
    console,
    setTimeout,
    clearTimeout,
    Float32Array,
    Float64Array,
    Int32Array,
    Uint8Array,
    DataView,
    ArrayBuffer,
    Map,
    Set,
    Promise,
    Error,
    Math,
    Number,
    String,
    Boolean,
    Object,
    Array,
    JSON,
    RegExp,
    __stubLoadMujoco: async () => fakeMujoco,
    fetch: async (url) => {
      const key = new URL(String(url)).pathname;
      if (!Object.prototype.hasOwnProperty.call(xmlMap, key)) {
        return { ok: false, status: 404, arrayBuffer: async () => new ArrayBuffer(0) };
      }
      const buf = Buffer.from(xmlMap[key], 'utf8');
      const ab = buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength);
      return {
        ok: true,
        status: 200,
        arrayBuffer: async () => ab,
      };
    },
  });
  context.globalThis = context;

  vm.runInContext(patchedSrc, context, { filename: 'web/mujoco-worker.js' });
  assert.equal(typeof selfObj.onmessage, 'function', 'worker registered self.onmessage');

  async function send(msg) {
    const reqId = reqSeq++;
    let timer;
    try {
      // The async reply can arrive after an arbitrary number of event-loop turns.
      return await new Promise((resolve, reject) => {
        pendingReplies.set(reqId, resolve);
        timer = setTimeout(() => {
          reject(new Error(`Timed out waiting for worker response to ${msg.type} (reqId=${reqId})`));
        }, 10000);
        Promise.resolve(selfObj.onmessage({ data: { ...msg, reqId } })).catch(reject);
      });
    } finally {
      pendingReplies.delete(reqId);
      clearTimeout(timer);
    }
  }

  async function sendSnapshot(msg) {
    let timer;
    try {
      return await new Promise((resolve, reject) => {
        snapshotWaiter = resolve;
        timer = setTimeout(() => {
          snapshotWaiter = null;
          reject(new Error(`Timed out waiting for snapshot from ${msg.type}`));
        }, 10000);
        Promise.resolve(selfObj.onmessage({ data: { ...msg } })).catch(reject);
      });
    } finally {
      clearTimeout(timer);
    }
  }

  return {
    send,
    sendSnapshot,
    sendRaw: async (msg) => {
      await Promise.resolve(selfObj.onmessage({ data: msg }));
      await new Promise((r) => setTimeout(r, 15));
    },
    messages,
    fakeMujoco,
    exports: context.__workerExports,
  };
}

function clonePolicy(baseObj) {
  return JSON.parse(JSON.stringify(baseObj));
}

async function runTests() {
  let passed = 0;
  function ok(cond, label) {
    assert.ok(cond, label);
    passed += 1;
  }

  const smokeRaw = fs.readFileSync(SMOKE_POLICY_PATH, 'utf8');
  const smokeObj = JSON.parse(smokeRaw);
  const xmlA = '<mujoco model="anthro_a"><worldbody/></mujoco>';
  const xmlB = '<mujoco model="anthro_b"><worldbody/></mujoco>';
  const shaA = sha256Hex(xmlA);
  const shaB = sha256Hex(xmlB);

  const harness = createWorkerHarness({
    '/anthro/anthro01_physics.xml': xmlA,
    '/anthro/anthro01_physics_b.xml': xmlB,
  });

  // 1. Load initial Anthro XML A
  const loadA = await harness.send({
    type: 'loadAnthro',
    xmlUrl: './anthro/anthro01_physics.xml',
    expectedSha256: shaA,
  });
  ok(loadA.type === 'anthroLoaded' && loadA.ok === true, 'loadAnthro succeeds for XML A');
  ok(loadA.sha256 === shaA, 'loadAnthro reports exact shaA');
  ok(loadA.xmlShaChanged === false, 'initial loadAnthro sets xmlShaChanged=false');

  // 2. Register valid trained policy with activate=true
  const trainedA = clonePolicy(smokeObj);
  trainedA.quality = 'trained_rtx3080';
  trainedA.training_steps = 2000000;
  trainedA.physics_xml_sha256 = shaA;
  const trainedAJson = JSON.stringify(trainedA);

  const reg1 = await harness.send({
    type: 'registerUploadedPolicy',
    policyId: 'rtx3080_stand_v1',
    policyJson: trainedAJson,
    expectedPhysicsSha256: shaA,
    activate: true,
  });
  ok(reg1.type === 'policyRegistered' && reg1.ok === true, 'valid policy registration succeeds');
  ok(reg1.activated === true, 'activate=true echoes activated=true');
  ok(reg1.isUntrained === false, '2M-step policy has isUntrained=false');
  ok(reg1.simulationOnly === true, 'simulationOnly stays true');

  // 3. Register second policy with activate=false -> active policy must stay rtx3080_stand_v1!
  const bgPolicy = clonePolicy(trainedA);
  bgPolicy.quality = 'trained_bg';
  const regBg = await harness.send({
    type: 'registerUploadedPolicy',
    policyId: 'bg_policy_v2',
    policyJson: JSON.stringify(bgPolicy),
    expectedPhysicsSha256: shaA,
    activate: false,
  });
  ok(regBg.type === 'policyRegistered' && regBg.ok === true, 'activate=false registration succeeds');
  ok(regBg.activated === false, 'activate=false echoes activated=false');

  // Step without policyId -> must execute currently active policy rtx3080_stand_v1 (NOT bg_policy_v2!)
  const physActive = await harness.send({
    type: 'anthroPhysics',
    steps: 5,
    usePolicy: true,
    resetToStanding: true,
    epoch: 1,
  });
  ok(physActive.type === 'anthroPhysics' && physActive.ok === true, 'anthroPhysics runs active policy');
  ok(
    physActive.policyId === 'rtx3080_stand_v1',
    'activate=false preserved rtx3080_stand_v1 as active policy'
  );

  // 3b. Exercise handleResetAnthro while an active policy is loaded (regression for ReferenceError: usePolicy)
  const resetWithPolicy = await harness.send({
    type: 'resetAnthro',
    epoch: 1,
  });
  ok(
    resetWithPolicy.type === 'anthroReset' &&
      resetWithPolicy.ok === true &&
      resetWithPolicy.allFinite === true &&
      typeof resetWithPolicy.policyId === 'string' &&
      resetWithPolicy.policyId === 'rtx3080_stand_v1',
    'resetAnthro replies with anthroReset, zero ReferenceError, and active policyId'
  );

  // 4. Fail-closed on unknown requested policyId in anthroPhysics (must NOT silently run stale weights!)
  const physMissing = await harness.send({
    type: 'anthroPhysics',
    steps: 5,
    usePolicy: true,
    policyId: 'never_loaded_policy',
    epoch: 2,
  });
  ok(
    physMissing.type === 'anthroError' && physMissing.message.includes('never_loaded_policy'),
    'anthroPhysics fails closed when requested policyId is not loaded'
  );

  // 5. Prototype pollution policy IDs rejected
  for (const badId of ['__proto__', 'constructor', 'prototype', 'manual', 'smoke_untrained']) {
    const res = await harness.send({
      type: 'registerUploadedPolicy',
      policyId: badId,
      policyJson: trainedAJson,
      expectedPhysicsSha256: shaA,
    });
    ok(
      res.type === 'policyRegistered' && res.ok === false && res.reason === 'reserved_policy_id',
      `rejects reserved/prototype policyId '${badId}'`
    );
  }

  // 6. Forbidden own keys inside JSON (__proto__, constructor, prototype) rejected
  for (const badKey of ['__proto__', 'constructor', 'prototype']) {
    const rawWithKey = trainedAJson.replace('{', `{"${badKey}": {"evil": true}, `);
    const res = await harness.send({
      type: 'registerUploadedPolicy',
      policyId: `bad_key_${badKey.replace(/_/g, 'x')}`,
      policyJson: rawWithKey,
      expectedPhysicsSha256: shaA,
    });
    ok(
      res.type === 'policyRegistered' && res.ok === false && res.reason === 'invalid_policy_key',
      `rejects forbidden own key '${badKey}' inside policy JSON`
    );
  }

  // 7. Float32 overflow (1e300) rejected across obs_mean, obs_std, obs_var, obs_rms, obs_clip, raw weight
  const f32Cases = [
    ['obs_mean', (p) => { p.obs_mean[0] = 1e300; }, 'invalid_obs_mean'],
    ['obs_std', (p) => { p.obs_std[0] = 1e300; }, 'invalid_obs_std'],
    ['obs_var', (p) => { p.obs_var = new Array(1515).fill(1.0); p.obs_var[5] = 1e300; }, 'invalid_obs_var'],
    ['obs_rms.var', (p) => { p.obs_rms = { var: new Array(1515).fill(1.0) }; p.obs_rms.var[3] = 1e300; }, 'invalid_obs_rms'],
    ['obs_clip', (p) => { p.obs_clip = 1e300; }, 'invalid_obs_clip'],
    ['layers[0].weight', (p) => { p.layers[0].weight = [[1e300]]; }, 'invalid_layer_weights'],
  ];
  for (const [label, mutate, expectedReason] of f32Cases) {
    const bad = clonePolicy(trainedA);
    mutate(bad);
    const res = await harness.send({
      type: 'registerUploadedPolicy',
      policyId: 'bad_f32_overflow',
      policyJson: JSON.stringify(bad),
      expectedPhysicsSha256: shaA,
    });
    ok(
      res.type === 'policyRegistered' && res.ok === false && res.reason === expectedReason,
      `rejects Float32 overflow 1e300 in ${label} (${expectedReason})`
    );
  }

  // 8. Whitespace physics_xml_sha256, hash mismatch, layer dim overflow, excessive nested array depth
  const wsSha = clonePolicy(trainedA);
  wsSha.physics_xml_sha256 = '   ';
  const resWsSha = await harness.send({
    type: 'registerUploadedPolicy',
    policyId: 'bad_ws_sha',
    policyJson: JSON.stringify(wsSha),
    expectedPhysicsSha256: shaA,
  });
  ok(
    resWsSha.ok === false && resWsSha.reason === 'invalid_physics_sha256',
    'rejects whitespace-only physics_xml_sha256'
  );

  const wrongSha = clonePolicy(trainedA);
  wrongSha.physics_xml_sha256 = shaB;
  const resWrongSha = await harness.send({
    type: 'registerUploadedPolicy',
    policyId: 'bad_wrong_sha',
    policyJson: JSON.stringify(wrongSha),
    expectedPhysicsSha256: shaA,
  });
  ok(
    resWrongSha.ok === false && resWrongSha.reason === 'physics_hash_mismatch',
    'rejects mismatched physics_xml_sha256'
  );

  const hugeDim = clonePolicy(trainedA);
  hugeDim.layers[0].out_dim = 999999999;
  const resHugeDim = await harness.send({
    type: 'registerUploadedPolicy',
    policyId: 'bad_huge_dim',
    policyJson: JSON.stringify(hugeDim),
    expectedPhysicsSha256: shaA,
  });
  ok(
    resHugeDim.ok === false && resHugeDim.reason === 'layer_dim_mismatch',
    'rejects out_dim > 16384 before byte multiplication'
  );

  const deepArr = clonePolicy(trainedA);
  deepArr.layers[0].weight = [[[[[[1.0]]]]]];
  const resDeepArr = await harness.send({
    type: 'registerUploadedPolicy',
    policyId: 'bad_deep_arr',
    policyJson: JSON.stringify(deepArr),
    expectedPhysicsSha256: shaA,
  });
  ok(
    resDeepArr.ok === false && resDeepArr.reason === 'invalid_layer_weights',
    'rejects raw weight nested deeper than depth 4'
  );

  // 9. handleLoadPolicy non-destructive rejection -> emits policyRejected (NOT anthroError) & preserves active policy!
  const badLoadPol = await harness.send({
    type: 'loadPolicy',
    policyId: 'broken_policy',
    policyJson: '{malformed json',
    expectedPhysicsSha256: shaA,
  });
  ok(
    badLoadPol.type === 'policyRejected' && badLoadPol.ok === false && badLoadPol.reason === 'invalid_json',
    'handleLoadPolicy emits non-destructive policyRejected on invalid JSON'
  );
  const physStillActive = await harness.send({
    type: 'anthroPhysics',
    steps: 5,
    usePolicy: true,
    epoch: 3,
  });
  ok(
    physStillActive.type === 'anthroPhysics' &&
      physStillActive.ok === true &&
      physStillActive.policyId === 'rtx3080_stand_v1',
    'active policy preserved and executable after handleLoadPolicy rejection'
  );

  // 10. MAX_UPLOADED_POLICIES = 16 cap (2 already registered: rtx3080_stand_v1, bg_policy_v2)
  // Also include 1 hash-less policy to test selective purge on XML SHA change later.
  const noShaPolicy = clonePolicy(trainedA);
  delete noShaPolicy.physics_xml_sha256;
  const regNoSha = await harness.send({
    type: 'registerUploadedPolicy',
    policyId: 'universal_policy_nosha',
    policyJson: JSON.stringify(noShaPolicy),
    expectedPhysicsSha256: shaA,
    activate: false,
  });
  ok(regNoSha.ok === true, 'hash-less policy registers cleanly');

  for (let i = 4; i <= 16; i += 1) {
    const r = await harness.send({
      type: 'registerUploadedPolicy',
      policyId: `cap_slot_${String(i).padStart(2, '0')}`,
      policyJson: trainedAJson,
      expectedPhysicsSha256: shaA,
      activate: false,
    });
    ok(r.ok === true, `cap slot ${i}/16 registers cleanly`);
  }
  const overCap = await harness.send({
    type: 'registerUploadedPolicy',
    policyId: 'cap_slot_17_overflow',
    policyJson: trainedAJson,
    expectedPhysicsSha256: shaA,
    activate: false,
  });
  ok(
    overCap.type === 'policyRegistered' &&
      overCap.ok === false &&
      overCap.reason === 'too_many_uploaded_policies',
    '17th uploaded policy fails closed with too_many_uploaded_policies'
  );

  // 11. handleLoadAnthro XML SHA change invalidates active policy and purges mismatched uploaded policies
  const loadB = await harness.send({
    type: 'loadAnthro',
    xmlUrl: './anthro/anthro01_physics_b.xml',
    expectedSha256: shaB,
  });
  ok(loadB.type === 'anthroLoaded' && loadB.ok === true, 'loadAnthro succeeds for XML B');
  ok(loadB.xmlShaChanged === true, 'loadAnthro reports xmlShaChanged=true when SHA changes');

  // Old shaA policy must be purged and fail closed
  const physOldPurged = await harness.send({
    type: 'anthroPhysics',
    steps: 5,
    usePolicy: true,
    policyId: 'rtx3080_stand_v1',
    epoch: 4,
  });
  ok(
    physOldPurged.type === 'anthroError',
    'purged shaA policy fails closed after XML B hot-reload'
  );

  // Active policy without policyId must also fail closed (anthroPolicy was invalidated!)
  const physNoActive = await harness.send({
    type: 'anthroPhysics',
    steps: 5,
    usePolicy: true,
    epoch: 5,
  });
  ok(
    physNoActive.type === 'anthroError',
    'invalidated active policy fails closed after XML B hot-reload'
  );

  // Exercise handleResetAnthro when no active policy is loaded -> returns anthroReset with policyId === ''
  const resetNoPolicy = await harness.send({
    type: 'resetAnthro',
    epoch: 5,
  });
  ok(
    resetNoPolicy.type === 'anthroReset' &&
      resetNoPolicy.ok === true &&
      resetNoPolicy.allFinite === true &&
      resetNoPolicy.policyId === '',
    'resetAnthro replies cleanly with anthroReset and empty policyId when no policy is active'
  );

  // Hash-less policy survives XML SHA change and can be selected cleanly
  const physUniversal = await harness.send({
    type: 'anthroPhysics',
    steps: 5,
    usePolicy: true,
    policyId: 'universal_policy_nosha',
    epoch: 6,
  });
  ok(
    physUniversal.type === 'anthroPhysics' &&
      physUniversal.ok === true &&
      physUniversal.policyId === 'universal_policy_nosha',
    'hash-less uploaded policy remains selectable after XML hot-reload'
  );

  // 12. Milestone 20 Soft-Contact Neural Policy parity (< 1e-5) & fail-closed checks
  const { parseSoftContactPolicy, evaluateSoftContactPolicy } = harness.exports;
  ok(typeof parseSoftContactPolicy === 'function', 'worker exports parseSoftContactPolicy');
  ok(typeof evaluateSoftContactPolicy === 'function', 'worker exports evaluateSoftContactPolicy');

  const benchesDoc = JSON.parse(fs.readFileSync(SOFT_CONTACT_BENCHES_PATH, 'utf8'));
  const benchesById = Object.fromEntries(benchesDoc.benches.map((b) => [b.id, b]));
  const scPoliciesDoc = JSON.parse(fs.readFileSync(SOFT_CONTACT_POLICIES_PATH, 'utf8'));
  ok(
    scPoliciesDoc.schema === 'living-settlement-sim/soft-contact-policy/1',
    'soft-contact-policies.json uses expected schema'
  );

  const makeCanonicalBenchBundle = (bid, entryOverride = null) => ({
    schema: scPoliciesDoc.schema,
    mujoco_version: scPoliciesDoc.mujoco_version,
    obs_dim: scPoliciesDoc.obs_dim,
    policy_frame_skip: scPoliciesDoc.policy_frame_skip,
    simulation_only: true,
    physical_operation_authorized: false,
    clinical_or_pediatric_authorized: false,
    manufacturing_release: false,
    policies: {
      [bid]: clonePolicy(entryOverride || scPoliciesDoc.policies[bid]),
    },
  });

  for (const [bid, spec] of Object.entries(benchesById)) {
    const entry = scPoliciesDoc.policies[bid];
    const singlePayload = makeCanonicalBenchBundle(bid);
    const parsed = parseSoftContactPolicy(
      JSON.stringify(singlePayload),
      bid,
      spec.xml_sha256,
      spec.actuator_names.length
    );
    ok(parsed.benchId === bid && parsed.actionDim === spec.actuator_names.length, `${bid}: parsed cleanly`);
    for (const fx of entry.parity_fixtures) {
      const got = evaluateSoftContactPolicy(parsed, fx.obs);
      let maxDiff = 0.0;
      for (let i = 0; i < fx.expected_action.length; i += 1) {
        maxDiff = Math.max(maxDiff, Math.abs(got[i] - fx.expected_action[i]));
      }
      ok(
        maxDiff < 1e-5,
        `${bid}:${fx.label} pure-JS MLP parity max_abs_diff=${maxDiff.toExponential(2)} < 1e-5`
      );
    }
  }

  // Fail-closed soft-contact policy mutations (Review Focus #1)
  const bioSpec = benchesById.bioprint_gripper_bench;
  const bioBasePayload = makeCanonicalBenchBundle('bioprint_gripper_bench');
  const scFailCases = [
    ['wrong schema', (p) => { p.schema = 'wrong/1'; }],
    ['wrong xml_sha256', (p) => { p.policies.bioprint_gripper_bench.xml_sha256 = '0'.repeat(64); }],
    ['wrong bench_id', (p) => { p.policies.bioprint_gripper_bench.bench_id = 'drone_fixture_assembly_bench'; }],
    ['wrong action_dim', (p) => { p.policies.bioprint_gripper_bench.action_dim = 3; }],
    ['wrong obs_dim', (p) => { p.policies.bioprint_gripper_bench.obs_dim = 12; }],
    ['simulation_only=false', (p) => { p.simulation_only = false; }],
    ['physical_operation_authorized=true', (p) => { p.physical_operation_authorized = true; }],
    ['clinical_or_pediatric_authorized=true', (p) => { p.clinical_or_pediatric_authorized = true; }],
    ['manufacturing_release=true', (p) => { p.manufacturing_release = true; }],
    ['entry physical_operation_authorized=true', (p) => { p.policies.bioprint_gripper_bench.physical_operation_authorized = true; }],
    ['obs_std exceeds 1e30 bound', (p) => { p.policies.bioprint_gripper_bench.obs_std = Array(14).fill(1e35); }],
    ['legacy flat non-policies payload', (p) => {
      const entry = p.policies.bioprint_gripper_bench;
      delete p.policies;
      Object.assign(p, entry);
    }],
    ['action_low >= action_high', (p) => { p.policies.bioprint_gripper_bench.action_low = [30.0, 0.0]; }],
    ['non-finite bias', (p) => {
      const e = p.policies.bioprint_gripper_bench;
      const nanBuf = Buffer.alloc(4 * e.layers[0].out_dim);
      nanBuf.writeFloatLE(NaN, 0);
      e.layers[0].bias_f32_b64 = nanBuf.toString('base64');
    }],
  ];
  for (const [label, mutate] of scFailCases) {
    const mutated = clonePolicy(bioBasePayload);
    mutate(mutated);
    let threw = false;
    try {
      parseSoftContactPolicy(
        JSON.stringify(mutated),
        'bioprint_gripper_bench',
        bioSpec.xml_sha256,
        bioSpec.actuator_names.length
      );
    } catch (err) {
      threw = err && err.name === 'PolicyValidationError';
    }
    ok(threw, `parseSoftContactPolicy fails closed on ${label}`);
  }
  const protoJson = JSON.stringify(bioBasePayload).replace('{', '{"__proto__": {"bad": 1}, ');
  let protoThrew = false;
  try {
    parseSoftContactPolicy(protoJson, 'bioprint_gripper_bench', bioSpec.xml_sha256, 2);
  } catch (err) {
    protoThrew = err && err.name === 'PolicyValidationError';
  }
  ok(protoThrew, 'parseSoftContactPolicy fails closed on forbidden __proto__ key');

  // End-to-end loadBench -> stepBench(neural_policy) -> bench swap (nu=2 -> nu=3) -> tampered fallback
  const sendBenchAndWaitSnapshot = (msg) => harness.sendSnapshot(msg);

  const snapBioLoad = await sendBenchAndWaitSnapshot({
    type: 'loadBench',
    benchId: 'bioprint_gripper_bench',
    xmlText: bioSpec.mjcf_xml,
    specJson: JSON.stringify(bioSpec),
    policyJson: JSON.stringify(bioBasePayload),
  });
  ok(
    snapBioLoad.policy_loaded === true &&
      snapBioLoad.policy_id === 'bioprint_gripper_bench_mlp_v1' &&
      snapBioLoad.control_mode === 'manual_baseline',
    'loadBench validates and loads soft-contact policy defaulting to manual_baseline'
  );

  const snapBioNeural = await sendBenchAndWaitSnapshot({
    type: 'stepBench',
    benchId: 'bioprint_gripper_bench',
    targetForceN: 4.0,
    positionMm: 0.0,
    speed: 0.5,
    compliance: 1.0,
    substeps: 10,
    controlMode: 'neural_policy',
  });
  ok(
    snapBioNeural.control_mode === 'neural_policy' &&
      snapBioNeural.policy_loaded === true &&
      snapBioNeural.all_finite === true,
    'stepBench runs neural_policy cleanly on bioprint_gripper_bench (nu=2)'
  );

  // Swap to drone_fixture_assembly_bench (nu=3) under neural_policy -> clean rebind
  const droneSpec = benchesById.drone_fixture_assembly_bench;
  const dronePayload = makeCanonicalBenchBundle('drone_fixture_assembly_bench');
  const snapDroneLoad = await sendBenchAndWaitSnapshot({
    type: 'loadBench',
    benchId: 'drone_fixture_assembly_bench',
    xmlText: droneSpec.mjcf_xml,
    specJson: JSON.stringify(droneSpec),
    policyJson: JSON.stringify(dronePayload),
  });
  ok(
    snapDroneLoad.policy_loaded === true &&
      snapDroneLoad.policy_id === 'drone_fixture_assembly_bench_mlp_v1',
    'bench swap to drone_fixture_assembly_bench (nu=3) rebinds policy cleanly'
  );
  const snapDroneNeural = await sendBenchAndWaitSnapshot({
    type: 'stepBench',
    benchId: 'drone_fixture_assembly_bench',
    targetForceN: 10.0,
    positionMm: 0.0,
    speed: 0.5,
    compliance: 1.0,
    substeps: 10,
    controlMode: 'neural_policy',
  });
  ok(
    snapDroneNeural.control_mode === 'neural_policy' &&
      snapDroneNeural.policy_loaded === true &&
      snapDroneNeural.all_finite === true,
    'stepBench runs neural_policy cleanly on drone_fixture_assembly_bench (nu=3)'
  );

  // Tampered policy JSON on loadBench fails closed with explicit policy_error without crashing loadBench
  const tamperedPayload = clonePolicy(bioBasePayload);
  tamperedPayload.policies.bioprint_gripper_bench.xml_sha256 = 'f'.repeat(64);
  const snapTamperedLoad = await sendBenchAndWaitSnapshot({
    type: 'loadBench',
    benchId: 'bioprint_gripper_bench',
    xmlText: bioSpec.mjcf_xml,
    specJson: JSON.stringify(bioSpec),
    policyJson: JSON.stringify(tamperedPayload),
  });
  ok(
    snapTamperedLoad.policy_loaded === false &&
      snapTamperedLoad.policy_id === '' &&
      snapTamperedLoad.policy_error === 'xml_sha256_mismatch' &&
      snapTamperedLoad.control_mode === 'manual_baseline',
    'tampered policyJson on loadBench fails closed with policy_error=xml_sha256_mismatch without crashing'
  );
  // Oversized sentinel also records policy_too_large cleanly
  const snapOversizedLoad = await sendBenchAndWaitSnapshot({
    type: 'loadBench',
    benchId: 'bioprint_gripper_bench',
    xmlText: bioSpec.mjcf_xml,
    specJson: JSON.stringify(bioSpec),
    policyJson: '',
    policyOversized: true,
  });
  ok(
    snapOversizedLoad.policy_loaded === false && snapOversizedLoad.policy_error === 'policy_too_large',
    'oversized policyJson records policy_error=policy_too_large cleanly'
  );
  const snapFallbackStep = await sendBenchAndWaitSnapshot({
    type: 'stepBench',
    benchId: 'bioprint_gripper_bench',
    targetForceN: 4.0,
    positionMm: 0.0,
    speed: 0.5,
    compliance: 1.0,
    substeps: 5,
    controlMode: 'neural_policy',
  });
  ok(
    snapFallbackStep.control_mode === 'manual_baseline' && snapFallbackStep.policy_loaded === false,
    'requesting neural_policy without valid loaded policy degrades safely to manual_baseline'
  );

  // ============================================================================
  // Review-Team Hardening Tests (Security, Correctness, API, Architecture)
  // ============================================================================
  const { buildSoftContactObs } = harness.exports;
  ok(typeof buildSoftContactObs === 'function', 'buildSoftContactObs helper exported');
  const obsBuilt = buildSoftContactObs(
    { qpos: [0.01, Number.NaN, -0.02], qvel: [0.05, Infinity, 0.0] },
    4.5,
    1.2,
    4.0,
    30.0,
    0.8,
    1.2
  );
  ok(
    obsBuilt.length === 14 &&
      Math.abs(obsBuilt[0] - 0.01) < 1e-6 &&
      obsBuilt[1] === 0 &&
      obsBuilt[3] === 0 &&
      obsBuilt[5] === 0 &&
      Math.abs(obsBuilt[8] - 4.5) < 1e-6 &&
      Math.abs(obsBuilt[13] - 1.2) < 1e-6,
    'buildSoftContactObs packs 14-dim vector and sanitizes non-finite entries'
  );

  // Fail-closed on empty/invalid expectedXmlSha256 or expectedNu <= 0
  const mutateBioEntry = (fn) => {
    const p = clonePolicy(bioBasePayload);
    fn(p.policies.bioprint_gripper_bench, p);
    return JSON.stringify(p);
  };
  for (const [label, args] of [
    ['empty expectedXmlSha256', [JSON.stringify(bioBasePayload), 'bioprint_gripper_bench', '', 2]],
    ['zero expectedNu', [JSON.stringify(bioBasePayload), 'bioprint_gripper_bench', bioSpec.xml_sha256, 0]],
    ['oversized JSON (> 128 KiB)', [' '.repeat(131073), 'bioprint_gripper_bench', bioSpec.xml_sha256, 2]],
    ['non-ASCII disclaimer', [mutateBioEntry((_e, r) => { r.extra = 'bad\u2014dash'; }), 'bioprint_gripper_bench', bioSpec.xml_sha256, 2]],
    ['obs_std <= 0', [mutateBioEntry((e) => { e.obs_std = new Array(14).fill(0); }), 'bioprint_gripper_bench', bioSpec.xml_sha256, 2]],
    ['extreme obs_mean (1e35)', [mutateBioEntry((e) => { e.obs_mean = new Array(14).fill(1e35); }), 'bioprint_gripper_bench', bioSpec.xml_sha256, 2]],
    ['extreme action_high (1e38)', [mutateBioEntry((e) => { e.action_high = [1e38, 1e38]; }), 'bioprint_gripper_bench', bioSpec.xml_sha256, 2]],
    ['extreme obs_clip (1e38)', [mutateBioEntry((e) => { e.obs_clip = 1e38; }), 'bioprint_gripper_bench', bioSpec.xml_sha256, 2]],
  ]) {
    let failed = false;
    try {
      parseSoftContactPolicy(...args);
    } catch (err) {
      failed = err && err.name === 'PolicyValidationError';
    }
    ok(failed, `parseSoftContactPolicy fails closed on ${label}`);
  }

  // Inherited prototype safety flags must be rejected via hasOwn()
  const inheritedProto = {
    simulation_only: true,
    physical_operation_authorized: false,
    clinical_or_pediatric_authorized: false,
    manufacturing_release: false,
  };
  const protoObj = Object.assign(Object.create(inheritedProto), clonePolicy(bioBasePayload));
  delete protoObj.simulation_only;
  let inheritedRejected = false;
  try {
    parseSoftContactPolicy(protoObj, 'bioprint_gripper_bench', bioSpec.xml_sha256, 2);
  } catch (err) {
    inheritedRejected = err && err.name === 'PolicyValidationError';
  }
  ok(inheritedRejected, 'parseSoftContactPolicy rejects inherited prototype safety flags');

  // Exponential shared-reference DAG object must fail fast without hanging worker
  let dagNode = { leaf: 1 };
  for (let d = 0; d < 40; d += 1) {
    dagNode = { a: dagNode, b: dagNode };
  }
  let dagRejected = false;
  try {
    parseSoftContactPolicy(dagNode, 'bioprint_gripper_bench', bioSpec.xml_sha256, 2);
  } catch (err) {
    dagRejected = err && err.name === 'PolicyValidationError';
  }
  ok(dagRejected, 'parseSoftContactPolicy fails fast on shared-reference DAG object');

  // Canonical full bundle accepted directly by parseSoftContactPolicy
  const canonicalParsed = parseSoftContactPolicy(
    JSON.stringify(scPoliciesDoc),
    'bioprint_gripper_bench',
    bioSpec.xml_sha256,
    2
  );
  ok(
    canonicalParsed && canonicalParsed.policyId === 'bioprint_gripper_bench_mlp_v1',
    'parseSoftContactPolicy accepts canonical soft-contact-policies.json bundle envelope'
  );

  // Non-secure HTTP context (crypto.subtle absent): manual_baseline loadBench must NOT crash worker
  const noCryptoHarness = createWorkerHarness({}, { disableSubtleCrypto: true });
  const snapNoCryptoManual = await noCryptoHarness.sendSnapshot({
    type: 'loadBench',
    benchId: 'bioprint_gripper_bench',
    xmlText: bioSpec.mjcf_xml,
    specJson: JSON.stringify(bioSpec),
    policyJson: '',
  });
  ok(
    snapNoCryptoManual.control_mode === 'manual_baseline' &&
      snapNoCryptoManual.policy_loaded === false &&
      !noCryptoHarness.messages.some((m) => m && m.type === 'error'),
    'loadBench without crypto.subtle succeeds cleanly in manual_baseline without worker error'
  );
  const snapNoCryptoPolicy = await noCryptoHarness.sendSnapshot({
    type: 'loadBench',
    benchId: 'bioprint_gripper_bench',
    xmlText: bioSpec.mjcf_xml,
    specJson: JSON.stringify(bioSpec),
    policyJson: JSON.stringify(bioBasePayload),
    controlMode: 'neural_policy',
  });
  ok(
    snapNoCryptoPolicy.control_mode === 'manual_baseline' &&
      snapNoCryptoPolicy.policy_loaded === false &&
      snapNoCryptoPolicy.policy_error.length > 0 &&
      !noCryptoHarness.messages.some((m) => m && m.type === 'error'),
    'loadBench with policyJson and missing crypto.subtle fails closed with policy_error without worker error'
  );

  // Control mode single source of truth + non-tautological policyFrameSkip chunk hold + setCommand + diaper + resetBench
  harness.fakeMujoco.stepCtrlLog.length = 0;
  const snapBioNeuralLoad = await sendBenchAndWaitSnapshot({
    type: 'loadBench',
    benchId: 'bioprint_gripper_bench',
    xmlText: bioSpec.mjcf_xml,
    specJson: JSON.stringify(bioSpec),
    policyJson: JSON.stringify(bioBasePayload),
    controlMode: 'neural_policy',
  });
  ok(
    snapBioNeuralLoad.control_mode === 'neural_policy' && snapBioNeuralLoad.policy_loaded === true,
    'loadBench honors initial controlMode=neural_policy'
  );
  // Step chunk 1 (steps 0,1,2) at 4.0 N, then chunk 2 (steps 3,4,5) at 10.0 N (omitting controlMode):
  // Non-tautological proof: steps 3 & 4 MUST hold the 4.0 N action across the chunk boundary,
  // and step 5 (stepCount % 5 === 0) MUST switch to the distinct 10.0 N neural action!
  const snapChunk1 = await sendBenchAndWaitSnapshot({
    type: 'stepBench',
    benchId: 'bioprint_gripper_bench',
    targetForceN: 4.0,
    positionMm: 0.0,
    speed: 0.5,
    compliance: 1.0,
    substeps: 3,
  });
  const snapChunk2 = await sendBenchAndWaitSnapshot({
    type: 'stepBench',
    benchId: 'bioprint_gripper_bench',
    targetForceN: 10.0,
    positionMm: 0.0,
    speed: 0.5,
    compliance: 1.0,
    substeps: 3,
  });
  ok(
    snapChunk1.control_mode === 'neural_policy' && snapChunk2.control_mode === 'neural_policy',
    'stepBench omitting controlMode preserves loadBench neural_policy'
  );
  const expectedCtrl4N = evaluateSoftContactPolicy(
    canonicalParsed,
    buildSoftContactObs({ qpos: [0, 0, 0], qvel: [0, 0, 0] }, 0, 0, 4.0, 0.0, 1.0, 0.5)
  );
  const expectedCtrl10N = evaluateSoftContactPolicy(
    canonicalParsed,
    buildSoftContactObs({ qpos: [0, 0, 0], qvel: [0, 0, 0] }, 0, 0, 10.0, 0.0, 1.0, 0.5)
  );
  ok(
    Math.abs(expectedCtrl10N[0] - expectedCtrl4N[0]) > 0.1 &&
      harness.fakeMujoco.stepCtrlLog.length === 6 &&
      Math.abs(harness.fakeMujoco.stepCtrlLog[0][0] - expectedCtrl4N[0]) < 1e-5 &&
      Math.abs(harness.fakeMujoco.stepCtrlLog[3][0] - expectedCtrl4N[0]) < 1e-5 &&
      Math.abs(harness.fakeMujoco.stepCtrlLog[4][0] - expectedCtrl4N[0]) < 1e-5 &&
      Math.abs(harness.fakeMujoco.stepCtrlLog[5][0] - expectedCtrl10N[0]) < 1e-5,
    'stepBench holds 4.0 N action across chunk boundary (steps 3-4) and re-evaluates 10.0 N action at step 5'
  );

  // setCommand ignores mismatched benchId and updates active bench controlMode cleanly
  await harness.sendRaw({
    type: 'setCommand',
    benchId: 'drone_fixture_assembly_bench',
    targetForceN: 10.0,
    positionMm: 0.0,
    speed: 0.5,
    compliance: 1.0,
    controlMode: 'manual_baseline',
  });
  const snapAfterWrongBenchCmd = await sendBenchAndWaitSnapshot({
    type: 'stepBench',
    benchId: 'bioprint_gripper_bench',
    substeps: 1,
  });
  ok(
    snapAfterWrongBenchCmd.control_mode === 'neural_policy',
    'setCommand targeting another benchId does not mutate active bench controlMode'
  );
  await harness.sendRaw({
    type: 'setCommand',
    benchId: 'bioprint_gripper_bench',
    targetForceN: 4.0,
    positionMm: 0.0,
    speed: 0.5,
    compliance: 1.0,
    controlMode: 'manual_baseline',
  });
  const snapAfterActiveCmd = await sendBenchAndWaitSnapshot({
    type: 'stepBench',
    benchId: 'bioprint_gripper_bench',
    substeps: 1,
  });
  ok(
    snapAfterActiveCmd.control_mode === 'manual_baseline',
    'setCommand for active bench updates controlMode cleanly'
  );

  // Swap to diaper_soft_actuator_bench with manual_baseline -> step omitting controlMode MUST stay manual_baseline
  const diaperSpec = benchesById.diaper_soft_actuator_bench;
  const snapDiaperManual = await sendBenchAndWaitSnapshot({
    type: 'loadBench',
    benchId: 'diaper_soft_actuator_bench',
    xmlText: diaperSpec.mjcf_xml,
    specJson: JSON.stringify(diaperSpec),
    policyJson: JSON.stringify(scPoliciesDoc),
    controlMode: 'manual_baseline',
  });
  const snapDiaperStepOmit = await sendBenchAndWaitSnapshot({
    type: 'stepBench',
    benchId: 'diaper_soft_actuator_bench',
    targetForceN: 12.0,
    positionMm: 90.0,
    speed: 0.5,
    compliance: 1.0,
    substeps: 5,
  });
  ok(
    snapDiaperManual.control_mode === 'manual_baseline' &&
      snapDiaperStepOmit.control_mode === 'manual_baseline',
    'bench swap to manual_baseline does not resurrect stale neural_policy when stepBench omits controlMode'
  );

  // Diaper under neural_policy + resetBench preserves control_mode
  const snapDiaperNeural = await sendBenchAndWaitSnapshot({
    type: 'stepBench',
    benchId: 'diaper_soft_actuator_bench',
    targetForceN: 12.0,
    positionMm: 90.0,
    speed: 0.5,
    compliance: 1.0,
    substeps: 5,
    controlMode: 'neural_policy',
  });
  const snapDiaperReset = await sendBenchAndWaitSnapshot({
    type: 'resetBench',
    benchId: 'diaper_soft_actuator_bench',
  });
  ok(
    snapDiaperNeural.control_mode === 'neural_policy' &&
      snapDiaperReset.control_mode === 'neural_policy' &&
      snapDiaperReset.step_count === 0,
    'diaper_soft_actuator_bench neural_policy + resetBench preserves control_mode cleanly'
  );

  // Behavioral VM check on web/index.html __LIVING_SETTLEMENT_MUJOCO__ bridge methods
  const indexHtml = fs.readFileSync(path.join(REPO_ROOT, 'web', 'index.html'), 'utf8');
  const startTok = 'const mujocoBridge = {';
  const endTok = 'window.__LIVING_SETTLEMENT_MUJOCO__ = mujocoBridge;';
  const sIdx = indexHtml.indexOf(startTok);
  const eIdx = indexHtml.indexOf(endTok, sIdx);
  ok(sIdx > 0 && eIdx > sIdx, 'located __LIVING_SETTLEMENT_MUJOCO__ bridge block in web/index.html');
  const postedMsgs = [];
  const bridgeWarnings = [];
  const bridgeCtx = vm.createContext({
    window: {},
    Worker: function DummyWorker() {},
    WebAssembly: {},
    console: { warn: (m) => bridgeWarnings.push(String(m)), error: () => {} },
    mujocoWorker: { postMessage: (m) => postedMsgs.push(m), terminate: () => {} },
    mujocoWorkerFailed: false,
    pendingMujocoCommand: null,
    ensureSharedMujocoWorker: () => true,
    anthroBridge: {},
    safeMujocoCallback: () => {},
    rejectAllAnthroPending: () => {},
    JSON,
    Number,
    String,
    Boolean,
    Array,
    Object,
    Error,
  });
  const bridgeSnippet = indexHtml.slice(sIdx, eIdx + endTok.length);
  vm.runInContext(bridgeSnippet, bridgeCtx);
  const mjBridge = bridgeCtx.window.__LIVING_SETTLEMENT_MUJOCO__;
  mjBridge.loadBench('bioprint_gripper_bench', '<mujoco/>', '{}', 'x'.repeat(131073), 'neural_policy');
  mjBridge.setCommand('bioprint_gripper_bench', 4.0, 0.0, 0.5, 1.0);
  mjBridge.stepBench('bioprint_gripper_bench', 4.0, 0.0, 0.5, 1.0, 25);
  ok(
    postedMsgs.length === 3 &&
      postedMsgs[0].type === 'loadBench' &&
      postedMsgs[0].policyJson === '' &&
      postedMsgs[0].policyOversized === true &&
      bridgeWarnings.some((w) => w.includes('exceeds 131072 B budget')) &&
      postedMsgs[1].type === 'setCommand' &&
      postedMsgs[1].controlMode === undefined &&
      postedMsgs[2].type === 'stepBench' &&
      postedMsgs[2].controlMode === undefined,
    'web/index.html bridge preserves omitted controlMode as undefined on both setCommand & stepBench and flags oversized policyJson'
  );

  console.log(`PASS tools/test_policy_worker_parity.cjs (${passed} assertions)`);
}

runTests().catch((err) => {
  console.error('FAIL tools/test_policy_worker_parity.cjs:', err);
  process.exit(1);
});
