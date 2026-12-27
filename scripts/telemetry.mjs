import { StringDecoder } from 'node:string_decoder';
import {fileURLToPath} from 'node:url';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export function resolveCodexHome(overrideDir) {
  if (overrideDir) return path.resolve(overrideDir);
  if (process.env.CODEX_HOME && process.env.CODEX_HOME.trim()) {
    return path.resolve(process.env.CODEX_HOME.trim());
  }
  return path.join(os.homedir(), '.codex');
}

export function resolveDataDir(codexHome) {
  return path.join(codexHome, 'codex-dragon-pet');
}

function safeReadText(filePath) {
  try {
    return fs.readFileSync(filePath, 'utf8');
  } catch {
    return '';
  }
}

function* readLogLines(filePath, state) {
  let fd;
  try {
    fd = fs.openSync(filePath, 'r');
    let remaining = fs.fstatSync(fd).size;
    const decoder = new StringDecoder('utf8');
    const buffer = Buffer.allocUnsafe(Math.min(65536, remaining));
    let tail = '';
    while (remaining > 0) {
      const n = fs.readSync(fd, buffer, 0, Math.min(remaining, buffer.length), null);
      if (!n) {
        if (state) state.readFailed = true;
        return;
      }
      remaining -= n;
      const chunk = decoder.write(buffer.subarray(0, n));
      let start = 0;
      for (let end = chunk.indexOf('\n'); end >= 0; end = chunk.indexOf('\n', start)) {
        yield tail + chunk.slice(start, end);
        tail = '';
        start = end + 1;
      }
      tail += chunk.slice(start);
    }
    tail += decoder.end();
    if (tail) yield tail;
  } catch {
    if (state) state.readFailed = true;
  } finally {
    if (fd !== undefined) fs.closeSync(fd);
  }
}

function readJsonSafe(filePath, fallback) {
  try {
    if (!fs.existsSync(filePath)) return fallback;
    const parsed = JSON.parse(fs.readFileSync(filePath, 'utf8'));
    return parsed ?? fallback;
  } catch {
    return fallback;
  }
}

function writeJsonAtomic(filePath, data) {
  let tmp;
  try {
    fs.mkdirSync(path.dirname(filePath), { recursive: true });
    tmp = `${filePath}.${process.pid}.${Date.now()}.tmp`;
    fs.writeFileSync(tmp, JSON.stringify(data, null, 2) + '\n', 'utf8');
    fs.renameSync(tmp, filePath);
  } catch {
    if (tmp) try { fs.unlinkSync(tmp); } catch {}
  }
}

function walkJsonlFiles(dirPath, out = []) {
  if (!dirPath || !fs.existsSync(dirPath)) return out;
  let entries;
  try {
    entries = fs.readdirSync(dirPath, { withFileTypes: true });
  } catch {
    return out;
  }
  for (const ent of entries) {
    const full = path.join(dirPath, ent.name);
    if (ent.isDirectory()) {
      walkJsonlFiles(full, out);
    } else if (ent.isFile() && ent.name.toLowerCase().endsWith('.jsonl')) {
      try {
        const st = fs.statSync(full);
        out.push({ path: full, identity: String(st.dev) + ":" + st.ino, size: st.size, ctimeMs: st.ctimeMs, mtimeMs: Math.round(st.mtimeMs) });
      } catch {}
    }
  }
  return out;
}

export function listActiveSessionFiles(codexHome) {
  const files = [];
  walkJsonlFiles(path.join(codexHome, 'sessions'), files);
  files.sort((a, b) => b.mtimeMs - a.mtimeMs);
  return files;
}

export function listArchivedSessionFiles(codexHome) {
  const files = [];
  walkJsonlFiles(path.join(codexHome, 'archived_sessions'), files);
  files.sort((a, b) => b.mtimeMs - a.mtimeMs);
  return files;
}

export function listSessionFiles(codexHome) {
  const files = [...listActiveSessionFiles(codexHome), ...listArchivedSessionFiles(codexHome)];
  files.sort((a, b) => b.mtimeMs - a.mtimeMs);
  return files;
}

function loadSessionIndexMap(codexHome) {
  const map = new Map();
  const idxPath = path.join(codexHome, 'session_index.jsonl');
  for (const line of readLogLines(idxPath)) {
    const s = line.trim();
    if (!s) continue;
    try {
      const obj = JSON.parse(s);
      if (obj && obj.id) {
        map.set(String(obj.id), {
          threadName: String(obj.thread_name || ''),
          updatedAt: String(obj.updated_at || '')
        });
      }
    } catch {}
  }
  return map;
}

function readDefaultModelFromConfig(codexHome) {
  const text = safeReadText(path.join(codexHome, 'config.toml'));
  const m = text.match(/^\s*model\s*=\s*["']([^"']+)["']/m);
  return m ? m[1] : '';
}

function toLocalDateKey(tsMs) {
  const d = new Date(tsMs);
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${y}-${m}-${day}`;
}

function normalizeResetMs(rawReset) {
  const n = Number(rawReset);
  if (!Number.isFinite(n) || n <= 0) return 0;
  return n < 1e12 ? Math.round(n * 1000) : Math.round(n);
}

export function formatCountdown(targetMs, nowMs = Date.now()) {
  if (!targetMs || targetMs <= nowMs) return '即将重置';
  const sec = Math.max(0, Math.floor((targetMs - nowMs) / 1000));
  const days = Math.floor(sec / 86400);
  const hours = Math.floor((sec % 86400) / 3600);
  const mins = Math.floor((sec % 3600) / 60);
  if (days > 0) return `${days}d${hours}h`;
  if (hours > 0) return `${hours}h${mins}m`;
  return `${Math.max(1, mins)}m`;
}

export function formatTokens(n) {
  const v = Number(n) || 0;
  if (v >= 1e9) return `${(v / 1e9).toFixed(2)}B`;
  if (v >= 1e6) return `${(v / 1e6).toFixed(2)}M`;
  if (v >= 1e3) return `${(v / 1e3).toFixed(1)}K`;
  return `${Math.round(v)}`;
}

function hasUsage(bucket) {
  const used = bucket?.used_percent;
  return Number.isFinite(used) && used >= 0 && used <= 100;
}

export function isCodexRateSample(rate) {
  return (!rate?.limit_id || rate.limit_id === 'codex') &&
    (hasUsage(rate?.primary) || hasUsage(rate?.secondary));
}

function normalizeWindowBucket(raw, nowMs) {
  if (!hasUsage(raw)) return null;
  const usedPct = raw.used_percent;
  const remainPct = Math.max(0, Math.min(100, Math.round((100 - usedPct) * 10) / 10));
  const windowMinutes = Number(raw.window_minutes) || 0;
  const resetsAtMs = normalizeResetMs(raw.resets_at);
  return {
    usedPct: Math.round(usedPct * 10) / 10,
    remainPct,
    windowMinutes,
    resetsAtMs,
    resetCountdown: resetsAtMs ? formatCountdown(resetsAtMs, nowMs) : ''
  };
}

function normalizeRateLimits(raw, fetchedAtMs, nowMs) {
  if (!raw || typeof raw !== 'object') return null;
  const primary = normalizeWindowBucket(raw.primary, nowMs);
  const secondary = normalizeWindowBucket(raw.secondary, nowMs);
  const credits = raw.credits && typeof raw.credits === 'object'
    ? {
        hasCredits: Boolean(raw.credits.has_credits),
        unlimited: Boolean(raw.credits.unlimited),
        balance: String(raw.credits.balance ?? '0')
      }
    : { hasCredits: false, unlimited: false, balance: '0' };
  return {
    limitId: String(raw.limit_id || 'codex'),
    planType: String(raw.plan_type || ''),
    primary,
    secondary,
    credits,
    fetchedAtMs: fetchedAtMs || 0
  };
}

function cumulative(value, previous) {
  const count = typeof value === 'string' && value.trim() ? Number(value) : value;
  return Number.isSafeInteger(count) && count >= previous ? count : previous;
}

export function parseRolloutFile(fileInfo, nowMs = Date.now()) {
  const res = {
    path: fileInfo.path,
    size: fileInfo.size,
    mtimeMs: fileInfo.mtimeMs,
    id: '',
    cwd: '',
    projectName: '',
    cliVersion: '',
    model: '',
    effort: '',
    rounds: 0,
    steps: 0,
    isThinking: false,
    lastEventType: '',
    lastEventMs: 0,
    lastTaskCompleteMs: 0,
    totalTokens: 0,
    inputTokens: 0,
    cachedInputTokens: 0,
    cacheWriteInputTokens: 0,
    outputTokens: 0,
    reasoningOutputTokens: 0,
    ctxUsed: 0,
    ctxMax: 0,
    ctxPct: 0,
    cacheHitPct: 0,
    rawRateLimits: null,
    rateLimitsTsMs: 0,
    daily: {}
  };


  let prevTotals = {
    input: 0,
    cached: 0,
    cacheWrite: 0,
    output: 0,
    reasoning: 0,
    total: 0
  };

  for (const line of readLogLines(fileInfo.path, res)) {
    const s = line.trim();
    if (!s) continue;
    let obj;
    try {
      obj = JSON.parse(s);
    } catch {
      continue;
    }

    if (!obj || typeof obj !== "object" || Array.isArray(obj)) continue;
    const tsMs = obj.timestamp ? Date.parse(obj.timestamp) : NaN;
    const validTsMs = Number.isFinite(tsMs) ? tsMs : fileInfo.mtimeMs;
    const t = obj.type;
    const pl = obj.payload;

    if (t === 'session_meta' && pl && typeof pl === 'object') {
      if (pl.id) res.id = String(pl.id);
      if (pl.cwd) {
        res.cwd = String(pl.cwd);
        res.projectName = path.basename(res.cwd) || res.cwd;
      }
      if (pl.cli_version) res.cliVersion = String(pl.cli_version);
    } else if (t === 'turn_context' && pl && typeof pl === 'object') {
      if (pl.model) res.model = String(pl.model);
      if (pl.effort) res.effort = String(pl.effort);
      if (pl.cwd) {
        res.cwd = String(pl.cwd);
        res.projectName = path.basename(res.cwd) || res.cwd;
      }
    } else if (t === 'response_item') {
      res.steps += 1;
      res.lastEventMs = validTsMs;
    } else if (t === 'event_msg' && pl && typeof pl === 'object') {
      const pt = String(pl.type || '');
      res.lastEventType = pt;
      res.lastEventMs = validTsMs;

      if (pt === 'task_started') {
        res.rounds += 1;
        res.isThinking = true;
      } else if (pt === 'task_complete' || pt === 'turn_aborted') {
        res.isThinking = false;
        res.lastTaskCompleteMs = validTsMs;
      } else if (pt === 'token_count') {
        if (validTsMs >= res.rateLimitsTsMs && isCodexRateSample(pl.rate_limits)) {
          res.rawRateLimits = pl.rate_limits;
          res.rateLimitsTsMs = validTsMs;
        }
        const info = pl.info;
        if (info && typeof info === 'object') {
          const tot = info.total_token_usage;
          const last = info.last_token_usage;
          if (Number.isFinite(Number(info.model_context_window)) && Number(info.model_context_window) > 0) {
            res.ctxMax = Number(info.model_context_window);
          }
          if (tot && typeof tot === 'object') {
            const cur = {
              input: cumulative(tot.input_tokens, prevTotals.input),
              cached: cumulative(tot.cached_input_tokens, prevTotals.cached),
              cacheWrite: cumulative(tot.cache_write_input_tokens, prevTotals.cacheWrite),
              output: cumulative(tot.output_tokens, prevTotals.output),
              reasoning: cumulative(tot.reasoning_output_tokens, prevTotals.reasoning),
              total: cumulative(tot.total_tokens, prevTotals.total)
            };

            if (tot.total_tokens == null) {
              cur.total = cumulative(cur.input + cur.output, prevTotals.total);
            }
            const dInput = Math.max(0, cur.input - prevTotals.input);
            const dCached = Math.max(0, cur.cached - prevTotals.cached);
            const dOutput = Math.max(0, cur.output - prevTotals.output);
            const dReasoning = Math.max(0, cur.reasoning - prevTotals.reasoning);
            const dTotal = Math.max(0, cur.total - prevTotals.total);

            if (dTotal > 0 || dInput > 0 || dOutput > 0 || dCached > 0 || dReasoning > 0) {
              const dayKey = toLocalDateKey(validTsMs);
              const bucket = res.daily[dayKey] || {
                total: 0,
                input: 0,
                cached: 0,
                output: 0,
                reasoning: 0
              };
              bucket.total += dTotal;
              bucket.input += dInput;
              bucket.cached += dCached;
              bucket.output += dOutput;
              bucket.reasoning += dReasoning;
              res.daily[dayKey] = bucket;
            }

            prevTotals = cur;

            res.inputTokens = cur.input;
            res.cachedInputTokens = cur.cached;
            res.cacheWriteInputTokens = cur.cacheWrite;
            res.outputTokens = cur.output;
            res.reasoningOutputTokens = cur.reasoning;
            res.totalTokens = cur.total;
          }
          if (last && typeof last === 'object') {
            const lastIn = Number(last.input_tokens) || 0;
            if (lastIn > 0) res.ctxUsed = lastIn;
          }
        }
      }
    }
  }

  // Guard stale thinking flag when file hasn't been touched for > 45s
  if (res.isThinking && nowMs - fileInfo.mtimeMs > 45000) {
    res.isThinking = false;
  }

  if (res.ctxMax > 0 && res.ctxUsed > 0) {
    res.ctxPct = Math.min(100, Math.round((res.ctxUsed / res.ctxMax) * 1000) / 10);
  }
  if (res.inputTokens > 0) {
    res.cacheHitPct = Math.min(100, Math.round((res.cachedInputTokens / res.inputTokens) * 1000) / 10);
  }
  if (!res.id) {
    const m = path.basename(fileInfo.path).match(/([0-9a-f]{8}-[0-9a-f-]{27})/i);
    res.id = m ? m[1] : path.basename(fileInfo.path, '.jsonl');
  }
  return res;
}

export function getDailyTokens(options = {}) {
  const codexHome = resolveCodexHome(options.codexHome);
  return aggregateDays(options, codexHome, listSessionFiles(codexHome));
}

function validDailyMap(map) {
  if (!map || typeof map !== 'object' || Array.isArray(map)) return false;
  return Object.entries(map).every(([day, row]) =>
    /^\d{4}-\d{2}-\d{2}$/.test(day) && row &&
    ['total', 'input', 'cached', 'output', 'reasoning'].every(key =>
      Number.isFinite(row[key]) && row[key] >= 0));
}

function aggregateDays(options, codexHome, files, recent) {
  const days = Math.max(7, Math.min(365, Number(options.days) || 126));
  const nowMs = Number(options.nowMs) || Date.now();
  const zone = Intl.DateTimeFormat().resolvedOptions().timeZone;
  const tzOffsetMin = new Date(nowMs).getTimezoneOffset();
  const cachePath = path.join(resolveDataDir(codexHome), 'daily_cache.json');

  const cache = readJsonSafe(cachePath, { version: 2, tzOffsetMin, entries: {} });
  const validCache =
    cache && cache.version === 2 && cache.zone === zone && cache.tzOffsetMin === tzOffsetMin && cache.entries && typeof cache.entries === 'object'
      ? cache.entries
      : {};

  const nextEntries = {};
  let cacheDirty = false;

  const aggregated = new Map();

  for (const fi of files) {
    const cached = validCache[fi.path];
    let dailyMap;
    if (cached && cached.identity === fi.identity && cached.size === fi.size && cached.mtimeMs === fi.mtimeMs && cached.ctimeMs === fi.ctimeMs && validDailyMap(cached.daily)) {
      dailyMap = cached.daily;
      nextEntries[fi.path] = cached;
    } else {
      const parsed = recent?.get(fi) ?? parseRolloutFile(fi, nowMs);
      dailyMap = parsed.daily;
      if (!parsed.readFailed) nextEntries[fi.path] = { identity: fi.identity, size: fi.size, mtimeMs: fi.mtimeMs, ctimeMs: fi.ctimeMs, daily: dailyMap };
      cacheDirty = true;
    }

    for (const [dayKey, vals] of Object.entries(dailyMap)) {
      const acc = aggregated.get(dayKey) || {
        date: dayKey,
        total: 0,
        input: 0,
        cached: 0,
        output: 0,
        reasoning: 0,
        sessions: 0
      };
      acc.total += vals.total || 0;
      acc.input += vals.input || 0;
      acc.cached += vals.cached || 0;
      acc.output += vals.output || 0;
      acc.reasoning += vals.reasoning || 0;
      if ((vals.total || 0) > 0) acc.sessions += 1;
      aggregated.set(dayKey, acc);
    }
  }

  if (Object.keys(validCache).length !== Object.keys(nextEntries).length) {
    cacheDirty = true;
  }
  if (cacheDirty && options.persistCache !== false) {
    writeJsonAtomic(cachePath, { version: 2, zone, tzOffsetMin, savedAtMs: nowMs, entries: nextEntries });
  }

  const series = [];
  const today = new Date(nowMs);
  today.setHours(12, 0, 0, 0);
  for (let i = Math.max(days,30) - 1; i >= 0; i--) {
    const d = new Date(today);
    d.setDate(today.getDate()-i);
    const key = toLocalDateKey(d.getTime());
    const row = aggregated.get(key) || {
      date: key,
      total: 0,
      input: 0,
      cached: 0,
      output: 0,
      reasoning: 0,
      sessions: 0
    };
    series.push(row);
  }

  const sumWindow = (n) => {
    const slice = series.slice(-n);
    const out = { days: n, total: 0, input: 0, cached: 0, output: 0, reasoning: 0, activeDays: 0, cacheHitPct: 0 };
    for (const r of slice) {
      out.total += r.total;
      out.input += r.input;
      out.cached += r.cached;
      out.output += r.output;
      out.reasoning += r.reasoning;
      if (r.total > 0) out.activeDays += 1;
    }
    if (out.input > 0) {
      out.cacheHitPct = Math.min(100, Math.round((out.cached / out.input) * 1000) / 10);
    }
    return out;
  };

  const todayRow = series[series.length - 1] || { date: toLocalDateKey(nowMs), total: 0, input: 0, cached: 0, output: 0, reasoning: 0, sessions: 0 };
  return {
    ok: true,
    days,
    today: todayRow,
    summary7d: sumWindow(7),
    summary14d: sumWindow(14),
    summary30d: sumWindow(30),
    series: series.slice(-days)
  };
}

export function getSnapshot(options = {}) {
  const codexHome = resolveCodexHome(options.codexHome);
  const nowMs = Number(options.nowMs) || Date.now();
  const files = listSessionFiles(codexHome);
  const indexMap = loadSessionIndexMap(codexHome);
  const defaultModel = readDefaultModelFromConfig(codexHome);

  let active = null;
  let latestRateLimits = null;
  let latestRateLimitsTs = 0;

  const recentSessions = [];
  const recent = new Map();
  const limit = Math.min(files.length, 10);
  for (let i = 0; i < limit; i++) {
    const parsed = parseRolloutFile(files[i], nowMs);
    recent.set(files[i], parsed);
    const meta = indexMap.get(parsed.id);
    const title = (meta && meta.threadName) || parsed.projectName || parsed.id.slice(0, 8);
    if (!active) {
      active = { ...parsed, title };
    }
    if (parsed.rawRateLimits && (!latestRateLimits || parsed.rateLimitsTsMs > latestRateLimitsTs)) {
      latestRateLimits = parsed.rawRateLimits;
      latestRateLimitsTs = parsed.rateLimitsTsMs;
    }
    recentSessions.push({
      id: parsed.id,
      title,
      projectName: parsed.projectName || 'General',
      model: parsed.model || defaultModel,
      totalTokens: parsed.totalTokens,
      ctxPct: parsed.ctxPct,
      cacheHitPct: parsed.cacheHitPct,
      rounds: parsed.rounds,
      isThinking: parsed.isThinking,
      mtimeMs: parsed.mtimeMs
    });
  }

  const quota = normalizeRateLimits(latestRateLimits, latestRateLimitsTs, nowMs);
  const daily = aggregateDays({ days: 7, nowMs, persistCache: options.persistCache }, codexHome, files, recent);
  const latestActMs = active ? Math.max(active.mtimeMs || 0, active.lastEventMs || 0) : 0;
  const idleMinutes = active ? Math.max(0, Math.round((nowMs - latestActMs) / 60000)) : 999;

  return {
    ok: true,
    ts: nowMs,
    codexHome,
    hasSessions: files.length > 0,
    idleMinutes,
    session: active
      ? {
          id: active.id,
          title: active.title,
          projectName: active.projectName || 'General',
          cwd: active.cwd,
          cliVersion: active.cliVersion,
          model: active.model || defaultModel || 'Codex',
          effort: active.effort,
          rounds: active.rounds,
          steps: active.steps,
          isThinking: active.isThinking,
          lastEventType: active.lastEventType,
          lastEventMs: active.lastEventMs,
          lastTaskCompleteMs: active.lastTaskCompleteMs,
          totalTokens: active.totalTokens,
          inputTokens: active.inputTokens,
          cachedInputTokens: active.cachedInputTokens,
          outputTokens: active.outputTokens,
          reasoningOutputTokens: active.reasoningOutputTokens,
          ctxUsed: active.ctxUsed,
          ctxMax: active.ctxMax,
          ctxPct: active.ctxPct,
          cacheHitPct: active.cacheHitPct,
          mtimeMs: active.mtimeMs
        }
      : null,
    quota,
    today: daily.today,
    recentSessions
  };
}

// CLI entrypoint. Node resolves ESM paths through symlinks (e.g. macOS
// /var -> /private/var), while argv[1] can retain the path used to invoke it.
function isCliEntry() {
  if (!process.argv[1]) return false;
  const invoked = path.resolve(process.argv[1]);
  const modulePath = fileURLToPath(import.meta.url);
  if (invoked === modulePath) return true;
  try {
    return fs.realpathSync(invoked) === fs.realpathSync(modulePath);
  } catch {
    return false;
  }
}
if (isCliEntry()) {
  const cmd = process.argv[2] || 'snapshot';
  let codexHome = '';
  let days = 126;
  for (let i = 3; i < process.argv.length; i++) {
    if (process.argv[i] === '--codex-home' && process.argv[i + 1]) codexHome = process.argv[++i];
    if (process.argv[i] === '--days' && process.argv[i + 1]) days = Number(process.argv[++i]) || 126;
  }
  if (cmd === 'daily') {
    console.log(JSON.stringify(getDailyTokens({ codexHome, days }), null, 2));
  } else {
    console.log(JSON.stringify(getSnapshot({ codexHome }), null, 2));
  }
}
