import fs from 'node:fs'
import path from 'node:path'

// Rebuildable JSON caches only. Callers decide whether to retry or ignore failures.
export function replaceCache(file, body) {
  fs.mkdirSync(path.dirname(file), {mode:0o700, recursive:true})
  const tmp = file + '.' + process.pid + '.' + Date.now() + '.' + Math.random().toString(36).slice(2,8) + '.tmp'
  const fd = fs.openSync(tmp, 'wx', 0o600)
  try {
    try { fs.writeFileSync(fd, body) }
    finally { fs.closeSync(fd) }
    fs.renameSync(tmp, file)
  } catch (error) {
    try { fs.unlinkSync(tmp) } catch {}
    throw error
  }
}
