/**
 * Dedicated ES-Module Web Worker for Living Settlement Sim client-side robot dialogue routing.
 *
 * 100% self-hosted with ZERO external imports, ZERO CDN fetches, and ZERO external network
 * requests. Loaded strictly on demand by web/index.html when the player selects
 * "browser_webgpu_llm" and sends a robot dialogue request.
 */

const VALID_TOOLS = [
  'get_status',
  'follow_player',
  'stay_here',
  'dock_at_workshop',
  'recharge',
  'swap_part',
  'assign_task',
  'clean_area',
  'set_priority',
  'report_lab_metrics',
];

const VALID_TOOL_SET = new Set(VALID_TOOLS);

const KNOWN_ROBOT_PARTS = {
  chassis_humanoid_std: 'chassis',
  chassis_carbon_agile: 'chassis',
  arm_utility_6dof: 'arm',
  arm_heavy_actuator: 'arm',
  arm_precision_micro: 'arm',
  gripper_parallel_std: 'gripper',
  gripper_dexterous_5f: 'gripper',
  gripper_heavy_clamp: 'gripper',
  battery_pack_1200wh: 'battery_pack',
  battery_pack_2400wh: 'battery_pack',
  sensor_head_rgb_imu: 'sensor_head',
  sensor_head_lidar_bio: 'sensor_head',
  tool_mount_sanitation: 'tool_mount',
  tool_mount_diagnostics: 'tool_mount',
};

const QUERY_TOKENS = [
  'progress',
  'report',
  'metric',
  'metrics',
  'how is',
  "how's",
  'how many',
  'how much',
  'what is',
  "what's",
  'status',
  'health',
  'forecast',
  'check',
  'summary',
  'telemetry',
  'show',
  'tell me',
  'reading',
  'readings',
  'margin',
  'closure',
  'endurance',
  'output',
];

const LAB_ACTION_TOKENS = [
  'clean',
  'scrub',
  'sanitize',
  'wash',
  'repair',
  'fix',
  'maint',
  'calibrat',
];

let capabilitiesProbed = false;
let webgpuSupported = false;
let webgpuActive = false;
let browserAiSupported = false;
let backendLabel = 'Browser Local Tool Worker';

let messageQueue = Promise.resolve();

function sanitizeAscii(raw, maxLen = 480) {
  const str = String(raw == null ? '' : raw);
  const limit = Math.min(str.length, maxLen * 4);
  let out = '';
  let prevSpace = false;
  for (let i = 0; i < limit; i += 1) {
    const code = str.charCodeAt(i);
    if (code === 9 || code === 10 || code === 13 || code === 32) {
      if (!prevSpace && out.length > 0) {
        out += ' ';
        prevSpace = true;
      }
    } else if (code > 32 && code <= 126) {
      out += str[i];
      prevSpace = false;
    }
    if (out.length >= maxLen) {
      break;
    }
  }
  return out.trim();
}

function fmtNum(val, digits = 1) {
  if (
    val === null ||
    val === undefined ||
    val === '' ||
    typeof val === 'boolean' ||
    (typeof val !== 'number' && typeof val !== 'string') ||
    (typeof val === 'string' && val.trim() === '')
  ) {
    return null;
  }
  const n = Number(val);
  if (!Number.isFinite(n)) {
    return null;
  }
  return n.toFixed(digits);
}

function hasAny(q, tokens) {
  for (let i = 0; i < tokens.length; i += 1) {
    if (q.includes(tokens[i])) {
      return true;
    }
  }
  return false;
}

function scoreWeighted(q, weightedPairs) {
  let score = 0;
  for (let i = 0; i < weightedPairs.length; i += 1) {
    const [tok, weight] = weightedPairs[i];
    if (q.includes(tok)) {
      score += weight;
    }
  }
  return score;
}

function extractZone(q, fallbackZone) {
  if (q.includes('grow') || q.includes('hydro')) return 'grow_room';
  if (q.includes('kitchen') || q.includes('galley')) return 'kitchen';
  if (q.includes('drone') || q.includes('printer')) return 'drone_lab';
  if (q.includes('workshop')) return 'robot_workshop';
  if (q.includes('bioprint')) return 'bioprinting_lab';
  if (q.includes('regen')) return 'regen_lab';
  if (q.includes('bio') || q.includes('womb') || q.includes('diaper')) return 'bio_wing';
  if (q.includes('utility')) return 'utility_core';
  if (q.includes('atrium')) return 'central_atrium';
  if (q.includes('satellite') || q.includes('comms')) return 'satellite_desk';
  if (q.includes('surface') || q.includes('yard')) return 'surface_yard';
  if (q.includes('animal') || q.includes('animal_pen')) return 'animal_pen';
  if (q.includes('sports') || q.includes('court') || q.includes('soccer') || q.includes('tennis')) {
    return 'sports_court';
  }
  if (q.includes('gym') || q.includes('barbell')) return 'gym_rack';
  return fallbackZone;
}

async function probeCapabilitiesOnce() {
  if (capabilitiesProbed) {
    return;
  }
  capabilitiesProbed = true;

  webgpuSupported = Boolean(
    typeof navigator !== 'undefined' &&
      navigator.gpu &&
      typeof navigator.gpu.requestAdapter === 'function'
  );
  webgpuActive = false;

  if (webgpuSupported) {
    try {
      const adapter = await navigator.gpu.requestAdapter();
      webgpuActive = Boolean(adapter);
    } catch (_) {
      webgpuActive = false;
    }
  }

  browserAiSupported = Boolean(
    typeof self !== 'undefined' &&
      (typeof self.LanguageModel !== 'undefined' || Boolean(self.ai && self.ai.languageModel))
  );

  if (webgpuActive) {
    backendLabel = 'Browser WebGPU Worker';
  } else if (browserAiSupported) {
    backendLabel = 'Browser On-Device AI Worker';
  } else {
    backendLabel = 'Browser Local Tool Worker';
  }

  self.postMessage({
    type: 'state',
    payload: {
      worker_started: true,
      webgpu_supported: webgpuSupported,
      webgpu_active: webgpuActive,
      browser_ai_supported: browserAiSupported,
      backend_label: backendLabel,
    },
  });
}

function parsePromptPayload(contextJson) {
  if (!contextJson) {
    return {};
  }
  if (typeof contextJson === 'object') {
    return contextJson;
  }
  if (typeof contextJson === 'string') {
    const trimmed = contextJson.trim();
    if (!trimmed) return {};
    try {
      const parsed = JSON.parse(trimmed);
      return parsed && typeof parsed === 'object' ? parsed : {};
    } catch (_) {
      return {};
    }
  }
  return {};
}

function buildAllowedToolsSet(promptPayload) {
  const allowed = new Set();
  if (Array.isArray(promptPayload.valid_tools)) {
    for (const raw of promptPayload.valid_tools) {
      const name = String(raw || '').trim();
      if (VALID_TOOL_SET.has(name)) {
        allowed.add(name);
      }
    }
  }
  if (allowed.size === 0) {
    for (const t of VALID_TOOLS) {
      allowed.add(t);
    }
  }
  return allowed;
}

function routeIntentLocally(text, snap, allowedTools) {
  const q = sanitizeAscii(text, 480).toLowerCase();
  if (!q) {
    return { tool_called: 'get_status', tool_args: {} };
  }

  const isQuery = hasAny(q, QUERY_TOKENS);
  const isLabAction = hasAny(q, LAB_ACTION_TOKENS);

  // 1. Deterministic precedence matching DialogueRouter & local_llm_bridge for telemetry queries
  if (allowedTools.has('report_lab_metrics')) {
    const labCandidates = [
      {
        lab: 'soft_contact',
        requireQuery: true,
        minScore: 3,
        score: scoreWeighted(q, [
          ['mujoco', 5],
          ['soft contact', 5],
          ['soft-contact', 5],
          ['gripper', 3],
          ['fixture', 3],
          ['indentation', 3],
          ['contact force', 3],
          ['ncon', 3],
        ]),
      },
      {
        lab: 'bioprinting',
        requireQuery: true,
        minScore: 3,
        score: scoreWeighted(q, [
          ['bioprint', 5],
          ['hydrogel', 3],
          ['construct', 3],
          ['viability', 3],
          ['steril', 3],
        ]),
      },
      {
        lab: 'regen',
        requireQuery: true,
        minScore: 3,
        score: scoreWeighted(q, [
          ['regen', 5],
          ['virtual cell', 5],
          ['virtual-cell', 5],
          ['incubator', 3],
          ['assay', 3],
          ['longevity', 3],
          ['adapter', 3],
        ]),
      },
      {
        lab: 'womb',
        requireQuery: false,
        minScore: isQuery ? 3 : isLabAction ? 99 : 5,
        score: scoreWeighted(q, [
          ['artificial womb', 5],
          ['womb', 4],
          ['failover', 3],
          ['perfusate', 3],
        ]),
      },
      {
        lab: 'diaper',
        requireQuery: false,
        minScore: isQuery ? 3 : isLabAction ? 99 : 5,
        score: scoreWeighted(q, [
          ['diaper machine', 5],
          ['diaper', 4],
          ['care bench', 4],
        ]),
      },
      {
        lab: 'kitchen',
        requireQuery: true,
        minScore: 3,
        score: scoreWeighted(q, [
          ['kitchen', 4],
          ['galley', 4],
          ['meal', 3],
          ['fridge', 3],
          ['food', 3],
          ['spoil', 3],
          ['nutrition', 3],
          ['stamina', 3],
        ]),
      },
      {
        lab: 'animals',
        requireQuery: true,
        minScore: 3,
        score: scoreWeighted(q, [
          ['animal pen', 5],
          ['animal_pen', 5],
          ['animal', 4],
          ['rover', 4],
          ['clover', 4],
          ['goat', 3],
          ['collie', 3],
          ['dog', 3],
        ]),
      },
      {
        lab: 'sports',
        requireQuery: true,
        minScore: 3,
        score: scoreWeighted(q, [
          ['sports', 4],
          ['soccer', 4],
          ['tennis', 4],
          ['court', 3],
          ['score', 3],
        ]),
      },
      {
        lab: 'gym',
        requireQuery: true,
        minScore: 3,
        score: scoreWeighted(q, [
          ['gym', 4],
          ['barbell', 4],
          ['weight', 3],
          ['lift', 3],
          ['fatigue', 3],
          ['strength', 3],
          ['strain', 3],
        ]),
      },
      {
        lab: 'recreation',
        requireQuery: true,
        minScore: 3,
        score: scoreWeighted(q, [['recreation', 4]]),
      },
      {
        lab: 'weather',
        requireQuery: false,
        // Without a question, only "weather" or "forecast" asks for the report: "clean up before the storm" is a command.
        minScore: isQuery ? 3 : q.includes('weather') || q.includes('forecast') ? 5 : 99,
        score: scoreWeighted(q, [
          ['weather', 5],
          ['forecast', 5],
          ['dust storm', 4],
          ['storm', 4],
          ['heatwave', 4],
          ['squall', 4],
          ['rainfall', 4],
          ['raining', 4],
          [' rain', 4],
          ['eclipse', 4],
          ['radiation', 4],
        ]),
      },
      {
        lab: 'soft_contact',
        requireQuery: true,
        minScore: 2,
        score: scoreWeighted(q, [['bench', 2]]),
      },
      {
        lab: 'eclss',
        requireQuery: false,
        minScore: isQuery ? 2 : isLabAction ? 99 : 5,
        score: scoreWeighted(q, [
          ['eclss', 5],
          ['o2 closure', 5],
          ['oxygen closure', 5],
          ['fission', 4],
          ['reactor', 4],
          ['sabatier', 4],
          ['pyrolysis', 4],
          ['bosch', 4],
          ['radiator', 4],
          ['cabin pressure', 4],
          ['habitat pressure', 4],
          ['air pressure', 4],
          ['depressuriz', 4],
          ['scram', 4],
          ['o2', 3],
          ['oxygen', 3],
          ['ppa', 3],
          ['airlock', 3],
          ['shelter', 3],
          ['biome', 3],
          ['lunar', 3],
          ['moon', 2],
          ['martian', 3],
          ['mars', 3],
          ['orbital', 3],
          ['co2', 2],
        ]),
      },
      {
        lab: 'drone_fab',
        requireQuery: true,
        minScore: q.includes('bioprint') ? 99 : 3,
        score: scoreWeighted(q, [
          ['drone fab', 5],
          ['drone fabrication', 5],
          ['drone', 3],
          ['fabricat', 3],
          ['print', 3],
          ['fab', 3],
          ['spc', 3],
        ]),
      },
      {
        lab: 'hydro',
        requireQuery: true,
        minScore: 3,
        score: scoreWeighted(q, [
          ['hydroponic', 5],
          ['grow room', 5],
          ['grow', 3],
          ['crop', 3],
          ['hydro', 3],
          ['plant', 3],
          ['grime', 3],
          ['vpd', 3],
        ]),
      },
      {
        lab: 'power_water',
        requireQuery: true,
        minScore: 3,
        score: scoreWeighted(q, [
          ['power', 3],
          ['solar', 3],
          ['water', 3],
          ['cistern', 4],
          ['grid', 3],
          ['microgrid', 4],
        ]),
      },
      {
        lab: 'economy',
        requireQuery: true,
        minScore: 3,
        score: scoreWeighted(q, [
          ['budget', 4],
          ['cash', 4],
          ['money', 3],
          ['economy', 4],
          ['research', 3],
          ['autonomy', 3],
        ]),
      },
    ];

    for (const cand of labCandidates) {
      if (cand.requireQuery && !isQuery) continue;
      if (cand.score >= cand.minScore) {
        return { tool_called: 'report_lab_metrics', tool_args: { lab: cand.lab } };
      }
    }
  }

  if (isQuery && hasAny(q, ['battery', 'charge', 'temp', 'wear', 'status'])) {
    return { tool_called: 'get_status', tool_args: {} };
  }

  // 2. Movement & follow/stay/dock/recharge commands
  if (allowedTools.has('follow_player') && (q.includes('follow') || q.includes('come with'))) {
    return { tool_called: 'follow_player', tool_args: {} };
  }
  if (
    allowedTools.has('stay_here') &&
    (q.includes('stay') ||
      q === 'stop' ||
      q.startsWith('stop ') ||
      q.includes('hold position') ||
      q.includes('wait here') ||
      q === 'idle')
  ) {
    return { tool_called: 'stay_here', tool_args: {} };
  }
  if (allowedTools.has('recharge') && (q.includes('recharge') || q.includes('charge'))) {
    return { tool_called: 'recharge', tool_args: { target_zone: 'robot_workshop' } };
  }
  if (allowedTools.has('dock_at_workshop') && (q.includes('dock') || q.includes('workshop'))) {
    return { tool_called: 'dock_at_workshop', tool_args: { target_zone: 'robot_workshop' } };
  }

  // 3. Modular part swap
  if (allowedTools.has('swap_part') && hasAny(q, ['swap', 'equip', 'install'])) {
    for (const [partId, slot] of Object.entries(KNOWN_ROBOT_PARTS)) {
      if (q.includes(partId)) {
        return { tool_called: 'swap_part', tool_args: { slot, part_id: partId } };
      }
    }
  }

  // 4. Cleaning area
  if (allowedTools.has('clean_area') && hasAny(q, ['clean', 'scrub', 'sanitize', 'wash'])) {
    return {
      tool_called: 'clean_area',
      tool_args: { target_zone: extractZone(q, 'grow_room') },
    };
  }

  // 5. Maintenance & settlement job assignments
  if (allowedTools.has('assign_task')) {
    if (hasAny(q, ['maint', 'repair', 'fix', 'calibrat'])) {
      const maintDefault =
        snap && snap.drone_fab && snap.drone_fab.maint === true ? 'drone_lab' : 'utility_core';
      return {
        tool_called: 'assign_task',
        tool_args: { task_type: 'maintenance', target_zone: extractZone(q, maintDefault) },
      };
    }
    if (hasAny(q, ['tend', 'grow room', 'grow_room', 'crop', 'hydro'])) {
      return {
        tool_called: 'assign_task',
        tool_args: { task_type: 'grow_room_tending', target_zone: 'grow_room' },
      };
    }
    if (hasAny(q, ['drone', 'fabricat', '3d print'])) {
      return {
        tool_called: 'assign_task',
        tool_args: { task_type: 'drone_fabrication', target_zone: 'drone_lab' },
      };
    }
    if (q.includes('bioprint')) {
      return {
        tool_called: 'assign_task',
        tool_args: { task_type: 'bioprinting_assist', target_zone: 'bioprinting_lab' },
      };
    }
    if (hasAny(q, ['regen', 'longevity', 'bio lab', 'bio_wing'])) {
      return {
        tool_called: 'assign_task',
        tool_args: { task_type: 'regen_lab_assist', target_zone: 'regen_lab' },
      };
    }
    if (hasAny(q, ['kitchen', 'cook', 'meal', 'food'])) {
      return {
        tool_called: 'assign_task',
        tool_args: { task_type: 'kitchen_prep', target_zone: 'kitchen' },
      };
    }
    if (hasAny(q, ['animal', 'dog', 'pen'])) {
      return {
        tool_called: 'assign_task',
        tool_args: { task_type: 'animal_training', target_zone: 'animal_pen' },
      };
    }
    if (hasAny(q, ['soccer', 'tennis', 'sport'])) {
      return {
        tool_called: 'assign_task',
        tool_args: { task_type: 'sports_soccer_tennis', target_zone: 'sports_court' },
      };
    }
    if (hasAny(q, ['weight', 'lift', 'gym', 'barbell'])) {
      return {
        tool_called: 'assign_task',
        tool_args: { task_type: 'weightlifting', target_zone: 'gym_rack' },
      };
    }
  }

  if (allowedTools.has('set_priority') && q.includes('priority')) {
    const prio = q.includes('high') ? 'high' : q.includes('low') ? 'low' : 'normal';
    return { tool_called: 'set_priority', tool_args: { priority: prio } };
  }

  return { tool_called: 'get_status', tool_args: {} };
}

/**
 * Synthesizes a concise, pure-ASCII reply grounded strictly in real values from
 * telemetry_snapshot. Returns "" whenever authoritative GDScript tool execution
 * should own the reply (all state-mutating actions or labs omitted from snapshot).
 */
function buildGroundedReply(robotId, toolCalled, toolArgs, snap, activeLabel) {
  if (toolCalled !== 'report_lab_metrics' || !snap || typeof snap !== 'object') {
    return '';
  }
  const robotName = sanitizeAscii(
    (snap.robot && snap.robot.name) || robotId || 'atlas-01',
    48
  );
  const tag = sanitizeAscii(activeLabel || backendLabel, 48);
  const lab = String((toolArgs && toolArgs.lab) || '');

  if (lab === 'eclss' && snap.eclss && snap.biome) {
    const b = snap.biome;
    const e = snap.eclss;
    const title = sanitizeAscii(b.title || b.id || 'unknown', 64);
    const grav = fmtNum(b.gravity_m_s2, 2);
    const arch = sanitizeAscii(e.arch || 'oga_sabatier_baseline', 48);
    const o2Pct = fmtNum(e.o2_pct, 1);
    const o2Days = fmtNum(e.o2_days, 1);
    const kpa = fmtNum(e.kpa, 1);
    const co2 = fmtNum(e.co2_ppm, 0);
    const fission = fmtNum(e.fission_kwe, 1);
    const radMargin = fmtNum(e.rad_margin_pct, 1);
    if (grav && o2Pct && o2Days && kpa && co2 && fission && radMargin) {
      const scramTag = e.scram ? ' [SCRAM]' : '';
      const radRate = fmtNum(snap.weather && snap.weather.rad_msv_h, 1);
      const doseMsv = fmtNum(e.dose_msv, 1);
      let shelterClause = '';
      if (
        Boolean(b.pressurized) ||
        Boolean(e.shelter) ||
        (doseMsv !== null && Number(doseMsv) > 0) ||
        (radRate !== null && Number(radRate) > 0)
      ) {
        const shelterState = e.shelter ? 'OCCUPIED' : 'EMPTY';
        const radText = radRate !== null ? `, outside ${radRate} mSv/h` : '';
        shelterClause = ` | Storm shelter ${shelterState} (dose ${doseMsv || '0.0'} mSv${radText}).`;
      }
      return sanitizeAscii(
        `${robotName} [${tag}]: ${title} (${grav} m/s2) | ECLSS ${arch} | O2 closure ${o2Pct}% (reserve ${o2Days} d) | Cabin ${kpa} kPa, CO2 ${co2} ppm | Fission ${fission} kWe${scramTag} | Radiator margin ${radMargin}%.${shelterClause}`,
        440
      );
    }
  }

  if (lab === 'soft_contact' && snap.soft_contact) {
    const sc = snap.soft_contact;
    const bench = sanitizeAscii(sc.bench || 'unknown', 48);
    const backend = sanitizeAscii(sc.backend || 'analytical_soft_contact', 36);
    const forceN = fmtNum(sc.force_n, 2);
    const peakN = fmtNum(sc.peak_n, 2);
    const limitN = fmtNum(sc.limit_n, 1);
    const ncon = fmtNum(sc.ncon, 0);
    if (forceN && peakN && limitN && ncon !== null) {
      const status = sc.fault ? 'FAULT' : 'NOMINAL';
      return sanitizeAscii(
        `${robotName} [${tag}]: MuJoCo Bench ${bench} (${backend}) | Force ${forceN} N (peak ${peakN} N / limit ${limitN} N) | ncon=${ncon} | Status: ${status}.`,
        440
      );
    }
  }

  // For all other labs, let authoritative DialogueRouter.execute_tool() format the full live summary.
  return '';
}

async function handleRouteIntent(msg) {
  const startedMs = typeof performance !== 'undefined' && performance.now ? performance.now() : Date.now();
  const requestId = Number(msg.request_id || 0);
  const robotId = sanitizeAscii(msg.robot_id || 'atlas-01', 64) || 'atlas-01';
  const text = sanitizeAscii(msg.text || '', 480);

  await probeCapabilitiesOnce();

  const promptPayload = parsePromptPayload(msg.context_json);
  const allowedTools = buildAllowedToolsSet(promptPayload);
  const snap =
    promptPayload.telemetry_snapshot && typeof promptPayload.telemetry_snapshot === 'object'
      ? promptPayload.telemetry_snapshot
      : {};

  let routed = routeIntentLocally(text, snap, allowedTools);
  if (!routed || !VALID_TOOL_SET.has(routed.tool_called) || !allowedTools.has(routed.tool_called)) {
    routed = { tool_called: 'get_status', tool_args: {} };
  }

  const replyOverride = buildGroundedReply(
    robotId,
    routed.tool_called,
    routed.tool_args,
    snap,
    backendLabel
  );

  const nowMs = typeof performance !== 'undefined' && performance.now ? performance.now() : Date.now();
  const latencyMs = Math.max(0, Math.round((nowMs - startedMs) * 100) / 100);

  self.postMessage({
    type: 'result',
    request_id: requestId,
    payload: {
      request_id: requestId,
      ok: true,
      tool_called: routed.tool_called,
      tool_args: routed.tool_args || {},
      reply_override: replyOverride,
      backend_label: backendLabel,
      webgpu_active: webgpuActive,
      latency_ms: latencyMs,
    },
  });
}

async function dispatchMessage(msg) {
  if (!msg || typeof msg !== 'object') {
    return;
  }
  switch (msg.type) {
    case 'routeIntent':
      await handleRouteIntent(msg);
      break;
    case 'dispose':
      capabilitiesProbed = false;
      webgpuActive = false;
      break;
    default:
      break;
  }
}

self.onmessage = (event) => {
  const payload = event ? event.data : null;
  const reqId = payload && typeof payload === 'object' ? Number(payload.request_id || 0) : 0;
  messageQueue = messageQueue
    .then(() => dispatchMessage(payload))
    .catch((err) => {
      const message = sanitizeAscii(
        err && err.message ? err.message : String(err || 'web_llm_worker_error'),
        160
      );
      self.postMessage({
        type: 'error',
        request_id: reqId,
        message: message || 'web_llm_worker_error',
      });
    });
};
