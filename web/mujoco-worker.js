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
    case 'dispose':
      disposeBench();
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
  messageQueue = messageQueue
    .then(() => dispatchMessage(payload))
    .catch((err) => {
      const message = err && err.message ? String(err.message) : String(err || 'mujoco_worker_error');
      self.postMessage({
        type: 'error',
        message,
      });
    });
};
