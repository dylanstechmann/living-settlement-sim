/**
 * Dedicated ES-Module Web Worker for Living Settlement Sim soft-contact benches.
 *
 * Runs the self-hosted, SHA-256-pinned Apache-2.0 @mujoco/mujoco@4.1.0 WASM engine
 * completely client-side with zero external network requests. Loaded strictly on demand
 * by web/index.html when the player opens or steps a Soft-Contact Focus Bench.
 */

import loadMujoco from './vendor/mujoco/mujoco.js';

const MIN_SUBSTEPS = 1;
const MAX_SUBSTEPS = 2000;
const MIN_COMPLIANCE = 0.2;
const MAX_COMPLIANCE = 2.5;
const MIN_SPEED = 0.1;
const MAX_SPEED = 3.0;
const DEFAULT_SPEED = 0.5;
const SLIP_FRICTION_RATIO = 0.72;
const SLIP_TANGENTIAL_VEL_M_S = 0.015;
const SOFT_CONTACT_POLICY_SCHEMA = 'living-settlement-sim/soft-contact-policy/1';
const SOFT_CONTACT_OBS_DIM = 14;
const SOFT_CONTACT_DEFAULT_FRAME_SKIP = 5;
const SOFT_CONTACT_OBS_STD_FLOOR = 1e-6;
const MAX_SOFT_CONTACT_POLICY_BYTES = 131072;
const MAX_SOFT_CONTACT_JSON_DEPTH = 64;
const MAX_SOFT_CONTACT_LAYERS = 16;
const MAX_SOFT_CONTACT_LAYER_DIM = 256;
const MAX_SOFT_CONTACT_TREE_NODES = 10000;
const MAX_SOFT_CONTACT_SCALAR_BOUND = 1e6;
const MAX_SOFT_CONTACT_OBS_STAT_BOUND = 1e30;
const SOFT_CONTACT_FALSE_SAFETY_FLAGS = [
  'physical_operation_authorized',
  'clinical_or_pediatric_authorized',
  'manufacturing_release',
];

let mujoco = null;
let mujocoInitPromise = null;
let mujocoVersion = '4.1.0';
let contactForceBuf = null;

let activeBenchId = '';
let activeSpec = null;
let model = null;
let data = null;
let baseGeomSolref = null;
let baseDofDamping = null;
let workpieceBodyId = -1;
let primaryContactBodyId = -1;
let complianceQposAdr = -1;
let workpieceDofSet = new Set();
let benchPolicy = null;
let benchPolicyError = '';
let benchControlMode = 'manual_baseline';
let neuralCtrlHeld = false;

let peakForceN = 0.0;
let lastContactForceN = 0.0;
let lastCompressionMm = 0.0;
let lastActiveContacts = 0;
let lastSlipDetected = false;
let stepCount = 0;
let allFinite = true;

let lastCommand = {
  targetForceN: 0.0,
  positionMm: 0.0,
  speed: DEFAULT_SPEED,
  compliance: 1.0,
};

// Dedicated Milestone 7 Anthro-01 state (strictly isolated from soft-contact bench model/data).
const ANTHRO_OBS_DIM = 1515;
const ANTHRO_ACTION_DIM = 416;
const ANTHRO_OBS_BOUND = 1e6;
const ANTHRO_OBS_STD_FLOOR = 1e-6;
const ANTHRO_CONTACT_THRESHOLD_N = 1.0;
const ANTHRO_POLICY_FRAME_SKIP = 5;
const MAX_POLICY_JSON_BYTES = 16 * 1024 * 1024;
const MAX_UPLOADED_POLICIES = 16;
const MAX_LAYER_DIM = 16384;
const MAX_NESTED_ARRAY_DEPTH = 4;
const ANTHRO_POLICY_SCHEMA = 'humanoid-robotics/anthro-policy/1';
const ANTHRO_MIN_TRAINED_STEPS = 100000;
const RESERVED_POLICY_IDS = new Set([
  'manual',
  'smoke_untrained',
  '__proto__',
  'constructor',
  'prototype',
]);
const FORBIDDEN_POLICY_OBJ_KEYS = new Set(['__proto__', 'constructor', 'prototype']);
const POLICY_ID_RE = /^[A-Za-z0-9_.-]{1,64}$/;
const SHA256_HEX_RE = /^[0-9a-f]{64}$/;
const BASE64_STRICT_RE = /^[A-Za-z0-9+/]+={0,2}$/;
const ANTHRO_KEY_JOINTS = {
  elbow_r: 'elbow_flexion_r',
  shoulder_r: 'shoulder_elv_r',
  knee_r: 'knee_angle_r',
  ankle_r: 'ankle_angle_r',
  index_mcp_r: 'mcp2_flexion_r',
};

let anthroModel = null;
let anthroData = null;
let anthroXmlSha256 = '';
let anthroStandingQpos = null;
let anthroTendonNames = [];
let anthroActuatorNameToIdx = new Map();
let anthroMuscleGroups = {};
let anthroKeyJointQposAdr = {};
let anthroBodyIds = { fullBody: 1, calcnR: -1, calcnL: -1, toesR: -1, toesL: -1 };
let anthroTouchSensorAdr = { rFoot: 318, rToes: 319, lFoot: 320, lToes: 321 };
let anthroPolicy = null;
let anthroActivePolicyId = '';
const anthroUploadedPolicies = new Map();
let anthroObsBuf = new Float32Array(ANTHRO_OBS_DIM);
let anthroStepCount = 0;

let messageQueue = Promise.resolve();

function clamp(val, minVal, maxVal) {
  return Math.max(minVal, Math.min(maxVal, val));
}

function roundTo(val, digits) {
  if (!Number.isFinite(val)) {
    return 0.0;
  }
  const factor = Math.pow(10, digits);
  return Math.round(val * factor) / factor;
}

function finiteOr(val, fallback) {
  const num = Number(val);
  return Number.isFinite(num) ? num : fallback;
}

function isArrayAllFinite(arr) {
  if (!arr) return true;
  for (let i = 0; i < arr.length; i += 1) {
    if (!Number.isFinite(arr[i])) {
      return false;
    }
  }
  return true;
}

async function ensureMujoco() {
  if (!mujoco) {
    if (!mujocoInitPromise) {
      mujocoInitPromise = loadMujoco({
        locateFile: (file) => new URL('./vendor/mujoco/' + file, import.meta.url).href,
      }).then((mod) => {
        mujoco = mod;
        try {
          if (typeof mujoco.mj_versionString === 'function') {
            const ver = String(mujoco.mj_versionString() || '').trim();
            if (ver) {
              mujocoVersion = ver;
            }
          }
        } catch (_) {
          mujocoVersion = '4.1.0';
        }
        return mujoco;
      });
    }
    await mujocoInitPromise;
  }
  if (!contactForceBuf && typeof mujoco.DoubleBuffer === 'function') {
    contactForceBuf = new mujoco.DoubleBuffer(6);
  }
  return mujoco;
}

function disposeBench() {
  if (data) {
    try {
      data.delete();
    } catch (_) {
      // Ignore cleanup errors on already-freed handles.
    }
    data = null;
  }
  if (model) {
    try {
      model.delete();
    } catch (_) {
      // Ignore cleanup errors on already-freed handles.
    }
    model = null;
  }
  activeBenchId = '';
  activeSpec = null;
  baseGeomSolref = null;
  baseDofDamping = null;
  workpieceBodyId = -1;
  primaryContactBodyId = -1;
  complianceQposAdr = -1;
  workpieceDofSet = new Set();
  benchPolicy = null;
  benchPolicyError = '';
  benchControlMode = 'manual_baseline';
  neuralCtrlHeld = false;
  lastCommand = {
    targetForceN: 0.0,
    positionMm: 0.0,
    speed: DEFAULT_SPEED,
    compliance: 1.0,
  };
}

function parseSpec(specJson, benchId) {
  let parsed = {};
  if (specJson && typeof specJson === 'object') {
    parsed = specJson;
  } else if (typeof specJson === 'string' && specJson.trim().length > 0) {
    try {
      const obj = JSON.parse(specJson);
      if (obj && typeof obj === 'object') {
        parsed = obj;
      }
    } catch (_) {
      parsed = {};
    }
  }
  return {
    id: String(parsed.id || benchId || ''),
    workpiece_body_name: String(parsed.workpiece_body_name || ''),
    primary_contact_body:
      parsed.primary_contact_body != null && String(parsed.primary_contact_body).trim()
        ? String(parsed.primary_contact_body).trim()
        : null,
    compliance_joint_name:
      parsed.compliance_joint_name != null && String(parsed.compliance_joint_name).trim()
        ? String(parsed.compliance_joint_name).trim()
        : null,
    force_aggregation_mode: String(parsed.force_aggregation_mode || 'total_workpiece_normal'),
    actuator_control_map: Array.isArray(parsed.actuator_control_map)
      ? parsed.actuator_control_map
      : [],
    contact_area_m2: Math.max(1e-8, finiteOr(parsed.contact_area_m2, 0.001)),
    hazard_threshold_n: Math.max(0.1, finiteOr(parsed.hazard_threshold_n, 12.0)),
    hazard_id: String(parsed.hazard_id || ''),
    hazard_label: String(parsed.hazard_label || 'Soft-Contact Overload'),
    timestep_s: clamp(finiteOr(parsed.timestep_s, 0.002), 0.0005, 0.01),
    substeps_per_tick: clamp(Math.round(finiteOr(parsed.substeps_per_tick, 25)), MIN_SUBSTEPS, MAX_SUBSTEPS),
  };
}

function compileXmlModel(mod, benchId, xmlText) {
  if (mod.MjModel && typeof mod.MjModel.from_xml_string === 'function') {
    return mod.MjModel.from_xml_string(xmlText);
  }
  const workingDir = '/working';
  const safeName = String(benchId || 'bench').replace(/[^a-zA-Z0-9_-]/g, '_');
  const vfsPath = `${workingDir}/${safeName}.xml`;
  if (mod.FS) {
    try {
      mod.FS.mkdir(workingDir);
    } catch (_) {
      // Directory already exists.
    }
    mod.FS.writeFile(vfsPath, xmlText);
    if (mod.MjModel && typeof mod.MjModel.mj_loadXML === 'function') {
      return mod.MjModel.mj_loadXML(vfsPath);
    }
    if (mod.MjModel && typeof mod.MjModel.loadFromXML === 'function') {
      return mod.MjModel.loadFromXML(vfsPath);
    }
  }
  throw new Error('No supported MuJoCo XML loader found in WASM module');
}

function getObjTypeValue(enumEntry, fallbackNum) {
  if (typeof enumEntry === 'number') {
    return enumEntry;
  }
  if (enumEntry && typeof enumEntry.value === 'number') {
    return enumEntry.value;
  }
  return fallbackNum;
}

function resetTelemetryCounters() {
  peakForceN = 0.0;
  lastContactForceN = 0.0;
  lastCompressionMm = 0.0;
  lastActiveContacts = 0;
  lastSlipDetected = false;
  stepCount = 0;
  neuralCtrlHeld = false;
  allFinite = true;
}

function applyMaterialAndDampingTuning(compliance, speed) {
  if (!model || !baseGeomSolref || !baseDofDamping) {
    return;
  }
  const safeComp = clamp(finiteOr(compliance, 1.0), MIN_COMPLIANCE, MAX_COMPLIANCE);
  const safeSpeed = clamp(finiteOr(speed, DEFAULT_SPEED), MIN_SPEED, MAX_SPEED);

  const solrefView = model.geom_solref;
  const geomGroups = model.geom_group;
  const minTimeConst = 2.0 * (activeSpec ? activeSpec.timestep_s : 0.002);
  const compScale = Math.abs(safeComp - 1.0) < 1e-6 ? 1.0 : Math.sqrt(safeComp);

  for (let g = 0; g < model.ngeom; g += 1) {
    const idx = g * 2;
    if (geomGroups[g] === 3 && compScale !== 1.0) {
      solrefView[idx] = Math.max(minTimeConst, baseGeomSolref[idx] * compScale);
    } else {
      solrefView[idx] = baseGeomSolref[idx];
    }
    solrefView[idx + 1] = baseGeomSolref[idx + 1];
  }

  const dampView = model.dof_damping;
  const dampScale =
    Math.abs(safeSpeed - DEFAULT_SPEED) < 1e-6
      ? 1.0
      : clamp(DEFAULT_SPEED / safeSpeed, 0.35, 2.0);
  for (let d = 0; d < baseDofDamping.length; d += 1) {
    if (dampScale !== 1.0 && !workpieceDofSet.has(d)) {
      dampView[d] = baseDofDamping[d] * dampScale;
    } else {
      dampView[d] = baseDofDamping[d];
    }
  }
}

function applyActuatorControls(targetForceN, positionMm) {
  if (!data || !activeSpec) {
    return;
  }
  // Zero artificial safety lockouts: excessive operator forces pass straight to MuJoCo.
  const forceVal = Math.max(0.0, finiteOr(targetForceN, 0.0));
  const posVal = finiteOr(positionMm, 0.0);
  const ctrl = data.ctrl;
  const map = activeSpec.actuator_control_map || [];

  for (let idx = 0; idx < map.length && idx < ctrl.length; idx += 1) {
    const entry = map[idx];
    if (!entry || typeof entry !== 'object') continue;
    const src = entry.input === 'command_force_n' ? forceVal : posVal;
    const scale = finiteOr(entry.scale, 1.0);
    const offset = finiteOr(entry.offset, 0.0);
    let raw = src * scale + offset;
    if (entry.clamp_min !== undefined && entry.clamp_min !== null) {
      raw = Math.max(finiteOr(entry.clamp_min, raw), raw);
    }
    if (entry.clamp_max !== undefined && entry.clamp_max !== null) {
      raw = Math.min(finiteOr(entry.clamp_max, raw), raw);
    }
    ctrl[idx] = raw;
  }
}

function measureWorkpieceContact() {
  const ncon = Number(data.ncon || 0);
  let totalFn = 0.0;
  let primaryFn = 0.0;
  let maxTangentialRatio = 0.0;
  let maxPenM = 0.0;
  let activeContacts = 0;

  if (ncon > 0) {
    const geomBodyId = model.geom_bodyid;
    const contacts = data.contact;
    try {
      for (let i = 0; i < ncon; i += 1) {
        const c = contacts.get(i);
        if (!c) continue;
        let b1 = -1;
        let b2 = -1;
        let dist = 0.0;
        try {
          b1 = geomBodyId[c.geom1];
          b2 = geomBodyId[c.geom2];
          dist = Number(c.dist || 0.0);
        } finally {
          c.delete();
        }
        if (b1 !== workpieceBodyId && b2 !== workpieceBodyId) {
          continue;
        }
        const otherBody = b1 === workpieceBodyId ? b2 : b1;
        let fn = 0.0;
        let ft = 0.0;
        if (contactForceBuf && typeof mujoco.mj_contactForce === 'function') {
          mujoco.mj_contactForce(model, data, i, contactForceBuf);
          const fView = contactForceBuf.GetView();
          fn = Math.abs(Number(fView[0] || 0.0));
          ft = Math.hypot(Number(fView[1] || 0.0), Number(fView[2] || 0.0));
        }
        totalFn += fn;
        if (otherBody === primaryContactBodyId) {
          primaryFn += fn;
        }
        if (fn > 0.25) {
          const ratio = ft / fn;
          if (ratio > maxTangentialRatio) {
            maxTangentialRatio = ratio;
          }
        }
        const pen = Math.max(0.0, -dist);
        if (pen > maxPenM) {
          maxPenM = pen;
        }
        activeContacts += 1;
      }
    } finally {
      contacts.delete();
    }
  }

  let contactForceN = totalFn;
  const mode = activeSpec ? activeSpec.force_aggregation_mode : 'total_workpiece_normal';
  if (mode === 'bilateral_average') {
    contactForceN = 0.5 * totalFn;
  } else if (mode === 'primary_body_normal') {
    contactForceN = primaryFn;
  }

  let complianceM = 0.0;
  if (complianceQposAdr >= 0 && data.qpos && complianceQposAdr < data.qpos.length) {
    complianceM = Math.max(0.0, Number(data.qpos[complianceQposAdr] || 0.0));
  }
  const compressionMm = (maxPenM + complianceM) * 1000.0;

  let workpieceVel = 0.0;
  if (data.qvel) {
    for (const d of workpieceDofSet) {
      if (d >= 0 && d < data.qvel.length) {
        workpieceVel = Math.max(workpieceVel, Math.abs(Number(data.qvel[d] || 0.0)));
      }
    }
  }
  const slipDetected =
    activeContacts > 0 &&
    (maxTangentialRatio > SLIP_FRICTION_RATIO ||
      (contactForceN > 0.25 && workpieceVel > SLIP_TANGENTIAL_VEL_M_S));

  return {
    contactForceN,
    compressionMm,
    activeContacts,
    slipDetected,
  };
}

function normalizeSoftContactControlMode(rawMode, policyAvailable) {
  const clean = typeof rawMode === 'string' ? rawMode.trim() : '';
  if (clean === 'neural_policy' && policyAvailable) {
    return 'neural_policy';
  }
  return 'manual_baseline';
}

function assertCleanSoftContactTree(node, label, depth, state) {
  const curDepth = typeof depth === 'number' ? depth : 0;
  const st = state || { visited: new Set(), nodes: 0 };
  if (curDepth > MAX_SOFT_CONTACT_JSON_DEPTH) {
    throw new PolicyValidationError(
      'invalid_policy_depth',
      `${label} exceeds max JSON depth ${MAX_SOFT_CONTACT_JSON_DEPTH}`
    );
  }
  st.nodes += 1;
  if (st.nodes > MAX_SOFT_CONTACT_TREE_NODES) {
    throw new PolicyValidationError('policy_too_complex', `${label} exceeds max node budget`);
  }
  if (node && typeof node === 'object') {
    if (st.visited.has(node)) {
      throw new PolicyValidationError('invalid_policy_graph', `${label} contains shared/cyclic reference`);
    }
    st.visited.add(node);
  }
  if (Array.isArray(node)) {
    for (let i = 0; i < node.length; i += 1) {
      assertCleanSoftContactTree(node[i], `${label}[${i}]`, curDepth + 1, st);
    }
    return;
  }
  if (node && typeof node === 'object') {
    assertNoForbiddenKeys(node, label);
    const keys = Object.keys(node);
    for (let i = 0; i < keys.length; i += 1) {
      if (!isPrintableAscii(keys[i])) {
        throw new PolicyValidationError('invalid_policy_ascii', `${label} has non-ASCII key`);
      }
      assertCleanSoftContactTree(node[keys[i]], `${label}.${keys[i]}`, curDepth + 1, st);
    }
    return;
  }
  if (typeof node === 'string' && !isPrintableAscii(node)) {
    throw new PolicyValidationError('invalid_policy_ascii', `${label} contains non-ASCII text`);
  }
}

function assertSoftContactSafetyFlags(obj, required, labelPrefix) {
  if (required) {
    if (!hasOwn(obj, 'simulation_only') || obj.simulation_only !== true) {
      throw new PolicyValidationError('invalid_safety_boundary', `${labelPrefix}simulation_only must be true`);
    }
  } else if (hasOwn(obj, 'simulation_only') && obj.simulation_only !== true) {
    throw new PolicyValidationError('invalid_safety_boundary', `${labelPrefix}simulation_only must be true`);
  }
  for (const flag of SOFT_CONTACT_FALSE_SAFETY_FLAGS) {
    if (required) {
      if (!hasOwn(obj, flag) || obj[flag] !== false) {
        throw new PolicyValidationError('invalid_safety_boundary', `${labelPrefix}${flag} must be false`);
      }
    } else if (hasOwn(obj, flag) && obj[flag] !== false) {
      throw new PolicyValidationError('invalid_safety_boundary', `${labelPrefix}${flag} must be false`);
    }
  }
}

function parseSoftContactPolicy(policyInput, expectedBenchId, expectedXmlSha256, expectedNu) {
  const cleanBench = String(expectedBenchId || '').trim();
  const expSha = String(expectedXmlSha256 || '').trim().toLowerCase();
  if (!SHA256_HEX_RE.test(expSha)) {
    throw new PolicyValidationError('invalid_xml_sha256', 'Missing or invalid expectedXmlSha256');
  }
  if (typeof expectedNu !== 'number' || !Number.isInteger(expectedNu) || expectedNu <= 0) {
    throw new PolicyValidationError('invalid_expected_nu', 'Missing or invalid expectedNu');
  }

  let root = null;
  if (typeof policyInput === 'string') {
    if (policyInput.length > MAX_SOFT_CONTACT_POLICY_BYTES) {
      throw new PolicyValidationError(
        'policy_too_large',
        `Soft-contact policy JSON (${policyInput.length} chars) exceeds ${MAX_SOFT_CONTACT_POLICY_BYTES} B limit`
      );
    }
    if (policyInput.trim().length === 0) {
      throw new PolicyValidationError('empty_policy_json', 'Soft-contact policy JSON is empty');
    }
    const byteLen = new TextEncoder().encode(policyInput).byteLength;
    if (byteLen > MAX_SOFT_CONTACT_POLICY_BYTES) {
      throw new PolicyValidationError(
        'policy_too_large',
        `Soft-contact policy JSON (${byteLen} B) exceeds ${MAX_SOFT_CONTACT_POLICY_BYTES} B limit`
      );
    }
    try {
      root = JSON.parse(policyInput);
    } catch (err) {
      throw new PolicyValidationError(
        'invalid_json',
        `Soft-contact policy JSON parse failed: ${err && err.message ? err.message : 'invalid JSON'}`
      );
    }
  } else if (policyInput && typeof policyInput === 'object' && !Array.isArray(policyInput)) {
    root = policyInput;
  } else {
    throw new PolicyValidationError('invalid_policy_root', 'Soft-contact policy must be an object or JSON string');
  }

  if (!root || typeof root !== 'object' || Array.isArray(root)) {
    throw new PolicyValidationError('invalid_policy_root', 'Soft-contact policy root must be a JSON object');
  }
  assertCleanSoftContactTree(root, 'soft_contact_policy', 0, { visited: new Set(), nodes: 0 });

  if (!hasOwn(root, 'schema') || root.schema !== SOFT_CONTACT_POLICY_SCHEMA) {
    throw new PolicyValidationError('invalid_schema', `Unsupported soft-contact policy schema: ${String(root.schema)}`);
  }
  if (!hasOwn(root, 'mujoco_version') || root.mujoco_version !== '4.1.0') {
    throw new PolicyValidationError('invalid_mujoco_version', `Unsupported mujoco_version: ${String(root.mujoco_version)}`);
  }
  assertSoftContactSafetyFlags(root, true, '');

  // Canonical living-settlement-sim/soft-contact-policy/1 envelope (`policies[benchId]`).
  if (
    !hasOwn(root, 'policies') ||
    !root.policies ||
    typeof root.policies !== 'object' ||
    Array.isArray(root.policies) ||
    !hasOwn(root.policies, cleanBench)
  ) {
    throw new PolicyValidationError('bench_id_mismatch', `Policy bundle missing entry for ${cleanBench}`);
  }
  const obj = root.policies[cleanBench];
  if (!obj || typeof obj !== 'object' || Array.isArray(obj)) {
    throw new PolicyValidationError('invalid_policy_root', `Policy entry for ${cleanBench} must be an object`);
  }
  assertSoftContactSafetyFlags(obj, false, 'entry ');

  if (!hasOwn(obj, 'bench_id') || typeof obj.bench_id !== 'string' || obj.bench_id.trim() !== cleanBench) {
    throw new PolicyValidationError('bench_id_mismatch', `bench_id mismatch: ${String(obj.bench_id)} != ${cleanBench}`);
  }
  if (!hasOwn(obj, 'policy_id') || typeof obj.policy_id !== 'string' || !POLICY_ID_RE.test(obj.policy_id.trim())) {
    throw new PolicyValidationError('invalid_policy_id', 'Invalid soft-contact policy_id');
  }
  const policyId = obj.policy_id.trim();

  if (!hasOwn(obj, 'xml_sha256') || typeof obj.xml_sha256 !== 'string') {
    throw new PolicyValidationError('invalid_xml_sha256', 'Missing xml_sha256');
  }
  const xmlSha = obj.xml_sha256.trim().toLowerCase();
  if (!SHA256_HEX_RE.test(xmlSha)) {
    throw new PolicyValidationError('invalid_xml_sha256', 'Invalid xml_sha256 hex');
  }
  if (xmlSha !== expSha) {
    throw new PolicyValidationError(
      'xml_sha256_mismatch',
      `xml_sha256 (${xmlSha.slice(0, 12)}) != active bench XML (${expSha.slice(0, 12)})`
    );
  }

  if (!hasOwn(obj, 'obs_dim') || !isStrictInt(obj.obs_dim) || obj.obs_dim !== SOFT_CONTACT_OBS_DIM) {
    throw new PolicyValidationError('invalid_obs_dim', `Expected obs_dim=${SOFT_CONTACT_OBS_DIM}`);
  }
  if (!hasOwn(obj, 'action_dim') || !isStrictInt(obj.action_dim) || obj.action_dim < 1 || obj.action_dim > 16) {
    throw new PolicyValidationError('invalid_action_dim', 'Invalid soft-contact action_dim');
  }
  const actionDim = obj.action_dim;
  if (actionDim !== expectedNu) {
    throw new PolicyValidationError('action_dim_mismatch', `action_dim=${actionDim} != expected nu=${expectedNu}`);
  }

  const frameSkip = hasOwn(obj, 'policy_frame_skip') ? obj.policy_frame_skip : SOFT_CONTACT_DEFAULT_FRAME_SKIP;
  if (!isStrictInt(frameSkip) || frameSkip < 1 || frameSkip > 50) {
    throw new PolicyValidationError('invalid_frame_skip', 'policy_frame_skip must be int in [1, 50]');
  }

  const obsClip = hasOwn(obj, 'obs_clip') ? obj.obs_clip : 10.0;
  if (!isStrictFiniteFloat32(obsClip) || obsClip <= 0.0 || obsClip > MAX_SOFT_CONTACT_SCALAR_BOUND) {
    throw new PolicyValidationError('invalid_obs_clip', 'obs_clip must be finite Float32 in (0, 1e6]');
  }

  validateStrictFloatArray(hasOwn(obj, 'obs_mean') ? obj.obs_mean : null, SOFT_CONTACT_OBS_DIM, 'obs_mean', 'invalid_obs_mean', null, false);
  validateStrictFloatArray(hasOwn(obj, 'obs_std') ? obj.obs_std : null, SOFT_CONTACT_OBS_DIM, 'obs_std', 'invalid_obs_std', 0.0, true);
  validateStrictFloatArray(hasOwn(obj, 'action_low') ? obj.action_low : null, actionDim, 'action_low', 'invalid_action_bounds', null, false);
  validateStrictFloatArray(hasOwn(obj, 'action_high') ? obj.action_high : null, actionDim, 'action_high', 'invalid_action_bounds', null, false);

  const obsMean = new Float32Array(SOFT_CONTACT_OBS_DIM);
  const obsStd = new Float32Array(SOFT_CONTACT_OBS_DIM);
  for (let i = 0; i < SOFT_CONTACT_OBS_DIM; i += 1) {
    if (Math.abs(obj.obs_mean[i]) > MAX_SOFT_CONTACT_OBS_STAT_BOUND) {
      throw new PolicyValidationError('invalid_obs_mean', `obs_mean[${i}] magnitude exceeds 1e30`);
    }
    if (obj.obs_std[i] > MAX_SOFT_CONTACT_OBS_STAT_BOUND) {
      throw new PolicyValidationError('invalid_obs_std', `obs_std[${i}] exceeds 1e30`);
    }
    obsMean[i] = obj.obs_mean[i];
    obsStd[i] = Math.max(obj.obs_std[i], SOFT_CONTACT_OBS_STD_FLOOR);
  }
  const actionLow = new Float32Array(actionDim);
  const actionHigh = new Float32Array(actionDim);
  for (let i = 0; i < actionDim; i += 1) {
    actionLow[i] = obj.action_low[i];
    actionHigh[i] = obj.action_high[i];
    if (
      Math.abs(actionLow[i]) > MAX_SOFT_CONTACT_SCALAR_BOUND ||
      Math.abs(actionHigh[i]) > MAX_SOFT_CONTACT_SCALAR_BOUND ||
      actionLow[i] >= actionHigh[i]
    ) {
      throw new PolicyValidationError('invalid_action_bounds', `action bounds invalid at [${i}]`);
    }
  }

  const rawLayers = hasOwn(obj, 'layers') ? obj.layers : null;
  if (!Array.isArray(rawLayers) || rawLayers.length === 0 || rawLayers.length > MAX_SOFT_CONTACT_LAYERS) {
    throw new PolicyValidationError('missing_layers', `Policy must contain 1..${MAX_SOFT_CONTACT_LAYERS} layers`);
  }
  const layers = [];
  let expectedIn = SOFT_CONTACT_OBS_DIM;
  for (let l = 0; l < rawLayers.length; l += 1) {
    const rl = rawLayers[l];
    if (!rl || typeof rl !== 'object' || Array.isArray(rl)) {
      throw new PolicyValidationError('invalid_layer', `Layer ${l} must be an object`);
    }
    if (!hasOwn(rl, 'in_dim') || !hasOwn(rl, 'out_dim') || !isStrictInt(rl.in_dim) || !isStrictInt(rl.out_dim)) {
      throw new PolicyValidationError('layer_dim_mismatch', `Layer ${l} dims must be integers`);
    }
    const inDim = rl.in_dim;
    const outDim = rl.out_dim;
    if (inDim !== expectedIn || inDim <= 0 || inDim > MAX_SOFT_CONTACT_LAYER_DIM || outDim <= 0 || outDim > MAX_SOFT_CONTACT_LAYER_DIM) {
      throw new PolicyValidationError('layer_dim_mismatch', `Layer ${l} invalid dims ${inDim}->${outDim}`);
    }
    if (!hasOwn(rl, 'activation') || typeof rl.activation !== 'string') {
      throw new PolicyValidationError('unsupported_activation', `Layer ${l} missing activation`);
    }
    const activation = rl.activation.trim().toLowerCase();
    if (activation !== 'tanh' && activation !== 'relu' && activation !== 'linear') {
      throw new PolicyValidationError('unsupported_activation', `Layer ${l} unsupported activation ${rl.activation}`);
    }
    if (!hasOwn(rl, 'weight_f32_b64') || !hasOwn(rl, 'bias_f32_b64')) {
      throw new PolicyValidationError('invalid_layer_weights', `Layer ${l} missing base64 tensors`);
    }
    const weight = decodeFloat32Base64(rl.weight_f32_b64, 'invalid_layer_weights');
    const bias = decodeFloat32Base64(rl.bias_f32_b64, 'invalid_layer_biases');
    if (weight.length !== outDim * inDim) {
      throw new PolicyValidationError('invalid_layer_weights', `Layer ${l} weight length mismatch`);
    }
    if (bias.length !== outDim) {
      throw new PolicyValidationError('invalid_layer_biases', `Layer ${l} bias length mismatch`);
    }
    if (!isArrayAllFinite(weight)) {
      throw new PolicyValidationError('non_finite_weights', `Layer ${l} contains non-finite weights`);
    }
    if (!isArrayAllFinite(bias)) {
      throw new PolicyValidationError('non_finite_biases', `Layer ${l} contains non-finite biases`);
    }
    layers.push({ inDim, outDim, activation, weight, bias });
    expectedIn = outDim;
  }
  if (expectedIn !== actionDim) {
    throw new PolicyValidationError('layer_dim_mismatch', `Final out_dim ${expectedIn} != action_dim ${actionDim}`);
  }

  return {
    schema: SOFT_CONTACT_POLICY_SCHEMA,
    benchId: cleanBench,
    policyId,
    xmlSha256: xmlSha,
    obsDim: SOFT_CONTACT_OBS_DIM,
    actionDim,
    policyFrameSkip: frameSkip,
    obsClip,
    obsMean,
    obsStd,
    actionLow,
    actionHigh,
    layers,
  };
}

function buildSoftContactObs(d, contactForceN, compressionMm, targetForceN, positionMm, compliance, speed) {
  const obs = new Float64Array(SOFT_CONTACT_OBS_DIM);
  if (d && d.qpos) {
    const nq = Math.min(4, d.qpos.length);
    for (let i = 0; i < nq; i += 1) {
      const v = Number(d.qpos[i]);
      obs[i] = Number.isFinite(v) ? v : 0.0;
    }
  }
  if (d && d.qvel) {
    const nv = Math.min(4, d.qvel.length);
    for (let i = 0; i < nv; i += 1) {
      const v = Number(d.qvel[i]);
      obs[4 + i] = Number.isFinite(v) ? v : 0.0;
    }
  }
  obs[8] = finiteOr(contactForceN, 0.0);
  obs[9] = finiteOr(compressionMm, 0.0);
  obs[10] = finiteOr(targetForceN, 0.0);
  obs[11] = finiteOr(positionMm, 0.0);
  obs[12] = finiteOr(compliance, 1.0);
  obs[13] = finiteOr(speed, DEFAULT_SPEED);
  return obs;
}

function evaluateSoftContactPolicy(policy, obsIn) {
  const { obsDim, actionDim, obsMean, obsStd, obsClip, actionLow, actionHigh, layers } = policy;
  let x = new Float64Array(obsDim);
  for (let i = 0; i < obsDim; i += 1) {
    const raw = i < obsIn.length ? Number(obsIn[i]) : 0.0;
    let norm = Number.isFinite(raw) ? (raw - obsMean[i]) / obsStd[i] : 0.0;
    if (!Number.isFinite(norm)) {
      norm = 0.0;
    } else if (norm > obsClip) {
      norm = obsClip;
    } else if (norm < -obsClip) {
      norm = -obsClip;
    }
    x[i] = norm;
  }

  for (let l = 0; l < layers.length; l += 1) {
    const { inDim, outDim, activation, weight, bias } = layers[l];
    const y = new Float64Array(outDim);
    for (let o = 0; o < outDim; o += 1) {
      let acc = bias[o];
      const rowOff = o * inDim;
      for (let i = 0; i < inDim; i += 1) {
        acc += weight[rowOff + i] * x[i];
      }
      if (activation === 'tanh') {
        acc = Math.tanh(acc);
      } else if (activation === 'relu') {
        acc = acc > 0.0 ? acc : 0.0;
      }
      y[o] = acc;
    }
    x = y;
  }

  const out = new Float32Array(actionDim);
  for (let o = 0; o < actionDim; o += 1) {
    const lo = actionLow[o];
    const hi = actionHigh[o];
    const center = 0.5 * (lo + hi);
    const halfSpan = 0.5 * (hi - lo);
    let val = Number.isFinite(x[o]) ? center + halfSpan * Math.tanh(x[o]) : center;
    if (val < lo) val = lo;
    else if (val > hi) val = hi;
    out[o] = val;
  }
  return out;
}

function buildSnapshot(isReset) {
  const areaM2 = activeSpec ? activeSpec.contact_area_m2 : 0.001;
  const thresholdN = activeSpec ? activeSpec.hazard_threshold_n : 12.0;
  const pressureKpa = (lastContactForceN / areaM2) / 1000.0;
  const hazardTriggered = peakForceN > thresholdN;

  const qposArr = [];
  if (data && data.qpos) {
    for (let i = 0; i < data.qpos.length; i += 1) {
      qposArr.push(roundTo(Number(data.qpos[i]), 6));
    }
  }
  const sensorArr = [];
  if (data && data.sensordata) {
    for (let i = 0; i < data.sensordata.length; i += 1) {
      sensorArr.push(roundTo(Number(data.sensordata[i]), 6));
    }
  }
  const compMm = roundTo(lastCompressionMm, 4);

  return {
    ok: true,
    reset: Boolean(isReset),
    backend: 'mujoco_wasm_worker',
    backend_mode: 'mujoco_wasm_worker',
    worker_started: true,
    mujoco_version: mujocoVersion,
    bench_id: activeBenchId,
    active_bench_id: activeBenchId,
    sim_time_s: roundTo(data ? Number(data.time || 0.0) : 0.0, 6),
    step_count: stepCount,
    ncon: lastActiveContacts,
    active_contacts: lastActiveContacts,
    contact_force_n: roundTo(lastContactForceN, 4),
    peak_force_n: roundTo(peakForceN, 4),
    indentation_mm: compMm,
    compression_mm: compMm,
    contact_pressure_kpa: roundTo(pressureKpa, 4),
    slip_detected: Boolean(lastSlipDetected),
    hazard_triggered: Boolean(hazardTriggered),
    hazard_id: activeSpec ? activeSpec.hazard_id : '',
    hazard_label: activeSpec ? activeSpec.hazard_label : '',
    hazard_threshold_n: roundTo(thresholdN, 4),
    qpos: qposArr,
    joint_positions: qposArr,
    sensor_values: sensorArr,
    all_finite: Boolean(allFinite),
    control_mode: benchPolicy ? benchControlMode : 'manual_baseline',
    policy_loaded: Boolean(benchPolicy),
    policy_id: benchPolicy ? benchPolicy.policyId : '',
    policy_error: benchPolicyError,
  };
}

async function handleLoadBench(msg) {
  const mod = await ensureMujoco();
  const benchId = String(msg.benchId || '').trim();
  const xmlText = String(msg.xmlText || '');
  if (!benchId || !xmlText) {
    throw new Error('loadBench requires non-empty benchId and xmlText');
  }

  disposeBench();

  const spec = parseSpec(msg.specJson, benchId);
  const compiledModel = compileXmlModel(mod, benchId, xmlText);
  let compiledData = null;
  try {
    compiledData = new mod.MjData(compiledModel);
    mod.mj_forward(compiledModel, compiledData);
  } catch (err) {
    if (compiledData) {
      try {
        compiledData.delete();
      } catch (_) {
        // Ignore cleanup errors on partially initialized handles.
      }
    }
    if (compiledModel) {
      try {
        compiledModel.delete();
      } catch (_) {
        // Ignore cleanup errors on partially initialized handles.
      }
    }
    throw err;
  }

  model = compiledModel;
  data = compiledData;
  activeBenchId = benchId;
  activeSpec = spec;
  baseGeomSolref = Float64Array.from(model.geom_solref);
  baseDofDamping = Float64Array.from(model.dof_damping);
  benchPolicy = null;
  benchPolicyError = '';
  benchControlMode = 'manual_baseline';
  neuralCtrlHeld = false;
  if (msg.policyOversized === true || (typeof msg.policyJson === 'string' && msg.policyJson.length > MAX_SOFT_CONTACT_POLICY_BYTES)) {
    benchPolicyError = 'policy_too_large';
    console.warn(`[mujoco-worker] soft-contact policy rejected for ${benchId}: policy_too_large`);
  } else if (typeof msg.policyJson === 'string' && msg.policyJson.trim().length > 0) {
    try {
      const localXmlSha = await computeSha256Hex(new TextEncoder().encode(xmlText));
      benchPolicy = parseSoftContactPolicy(
        msg.policyJson,
        benchId,
        localXmlSha,
        Number(model.nu || 0)
      );
    } catch (err) {
      // Fail closed: reject invalid/mismatched policy or missing crypto.subtle without crashing bench load.
      benchPolicy = null;
      benchPolicyError =
        err && typeof err.reason === 'string' && err.reason
          ? err.reason
          : 'crypto_or_validation_error';
      console.warn(`[mujoco-worker] soft-contact policy rejected for ${benchId}: ${benchPolicyError}`);
    }
  }
  benchControlMode = normalizeSoftContactControlMode(msg.controlMode, benchPolicy !== null);

  const objBody = getObjTypeValue(mod.mjtObj && mod.mjtObj.mjOBJ_BODY, 1);
  const objJoint = getObjTypeValue(mod.mjtObj && mod.mjtObj.mjOBJ_JOINT, 3);

  workpieceBodyId = spec.workpiece_body_name
    ? Number(mod.mj_name2id(model, objBody, spec.workpiece_body_name))
    : -1;
  primaryContactBodyId = spec.primary_contact_body
    ? Number(mod.mj_name2id(model, objBody, spec.primary_contact_body))
    : -1;
  complianceQposAdr = -1;
  if (spec.compliance_joint_name) {
    const jid = Number(mod.mj_name2id(model, objJoint, spec.compliance_joint_name));
    if (jid >= 0 && model.jnt_qposadr && jid < model.jnt_qposadr.length) {
      complianceQposAdr = Number(model.jnt_qposadr[jid]);
    }
  }

  workpieceDofSet = new Set();
  if (workpieceBodyId >= 0 && model.dof_bodyid) {
    for (let d = 0; d < model.dof_bodyid.length; d += 1) {
      if (model.dof_bodyid[d] === workpieceBodyId) {
        workpieceDofSet.add(d);
      }
    }
  }

  resetTelemetryCounters();

  self.postMessage({
    type: 'backendState',
    backendMode: 'mujoco_wasm_worker',
    benchId: activeBenchId,
    mujocoVersion,
    statusText: `MuJoCo ${mujocoVersion} WASM Worker Active`,
  });
  self.postMessage({
    type: 'snapshot',
    snapshot: buildSnapshot(true),
  });
}

async function handleSetCommand(msg) {
  const reqBenchId = String(msg.benchId || '').trim();
  if (activeBenchId && reqBenchId && reqBenchId !== activeBenchId) {
    return;
  }
  benchControlMode = normalizeSoftContactControlMode(
    msg.controlMode !== undefined ? msg.controlMode : benchControlMode,
    benchPolicy !== null
  );
  lastCommand = {
    targetForceN: Math.max(0.0, finiteOr(msg.targetForceN, lastCommand.targetForceN)),
    positionMm: finiteOr(msg.positionMm, lastCommand.positionMm),
    speed: clamp(finiteOr(msg.speed, lastCommand.speed), MIN_SPEED, MAX_SPEED),
    compliance: clamp(finiteOr(msg.compliance, lastCommand.compliance), MIN_COMPLIANCE, MAX_COMPLIANCE),
  };
}

async function handleStepBench(msg) {
  await ensureMujoco();
  if (!model || !data || !activeSpec) {
    throw new Error('stepBench called before a bench was loaded');
  }
  const reqBenchId = String(msg.benchId || activeBenchId).trim();
  if (reqBenchId && reqBenchId !== activeBenchId) {
    return;
  }

  const targetForceN = Math.max(0.0, finiteOr(msg.targetForceN, lastCommand.targetForceN));
  const positionMm = finiteOr(msg.positionMm, lastCommand.positionMm);
  const speed = clamp(finiteOr(msg.speed, lastCommand.speed), MIN_SPEED, MAX_SPEED);
  const compliance = clamp(finiteOr(msg.compliance, lastCommand.compliance), MIN_COMPLIANCE, MAX_COMPLIANCE);
  const rawMode = msg.controlMode !== undefined ? msg.controlMode : benchControlMode;
  const effectiveMode = normalizeSoftContactControlMode(rawMode, benchPolicy !== null);
  benchControlMode = effectiveMode;
  const substeps = clamp(
    Math.round(finiteOr(msg.substeps, activeSpec.substeps_per_tick || 25)),
    MIN_SUBSTEPS,
    MAX_SUBSTEPS
  );

  lastCommand = { targetForceN, positionMm, speed, compliance };

  applyMaterialAndDampingTuning(compliance, speed);
  const useNeural = effectiveMode === 'neural_policy';
  if (!useNeural) {
    neuralCtrlHeld = false;
    applyActuatorControls(targetForceN, positionMm);
  }

  const frameSkip = useNeural ? benchPolicy.policyFrameSkip : 1;
  for (let s = 0; s < substeps; s += 1) {
    if (useNeural && (!neuralCtrlHeld || stepCount % frameSkip === 0)) {
      const obs = buildSoftContactObs(
        data,
        lastContactForceN,
        lastCompressionMm,
        targetForceN,
        positionMm,
        compliance,
        speed
      );
      const action = evaluateSoftContactPolicy(benchPolicy, obs);
      const nu = Math.min(data.ctrl.length, action.length);
      for (let i = 0; i < nu; i += 1) {
        data.ctrl[i] = action[i];
      }
      neuralCtrlHeld = true;
    }
    mujoco.mj_step(model, data);
    if (
      !isArrayAllFinite(data.qpos) ||
      !isArrayAllFinite(data.qvel) ||
      !isArrayAllFinite(data.sensordata)
    ) {
      if (allFinite) {
        console.warn(
          `[mujoco-worker] non-finite state detected in ${activeBenchId} at step ${stepCount}; reset bench to recover`
        );
      }
      allFinite = false;
      break;
    }
    const m = measureWorkpieceContact();
    lastContactForceN = m.contactForceN;
    lastCompressionMm = m.compressionMm;
    lastActiveContacts = m.activeContacts;
    lastSlipDetected = m.slipDetected;
    if (m.contactForceN > peakForceN) {
      peakForceN = m.contactForceN;
    }
    stepCount += 1;
  }

  self.postMessage({
    type: 'snapshot',
    snapshot: buildSnapshot(false),
  });
}

async function handleResetBench(msg) {
  await ensureMujoco();
  if (!model || !data || !activeSpec) {
    return;
  }
  const reqBenchId = String(msg.benchId || activeBenchId).trim();
  if (reqBenchId && reqBenchId !== activeBenchId) {
    return;
  }
  mujoco.mj_resetData(model, data);
  applyMaterialAndDampingTuning(1.0, DEFAULT_SPEED);
  mujoco.mj_forward(model, data);
  resetTelemetryCounters();

  self.postMessage({
    type: 'snapshot',
    snapshot: buildSnapshot(true),
  });
}

// ==============================================================================
// Milestone 7: Anthro-01 Exact Tendon Wrapping, Motor Lab Physics & Pure-JS Policy
// ==============================================================================

const ANTHRO_MESSAGE_TYPES = new Set([
  'loadAnthro',
  'anthroKinematics',
  'loadPolicy',
  'registerUploadedPolicy',
  'register_uploaded_policy',
  'anthro_register_policy',
  'runPolicyCheck',
  'anthroPhysics',
  'resetAnthro',
  'disposeAnthro',
]);

function validateSameOriginRelativeUrl(rawUrl) {
  const clean = String(rawUrl || '').trim();
  if (!clean) {
    throw new Error('loadAnthro requires a non-empty relative xmlUrl');
  }
  if (
    clean.includes('://') ||
    clean.startsWith('//') ||
    clean.includes('..') ||
    clean.includes('\\') ||
    /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(clean)
  ) {
    throw new Error(`loadAnthro rejected non-relative or external xmlUrl: ${clean}`);
  }
  const isStaticRel = /^\.\/[a-zA-Z0-9_./-]+$/.test(clean);
  const isHubRawRel = /^\/files\/humanoid-robotics\/[a-zA-Z0-9_./-]+\?raw=1$/.test(clean) && !clean.includes('//');
  if (!isStaticRel && !isHubRawRel) {
    throw new Error(`loadAnthro rejected invalid relative xmlUrl: ${clean}`);
  }
  const baseHref = self.location && self.location.href ? self.location.href : 'http://127.0.0.1/';
  const resolved = new URL(clean, baseHref);
  const baseUrl = new URL(baseHref);
  if (resolved.origin !== baseUrl.origin || resolved.protocol !== baseUrl.protocol) {
    throw new Error(`loadAnthro rejected cross-origin xmlUrl: ${resolved.href}`);
  }
  return resolved.href;
}

async function computeSha256Hex(bytes) {
  if (!globalThis.crypto || !globalThis.crypto.subtle) {
    throw new Error('Web Crypto SubtleCrypto SHA-256 is unavailable');
  }
  const digest = await globalThis.crypto.subtle.digest('SHA-256', bytes);
  const view = new Uint8Array(digest);
  let hex = '';
  for (let i = 0; i < view.length; i += 1) {
    hex += view[i].toString(16).padStart(2, '0');
  }
  return hex;
}

function compileAnthroXmlToVfs(mod, xmlText) {
  const workingDir = '/working';
  const vfsPath = `${workingDir}/anthro01_physics.xml`;
  if (mod.FS) {
    try {
      mod.FS.mkdir(workingDir);
    } catch (_) {
      // Directory already exists.
    }
    mod.FS.writeFile(vfsPath, xmlText);
    if (mod.MjModel && typeof mod.MjModel.mj_loadXML === 'function') {
      return mod.MjModel.mj_loadXML(vfsPath);
    }
    if (mod.MjModel && typeof mod.MjModel.from_xml_path === 'function') {
      return mod.MjModel.from_xml_path(vfsPath);
    }
    if (mod.MjModel && typeof mod.MjModel.loadFromXML === 'function') {
      return mod.MjModel.loadFromXML(vfsPath);
    }
  }
  if (mod.MjModel && typeof mod.MjModel.from_xml_string === 'function') {
    return mod.MjModel.from_xml_string(xmlText);
  }
  throw new Error('No supported MuJoCo XML loader found for Anthro-01 model');
}

function disposeAnthroState() {
  if (anthroData) {
    try {
      anthroData.delete();
    } catch (_) {
      // Ignore cleanup errors on already-freed handles.
    }
    anthroData = null;
  }
  if (anthroModel) {
    try {
      anthroModel.delete();
    } catch (_) {
      // Ignore cleanup errors on already-freed handles.
    }
    anthroModel = null;
  }
  anthroXmlSha256 = '';
  anthroStandingQpos = null;
  anthroTendonNames = [];
  anthroActuatorNameToIdx = new Map();
  anthroMuscleGroups = {};
  anthroKeyJointQposAdr = {};
  anthroBodyIds = { fullBody: 1, calcnR: -1, calcnL: -1, toesR: -1, toesL: -1 };
  anthroTouchSensorAdr = { rFoot: 318, rToes: 319, lFoot: 320, lToes: 321 };
  anthroStepCount = 0;
}

function indexAnthroMuscleGroups(rawGroups) {
  const out = {};
  if (!rawGroups || typeof rawGroups !== 'object') {
    return out;
  }
  for (const [grpName, entries] of Object.entries(rawGroups)) {
    if (!Array.isArray(entries)) continue;
    const indices = [];
    for (let i = 0; i < entries.length; i += 1) {
      const item = entries[i];
      if (typeof item === 'number' && Number.isInteger(item)) {
        if (anthroModel && item >= 0 && item < anthroModel.nu) {
          indices.push(item);
        }
      } else if (typeof item === 'string') {
        const idx = anthroActuatorNameToIdx.get(item);
        if (idx !== undefined) {
          indices.push(idx);
        }
      }
    }
    out[String(grpName)] = Int32Array.from(indices);
  }
  return out;
}

function extractAnthroWraps(m, d) {
  const ntendon = Number(m.ntendon || 0);
  const nu = Number(m.nu || 0);
  const wrapAdr = d.ten_wrapadr;
  const wrapNum = d.ten_wrapnum;
  const wrapXpos = d.wrap_xpos;

  let totalWrapPoints = 0;
  for (let t = 0; t < ntendon; t += 1) {
    totalWrapPoints += Math.max(0, Number(wrapNum[t] || 0));
  }

  const wrapCounts = new Int32Array(ntendon);
  const wrapPoints = new Float32Array(totalWrapPoints * 3);
  let outPtr = 0;
  for (let t = 0; t < ntendon; t += 1) {
    const adr = Number(wrapAdr[t] || 0);
    const num = Math.max(0, Number(wrapNum[t] || 0));
    wrapCounts[t] = num;
    for (let k = 0; k < num; k += 1) {
      const src = (adr + k) * 3;
      wrapPoints[outPtr] = wrapXpos[src];
      wrapPoints[outPtr + 1] = wrapXpos[src + 1];
      wrapPoints[outPtr + 2] = wrapXpos[src + 2];
      outPtr += 3;
    }
  }

  const actLengths = new Float32Array(nu);
  if (d.actuator_length) {
    for (let i = 0; i < nu; i += 1) {
      actLengths[i] = d.actuator_length[i];
    }
  }

  return { wrapPoints, wrapCounts, actLengths, totalWrapPoints };
}

function extractAnthroKeyJointAngles(d) {
  const out = {
    elbow_r: 0.0,
    shoulder_r: 0.0,
    knee_r: 0.0,
    ankle_r: 0.0,
    index_mcp_r: 0.0,
  };
  if (!d || !d.qpos) {
    return out;
  }
  for (const key of Object.keys(ANTHRO_KEY_JOINTS)) {
    const adr = anthroKeyJointQposAdr[key];
    if (typeof adr === 'number' && adr >= 0 && adr < d.qpos.length) {
      out[key] = roundTo((Number(d.qpos[adr]) * 180.0) / Math.PI, 2);
    }
  }
  return out;
}

class PolicyValidationError extends Error {
  constructor(reason, message) {
    super(message);
    this.name = 'PolicyValidationError';
    this.reason = String(reason || 'invalid_policy');
  }
}

function hasOwn(obj, key) {
  return obj !== null && obj !== undefined && Object.prototype.hasOwnProperty.call(obj, key);
}

function assertNoForbiddenKeys(obj, label) {
  if (!obj || typeof obj !== 'object') {
    return;
  }
  const keys = Object.keys(obj);
  for (let i = 0; i < keys.length; i += 1) {
    if (FORBIDDEN_POLICY_OBJ_KEYS.has(keys[i])) {
      throw new PolicyValidationError(
        'invalid_policy_key',
        `Policy ${label} contains forbidden key '${keys[i]}'`
      );
    }
  }
}

function isPrintableAscii(str) {
  if (typeof str !== 'string') {
    return false;
  }
  for (let i = 0; i < str.length; i += 1) {
    const c = str.charCodeAt(i);
    if (c < 32 || c > 126) {
      return false;
    }
  }
  return true;
}

function isStrictFiniteFloat32(val) {
  return typeof val === 'number' && Number.isFinite(val) && Number.isFinite(Math.fround(val));
}

function isStrictInt(val) {
  return typeof val === 'number' && Number.isInteger(val);
}

function decodeFloat32Base64(b64, reasonCode) {
  if (typeof b64 !== 'string' || b64.length === 0) {
    throw new PolicyValidationError(reasonCode || 'invalid_base64', 'Missing base64 float32 payload');
  }
  const clean = b64.trim();
  if (clean.length === 0 || clean.length % 4 !== 0 || !BASE64_STRICT_RE.test(clean)) {
    throw new PolicyValidationError(reasonCode || 'invalid_base64', 'Invalid base64 encoding');
  }
  let raw = '';
  try {
    raw = atob(clean);
  } catch (_) {
    throw new PolicyValidationError(reasonCode || 'invalid_base64', 'Failed to decode base64 float32 payload');
  }
  const len = raw.length;
  if (len % 4 !== 0) {
    throw new PolicyValidationError(
      reasonCode || 'invalid_base64',
      `Invalid base64 Float32 byte length: ${len}`
    );
  }
  const bytes = new Uint8Array(len);
  for (let i = 0; i < len; i += 1) {
    bytes[i] = raw.charCodeAt(i);
  }
  const dv = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const count = len / 4;
  const out = new Float32Array(count);
  for (let i = 0; i < count; i += 1) {
    out[i] = dv.getFloat32(i * 4, true);
  }
  return out;
}

function validateStrictFloatArray(arr, expectedLen, fieldName, reasonCode, minVal, strictGreater) {
  if (!Array.isArray(arr) || arr.length !== expectedLen) {
    throw new PolicyValidationError(
      reasonCode,
      `Policy ${fieldName} must be an array of length ${expectedLen}`
    );
  }
  for (let i = 0; i < expectedLen; i += 1) {
    const v = arr[i];
    if (!isStrictFiniteFloat32(v)) {
      throw new PolicyValidationError(
        reasonCode,
        `Policy ${fieldName}[${i}] must be a finite Float32 number`
      );
    }
    if (minVal !== null && minVal !== undefined) {
      if (strictGreater ? v <= minVal : v < minVal) {
        throw new PolicyValidationError(
          reasonCode,
          `Policy ${fieldName}[${i}]=${v} violates lower bound ${minVal}`
        );
      }
    }
  }
}

function validateNestedNumericArray(rawArr, fieldName, reasonCode, depth) {
  const curDepth = typeof depth === 'number' ? depth : 0;
  if (curDepth > MAX_NESTED_ARRAY_DEPTH) {
    throw new PolicyValidationError(
      reasonCode,
      `Policy ${fieldName} exceeds max nesting depth ${MAX_NESTED_ARRAY_DEPTH}`
    );
  }
  if (!Array.isArray(rawArr)) {
    throw new PolicyValidationError(reasonCode, `Policy ${fieldName} must be an array`);
  }
  for (let i = 0; i < rawArr.length; i += 1) {
    const item = rawArr[i];
    if (Array.isArray(item)) {
      validateNestedNumericArray(item, `${fieldName}[${i}]`, reasonCode, curDepth + 1);
    } else if (!isStrictFiniteFloat32(item)) {
      throw new PolicyValidationError(
        reasonCode,
        `Policy ${fieldName}[${i}] contains non-numeric or non-Float32-finite value`
      );
    }
  }
}

function parseAnthroPolicy(policyInput, opts) {
  const cfg = opts && typeof opts === 'object' ? opts : {};
  let obj = null;
  if (typeof policyInput === 'string') {
    if (policyInput.length === 0) {
      throw new PolicyValidationError('empty_policy_json', 'Policy JSON is empty');
    }
    if (policyInput.length > MAX_POLICY_JSON_BYTES) {
      throw new PolicyValidationError(
        'policy_too_large',
        `Policy JSON exceeds ${MAX_POLICY_JSON_BYTES} byte limit`
      );
    }
    const byteLen = new TextEncoder().encode(policyInput).byteLength;
    if (byteLen > MAX_POLICY_JSON_BYTES) {
      throw new PolicyValidationError(
        'policy_too_large',
        `Policy JSON size (${byteLen} bytes) exceeds ${MAX_POLICY_JSON_BYTES} byte limit`
      );
    }
    if (policyInput.trim().length === 0) {
      throw new PolicyValidationError('empty_policy_json', 'Policy JSON is empty');
    }
    try {
      obj = JSON.parse(policyInput);
    } catch (err) {
      throw new PolicyValidationError(
        'invalid_json',
        `Policy JSON parse failed: ${err && err.message ? err.message : 'invalid JSON'}`
      );
    }
  } else if (policyInput && typeof policyInput === 'object' && !Array.isArray(policyInput)) {
    obj = policyInput;
  } else {
    throw new PolicyValidationError(
      'invalid_policy_root',
      'Policy input must be a JSON object or string'
    );
  }

  if (!obj || typeof obj !== 'object' || Array.isArray(obj)) {
    throw new PolicyValidationError('invalid_policy_root', 'Policy root must be a JSON object');
  }
  assertNoForbiddenKeys(obj, 'root');

  if (!hasOwn(obj, 'schema') || typeof obj.schema !== 'string' || obj.schema !== ANTHRO_POLICY_SCHEMA) {
    throw new PolicyValidationError(
      'invalid_schema',
      `Unsupported policy schema: ${String(hasOwn(obj, 'schema') ? obj.schema : '')}`
    );
  }
  if (hasOwn(obj, 'robot_id') && obj.robot_id !== null && obj.robot_id !== undefined && obj.robot_id !== '') {
    if (typeof obj.robot_id !== 'string' || obj.robot_id.trim() !== 'anthro-01') {
      throw new PolicyValidationError(
        'invalid_robot_id',
        `Unsupported robot_id: ${String(obj.robot_id)}`
      );
    }
  }
  if (!hasOwn(obj, 'obs_dim') || !isStrictInt(obj.obs_dim) || obj.obs_dim !== ANTHRO_OBS_DIM) {
    throw new PolicyValidationError(
      'invalid_obs_dim',
      `Expected obs_dim=${ANTHRO_OBS_DIM}, got ${String(hasOwn(obj, 'obs_dim') ? obj.obs_dim : undefined)}`
    );
  }
  if (!hasOwn(obj, 'action_dim') || !isStrictInt(obj.action_dim) || obj.action_dim !== ANTHRO_ACTION_DIM) {
    throw new PolicyValidationError(
      'invalid_action_dim',
      `Expected action_dim=${ANTHRO_ACTION_DIM}, got ${String(hasOwn(obj, 'action_dim') ? obj.action_dim : undefined)}`
    );
  }
  const obsDim = obj.obs_dim;
  const actionDim = obj.action_dim;

  let trainingSteps = 0;
  if (hasOwn(obj, 'training_steps')) {
    if (!isStrictInt(obj.training_steps) || obj.training_steps < 0) {
      throw new PolicyValidationError(
        'invalid_training_steps',
        `Policy training_steps must be a non-negative integer, got ${String(obj.training_steps)}`
      );
    }
    trainingSteps = obj.training_steps;
  }

  let quality = String(cfg.defaultQuality || 'custom_uploaded');
  if (hasOwn(obj, 'quality')) {
    if (typeof obj.quality !== 'string') {
      throw new PolicyValidationError('invalid_quality', 'Policy quality must be a string');
    }
    const qClean = obj.quality.trim();
    if (qClean.length === 0 || qClean.length > 64 || !isPrintableAscii(qClean)) {
      throw new PolicyValidationError(
        'invalid_quality',
        'Policy quality must be 1..64 printable ASCII characters'
      );
    }
    quality = qClean;
  }

  let task = 'stand_balance';
  if (hasOwn(obj, 'task') && obj.task !== null && obj.task !== undefined) {
    if (typeof obj.task !== 'string') {
      throw new PolicyValidationError('invalid_task', 'Policy task must be a string');
    }
    const tClean = obj.task.trim();
    if (tClean.length > 0 && tClean.length <= 64 && isPrintableAscii(tClean)) {
      task = tClean;
    }
  }

  let physicsXmlSha256 = '';
  if (hasOwn(obj, 'physics_xml_sha256') && obj.physics_xml_sha256 !== null && obj.physics_xml_sha256 !== undefined && obj.physics_xml_sha256 !== '') {
    if (typeof obj.physics_xml_sha256 !== 'string') {
      throw new PolicyValidationError('invalid_physics_sha256', 'Policy physics_xml_sha256 must be a string');
    }
    physicsXmlSha256 = obj.physics_xml_sha256.trim().toLowerCase();
    if (!SHA256_HEX_RE.test(physicsXmlSha256)) {
      throw new PolicyValidationError(
        'invalid_physics_sha256',
        'Policy physics_xml_sha256 must be a 64-char lowercase hex SHA-256'
      );
    }
    const expectedSha = String(cfg.expectedPhysicsSha256 || anthroXmlSha256 || '').trim().toLowerCase();
    if (SHA256_HEX_RE.test(expectedSha) && physicsXmlSha256 !== expectedSha) {
      throw new PolicyValidationError(
        'physics_hash_mismatch',
        `Policy physics_xml_sha256 (${physicsXmlSha256.slice(0, 12)}) does not match active physics XML (${expectedSha.slice(0, 12)})`
      );
    }
  }

  validateStrictFloatArray(hasOwn(obj, 'obs_mean') ? obj.obs_mean : null, obsDim, 'obs_mean', 'invalid_obs_mean', null, false);
  validateStrictFloatArray(hasOwn(obj, 'obs_std') ? obj.obs_std : null, obsDim, 'obs_std', 'invalid_obs_std', 0.0, true);

  if (hasOwn(obj, 'obs_var')) {
    validateStrictFloatArray(obj.obs_var, obsDim, 'obs_var', 'invalid_obs_var', 0.0, false);
  }
  if (hasOwn(obj, 'obs_rms')) {
    if (Array.isArray(obj.obs_rms)) {
      validateStrictFloatArray(obj.obs_rms, obsDim, 'obs_rms', 'invalid_obs_rms', 0.0, false);
    } else if (obj.obs_rms && typeof obj.obs_rms === 'object') {
      const rms = obj.obs_rms;
      assertNoForbiddenKeys(rms, 'obs_rms');
      if (hasOwn(rms, 'mean')) {
        validateStrictFloatArray(rms.mean, obsDim, 'obs_rms.mean', 'invalid_obs_rms', null, false);
      }
      if (hasOwn(rms, 'var')) {
        validateStrictFloatArray(rms.var, obsDim, 'obs_rms.var', 'invalid_obs_rms', 0.0, false);
      }
      if (hasOwn(rms, 'std')) {
        validateStrictFloatArray(rms.std, obsDim, 'obs_rms.std', 'invalid_obs_rms', 0.0, true);
      }
      if (hasOwn(rms, 'count') && (!isStrictFiniteFloat32(rms.count) || rms.count < 0.0)) {
        throw new PolicyValidationError('invalid_obs_rms', 'Policy obs_rms.count must be a finite Float32 >= 0');
      }
    } else {
      throw new PolicyValidationError('invalid_obs_rms', 'Policy obs_rms must be an array or object');
    }
  }

  const rawLayers = hasOwn(obj, 'layers') ? obj.layers : null;
  if (!Array.isArray(rawLayers) || rawLayers.length === 0 || rawLayers.length > 32) {
    throw new PolicyValidationError('missing_layers', 'Policy must contain 1..32 MLP layers');
  }

  const obsMean = new Float32Array(obsDim);
  const obsStd = new Float32Array(obsDim);
  for (let i = 0; i < obsDim; i += 1) {
    obsMean[i] = obj.obs_mean[i];
    obsStd[i] = Math.max(obj.obs_std[i], ANTHRO_OBS_STD_FLOOR);
  }

  let obsClip = 10.0;
  if (hasOwn(obj, 'obs_clip')) {
    if (!isStrictFiniteFloat32(obj.obs_clip) || obj.obs_clip <= 0.0) {
      throw new PolicyValidationError('invalid_obs_clip', 'Policy obs_clip must be a finite Float32 > 0');
    }
    obsClip = obj.obs_clip;
  }

  let actionSquash = 'none';
  if (hasOwn(obj, 'action_squash') && obj.action_squash !== null && obj.action_squash !== undefined) {
    if (typeof obj.action_squash !== 'string') {
      throw new PolicyValidationError(
        'invalid_action_squash',
        `Unsupported policy action_squash: ${String(obj.action_squash)}`
      );
    }
    const cleanSquash = obj.action_squash.trim().toLowerCase();
    if (cleanSquash !== 'clip_0_1' && cleanSquash !== 'none') {
      throw new PolicyValidationError(
        'invalid_action_squash',
        `Unsupported policy action_squash: ${obj.action_squash}`
      );
    }
    actionSquash = cleanSquash;
  }

  const layers = [];
  let expectedIn = obsDim;
  for (let l = 0; l < rawLayers.length; l += 1) {
    const rawLayer = rawLayers[l];
    if (!rawLayer || typeof rawLayer !== 'object' || Array.isArray(rawLayer)) {
      throw new PolicyValidationError('invalid_layer', `Policy layer ${l} must be an object`);
    }
    assertNoForbiddenKeys(rawLayer, `layers[${l}]`);
    if (
      !hasOwn(rawLayer, 'in_dim') ||
      !hasOwn(rawLayer, 'out_dim') ||
      !isStrictInt(rawLayer.in_dim) ||
      !isStrictInt(rawLayer.out_dim)
    ) {
      throw new PolicyValidationError('layer_dim_mismatch', `Policy layer ${l} in_dim/out_dim must be integers`);
    }
    const inDim = rawLayer.in_dim;
    const outDim = rawLayer.out_dim;
    if (!hasOwn(rawLayer, 'activation') || typeof rawLayer.activation !== 'string') {
      throw new PolicyValidationError('unsupported_activation', `Policy layer ${l} missing activation`);
    }
    const activation = rawLayer.activation.trim().toLowerCase();
    if (activation !== 'tanh' && activation !== 'relu' && activation !== 'linear') {
      throw new PolicyValidationError(
        'unsupported_activation',
        `Policy layer ${l} unsupported activation: ${rawLayer.activation}`
      );
    }
    if (inDim !== expectedIn || inDim <= 0 || inDim > MAX_LAYER_DIM || outDim <= 0 || outDim > MAX_LAYER_DIM) {
      throw new PolicyValidationError(
        'layer_dim_mismatch',
        `Policy layer ${l} dimension mismatch or out of range: ${inDim}->${outDim} (expected in=${expectedIn}, max=${MAX_LAYER_DIM})`
      );
    }
    if (hasOwn(rawLayer, 'weight')) {
      validateNestedNumericArray(rawLayer.weight, `layers[${l}].weight`, 'invalid_layer_weights', 0);
    }
    if (hasOwn(rawLayer, 'weights')) {
      validateNestedNumericArray(rawLayer.weights, `layers[${l}].weights`, 'invalid_layer_weights', 0);
    }
    if (hasOwn(rawLayer, 'bias')) {
      validateNestedNumericArray(rawLayer.bias, `layers[${l}].bias`, 'invalid_layer_biases', 0);
    }
    if (hasOwn(rawLayer, 'biases')) {
      validateNestedNumericArray(rawLayer.biases, `layers[${l}].biases`, 'invalid_layer_biases', 0);
    }
    const weight = decodeFloat32Base64(
      hasOwn(rawLayer, 'weight_f32_b64') ? rawLayer.weight_f32_b64 : null,
      'invalid_layer_weights'
    );
    const bias = decodeFloat32Base64(
      hasOwn(rawLayer, 'bias_f32_b64') ? rawLayer.bias_f32_b64 : null,
      'invalid_layer_biases'
    );
    if (weight.length !== outDim * inDim) {
      throw new PolicyValidationError(
        'invalid_layer_weights',
        `Policy layer ${l} weight length ${weight.length} != ${outDim * inDim}`
      );
    }
    if (bias.length !== outDim) {
      throw new PolicyValidationError(
        'invalid_layer_biases',
        `Policy layer ${l} bias length ${bias.length} != ${outDim}`
      );
    }
    if (!isArrayAllFinite(weight)) {
      throw new PolicyValidationError('non_finite_weights', `Policy layer ${l} contains non-finite weights`);
    }
    if (!isArrayAllFinite(bias)) {
      throw new PolicyValidationError('non_finite_biases', `Policy layer ${l} contains non-finite biases`);
    }
    layers.push({
      name: hasOwn(rawLayer, 'name') ? String(rawLayer.name || `layer_${l}`) : `layer_${l}`,
      inDim,
      outDim,
      activation,
      weight,
      bias,
    });
    expectedIn = outDim;
  }
  if (expectedIn !== actionDim) {
    throw new PolicyValidationError(
      'layer_dim_mismatch',
      `Policy final output dim ${expectedIn} != action_dim ${actionDim}`
    );
  }

  const qLow = quality.toLowerCase();
  const isUntrained =
    qLow.includes('untrained') || qLow.includes('smoke') || trainingSteps < ANTHRO_MIN_TRAINED_STEPS;

  return {
    schema: String(obj.schema),
    robotId: hasOwn(obj, 'robot_id') && obj.robot_id ? String(obj.robot_id) : 'anthro-01',
    task,
    quality,
    trainingSteps,
    isUntrained,
    simulationOnly: true,
    physicsXmlSha256,
    disclaimer: hasOwn(obj, 'disclaimer') && typeof obj.disclaimer === 'string' ? obj.disclaimer : '',
    obsDim,
    actionDim,
    obsClip,
    actionSquash,
    obsMean,
    obsStd,
    layers,
  };
}

function evaluateAnthroPolicy(policy, obsIn) {
  const { obsDim, actionDim, obsMean, obsStd, obsClip, actionSquash, layers } = policy;
  let x = new Float32Array(obsDim);
  for (let i = 0; i < obsDim; i += 1) {
    const raw = i < obsIn.length ? Number(obsIn[i]) : 0.0;
    let norm = Number.isFinite(raw) ? (raw - obsMean[i]) / obsStd[i] : 0.0;
    if (!Number.isFinite(norm)) {
      norm = 0.0;
    } else if (norm > obsClip) {
      norm = obsClip;
    } else if (norm < -obsClip) {
      norm = -obsClip;
    }
    x[i] = norm;
  }

  for (let l = 0; l < layers.length; l += 1) {
    const layer = layers[l];
    const { inDim, outDim, activation, weight, bias } = layer;
    const y = new Float32Array(outDim);
    for (let o = 0; o < outDim; o += 1) {
      let acc = bias[o];
      const rowOffset = o * inDim;
      for (let i = 0; i < inDim; i += 1) {
        acc += weight[rowOffset + i] * x[i];
      }
      if (activation === 'tanh') {
        acc = Math.tanh(acc);
      } else if (activation === 'relu') {
        acc = acc > 0.0 ? acc : 0.0;
      }
      y[o] = acc;
    }
    x = y;
  }

  const out = new Float32Array(actionDim);
  for (let i = 0; i < actionDim; i += 1) {
    let val = Number.isFinite(x[i]) ? x[i] : 0.0;
    if (actionSquash === 'clip_0_1') {
      if (val < 0.0) val = 0.0;
      else if (val > 1.0) val = 1.0;
    }
    out[i] = val;
  }
  return out;
}

function buildAnthroObservation(m, d, phase) {
  const obs = anthroObsBuf;
  const fullBid = anthroBodyIds.fullBody >= 1 ? anthroBodyIds.fullBody : 1;
  let comZ = d.subtree_com ? Number(d.subtree_com[fullBid * 3 + 2] || 0.0) : 0.0;
  let comVx = 0.0;
  let comVy = 0.0;
  let comVz = 0.0;

  if (typeof mujoco.mj_subtreeVel === 'function' && d.subtree_linvel) {
    mujoco.mj_subtreeVel(m, d);
    comZ = Number(d.subtree_com[fullBid * 3 + 2] || 0.0);
    comVx = Number(d.subtree_linvel[fullBid * 3 + 0] || 0.0);
    comVy = Number(d.subtree_linvel[fullBid * 3 + 1] || 0.0);
    comVz = Number(d.subtree_linvel[fullBid * 3 + 2] || 0.0);
  } else if (m.body_subtreemass && d.cvel && d.xipos && d.subtree_com) {
    // Mass-weighted whole-body COM linear velocity normalized by model.body_subtreemass[1].
    const totalMass = Math.max(1e-8, Number(m.body_subtreemass[fullBid] || 1.0));
    const cx = Number(d.subtree_com[fullBid * 3 + 0] || 0.0);
    const cy = Number(d.subtree_com[fullBid * 3 + 1] || 0.0);
    const cz = Number(d.subtree_com[fullBid * 3 + 2] || 0.0);
    comZ = cz;
    for (let b = 1; b < m.nbody; b += 1) {
      const mass = Number(m.body_mass[b] || 0.0);
      const cOff = b * 6;
      const wx = Number(d.cvel[cOff + 0] || 0.0);
      const wy = Number(d.cvel[cOff + 1] || 0.0);
      const wz = Number(d.cvel[cOff + 2] || 0.0);
      const lx = Number(d.cvel[cOff + 3] || 0.0);
      const ly = Number(d.cvel[cOff + 4] || 0.0);
      const lz = Number(d.cvel[cOff + 5] || 0.0);
      const xOff = b * 3;
      const rx = Number(d.xipos[xOff + 0] || 0.0) - cx;
      const ry = Number(d.xipos[xOff + 1] || 0.0) - cy;
      const rz = Number(d.xipos[xOff + 2] || 0.0) - cz;
      comVx += mass * (lx + (wy * rz - wz * ry));
      comVy += mass * (ly + (wz * rx - wx * rz));
      comVz += mass * (lz + (wx * ry - wy * rx));
    }
    comVx /= totalMass;
    comVy /= totalMass;
    comVz /= totalMass;
  }

  let k = 0;
  for (let i = 2; i < 129; i += 1) {
    obs[k++] = d.qpos[i];
  }
  for (let i = 0; i < 128; i += 1) {
    obs[k++] = d.qvel[i];
  }
  for (let i = 0; i < ANTHRO_ACTION_DIM; i += 1) {
    obs[k++] = d.actuator_length[i];
  }
  for (let i = 0; i < ANTHRO_ACTION_DIM; i += 1) {
    obs[k++] = d.actuator_velocity[i];
  }
  for (let i = 0; i < ANTHRO_ACTION_DIM; i += 1) {
    obs[k++] = d.act[i];
  }

  obs[k++] = comZ;
  obs[k++] = comVx;
  obs[k++] = comVy;
  obs[k++] = comVz;

  const calcnR = anthroBodyIds.calcnR;
  const calcnL = anthroBodyIds.calcnL;
  const toesR = anthroBodyIds.toesR;
  const toesL = anthroBodyIds.toesL;
  obs[k++] = calcnR >= 0 ? d.xpos[calcnR * 3 + 2] : 0.0;
  obs[k++] = calcnL >= 0 ? d.xpos[calcnL * 3 + 2] : 0.0;
  obs[k++] = toesR >= 0 ? d.xpos[toesR * 3 + 2] : 0.0;
  obs[k++] = toesL >= 0 ? d.xpos[toesL * 3 + 2] : 0.0;

  const sd = d.sensordata;
  const rTouch =
    (sd && anthroTouchSensorAdr.rFoot < sd.length ? Number(sd[anthroTouchSensorAdr.rFoot] || 0.0) : 0.0) +
    (sd && anthroTouchSensorAdr.rToes < sd.length ? Number(sd[anthroTouchSensorAdr.rToes] || 0.0) : 0.0);
  const lTouch =
    (sd && anthroTouchSensorAdr.lFoot < sd.length ? Number(sd[anthroTouchSensorAdr.lFoot] || 0.0) : 0.0) +
    (sd && anthroTouchSensorAdr.lToes < sd.length ? Number(sd[anthroTouchSensorAdr.lToes] || 0.0) : 0.0);
  obs[k++] = rTouch > ANTHRO_CONTACT_THRESHOLD_N ? 1.0 : 0.0;
  obs[k++] = lTouch > ANTHRO_CONTACT_THRESHOLD_N ? 1.0 : 0.0;

  const angle = 2.0 * Math.PI * finiteOr(phase, 0.0);
  obs[k++] = Math.sin(angle);
  obs[k++] = Math.cos(angle);

  for (let i = 0; i < ANTHRO_OBS_DIM; i += 1) {
    const v = obs[i];
    if (Number.isNaN(v)) {
      obs[i] = 0.0;
    } else if (v === Infinity || v > ANTHRO_OBS_BOUND) {
      obs[i] = ANTHRO_OBS_BOUND;
    } else if (v === -Infinity || v < -ANTHRO_OBS_BOUND) {
      obs[i] = -ANTHRO_OBS_BOUND;
    }
  }
  return obs;
}

function resetAnthroDataToStanding(mod, m, d, standingOverride) {
  mod.mj_resetData(m, d);
  if (standingOverride && standingOverride.length === m.nq) {
    anthroStandingQpos = Float64Array.from(standingOverride);
  }
  if (anthroStandingQpos && anthroStandingQpos.length === m.nq) {
    for (let i = 0; i < m.nq; i += 1) {
      d.qpos[i] = anthroStandingQpos[i];
    }
  }
  if (d.qvel) d.qvel.fill(0.0);
  if (d.act) d.act.fill(0.0);
  if (d.ctrl) d.ctrl.fill(0.0);
  mod.mj_forward(m, d);
  anthroStepCount = 0;
}

async function handleLoadAnthro(msg) {
  const reqId = Number(msg.reqId || 0);
  const resolvedHref = validateSameOriginRelativeUrl(msg.xmlUrl || './anthro/anthro01_physics.xml');
  const expectedSha = String(msg.expectedSha256 || '').trim().toLowerCase();
  if (!/^[0-9a-f]{64}$/.test(expectedSha)) {
    throw new Error('loadAnthro requires a valid 64-char hex expectedSha256');
  }

  const mod = await ensureMujoco();
  const resp = await fetch(resolvedHref, { cache: 'no-cache', credentials: 'same-origin' });
  if (!resp.ok) {
    throw new Error(`loadAnthro failed to fetch ${resolvedHref}: HTTP ${resp.status}`);
  }
  const bytes = new Uint8Array(await resp.arrayBuffer());
  const actualSha = await computeSha256Hex(bytes);
  if (actualSha !== expectedSha) {
    throw new Error(`loadAnthro SHA-256 mismatch: expected ${expectedSha}, got ${actualSha}`);
  }

  const xmlText = new TextDecoder('utf-8').decode(bytes);
  const compiledModel = compileAnthroXmlToVfs(mod, xmlText);
  let compiledData = null;
  try {
    compiledData = new mod.MjData(compiledModel);
    mod.mj_forward(compiledModel, compiledData);
  } catch (err) {
    if (compiledData) {
      try {
        compiledData.delete();
      } catch (_) {
        // Ignore cleanup errors.
      }
    }
    if (compiledModel) {
      try {
        compiledModel.delete();
      } catch (_) {
        // Ignore cleanup errors.
      }
    }
    throw err;
  }

  const prevXmlSha = anthroXmlSha256;
  disposeAnthroState();
  anthroModel = compiledModel;
  anthroData = compiledData;
  anthroXmlSha256 = actualSha;

  const xmlShaChanged = Boolean(prevXmlSha && prevXmlSha !== actualSha);
  if (xmlShaChanged) {
    anthroPolicy = null;
    anthroActivePolicyId = '';
    for (const [pid, pol] of Array.from(anthroUploadedPolicies.entries())) {
      if (pol && pol.physicsXmlSha256 && pol.physicsXmlSha256 !== actualSha) {
        anthroUploadedPolicies.delete(pid);
      }
    }
  }

  const objBody = getObjTypeValue(mod.mjtObj && mod.mjtObj.mjOBJ_BODY, 1);
  const objJoint = getObjTypeValue(mod.mjtObj && mod.mjtObj.mjOBJ_JOINT, 3);
  const objTendon = getObjTypeValue(mod.mjtObj && mod.mjtObj.mjOBJ_TENDON, 18);
  const objAct = getObjTypeValue(mod.mjtObj && mod.mjtObj.mjOBJ_ACTUATOR, 19);
  const objSensor = getObjTypeValue(mod.mjtObj && mod.mjtObj.mjOBJ_SENSOR, 20);

  anthroTendonNames = [];
  for (let t = 0; t < anthroModel.ntendon; t += 1) {
    const tname =
      typeof mod.mj_id2name === 'function' ? String(mod.mj_id2name(anthroModel, objTendon, t) || '') : '';
    anthroTendonNames.push(tname);
  }

  anthroActuatorNameToIdx = new Map();
  for (let a = 0; a < anthroModel.nu; a += 1) {
    const aname =
      typeof mod.mj_id2name === 'function' ? String(mod.mj_id2name(anthroModel, objAct, a) || '') : '';
    if (aname) {
      anthroActuatorNameToIdx.set(aname, a);
    }
  }

  anthroKeyJointQposAdr = {};
  for (const [alias, jname] of Object.entries(ANTHRO_KEY_JOINTS)) {
    const jid = Number(mod.mj_name2id(anthroModel, objJoint, jname));
    if (jid >= 0 && anthroModel.jnt_qposadr && jid < anthroModel.jnt_qposadr.length) {
      anthroKeyJointQposAdr[alias] = Number(anthroModel.jnt_qposadr[jid]);
    } else {
      anthroKeyJointQposAdr[alias] = -1;
    }
  }

  anthroBodyIds = {
    fullBody: Math.max(1, Number(mod.mj_name2id(anthroModel, objBody, 'Full Body'))),
    calcnR: Number(mod.mj_name2id(anthroModel, objBody, 'calcn_r')),
    calcnL: Number(mod.mj_name2id(anthroModel, objBody, 'calcn_l')),
    toesR: Number(mod.mj_name2id(anthroModel, objBody, 'toes_r')),
    toesL: Number(mod.mj_name2id(anthroModel, objBody, 'toes_l')),
  };

  const resolveSensorAdr = (sname, fallback) => {
    const sid = Number(mod.mj_name2id(anthroModel, objSensor, sname));
    if (sid >= 0 && anthroModel.sensor_adr && sid < anthroModel.sensor_adr.length) {
      return Number(anthroModel.sensor_adr[sid]);
    }
    return fallback;
  };
  anthroTouchSensorAdr = {
    rFoot: resolveSensorAdr('r_foot', 318),
    rToes: resolveSensorAdr('r_toes', 319),
    lFoot: resolveSensorAdr('l_foot', 320),
    lToes: resolveSensorAdr('l_toes', 321),
  };

  let parsedGroups = msg.muscleGroups;
  if (typeof parsedGroups === 'string' && parsedGroups.trim().length > 0) {
    try {
      parsedGroups = JSON.parse(parsedGroups);
    } catch (_) {
      parsedGroups = {};
    }
  }
  anthroMuscleGroups = indexAnthroMuscleGroups(parsedGroups);

  let standingArr = msg.standingQpos;
  if (typeof standingArr === 'string' && standingArr.trim().length > 0) {
    try {
      standingArr = JSON.parse(standingArr);
    } catch (_) {
      standingArr = null;
    }
  }
  if (standingArr && standingArr.length === anthroModel.nq) {
    anthroStandingQpos = Float64Array.from(standingArr);
  } else if (anthroModel.qpos0 && anthroModel.qpos0.length === anthroModel.nq) {
    anthroStandingQpos = Float64Array.from(anthroModel.qpos0);
  } else {
    anthroStandingQpos = new Float64Array(anthroModel.nq);
    if (anthroModel.nq >= 4) anthroStandingQpos[3] = 1.0;
  }

  resetAnthroDataToStanding(mod, anthroModel, anthroData, null);
  const { totalWrapPoints } = extractAnthroWraps(anthroModel, anthroData);

  self.postMessage({
    type: 'anthroLoaded',
    reqId,
    ok: true,
    nbody: Number(anthroModel.nbody),
    njnt: Number(anthroModel.njnt),
    nq: Number(anthroModel.nq),
    nv: Number(anthroModel.nv),
    nu: Number(anthroModel.nu),
    ntendon: Number(anthroModel.ntendon),
    nwrapMax: Number(anthroModel.nwrap || 0),
    totalWrapPoints,
    sha256: actualSha,
    xmlShaChanged,
    mujocoVersion,
    tendonNames: anthroTendonNames,
    jointAngles: extractAnthroKeyJointAngles(anthroData),
  });
}

async function handleAnthroKinematics(msg) {
  const reqId = Number(msg.reqId || 0);
  const epoch = msg.epoch != null ? Number(msg.epoch) : -1;
  await ensureMujoco();
  if (!anthroModel || !anthroData) {
    throw new Error('anthroKinematics called before loadAnthro');
  }
  let qposIn = msg.qpos;
  if (typeof qposIn === 'string' && qposIn.trim().length > 0) {
    qposIn = JSON.parse(qposIn);
  }
  if (qposIn && qposIn.length >= anthroModel.nq) {
    for (let i = 0; i < anthroModel.nq; i += 1) {
      anthroData.qpos[i] = finiteOr(qposIn[i], anthroData.qpos[i]);
    }
  }
  mujoco.mj_fwdPosition(anthroModel, anthroData);
  const { wrapPoints, wrapCounts, actLengths, totalWrapPoints } = extractAnthroWraps(
    anthroModel,
    anthroData
  );

  self.postMessage(
    {
      type: 'anthroKinematics',
      reqId,
      epoch,
      ok: true,
      ntendon: Number(anthroModel.ntendon),
      nu: Number(anthroModel.nu),
      totalWrapPoints,
      wrapPoints,
      wrapCounts,
      actLengths,
    },
    [wrapPoints.buffer, wrapCounts.buffer, actLengths.buffer]
  );
}

async function handleLoadPolicy(msg) {
  const reqId = Number(msg.reqId || 0);
  const reqPolicyId = typeof msg.policyId === 'string' ? msg.policyId.trim() : '';
  try {
    let parsed = null;
    if (
      reqPolicyId &&
      msg.policyJson === undefined &&
      msg.policy === undefined &&
      anthroUploadedPolicies.has(reqPolicyId)
    ) {
      parsed = anthroUploadedPolicies.get(reqPolicyId);
      if (parsed && parsed.physicsXmlSha256 && anthroXmlSha256 && parsed.physicsXmlSha256 !== anthroXmlSha256) {
        throw new PolicyValidationError(
          'physics_hash_mismatch',
          `Cached policy '${reqPolicyId}' physics_xml_sha256 mismatches active XML`
        );
      }
    } else {
      parsed = parseAnthroPolicy(msg.policyJson !== undefined ? msg.policyJson : msg.policy, {
        expectedPhysicsSha256: msg.expectedPhysicsSha256 || anthroXmlSha256,
        defaultQuality: reqPolicyId === 'smoke_untrained' ? 'smoke_untrained' : 'custom_uploaded',
      });
    }
    anthroPolicy = parsed;
    anthroActivePolicyId = reqPolicyId || parsed.quality;
    self.postMessage({
      type: 'policyLoaded',
      reqId,
      ok: true,
      policyId: anthroActivePolicyId,
      schema: parsed.schema,
      robotId: parsed.robotId,
      task: parsed.task,
      quality: parsed.quality,
      trainingSteps: parsed.trainingSteps,
      isUntrained: Boolean(parsed.isUntrained),
      simulationOnly: true,
      obsDim: parsed.obsDim,
      actionDim: parsed.actionDim,
      physicsXmlSha256: parsed.physicsXmlSha256,
      layerCount: parsed.layers.length,
    });
  } catch (err) {
    // Non-destructive failure: never mutate active policy or drop Motor Lab to fallback.
    const reason =
      err && typeof err === 'object' && typeof err.reason === 'string'
        ? err.reason
        : 'invalid_policy';
    const errMsg = err && err.message ? String(err.message) : String(err || 'invalid_policy');
    self.postMessage({
      type: 'policyRejected',
      reqId,
      ok: false,
      policyId: reqPolicyId,
      reason,
      error: errMsg,
    });
  }
}

async function handleRegisterUploadedPolicy(msg) {
  const reqId = Number(msg.reqId || 0);
  const cleanId = typeof msg.policyId === 'string' ? msg.policyId.trim() : '';
  const activate = msg.activate !== false;
  try {
    if (!POLICY_ID_RE.test(cleanId)) {
      throw new PolicyValidationError(
        'invalid_policy_id',
        'Policy ID must be 1..64 ASCII characters matching [A-Za-z0-9_.-]'
      );
    }
    if (RESERVED_POLICY_IDS.has(cleanId.toLowerCase())) {
      throw new PolicyValidationError(
        'reserved_policy_id',
        `Policy ID '${cleanId}' is reserved for built-in modes`
      );
    }
    if (!anthroUploadedPolicies.has(cleanId) && anthroUploadedPolicies.size >= MAX_UPLOADED_POLICIES) {
      throw new PolicyValidationError(
        'too_many_uploaded_policies',
        `Maximum ${MAX_UPLOADED_POLICIES} uploaded policies reached`
      );
    }
    const rawInput = msg.policyJson !== undefined ? msg.policyJson : msg.policy;
    const parsed = parseAnthroPolicy(rawInput, {
      expectedPhysicsSha256: msg.expectedPhysicsSha256 || anthroXmlSha256,
      defaultQuality: 'custom_uploaded',
    });
    // Fail-closed: only mutate uploaded policy registry after every validation check succeeds.
    anthroUploadedPolicies.set(cleanId, parsed);
    if (activate) {
      anthroPolicy = parsed;
      anthroActivePolicyId = cleanId;
    }
    self.postMessage({
      type: 'policyRegistered',
      reqId,
      ok: true,
      activated: activate,
      policyId: cleanId,
      schema: parsed.schema,
      robotId: parsed.robotId,
      task: parsed.task,
      quality: parsed.quality,
      trainingSteps: parsed.trainingSteps,
      isUntrained: Boolean(parsed.isUntrained),
      simulationOnly: true,
      obsDim: parsed.obsDim,
      actionDim: parsed.actionDim,
      physicsXmlSha256: parsed.physicsXmlSha256,
      layerCount: parsed.layers.length,
    });
  } catch (err) {
    // Never mutate active policy, Anthro-01 model, or M3 soft-contact bench state on rejection.
    const reason =
      err && typeof err === 'object' && typeof err.reason === 'string'
        ? err.reason
        : 'invalid_policy';
    const errMsg = err && err.message ? String(err.message) : String(err || 'invalid_policy');
    self.postMessage({
      type: 'policyRegistered',
      reqId,
      ok: false,
      activated: false,
      policyId: cleanId,
      reason,
      error: errMsg,
    });
  }
}

async function handleRunPolicyCheck(msg) {
  const reqId = Number(msg.reqId || 0);
  if (!anthroPolicy) {
    throw new Error('runPolicyCheck called before loadPolicy');
  }
  let obsIn = msg.obs;
  if (typeof obsIn === 'string' && obsIn.trim().length > 0) {
    obsIn = JSON.parse(obsIn);
  }
  if (!obsIn || obsIn.length !== anthroPolicy.obsDim) {
    throw new Error(
      `runPolicyCheck requires obs length ${anthroPolicy.obsDim}, got ${obsIn ? obsIn.length : 0}`
    );
  }
  const action = evaluateAnthroPolicy(anthroPolicy, obsIn);
  self.postMessage(
    {
      type: 'policyCheck',
      reqId,
      ok: true,
      actionDim: action.length,
      action,
    },
    [action.buffer]
  );
}

async function handleAnthroPhysics(msg) {
  const reqId = Number(msg.reqId || 0);
  const epoch = msg.epoch != null ? Number(msg.epoch) : -1;
  await ensureMujoco();
  if (!anthroModel || !anthroData) {
    throw new Error('anthroPhysics called before loadAnthro');
  }

  const steps = clamp(Math.round(finiteOr(msg.steps, 50)), MIN_SUBSTEPS, MAX_SUBSTEPS);
  const doWeld = msg.pelvisWeld !== false;
  const usePolicy = Boolean(msg.usePolicy);
  const resetToStanding = Boolean(msg.resetToStanding);
  const basePhase = finiteOr(msg.phase, 0.0);

  const reqPolicyId = typeof msg.policyId === 'string' ? msg.policyId.trim() : '';
  if (usePolicy) {
    if (reqPolicyId) {
      if (anthroUploadedPolicies.has(reqPolicyId)) {
        anthroPolicy = anthroUploadedPolicies.get(reqPolicyId);
        anthroActivePolicyId = reqPolicyId;
      } else if (reqPolicyId !== anthroActivePolicyId) {
        throw new Error(
          `anthroPhysics requested policy '${reqPolicyId}' is not loaded (active='${anthroActivePolicyId}')`
        );
      }
    }
    if (!anthroPolicy) {
      throw new Error('anthroPhysics with usePolicy=true called before loadPolicy');
    }
  }

  if (resetToStanding) {
    resetAnthroDataToStanding(mujoco, anthroModel, anthroData, null);
  }

  const nu = Number(anthroModel.nu);
  const manualCtrl = new Float64Array(nu);
  if (!usePolicy) {
    if (msg.flatCtrl && msg.flatCtrl.length > 0) {
      const nCopy = Math.min(nu, msg.flatCtrl.length);
      for (let i = 0; i < nCopy; i += 1) {
        manualCtrl[i] = clamp(finiteOr(msg.flatCtrl[i], 0.0), 0.0, 1.0);
      }
    } else if (msg.groupExcitations && typeof msg.groupExcitations === 'object') {
      for (const [grpName, rawExc] of Object.entries(msg.groupExcitations)) {
        const exc = clamp(finiteOr(rawExc, 0.0), 0.0, 1.0);
        if (exc <= 0.0) continue;
        const grpIndices = anthroMuscleGroups[grpName];
        if (grpIndices && grpIndices.length > 0) {
          for (let i = 0; i < grpIndices.length; i += 1) {
            const aid = grpIndices[i];
            if (exc > manualCtrl[aid]) {
              manualCtrl[aid] = exc;
            }
          }
        } else if (anthroActuatorNameToIdx.has(grpName)) {
          const aid = anthroActuatorNameToIdx.get(grpName);
          if (exc > manualCtrl[aid]) {
            manualCtrl[aid] = exc;
          }
        }
      }
    }
    for (let i = 0; i < nu; i += 1) {
      anthroData.ctrl[i] = manualCtrl[i];
    }
  }

  const dt = anthroModel.opt ? Math.max(1e-5, Number(anthroModel.opt.timestep || 0.002)) : 0.002;
  let allFiniteOk = true;
  let peakForce = 0.0;
  let stepsCompleted = 0;

  const t0 = performance.now();
  for (let s = 0; s < steps; s += 1) {
    if (usePolicy && anthroPolicy && (anthroStepCount % ANTHRO_POLICY_FRAME_SKIP === 0 || s === 0)) {
      const stepPhase = basePhase;
      const obsVec = buildAnthroObservation(anthroModel, anthroData, stepPhase);
      const actionVec = evaluateAnthroPolicy(anthroPolicy, obsVec);
      for (let i = 0; i < nu; i += 1) {
        anthroData.ctrl[i] = actionVec[i];
      }
    }

    if (doWeld && anthroStandingQpos) {
      for (let k = 0; k < 7; k += 1) {
        anthroData.qpos[k] = anthroStandingQpos[k];
      }
      for (let k = 0; k < 6; k += 1) {
        anthroData.qvel[k] = 0.0;
      }
    }

    mujoco.mj_step(anthroModel, anthroData);

    if (doWeld && anthroStandingQpos) {
      for (let k = 0; k < 7; k += 1) {
        anthroData.qpos[k] = anthroStandingQpos[k];
      }
      for (let k = 0; k < 6; k += 1) {
        anthroData.qvel[k] = 0.0;
      }
    }

    stepsCompleted += 1;
    anthroStepCount += 1;

    if (
      !isArrayAllFinite(anthroData.qpos) ||
      !isArrayAllFinite(anthroData.qvel) ||
      !isArrayAllFinite(anthroData.act) ||
      !isArrayAllFinite(anthroData.actuator_force)
    ) {
      allFiniteOk = false;
      break;
    }

    const aForce = anthroData.actuator_force;
    for (let i = 0; i < nu; i += 1) {
      const fAbs = Math.abs(aForce[i]);
      if (fAbs > peakForce) {
        peakForce = fAbs;
      }
    }
  }

  if (doWeld) {
    mujoco.mj_fwdPosition(anthroModel, anthroData);
  }
  const elapsedMs = performance.now() - t0;
  const realtimeRatio = (stepsCompleted * dt * 1000.0) / Math.max(elapsedMs, 0.01);

  let actSum = 0.0;
  const activations = new Float32Array(nu);
  for (let i = 0; i < nu; i += 1) {
    const aVal = clamp(finiteOr(anthroData.act[i], 0.0), 0.0, 1.0);
    activations[i] = aVal;
    actSum += aVal;
  }
  const meanActivation = nu > 0 ? actSum / nu : 0.0;

  const qpos = new Float32Array(anthroModel.nq);
  for (let i = 0; i < anthroModel.nq; i += 1) {
    qpos[i] = anthroData.qpos[i];
  }

  const { wrapPoints, wrapCounts, actLengths, totalWrapPoints } = extractAnthroWraps(
    anthroModel,
    anthroData
  );
  const jointAngles = extractAnthroKeyJointAngles(anthroData);

  self.postMessage(
    {
      type: 'anthroPhysics',
      reqId,
      epoch,
      ok: true,
      stepsRequested: steps,
      stepsCompleted,
      totalSteps: anthroStepCount,
      dt,
      elapsedMs: roundTo(elapsedMs, 3),
      realtimeRatio: roundTo(realtimeRatio, 4),
      allFinite: allFiniteOk,
      peakForceN: roundTo(peakForce, 3),
      meanActivation: roundTo(meanActivation, 4),
      jointAngles,
      ntendon: Number(anthroModel.ntendon),
      nu,
      totalWrapPoints,
      mujocoVersion,
      policyId: usePolicy ? anthroActivePolicyId : '',
      qpos,
      activations,
      wrapPoints,
      wrapCounts,
      actLengths,
    },
    [
      qpos.buffer,
      activations.buffer,
      wrapPoints.buffer,
      wrapCounts.buffer,
      actLengths.buffer,
    ]
  );
}

async function handleResetAnthro(msg) {
  const reqId = Number(msg.reqId || 0);
  const epoch = msg.epoch != null ? Number(msg.epoch) : -1;
  await ensureMujoco();
  if (!anthroModel || !anthroData) {
    throw new Error('resetAnthro called before loadAnthro');
  }
  let standingOverride = msg.standingQpos;
  if (typeof standingOverride === 'string' && standingOverride.trim().length > 0) {
    try {
      standingOverride = JSON.parse(standingOverride);
    } catch (_) {
      standingOverride = null;
    }
  }
  resetAnthroDataToStanding(mujoco, anthroModel, anthroData, standingOverride);

  const nu = Number(anthroModel.nu);
  const qpos = new Float32Array(anthroModel.nq);
  for (let i = 0; i < anthroModel.nq; i += 1) {
    qpos[i] = anthroData.qpos[i];
  }
  const activations = new Float32Array(nu);
  const { wrapPoints, wrapCounts, actLengths, totalWrapPoints } = extractAnthroWraps(
    anthroModel,
    anthroData
  );
  const jointAngles = extractAnthroKeyJointAngles(anthroData);

  self.postMessage(
    {
      type: 'anthroReset',
      reqId,
      epoch,
      ok: true,
      totalSteps: 0,
      allFinite: true,
      peakForceN: 0.0,
      meanActivation: 0.0,
      jointAngles,
      ntendon: Number(anthroModel.ntendon),
      nu,
      totalWrapPoints,
      mujocoVersion,
      policyId: anthroActivePolicyId || '',
      qpos,
      activations,
      wrapPoints,
      wrapCounts,
      actLengths,
    },
    [
      qpos.buffer,
      activations.buffer,
      wrapPoints.buffer,
      wrapCounts.buffer,
      actLengths.buffer,
    ]
  );
}

async function handleDisposeAnthro(msg) {
  const reqId = Number(msg.reqId || 0);
  disposeAnthroState();
  anthroPolicy = null;
  anthroActivePolicyId = '';
  anthroUploadedPolicies.clear();
  self.postMessage({
    type: 'anthroDisposed',
    reqId,
    ok: true,
  });
}

async function dispatchMessage(msg) {
  if (!msg || typeof msg !== 'object') {
    return;
  }
  switch (msg.type) {
    case 'loadBench':
      await handleLoadBench(msg);
      break;
    case 'setCommand':
      await handleSetCommand(msg);
      break;
    case 'stepBench':
      await handleStepBench(msg);
      break;
    case 'resetBench':
      await handleResetBench(msg);
      break;
    case 'loadAnthro':
      await handleLoadAnthro(msg);
      break;
    case 'anthroKinematics':
      await handleAnthroKinematics(msg);
      break;
    case 'loadPolicy':
      await handleLoadPolicy(msg);
      break;
    case 'registerUploadedPolicy':
    case 'register_uploaded_policy':
    case 'anthro_register_policy':
      await handleRegisterUploadedPolicy(msg);
      break;
    case 'runPolicyCheck':
      await handleRunPolicyCheck(msg);
      break;
    case 'anthroPhysics':
      await handleAnthroPhysics(msg);
      break;
    case 'resetAnthro':
      await handleResetAnthro(msg);
      break;
    case 'disposeAnthro':
      await handleDisposeAnthro(msg);
      break;
    case 'dispose':
      disposeBench();
      disposeAnthroState();
      anthroPolicy = null;
      anthroActivePolicyId = '';
      anthroUploadedPolicies.clear();
      if (contactForceBuf) {
        try {
          contactForceBuf.delete();
        } catch (_) {
          // Ignore cleanup errors.
        }
        contactForceBuf = null;
      }
      break;
    default:
      break;
  }
}

self.onmessage = (event) => {
  const payload = event ? event.data : null;
  const isAnthroMsg = Boolean(payload && typeof payload === 'object' && ANTHRO_MESSAGE_TYPES.has(payload.type));
  const reqId = payload && typeof payload === 'object' ? Number(payload.reqId || 0) : 0;
  messageQueue = messageQueue
    .then(() => dispatchMessage(payload))
    .catch((err) => {
      const message = err && err.message ? String(err.message) : String(err || 'mujoco_worker_error');
      if (isAnthroMsg) {
        self.postMessage({
          type: 'anthroError',
          reqId,
          message,
        });
      } else {
        self.postMessage({
          type: 'error',
          message,
        });
      }
    });
};
