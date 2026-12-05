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
    mujocoVersion,
    statusText: `MuJoCo ${mujocoVersion} WASM Worker Active`,
  });
  self.postMessage({
    type: 'snapshot',
    snapshot: buildSnapshot(true),
  });
}

async function handleSetCommand(msg) {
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
  const substeps = clamp(
    Math.round(finiteOr(msg.substeps, activeSpec.substeps_per_tick || 25)),
    MIN_SUBSTEPS,
    MAX_SUBSTEPS
  );

  lastCommand = { targetForceN, positionMm, speed, compliance };

  applyMaterialAndDampingTuning(compliance, speed);
  applyActuatorControls(targetForceN, positionMm);

  for (let s = 0; s < substeps; s += 1) {
    mujoco.mj_step(model, data);
    if (
      !isArrayAllFinite(data.qpos) ||
      !isArrayAllFinite(data.qvel) ||
      !isArrayAllFinite(data.sensordata)
    ) {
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

function decodeFloat32Base64(b64) {
  const raw = atob(String(b64 || ''));
  const len = raw.length;
  if (len % 4 !== 0) {
    throw new Error(`Invalid base64 Float32 byte length: ${len}`);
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

function parseAnthroPolicy(policyInput) {
  let obj = null;
  if (policyInput && typeof policyInput === 'object') {
    obj = policyInput;
  } else if (typeof policyInput === 'string' && policyInput.trim().length > 0) {
    obj = JSON.parse(policyInput);
  }
  if (!obj || typeof obj !== 'object') {
    throw new Error('loadPolicy requires a JSON policy object or string');
  }
  if (String(obj.schema || '') !== 'humanoid-robotics/anthro-policy/1') {
    throw new Error(`Unsupported policy schema: ${String(obj.schema || '')}`);
  }
  const obsDim = Number(obj.obs_dim || 0);
  const actionDim = Number(obj.action_dim || 0);
  if (obsDim !== ANTHRO_OBS_DIM || actionDim !== ANTHRO_ACTION_DIM) {
    throw new Error(`Unexpected policy dims: obs_dim=${obsDim}, action_dim=${actionDim}`);
  }
  if (!Array.isArray(obj.obs_mean) || obj.obs_mean.length !== obsDim) {
    throw new Error('Policy obs_mean length mismatch');
  }
  if (!Array.isArray(obj.obs_std) || obj.obs_std.length !== obsDim) {
    throw new Error('Policy obs_std length mismatch');
  }
  if (!Array.isArray(obj.layers) || obj.layers.length === 0) {
    throw new Error('Policy missing layers');
  }

  const obsMean = new Float32Array(obsDim);
  const obsStd = new Float32Array(obsDim);
  for (let i = 0; i < obsDim; i += 1) {
    const rawMean = Number(obj.obs_mean[i]);
    const rawStd = Number(obj.obs_std[i]);
    if (!Number.isFinite(rawMean)) {
      throw new Error(`Policy obs_mean[${i}] is non-finite`);
    }
    if (!Number.isFinite(rawStd)) {
      throw new Error(`Policy obs_std[${i}] is non-finite`);
    }
    obsMean[i] = rawMean;
    obsStd[i] = Math.max(rawStd, ANTHRO_OBS_STD_FLOOR);
  }
  const obsClip = Math.max(0.0, finiteOr(obj.obs_clip, 10.0));
  let actionSquash = 'none';
  if (obj.action_squash !== null && obj.action_squash !== undefined) {
    if (typeof obj.action_squash !== 'string') {
      throw new Error(`Unsupported policy action_squash: ${String(obj.action_squash)}`);
    }
    const cleanSquash = obj.action_squash.trim().toLowerCase();
    if (cleanSquash !== 'clip_0_1' && cleanSquash !== 'none') {
      throw new Error(`Unsupported policy action_squash: ${obj.action_squash}`);
    }
    actionSquash = cleanSquash;
  }

  const layers = [];
  let expectedIn = obsDim;
  for (let l = 0; l < obj.layers.length; l += 1) {
    const rawLayer = obj.layers[l];
    if (!rawLayer || typeof rawLayer !== 'object') {
      throw new Error(`Policy layer ${l} must be an object`);
    }
    const inDim = Number(rawLayer.in_dim || 0);
    const outDim = Number(rawLayer.out_dim || 0);
    if (typeof rawLayer.activation !== 'string') {
      throw new Error(`Policy layer ${l} missing activation`);
    }
    const activation = rawLayer.activation.trim().toLowerCase();
    if (activation !== 'tanh' && activation !== 'relu' && activation !== 'linear') {
      throw new Error(`Policy layer ${l} unsupported activation: ${rawLayer.activation}`);
    }
    if (inDim !== expectedIn || outDim <= 0) {
      throw new Error(`Policy layer ${l} dimension mismatch: ${inDim}->${outDim} (expected in=${expectedIn})`);
    }
    const weight = decodeFloat32Base64(rawLayer.weight_f32_b64);
    const bias = decodeFloat32Base64(rawLayer.bias_f32_b64);
    if (weight.length !== outDim * inDim || bias.length !== outDim) {
      throw new Error(`Policy layer ${l} weight/bias payload length mismatch`);
    }
    if (!isArrayAllFinite(weight) || !isArrayAllFinite(bias)) {
      throw new Error(`Policy layer ${l} contains non-finite weights or biases`);
    }
    layers.push({
      name: String(rawLayer.name || `layer_${l}`),
      inDim,
      outDim,
      activation,
      weight,
      bias,
    });
    expectedIn = outDim;
  }
  if (expectedIn !== actionDim) {
    throw new Error(`Policy final output dim ${expectedIn} != action_dim ${actionDim}`);
  }

  return {
    schema: String(obj.schema),
    robotId: String(obj.robot_id || 'anthro-01'),
    task: String(obj.task || 'stand_balance'),
    quality: String(obj.quality || 'smoke_untrained'),
    trainingSteps: Number(obj.training_steps || 0),
    physicsXmlSha256: String(obj.physics_xml_sha256 || '').trim().toLowerCase(),
    disclaimer: String(obj.disclaimer || ''),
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

  disposeAnthroState();
  anthroModel = compiledModel;
  anthroData = compiledData;
  anthroXmlSha256 = actualSha;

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
  const parsed = parseAnthroPolicy(msg.policyJson !== undefined ? msg.policyJson : msg.policy);
  anthroPolicy = parsed;
  self.postMessage({
    type: 'policyLoaded',
    reqId,
    ok: true,
    schema: parsed.schema,
    robotId: parsed.robotId,
    task: parsed.task,
    quality: parsed.quality,
    trainingSteps: parsed.trainingSteps,
    obsDim: parsed.obsDim,
    actionDim: parsed.actionDim,
    physicsXmlSha256: parsed.physicsXmlSha256,
    layerCount: parsed.layers.length,
  });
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

  if (usePolicy && !anthroPolicy) {
    throw new Error('anthroPhysics with usePolicy=true called before loadPolicy');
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
