import {addAbortSignal} from 'node:stream'
import {isUtf8} from 'node:buffer'
import {randomUUID} from 'node:crypto'
import {spawn,execFile,execFileSync} from 'node:child_process'
import {promisify} from 'node:util'
import {createInterface} from 'node:readline'
import os from 'node:os'
import fs from 'node:fs'
import path from 'node:path'

const execFileAsync=promisify(execFile)
const home=os.homedir()
const cdx='/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex'
const candidates=['/opt/homebrew/bin/agy',path.join(home,'.local/bin/agy'),path.join(home,'.gemini/config/plugins/gemini-brain/runtime/bin/agy')]
const agy=candidates.find(p=>fs.existsSync(p))
const rgBin=['/opt/homebrew/bin/rg','/usr/local/bin/rg','/usr/bin/rg'].find(p=>fs.existsSync(p))
export class Notice extends Error {}

const sensitivePath=/(?:^|\/)(?:\.ssh(?:\/|$)|\.aws(?:\/|$)|\.gnupg(?:\/|$)|\.kube(?:\/|$)|\.dsh(?:\/|$)|Library\/Keychains(?:\/|$)|Library\/Application Support\/Nixia(?:Public)?\/tasks\.sqlite(?:-[a-z]+)?$|\.codex\/auth\.json$|\.config\/gh\/hosts\.yml$|\.npmrc$|\.netrc$|\.git-credentials$|\.zsh_history$|\.bash_history$|\.docker\/config\.json$|\.pypirc$|\.env(?:\.(?!(?:example|sample|template|dist)(?=$|[\s'"`;|&)]))[^/\s'"`;|&)]+)?(?=$|[\s'"`;|&)])|secrets?\.json$|credentials?(?:\.(?:json|ya?ml|toml|ini|conf|txt|plist|xml|env))?(?=$|[\s'"`;|&)])|id_(?:rsa|ed25519|ecdsa)[^/]*$|[^/]*\.(?:pem|key|p12|pfx|keystore|jks)$)/i

export function buildChildEnv(){
  const basePaths=[
    '/opt/homebrew/bin',
    '/usr/local/bin',
    path.join(home,'.local/bin'),
    path.join(home,'.cargo/bin'),
    path.join(home,'.nvm/current/bin'),
    path.join(home,'go/bin'),
    '/usr/bin','/bin','/usr/sbin','/sbin'
  ]
  const inherited=typeof process.env.PATH==='string'?process.env.PATH.split(':').filter(Boolean):[]
  const mergedPath=[...new Set([...basePaths,...inherited])].join(':')
  const env={HOME:home,PATH:mergedPath,LANG:'en_US.UTF-8',TMPDIR:os.tmpdir()}
  for(const k of ['HTTP_PROXY','HTTPS_PROXY','ALL_PROXY','NO_PROXY','http_proxy','https_proxy','all_proxy','no_proxy','NVM_DIR','CARGO_HOME','GOPATH','JAVA_HOME','VIRTUAL_ENV','SSL_CERT_FILE','NODE_EXTRA_CA_CERTS']){
    if(process.env[k])env[k]=process.env[k]
  }
  return env
}

const coreProtectedPath=/\.config\/nixia\/secrets\.json$|Library\/Application Support\/Nixia(?:Public)?\/tasks\.sqlite(?:-[a-z]+)?$/i

export function isCoreProtectedPath(p){
  if(typeof p!=='string')return true
  return coreProtectedPath.test(p.replace(/\\/g,'/'))
}

export function isSensitivePath(p){
  if(typeof p!=='string')return true
  return sensitivePath.test(p.replace(/\\/g,'/'))
}

export function isSafeReadOnlyCommand(cmd,vmRelaxed=false){
  if(typeof cmd!=='string')return false
  const s=cmd.trim()
  if(!s||s.length>480||/[\r\n]/.test(s))return false
  if((vmRelaxed?isCoreProtectedPath:isSensitivePath)(s))return false
  // 引号感知分词：避免误拦 rg "foo|bar" / grep "a->b" / rg 'x < y'，同时拦截未闭合引号与非单引号内命令替换
  const segments=[]
  let rawSeg='', unquotedSeg=''
  let inSingle=false, inDouble=false
  const flushSeg=()=>{
    const r=rawSeg.trim(), u=unquotedSeg.trim()
    rawSeg=''; unquotedSeg=''
    if(r)segments.push({raw:r,unquoted:u})
  }
  for(let i=0;i<s.length;i++){
    const ch=s[i], next=s[i+1]
    if(inSingle){
      rawSeg+=ch
      if(ch==="'")inSingle=false
      continue
    }
    if(inDouble){
      if(ch==='\\'&&i+1<s.length){
        rawSeg+=ch+next
        i++
        continue
      }
      if(ch==='`'||(ch==='$'&&next==='('))return false
      rawSeg+=ch
      if(ch==='"')inDouble=false
      continue
    }
    if(ch==='\\'&&i+1<s.length){
      rawSeg+=ch+next
      unquotedSeg+=ch+next
      i++
      continue
    }
    if(ch==="'"){inSingle=true;rawSeg+=ch;unquotedSeg+=' ';continue}
    if(ch==='"'){inDouble=true;rawSeg+=ch;unquotedSeg+=' ';continue}
    if(ch==='`'||(ch==='$'&&next==='('))return false
    if(ch==='>'||ch==='<')return false
    if(ch===';'){flushSeg();continue}
    if(ch==='&'){
      if(next==='&'){flushSeg();i++;continue}
      return false
    }
    if(ch==='|'){
      if(next==='|'){flushSeg();i++;continue}
      flushSeg();continue
    }
    rawSeg+=ch
    unquotedSeg+=ch
  }
  if(inSingle||inDouble)return false
  flushSeg()
  if(!segments.length||segments.length>8)return false
  const blockedUnquoted=/\b(?:rm|mv|cp|mkdir|rmdir|touch|chmod|chown|sudo|kill|pkill|curl|wget|nc|ssh|scp|rsync|dd|tee|perl|python|python3|node|ruby|bash|sh|zsh|osascript|open|defaults\s+write|sed\s+-i|git\s+(?:push|commit|reset|checkout|clean|rebase|merge|apply|am|rm|add|stash))\b/i
  const allowedHead=/^(?:ls|ll|pwd|find|fd|rg|grep|egrep|fgrep|cat|head|tail|wc|stat|file|tree|du|df|uname|sw_vers|which|whoami|hostname|date|sysctl|uptime|vm_stat|ps|memory_pressure|system_profiler|id|echo|printf|dirname|basename|realpath|readlink|lscpu|nproc|diskutil\s+(?:list|info)|pmset\s+-g|ioreg|scutil\s+--get|defaults\s+read|top|git\s+(?:status|log|diff|branch|show|rev-parse|ls-files))\b/
  return segments.every(({raw,unquoted})=>{
    if(!allowedHead.test(raw))return false
    if(blockedUnquoted.test(unquoted))return false
    if(/[*?[]/.test(unquoted)&&/(?:~\s*\/\.|\/Users\/[^/\s]+\/\.|\/Library\/Keychains)/i.test(unquoted))return false
    // 禁止 rg 执行预处理器命令
    if(/^rg\b/.test(raw)&&/\s--pre(?:-glob)?(?:=|\s|$)/i.test(unquoted))return false
    // 禁止 git 写入文件、覆盖配置或调用外部 diff/textconv
    if(/^git\b/.test(raw)&&(/\s(?:--output(?:=|\s|$)|--ext-diff(?:\s|$)|--textconv(?:\s|$)|--config(?:=|\s|$))/.test(unquoted)||/^git\s+-c(?:\s|$)/.test(unquoted)))return false
    // 禁止 sysctl 写入内核参数（-w 或赋值 =）
    if(/^sysctl\b/.test(raw)&&(/\s-w(?:\s|$)/.test(unquoted)||/=/.test(unquoted)))return false
    // 禁止 find 执行命令、删除或写文件
    if(/^find\b/.test(raw)&&/\s-(?:exec|execdir|ok|okdir|delete|fprint\w*|fls)\b/.test(unquoted))return false
    // 禁止无 -l 的交互式 top 阻塞进程
    if(/^top\b/.test(raw)&&!/\s-l\s*\d+\b/.test(unquoted))return false
    return true
  })
}

export function validateWorkspace(dir,vmRelaxed=false){
  // Only an intentionally unbound task may fall back to the home directory (or ~ under vmRelaxed).
  if(dir==null||dir==='')return null
  if(typeof dir==='string' && path.isAbsolute(dir)){
    try{
      const real=fs.realpathSync(dir)
      if(real!=='/' && (vmRelaxed || real!==home) && fs.statSync(real).isDirectory())return real
    }catch{}
  }
  throw new Notice('工程目录不可用，请检查目录或重新绑定。')
}

export function permissionOption(options,decision){
  for(const scope of ['once','always']){
    const match=options.find(o=>o?.kind===decision+'_'+scope && typeof o.optionId==='string' && o.optionId)
    if(match)return match
  }
}

export function resolveMode(options){
  const m=options?.workspaceMode
  if(['turbo','readonly','machine-readonly','off'].includes(m))return m
  return options?.allowWorkspaceRead?'readonly':'off'
}

export function resolveReadTarget(baseDir,requestedPath,jailed,vmRelaxed=false){
  if(typeof requestedPath!=='string'||!requestedPath.trim())return {error:'无效路径'}
  const expanded=requestedPath.trim().replace(/^~(?=\/|$)/,home)
  const candidate=path.isAbsolute(expanded)?expanded:path.resolve(baseDir||home,expanded)
  let real
  try{real=fs.realpathSync(candidate)}catch{return {error:'路径不存在'}}
  if(jailed){
    if(!baseDir)return {error:'未授权目录'}
    const rel=path.relative(baseDir,real)
    if(rel.startsWith('..')||path.isAbsolute(rel))return {error:'路径超出已授权工程目录'}
  }
  const relFromHome=real.startsWith(home+'/')?real.slice(home.length+1):real
  const isBlocked=vmRelaxed?isCoreProtectedPath:isSensitivePath
  if(isBlocked(real)||isBlocked(relFromHome))return {error:vmRelaxed?'已保护 Nixia 核心任务数据库':'已拒绝访问敏感或凭据路径'}
  const display=baseDir&&real.startsWith(baseDir+'/')?real.slice(baseDir.length+1):real.startsWith(home+'/')?'~/'+real.slice(home.length+1):real
  return {real,display:display.replace(/\\/g,'/')}
}

export function readJailedFile(workspaceReal,requestedPath,line,limit,jailed=true,maxFullBytes=262144,vmRelaxed=false,requireValidUtf8=false){
  const resolved=resolveReadTarget(workspaceReal,requestedPath,jailed,vmRelaxed)
  if(resolved.error)return resolved
  let st
  try{st=fs.statSync(resolved.real)}catch{return {error:'无法读取文件信息'}}
  if(!st.isFile())return {error:'目标不是普通文件'}
  const hasRange=(Number.isInteger(line)&&line>0)||(Number.isInteger(limit)&&limit>0)
  const sizeCap=hasRange?2*1024*1024:maxFullBytes
  if(st.size>sizeCap)return {error:hasRange?'文件超过 2 MB 分段读取上限':`文件超过 ${Math.round(maxFullBytes/1024)} KB 全文上限，请传入 start_line / max_lines 分段读取`}
  let raw
  try{raw=fs.readFileSync(resolved.real)}catch(e){return {error:e?.code==='EACCES'||e?.code==='EPERM'?'没有该文件的读取权限':'读取文件失败：'+(e?.code||'IO错误')}}
  if(raw.includes(0))return {error:'不支持读取二进制文件'}
  if(requireValidUtf8&&!isUtf8(raw))return {error:'文件不是有效 UTF-8，无法无损精确编辑；请使用原编码编辑。'}
  // UTF-8 continuation bytes cannot contain LF. Decode only the requested range.
  const first=Number.isInteger(line)&&line>0?line:1
  const count=Number.isInteger(limit)&&limit>0?limit:400
  const last=hasRange?first-1+count:Infinity
  let totalLines=1,from=0,to=raw.length
  for(let i=0;i<raw.length;i++){
    if(raw[i]!==10)continue
    if(totalLines===last)to=i
    totalLines++
    if(totalLines===first)from=i+1
  }
  const startLine=Math.min(first,totalLines+1)
  const endLine=Math.min(last,totalLines)
  const content=first>totalLines?'':raw.toString('utf8',from,to)
  return {content,relPath:resolved.display,bytes:raw.length,totalLines,startLine,endLine,truncated:endLine<totalLines}
}

export function listDirSafe(baseDir,requestedPath='.',jailed=false,vmRelaxed=false){
  const resolved=resolveReadTarget(baseDir,requestedPath||'.',jailed,vmRelaxed)
  if(resolved.error)return resolved
  let st
  try{st=fs.statSync(resolved.real)}catch{return {error:'无法读取目录'}}
  if(!st.isDirectory())return {error:'目标不是目录'}
  const isBlocked=vmRelaxed?isCoreProtectedPath:isSensitivePath
  try{
    const visible=fs.readdirSync(resolved.real,{withFileTypes:true})
      .filter(e=>!isBlocked(path.join(resolved.real,e.name)))
    const entries=visible.slice(0,120)
      .map(e=>({name:e.name,type:e.isDirectory()?'dir':e.isSymbolicLink()?'link':'file'}))
    return {path:resolved.display,entries,...(visible.length>entries.length?{totalEntries:visible.length,truncated:true}:{})}
  }catch(e){return {error:e?.code==='EACCES'||e?.code==='EPERM'?'macOS 未授予此目录访问权限':'读取目录失败'}}
}

function searchSnippet(line){
  return line.trim().slice(0,120).replace(/[\uD800-\uDBFF]$/,'')
}

function rgFilesArgs(globs,resolvedReal){
  return ['--files','--null','--no-messages','--hidden','--no-ignore-vcs','--max-depth','8',...globs,resolvedReal]
}
function rgSearchArgs(globs,q,resolvedReal){
  return ['--null','--no-heading','--line-number','--ignore-case','--fixed-strings',
    '--no-messages','--hidden','--no-ignore-vcs','--max-depth','8','--max-filesize','512K',
    '--max-count','3','--max-columns','240','--max-columns-preview',
    ...globs,'--',q,resolvedReal]
}
function collectRgFilenameMatches(filesOut,resolved,q,pushRel,matches,shouldStop=()=>false){
  if(!filesOut)return
  for(const fp of String(filesOut).split('\0').slice(0,-1)){
    if(matches.length>40||!fp||shouldStop())break
    const rel=fp.startsWith(resolved.real+'/')?fp.slice(resolved.real.length+1):fp
    if(rel.toLowerCase().includes(q))pushRel(rel,{match:'filename'})
  }
}

function searchPlan(resolved,isBlockedSearch,vmRelaxed){
  const skip=new Set([
    '.git','node_modules','.build','DerivedData','dist','build','.next','target',
    '__pycache__','.venv','venv','.swiftpm','Pods','Carthage','.cache','.turbo',
    'coverage','out','.nuxt','.output','.gradle','.idea','vendor','bower_components',
    'env','.tox','.pytest_cache','.mypy_cache','.parcel-cache','.expo',
    'Library','Applications','Downloads','Movies','Music','Pictures','Public'
  ])
  const binaryExt=new Set([
    '.png','.jpg','.jpeg','.gif','.webp','.ico','.icns','.heic','.bmp','.tiff','.psd','.sketch','.fig',
    '.pdf','.zip','.tar','.gz','.bz2','.xz','.7z','.rar','.dmg','.pkg','.iso',
    '.mp3','.mp4','.mov','.wav','.flac','.aac','.avi','.mkv','.webm',
    '.woff','.woff2','.ttf','.otf','.eot',
    '.dylib','.so','.a','.o','.exe','.dll','.class','.jar','.war','.pyc','.wasm',
    '.sqlite','.sqlite3','.db','.bin','.dat'
  ])
  const globs=[
    ...[...skip].flatMap(d=>['--glob',`!**/${d}/**`,'--glob',`!${d}/**`]),
    '--glob','!**/*.app/**','--glob','!**/*.framework/**','--glob','!**/*.xcassets/**',
    '--glob','!*.png','--glob','!*.jpg','--glob','!*.jpeg','--glob','!*.gif','--glob','!*.webp',
    '--glob','!*.pdf','--glob','!*.zip','--glob','!*.dmg','--glob','!*.mp4','--glob','!*.mov',
    '--glob','!*.sqlite*','--glob','!*.db',
    ...(vmRelaxed?[]:['--glob','!*.pem','--glob','!*.key'])
  ]
  const matches=[]
  const seen=new Set()
  const lineCounts=new Map()
  let partial=false
  const pushRel=(rel,entry)=>{
    if(matches.length>40)return
    const norm=rel.replace(/^\.\//,'').replace(/\\/g,'/')
    const full=path.join(resolved.real,norm)
    if(isBlockedSearch(full)||isBlockedSearch(norm))return
    const ext=path.extname(norm).toLowerCase()
    if(ext&&binaryExt.has(ext)&&entry.match!=='filename')return
    const key=entry.line?`${norm}:${entry.line}`:`file:${norm}`
    if(seen.has(key))return
    seen.add(key)
    if(entry.line){
      const count=lineCounts.get(norm)||0
      if(count>=2){partial=true;return}
      lineCounts.set(norm,count+1)
    }
    matches.push({path:norm,...entry})
  }
  const parseRgMatches=out=>{
    const text=String(out||'')
    let start=0
    while(start<text.length && matches.length<=40){
      const separator=text.indexOf('\0',start)
      if(separator<0)break
      const end=text.indexOf('\n',separator+1)
      if(end<0)break
      const name=text.slice(start,separator)
      const m=text.slice(separator+1,end).match(/^(\d+):([\s\S]*)$/)
      start=end+1
      if(!m)continue
      const rel=name.startsWith(resolved.real+'/')?name.slice(resolved.real.length+1):name
      pushRel(rel,{line:Number(m[1]),snippet:searchSnippet(m[2])})
    }
  }
  // Read one extra line per file and one extra hit overall to detect overflow.
  const result=(incomplete=false)=>({
    root:resolved.display,matches:matches.slice(0,40),engine:'rg',
    ...(incomplete||partial||matches.length>40?{truncated:true}:{})
  })
  const markPartial=()=>{partial=true}
  return {skip,binaryExt,globs,matches,pushRel,parseRgMatches,result,markPartial}
}

export async function searchFilesSafeAsync(baseDir,requestedDir='.',query='',jailed=false,signal=null,vmRelaxed=false){
  if(signal?.aborted)return {error:'搜索已中止'}
  const resolved=resolveReadTarget(baseDir,requestedDir||'.',jailed,vmRelaxed)
  const isBlockedSearch=vmRelaxed?isCoreProtectedPath:isSensitivePath
  if(resolved.error)return resolved
  const q=String(query||'').trim().toLowerCase()
  if(!q)return {error:'请提供搜索关键词'}
  const fallback=async()=>{
    const iterator=walkSearch(resolved,q,isBlockedSearch,searchPlan(resolved,isBlockedSearch,vmRelaxed))
    while(!signal?.aborted){
      const step=iterator.next()
      if(step.done)return step.value
      await new Promise(resolve=>setImmediate(resolve))
    }
    return {error:'搜索已中止'}
  }
  if(!rgBin)return fallback()
  const {matches,globs,pushRel,parseRgMatches,result,markPartial}=searchPlan(resolved,isBlockedSearch,vmRelaxed)
  const scanRgFilesAsync=async()=>{
    if(matches.length>40||signal?.aborted)return
    let filesOut=''
    try{
      const r=await execFileAsync(rgBin,rgFilesArgs(globs,resolved.real),
        {encoding:'utf8',timeout:800,maxBuffer:512*1024,signal:signal||undefined})
      filesOut=r.stdout||''
    }catch(fe){markPartial()
      if(signal?.aborted)return
      filesOut=fe?.stdout?String(fe.stdout):''
    }
    collectRgFilenameMatches(filesOut,resolved,q,pushRel,matches,()=>signal?.aborted)
  }
  try{
    const r=await execFileAsync(rgBin,rgSearchArgs(globs,q,resolved.real),
      {encoding:'utf8',timeout:1600,maxBuffer:512*1024,signal:signal||undefined})
    parseRgMatches(r.stdout)
    await scanRgFilesAsync()
    if(signal?.aborted)return {error:'搜索已中止'}
    return result()
  }catch(e){
    if(signal?.aborted||e?.name==='AbortError')return {error:'搜索已中止'}
    if(e?.stdout)parseRgMatches(e.stdout)
    if(matches.length>40){
      return result(true)
    }
    const maxBuf=e?.code==='ERR_CHILD_PROCESS_STDIO_MAXBUFFER'||e?.code==='ENOBUFS'
    const timedOut=Boolean(e?.killed||e?.signal==='SIGTERM'||e?.code==='ETIMEDOUT')
    if(timedOut){
      return result(true)
    }
    if(e?.code===1||e?.code===2||maxBuf||matches.length>0){
      await scanRgFilesAsync()
      if(signal?.aborted)return {error:'搜索已中止'}
      return result(maxBuf||e.code===2)
    }
    return fallback()
  }
}

export function searchFilesSafe(baseDir,requestedDir='.',query='',jailed=false,vmRelaxed=false){
  const resolved=resolveReadTarget(baseDir,requestedDir||'.',jailed,vmRelaxed)
  const isBlockedSearch=vmRelaxed?isCoreProtectedPath:isSensitivePath
  if(resolved.error)return resolved
  const q=String(query||'').trim().toLowerCase()
  if(!q)return {error:'请提供搜索关键词'}
  const plan=searchPlan(resolved,isBlockedSearch,vmRelaxed)
  if(rgBin){
    const {matches,globs,pushRel,parseRgMatches,result,markPartial}=plan
    const scanRgFiles=()=>{
      if(matches.length>40)return
      let filesOut=''
      try{
        filesOut=execFileSync(rgBin,rgFilesArgs(globs,resolved.real),
          {encoding:'utf8',timeout:800,maxBuffer:512*1024,stdio:['ignore','pipe','ignore']})
      }catch(fe){markPartial()
        filesOut=fe?.stdout?String(fe.stdout):''
      }
      collectRgFilenameMatches(filesOut,resolved,q,pushRel,matches)
    }
    try{
      const rgOut=execFileSync(rgBin,rgSearchArgs(globs,q,resolved.real),
        {encoding:'utf8',timeout:1600,maxBuffer:512*1024,stdio:['ignore','pipe','ignore']})
      parseRgMatches(rgOut)
      scanRgFiles()
      return result()
    }catch(e){
      // 退出码 1 为零命中，退出码 2（部分子目录无权限）或 ENOBUFS 仍会带回有效 stdout，优先解析而不丢弃结果。
      if(e?.stdout)parseRgMatches(e.stdout)
      if(matches.length>40){
        return result(true)
      }
      if(e?.status===1||e?.status===2||e?.code==='ENOBUFS'||matches.length>0){
        scanRgFiles()
        return result(e.status!==1)
      }
    }
  }
  const iterator=walkSearch(resolved,q,isBlockedSearch,plan)
  let step
  do{step=iterator.next()}while(!step.done)
  return step.value
}

function* walkSearch(resolved,q,isBlockedSearch,{skip,binaryExt}){
  const matches=[]
  const started=Date.now()
  const maxScannedFiles=1500
  const maxVisitedDirs=400
  const maxMs=1800
  let scannedFiles=0,visitedDirs=0,truncated=false,partial=false
  let visited=0
  function* walk(dir,depth){
    if(truncated||depth>4||matches.length>=40)return
    if(visitedDirs>=maxVisitedDirs||Date.now()-started>=maxMs){truncated=true;return}
    visitedDirs++
    let entries
    try{entries=fs.readdirSync(dir,{withFileTypes:true})}catch{return}
    for(const e of entries){
      if(++visited%32===0)yield
      if(truncated||matches.length>=40)break
      if(scannedFiles>=maxScannedFiles||Date.now()-started>=maxMs){truncated=true;break}
      const full=path.join(dir,e.name)
      if(isBlockedSearch(full))continue
      if(e.isDirectory()){
        if(!skip.has(e.name)&&!e.name.startsWith('.')&&!e.name.endsWith('.app')&&!e.name.endsWith('.framework')&&!e.name.endsWith('.xcassets'))yield* walk(full,depth+1)
        continue
      }
      if(!e.isFile())continue
      const rel=full.startsWith(resolved.real+'/')?full.slice(resolved.real.length+1):e.name
      if(rel.toLowerCase().includes(q)){
        matches.push({path:rel,match:'filename'})
        continue
      }
      const ext=path.extname(e.name).toLowerCase()
      if(ext&&binaryExt.has(ext))continue
      scannedFiles++
      try{
        const st=fs.statSync(full)
        if(st.size>0&&st.size<=65536){
          const buf=fs.readFileSync(full)
          if(!buf.includes(0)){
            const txt=buf.toString('utf8')
            const folded=txt.toLowerCase()
            const idx=folded.indexOf(q)
            if(idx>=0){
              if(folded.includes(q,idx+q.length))partial=true
              // Case conversion can expand a character, but preserves line breaks.
              let lineNo=1,start=0
              for(let nl=folded.indexOf('\n');nl>=0&&nl<idx;nl=folded.indexOf('\n',nl+1)){
                lineNo++
                start=folded.length===txt.length?nl+1:txt.indexOf('\n',start)+1
              }
              const end=txt.indexOf('\n',start)
              const snippet=searchSnippet(txt.slice(start,end<0?txt.length:end))
              matches.push({path:rel,line:lineNo,snippet})
            }
          }
        }
      }catch{}
    }
  }
  yield* walk(resolved.real,0)
  return {root:resolved.display,matches,...(truncated||partial||matches.length>=40?{truncated:true,scannedFiles}:{})}
}

// Keep the old in-place behavior for targets whose inode identity/permissions
// make replacement incompatible (hardlinks, special files, write-only paths).
// For regular files, prepare a same-directory copy preserving OS metadata, then
// publish only after the complete write and close both succeeded.
function writeWholeFile(target,content){
  let previous
  try{previous=fs.statSync(target)}
  catch(e){if(e?.code!=='ENOENT')throw e}
  if(previous){
    let canStage=previous.isFile()&&previous.nlink===1&&
      (typeof process.getuid!=='function'||previous.uid===process.getuid())
    if(canStage){
      try{
        fs.accessSync(target,fs.constants.R_OK|fs.constants.W_OK)
        fs.accessSync(path.dirname(target),fs.constants.W_OK)
      }catch{canStage=false}
    }
    if(!canStage){fs.writeFileSync(target,content,'utf8');return}
  }
  const temporary=path.join(path.dirname(target),'.nixia-write-'+randomUUID())
  let created=false
  try{
    const fd=fs.openSync(temporary,'wx',0o666)
    created=true
    fs.closeSync(fd)
    if(previous){
      // macOS cp -p retains ACL, flags and extended attributes; ordinary
      // POSIX mode alone is not enough for executable or tagged files.
      const flags=process.platform==='darwin'?['-p']:['--preserve=all','--reflink=auto']
      execFileSync('/bin/cp',[...flags,target,temporary],{stdio:'ignore'})
      const copied=fs.statSync(temporary)
      if(copied.mode!==previous.mode||copied.uid!==previous.uid||copied.gid!==previous.gid)
        throw Object.assign(new Error('copy metadata mismatch'),{code:'EIO'})
    }
    const contentFd=fs.openSync(temporary,'w')
    try{fs.writeFileSync(contentFd,content,'utf8')}
    finally{fs.closeSync(contentFd)}
    fs.renameSync(temporary,target)
    created=false
  }finally{
    if(created){try{fs.unlinkSync(temporary)}catch{}}
  }
}

export function writeJailedFile(workspaceReal,requestedPath,content,jailed=true,vmRelaxed=false){
  if(typeof requestedPath!=='string'||!requestedPath.trim()||typeof content!=='string')return {error:'无效写入参数'}
  if(jailed && !workspaceReal)return {error:'未授权写入目录'}
  const sizeCap=vmRelaxed?2*1024*1024:524288
  if(Buffer.byteLength(content,'utf8')>sizeCap)return {error:vmRelaxed?'写入内容超过 2 MB 上限':'写入内容超过 512 KB 上限'}
  const isBlocked=vmRelaxed?isCoreProtectedPath:isSensitivePath
  const base=workspaceReal||home
  const expanded=requestedPath.trim().replace(/^~(?=\/|$)/,home)
  const candidate=path.isAbsolute(expanded)?path.resolve(expanded):path.resolve(base,expanded)
  const parentDir=path.dirname(candidate)
  if(jailed){
    const lexRel=path.relative(workspaceReal,candidate)
    if(!lexRel||lexRel.startsWith('..')||path.isAbsolute(lexRel))return {error:'写入路径超出已授权工程目录'}
    if(isBlocked(lexRel))return {error:'已拒绝写入受保护文件'}
  }
  if(isBlocked(candidate))return {error:'已拒绝写入受保护文件'}
  // 在 mkdirSync 之前向上查找最近已存在祖先目录并校验 realpath，防止越界或符号链接逃逸时留下空目录。
  let probe=parentDir
  while(!fs.existsSync(probe)){
    const up=path.dirname(probe)
    if(up===probe)return {error:'目标目录无效'}
    probe=up
  }
  let realAncestor
  try{realAncestor=fs.realpathSync(probe)}catch{return {error:'目标目录无效'}}
  if(jailed){
    const relAnc=path.relative(workspaceReal,realAncestor)
    if(relAnc.startsWith('..')||path.isAbsolute(relAnc))return {error:'写入路径超出已授权工程目录'}
  }
  let realParent
  try{
    fs.mkdirSync(parentDir,{recursive:true})
    realParent=fs.realpathSync(parentDir)
  }catch{return {error:'目标目录无效'}}
  if(jailed){
    const relParent=path.relative(workspaceReal,realParent)
    if(relParent.startsWith('..')||path.isAbsolute(relParent))return {error:'写入路径超出已授权工程目录'}
  }
  const target=path.join(realParent,path.basename(candidate))
  const relFromBase=workspaceReal&&target.startsWith(workspaceReal+'/')?target.slice(workspaceReal.length+1):target.startsWith(home+'/')?'~/'+target.slice(home.length+1):target
  if(jailed){
    const relCheck=path.relative(workspaceReal,target)
    if(!relCheck||relCheck.startsWith('..')||path.isAbsolute(relCheck))return {error:'写入路径超出已授权工程目录'}
  }
  if(isBlocked(target)||isBlocked(relFromBase))return {error:'已拒绝写入受保护文件'}
  try{if(fs.lstatSync(target).isSymbolicLink())return {error:'拒绝通过符号链接写入'}}catch{}
  try{writeWholeFile(target,content)}catch(e){
    return {error:e?.code==='ENOSPC'?'磁盘空间不足，写入失败':e?.code==='EACCES'||e?.code==='EPERM'?'没有该路径的写入权限':'写入文件失败：'+(e?.code||'IO错误')}
  }
  return {relPath:relFromBase.replace(/\\/g,'/'),bytes:Buffer.byteLength(content,'utf8')}
}

export function editJailedFile(workspaceReal,requestedPath,targetText,replacementText,jailed=true,options={}){
  if(typeof targetText!=='string'||!targetText.length||typeof replacementText!=='string')return {error:'无效编辑参数'}
  const vmRelaxed=options?.vmRelaxed===true
  const readRes=readJailedFile(workspaceReal,requestedPath,undefined,undefined,jailed,vmRelaxed?2*1024*1024:524288,vmRelaxed,true)
  if(readRes.error)return readRes
  const parts=readRes.content.split(targetText)
  const count=parts.length-1
  if(count===0)return {error:'未找到要替换的目标文本'}
  if(count>1&&options?.replaceAll!==true){
    return {error:`目标文本在文件中匹配到 ${count} 处，存在歧义；请补充更多上下文，或显式传 replace_all: true`}
  }
  const updated=options?.replaceAll===true?parts.join(replacementText):readRes.content.replace(targetText,()=>replacementText)
  const writeRes=writeJailedFile(workspaceReal,requestedPath,updated,jailed,vmRelaxed)
  return writeRes.error?writeRes:{...writeRes,replacements:count}
}

export async function gitVerifySummary(dir,baseRef='',vmRelaxed=false,signal){
  signal?.throwIfAborted()
  if(typeof dir!=='string'||!dir.trim()||!fs.existsSync(dir))return ''
  const isBlocked=vmRelaxed?isCoreProtectedPath:isSensitivePath
  try{
    const rootRes=await execFileAsync('/usr/bin/git',['-C',dir,'rev-parse','--show-toplevel'],{signal,timeout:2000,maxBuffer:16384})
    const root=String(rootRes.stdout||'').replace(/\n$/,'')
    if(!root)return ''
    const validBase=typeof baseRef==='string'&&/^[0-9a-fA-F]{7,64}$/.test(baseRef.trim())?baseRef.trim():''
    const targetRef=validBase||'HEAD'
    let incomplete=false
    const omissions=[]
    let statusLines=[]
    try{
      const st=await execFileAsync('/usr/bin/git',['-c','core.quotepath=false','-C',root,'status','--short'],{signal,timeout:2000,maxBuffer:65536})
      const statusVisible=String(st.stdout||'').split(/\r?\n/).filter(l=>{
        if(!l.trim())return false
        const rel=l.slice(3).trim().replace(/^"|"$/g,'').split(' -> ').pop()||''
        return !isBlocked(rel)
      })
      statusLines=statusVisible.slice(0,80)
      if(statusVisible.length>statusLines.length)omissions.push("status "+statusLines.length+"/"+statusVisible.length)
    }catch{
      signal?.throwIfAborted()
      incomplete=true
    }
    let safeFiles=[]
    try{
      const nl=await execFileAsync('/usr/bin/git',['-c','core.quotepath=false','-C',root,'diff','--name-only','-z',targetRef,'--'],{signal,timeout:2000,maxBuffer:65536})
      const changedFiles=String(nl.stdout||'').split('\0').filter(f=>f&&!isBlocked(f))
      safeFiles=changedFiles.slice(0,60)
      if(changedFiles.length>safeFiles.length)omissions.push('diff 文件 '+safeFiles.length+'/'+changedFiles.length)
    }catch{
      signal?.throwIfAborted()
      incomplete=true
    }
    let diffStatLines=[]
    try{
      const statArgs=['-c','core.quotepath=false','-C',root,'--literal-pathspecs','diff','--stat',targetRef,'--',...safeFiles]
      const df=await execFileAsync('/usr/bin/git',statArgs,{signal,timeout:2000,maxBuffer:65536})
      const visibleStat=String(df.stdout||'').split(/\r?\n/).filter(l=>{
        if(!l.trim())return false
        const left=l.split('|')[0].trim()
        return !left||!isBlocked(left)
      })
      diffStatLines=visibleStat.slice(0,60)
      if(visibleStat.length>diffStatLines.length)omissions.push("stat "+diffStatLines.length+"/"+visibleStat.length)
    }catch{
      signal?.throwIfAborted()
      incomplete=true
    }
    let diffText=''
    if(safeFiles.length){
      try{
        const patch=await execFileAsync('/usr/bin/git',['-c','core.quotepath=false','-C',root,'--literal-pathspecs','diff','-U2',targetRef,'--',...safeFiles],{signal,timeout:3000,maxBuffer:2*1024*1024})
        const rawDiff=String(patch.stdout||'').trim()
        if(rawDiff){
          if(rawDiff.length>7500)omissions.push('Diff 片段')
          diffText=rawDiff.length>7500?rawDiff.slice(0,7500)+'\n…（Diff 片段已截断）':rawDiff
        }
      }catch(err){
        signal?.throwIfAborted()
        incomplete=true
        const partial=String(err?.stdout||'').trim()
        if(partial)diffText=partial.slice(0,7500)+'\n…（Diff 片段已截断）'
      }
    }
    let untrackedPreview=[]
    try{
      const ut=await execFileAsync('/usr/bin/git',['-C',root,'ls-files','--others','--exclude-standard','-z'],{signal,timeout:2000,maxBuffer:65536})
      const utFiles=String(ut.stdout||'').split('\0').filter(f=>f&&!isBlocked(f))
      let utRemain=8000, utClipped=false
      for(const rel of utFiles){
        if(untrackedPreview.length>=5||utRemain<=120)break
        try{
          const full=path.join(root,rel)
          const st=fs.statSync(full)
          if(!st.isFile()||st.size===0||st.size>4096)continue
          const buf=fs.readFileSync(full)
          if(buf.includes(0))continue
          const body=buf.toString('utf8')
          const clipBody=body.slice(0,Math.min(4096,utRemain))
          if(clipBody.length<body.length)utClipped=true
          utRemain-=clipBody.length
          untrackedPreview.push(`--- ${rel} (${st.size} B) ---\n${clipBody}`)
        }catch{}
      }
      if(utFiles.length>untrackedPreview.length||utClipped)
        omissions.push('未跟踪文件预览 '+untrackedPreview.length+'/'+utFiles.length+(utClipped?'（部分正文截断）':''))
    }catch{
      signal?.throwIfAborted()
      incomplete=true
    }
    const sections=[]
    if(incomplete)sections.push('[Git 摘要不完整，部分命令失败或输出过长，无法据此判断全部改动]')
    if(omissions.length)sections.push('[Git 摘要部分内容已省略或截断：'+omissions.join('；')+'；不能据此判断全部改动]')
    if(statusLines.length)sections.push('[git status --short]\n'+statusLines.join('\n'))
    if(diffStatLines.length)sections.push(`[git diff --stat ${targetRef}]\n`+diffStatLines.join('\n'))
    if(diffText)sections.push(`[git diff -U2 ${targetRef}]\n`+diffText)
    if(untrackedPreview.length)sections.push('[新增未跟踪文件预览]\n'+untrackedPreview.join('\n\n'))
    if(!sections.length)return '[工作区相对基线无文件改动]'
    const joined=sections.join('\n\n')
    return joined.length>14000?joined.slice(0,14000)+'\n…（已截断）':joined
  }catch{
    signal?.throwIfAborted()
    return ''
  }
}

const groupCleanup=new WeakMap()

// A detached group cannot receive the host's SIGKILL. A separate, idle
// reader sees EOF on host death. Normal completion explicitly disarms it.
export function spawnManaged(executable,args,options){
  const proc=spawn(executable,args,{...options,detached:true})
  if(!proc.pid){
    // A failed spawn reports its error on nextTick and may have no pipes.
    proc.once('error',()=>{})
    throw new Notice('无法启动本机程序，请检查安装和系统资源。')
  }
  const script=`
    if IFS= read -r done && [ "$done" = closed ]; then exit 0; fi
    kill -TERM "-$1" 2>/dev/null || exit 0
    /bin/sleep 0.8
    kill -KILL "-$1" 2>/dev/null || :
  `
  let monitor
  try{
    monitor=spawn('/bin/sh',['-c',script,'nixia-watch',String(proc.pid)],{
      detached:true,stdio:['pipe','ignore','ignore'],env:{PATH:'/usr/bin:/bin'},cwd:'/'
    })
  }catch{
    void terminateGroup(proc)
    return proc
  }
  monitor.once('error',()=>{void terminateGroup(proc)})
  monitor.stdin?.on('error',()=>{})
  // The leader can close while TERM-resistant helpers are still alive.
  // Let close handlers start cleanup before disarming the watchdog.
  proc.once('close',()=>setImmediate(async()=>{
    await groupCleanup.get(proc)
    monitor.stdin?.end('closed\n')
  }))
  return proc
}

export async function readRequest(signal,maxChars=Infinity){
  const input=addAbortSignal(signal,process.stdin)
  input.setEncoding('utf8')
  let message=''
  for await(const chunk of input){
    message+=chunk
    if(message.length>maxChars)throw new Notice('任务太长。')
  }
  signal.throwIfAborted()
  return JSON.parse(message)
}

export function stopOnParentExit(stop){
  const owner=process.ppid
  const timer=setInterval(()=>{
    if(owner===1 || process.ppid!==owner){clearInterval(timer);stop()}
  },1000)
  timer.unref()
}

// Only for children spawned with detached:true. The process group can outlive its leader.
export async function terminateGroup(proc){
  if(!proc?.pid)return
  if(!groupCleanup.has(proc))groupCleanup.set(proc,stopGroup(proc.pid))
  return groupCleanup.get(proc)
}

async function stopGroup(pid){
  const group=-pid
  const send=sig=>{
    try{process.kill(group,sig);return true}catch{return false}
  }
  if(!send('SIGTERM'))return
  for(let n=0;n<20;n++){
    if(!send(0))return
    await new Promise(resolve=>setTimeout(resolve,40))
  }
  send('SIGKILL')
  for(let n=0;n<10 && send(0);n++)await new Promise(resolve=>setTimeout(resolve,25))
}

export async function runShellTurbo(baseDir,command,cwdOpt,options={}){
  if(typeof command!=='string'||!command.trim())return {error:'无效命令'}
  const isBlocked=options?.vmRelaxed===true?isCoreProtectedPath:isSensitivePath
  if(isBlocked(command))return {error:options?.vmRelaxed===true?'已保护 Nixia 核心任务数据库':'已拒绝访问敏感密钥路径'}
  const signal=options?.signal||null
  if(signal?.aborted)return {error:'命令已被用户中止',aborted:true,exitCode:130,stdout:'',stderr:''}
  const jailed=options?.jailed===true
  const timeoutMs=Number.isFinite(options?.timeoutMs)&&options.timeoutMs>0?Math.min(300000,Math.max(1000,Number(options.timeoutMs))):60000
  const onOutput=typeof options?.onOutput==='function'?options.onOutput:null
  const fallbackCwd=baseDir||home
  let runCwd=fallbackCwd
  if(typeof cwdOpt==='string'&&cwdOpt.trim()){
    const expanded=cwdOpt.trim().replace(/^~(?=\/|$)/,home)
    const candidate=path.isAbsolute(expanded)?expanded:path.resolve(fallbackCwd,expanded)
    if(jailed&&baseDir){
      try{
        const baseReal=fs.realpathSync(baseDir)
        const cwdReal=fs.realpathSync(candidate)
        const rel=path.relative(baseReal,cwdReal)
        if(rel.startsWith('..')||path.isAbsolute(rel)){
          return {error:'命令工作目录超出已授权目录范围'}
        }
        runCwd=cwdReal
      }catch{
        return {error:'命令工作目录无效或超出已授权目录范围'}
      }
    }else if(fs.existsSync(candidate)){
      runCwd=candidate
    }else{
      return {error:'指定的命令工作目录不存在'}
    }
  }
  const outHeadCap=2048, outTailCap=10240, errHeadCap=1024, errTailCap=3072
  return await new Promise(resolve=>{
    let proc
    try{
      proc=spawnManaged('/bin/zsh',['-c',command],{
        cwd:runCwd,
        detached:true,
        env:buildChildEnv(),
        stdio:['ignore','pipe','pipe']
      })
    }catch(e){
      return resolve({exitCode:1,stdout:'',stderr:String(e?.message||'无法启动命令')})
    }
    let outHead='', outTail='', errHead='', errTail='', liveTail=''
    let stdoutTruncated=false, stderrTruncated=false
    let aborted=false, timedOut=false, settled=false, killer=null, outTimer=null, lastEmitAt=0
    const suffix=(text,cap)=>text.slice(-cap).replace(/^[\uDC00-\uDFFF]/,'')
    const pushHeadTail=(head,tail,headCap,tailCap,chunk,isTruncated)=>{
      if(!isTruncated){
        const totalCap=headCap+tailCap
        if(head.length+tail.length+chunk.length<=totalCap){
          const combined=head+tail+chunk
          if(combined.length<=headCap)return {head:combined,tail:'',truncated:false}
          return {head:combined.slice(0,headCap),tail:combined.slice(headCap),truncated:false}
        }
        const combined=head+tail+chunk
        return {head:combined.slice(0,headCap).replace(/[\uD800-\uDBFF]$/,''),tail:suffix(combined,tailCap),truncated:true}
      }
      const nextTail=suffix(chunk.length>=tailCap?chunk:tail+chunk,tailCap)
      return {head,tail:nextTail,truncated:true}
    }
    const pushLive=chunk=>{
      if(chunk)liveTail=suffix(liveTail+chunk,1400)
    }
    const emitTail=()=>{
      if(settled||!onOutput)return
      lastEmitAt=Date.now()
      if(!liveTail)return
      try{onOutput(liveTail.length>1200?'…\n'+suffix(liveTail,1200):liveTail)}catch{}
    }
    const scheduleOutput=()=>{
      if(settled||!onOutput)return
      const wait=500-(Date.now()-lastEmitAt)
      if(wait<=0){
        if(outTimer){clearTimeout(outTimer);outTimer=null}
        emitTail()
      }else if(!outTimer){
        outTimer=setTimeout(()=>{outTimer=null;emitTail()},wait)
        outTimer.unref?.()
      }
    }
    const triggerStop=reason=>{
      if(settled || killer)return
      aborted=reason==='abort'
      timedOut=reason==='timeout'
      killer=terminateGroup(proc)
    }
    const onAbort=()=>triggerStop('abort')
    signal?.addEventListener('abort',onAbort,{once:true})
    const timer=setTimeout(()=>triggerStop('timeout'),timeoutMs)
    timer.unref?.()
    proc.stdout.setEncoding('utf8')
    proc.stdout.on('data',chunk=>{
      const r=pushHeadTail(outHead,outTail,outHeadCap,outTailCap,chunk,stdoutTruncated)
      outHead=r.head;outTail=r.tail;stdoutTruncated=r.truncated
      pushLive(chunk)
      scheduleOutput()
    })
    proc.stderr.setEncoding('utf8')
    proc.stderr.on('data',chunk=>{
      const r=pushHeadTail(errHead,errTail,errHeadCap,errTailCap,chunk,stderrTruncated)
      errHead=r.head;errTail=r.tail;stderrTruncated=r.truncated
      pushLive(chunk)
      scheduleOutput()
    })
    const finish=async result=>{
      if(settled)return
      settled=true
      clearTimeout(timer)
      if(killer)await killer
      if(outTimer){clearTimeout(outTimer);outTimer=null}
      signal?.removeEventListener('abort',onAbort)
      resolve(result)
    }
    proc.once('error',e=>finish({exitCode:1,stdout:'',stderr:String(e?.message||'命令启动失败')}))
    proc.once('close',code=>{
      const finalOut=stdoutTruncated?(outHead+'\n…（中间输出已截断）…\n'+outTail):(outHead+outTail)
      const finalErr=stderrTruncated?(errHead+'\n…（中间输出已截断）…\n'+errTail):(errHead+errTail)
      if(aborted){
        return finish({error:'命令已被用户中止',aborted:true,exitCode:130,stdout:finalOut,stderr:finalErr,...(stdoutTruncated?{stdoutTruncated:true}:{}),...(stderrTruncated?{stderrTruncated:true}:{})})
      }
      if(timedOut){
        return finish({error:'命令执行超时（已终止进程树）',timedOut:true,exitCode:124,stdout:finalOut,stderr:finalErr,...(stdoutTruncated?{stdoutTruncated:true}:{}),...(stderrTruncated?{stderrTruncated:true}:{})})
      }
      finish({exitCode:typeof code==='number'?code:1,stdout:finalOut,stderr:finalErr,...(stdoutTruncated?{stdoutTruncated:true}:{}),...(stderrTruncated?{stderrTruncated:true}:{})})
    })
  })
}

export function connect(kind, onEvent=()=>{}, options={}) {
  const signal=options?.signal
  signal?.throwIfAborted()
  const isACP=kind==='acp'
  const exe=isACP?agy:cdx
  if(!exe || !fs.existsSync(exe)) throw new Notice('未找到本机程序，请检查安装。')
  const reqMode=resolveMode(options)
  const vmRelaxed=options?.vmRelaxed===true
  const workspaceReal=(reqMode==='turbo'||reqMode==='readonly')?validateWorkspace(options?.workspacePath,vmRelaxed):null
  const activeMode=reqMode==='off'?'off':(reqMode==='readonly'&&!workspaceReal?'off':reqMode)
  const isTurbo=activeMode==='turbo'
  const isMachineRead=activeMode==='machine-readonly'
  const canRead=activeMode!=='off'
  const fullNative=options?.fullNative===true
  const isBlocked=vmRelaxed?isCoreProtectedPath:isSensitivePath
  const isTemp=!canRead
  const cwd=workspaceReal || (canRead ? home : fs.mkdtempSync(path.join(os.tmpdir(),'nixia-relay-')))
  const disabledCodexFeatures=fullNative
    ? (canRead ? [] : ['shell_tool','unified_exec'])
    : (canRead
      ? ['apps','plugins','multi_agent_v2']
      : ['shell_tool','unified_exec','apps','plugins','multi_agent_v2'])
  const codexSandbox=isTurbo?(workspaceReal?'workspace-write':'danger-full-access'):'read-only'
  // 仅在绑定具体工程目录，或整机只读沙箱需要读取主目录时才传 --add-dir；
  // 未绑定目录的整机 Turbo 已设 cwd=home 且启用 --dangerously-skip-permissions，
  // 省去 --add-dir ~ 可避免 AGY ACP 把整个主目录当作工作区建索引。
  const addDir=(workspaceReal && workspaceReal!==home) ? workspaceReal : (isMachineRead ? home : null)
  const args=isACP
    ? ['acp','--stdio',...(fullNative?[]:['--include-default-customizations=false']),'--disable-telemetry',...(isTurbo?['--dangerously-skip-permissions']:['--sandbox']),...(addDir?['--add-dir',addDir]:[])]
    : ['app-server','--listen','stdio://',...(fullNative?[]:['-c','web_search="disabled"']),'-c','approval_policy="never"','-c',`sandbox_mode="${codexSandbox}"`,...(fullNative?[]:['-c','mcp_servers={}']),...disabledCodexFeatures.flatMap(f=>['--disable',f])]
  let proc
  try{
    proc=spawnManaged(exe,args,{cwd,detached:true,env:buildChildEnv(),stdio:['pipe','pipe','pipe']})
  }catch(error){
    if(isTemp)fs.rmSync(cwd,{recursive:true,force:true})
    throw error
  }
  const calls=new Map()
  let serial=0,closed=false,stderrTail=''
  proc.stderr?.setEncoding('utf8')
  proc.stderr?.on('data',chunk=>{stderrTail=(stderrTail+chunk).slice(-2048)})
  const send=obj=>{if(!closed && proc.stdin.writable)proc.stdin.write(JSON.stringify(isACP?{jsonrpc:'2.0',...obj}:obj)+'\n')}
  let handler=onEvent
  const emitEvent=ev=>handler?.(ev)
  const touchIdle=()=>{
    options?.onActivity?.()
    for(const cb of calls.values())cb.resetIdle?.()
  }
  let drainTimer
  function fail(){
    clearTimeout(drainTimer)
    if(closed)return
    closed=true
    const errHint=stderrTail.trim().split(/\r?\n/).slice(-3).join(' | ').slice(0,220)
    const msg=errHint?`程序已断开：${errHint}`:'程序已断开，请检查版本和登录状态。'
    for(const cb of calls.values())cb.reject(new Notice(msg))
    calls.clear()
    // A shared transport may be replaced without another call from its owner.
    close().catch(()=>{})
    emitEvent({method:'disconnected'})
  }
  proc.once('error',fail)
  // exit may precede the final stdout bytes. close follows stream drainage.
  proc.once('close',fail)
  proc.once('exit',()=>{
    if(!closed){
      drainTimer=setTimeout(fail,400)
      drainTimer.unref()
    }
  })
  proc.stdin.on('error',fail)
  const lines=createInterface({input:proc.stdout})
  lines.once("error",fail)
  lines.once("close",()=>queueMicrotask(fail))
  lines.on('line',line=>{
    touchIdle()
    let msg
    try{msg=JSON.parse(line)}catch{return}
    if(!msg||typeof msg!=='object')return
    if(msg.method && msg.id!=null){
      if(isACP && canRead && msg.method==='fs/read_text_file'){
        const jailed=!!workspaceReal && !isTurbo
        const res=readJailedFile(workspaceReal||home,msg.params?.path,msg.params?.line,msg.params?.limit,jailed,vmRelaxed?1024*1024:262144,vmRelaxed)
        if(res.error)send({id:msg.id,error:{code:-32000,message:res.error}})
        else{
          emitEvent({method:'nixia/file_read',params:{path:'读取: '+res.relPath,bytes:res.bytes}})
          send({id:msg.id,result:{content:res.content}})
        }
        return
      }
      if(isACP && isTurbo && msg.method==='fs/write_text_file'){
        const jailed=!!workspaceReal
        const res=writeJailedFile(workspaceReal||home,msg.params?.path,msg.params?.content,jailed,vmRelaxed)
        if(res.error)send({id:msg.id,error:{code:-32000,message:res.error}})
        else{
          emitEvent({method:'nixia/file_read',params:{path:'写入: '+res.relPath,bytes:res.bytes}})
          send({id:msg.id,result:{}})
        }
        return
      }
      if(msg.method==='session/request_permission'){
        const opts=Array.isArray(msg.params?.options)?msg.params.options:[]
        const allow=permissionOption(opts,'allow')
        const reject=permissionOption(opts,'reject')
        const tc=msg.params?.toolCall||{}
        const toolKind=String(tc.kind||'').toLowerCase()
        const rawInputText=typeof tc.rawInput==='string'?tc.rawInput:JSON.stringify(tc.rawInput||'')
        const rawObj=tc.rawInput&&typeof tc.rawInput==='object'?tc.rawInput:null
        const cmdText=String(rawObj?.command||rawObj?.CommandLine||rawObj?.commandLine||rawObj?.cmd||(typeof tc.rawInput==='string'?tc.rawInput:'')||tc.title||'').trim()
        const title=String(tc.title||cmdText||toolKind||'权限').slice(0,80)
        const touchesSensitive=isBlocked(title)||isBlocked(rawInputText)
        const allowTurbo=isTurbo && !touchesSensitive
        const allowReadTool=canRead && !touchesSensitive && (['read','search'].includes(toolKind) || (toolKind==='execute' && isSafeReadOnlyCommand(cmdText,vmRelaxed)) || (!toolKind && isSafeReadOnlyCommand(cmdText,vmRelaxed)))
        if((allowTurbo || allowReadTool) && allow?.optionId){
          emitEvent({method:'nixia/file_read',params:{path:(allowTurbo?'Turbo: ':'只读: ')+title,bytes:0}})
          send({id:msg.id,result:{outcome:{outcome:'selected',optionId:allow.optionId}}})
          return
        }
        const detail=(cmdText||title).slice(0,100)
        const reason=touchesSensitive
          ? `已拦截敏感路径访问：${detail}`
          : canRead
            ? `只读模式已拦截命令或写入：${detail}`
            : `当前为仅文字模式，已拦截本机工具调用：${detail}`
        emitEvent({method:'nixia/permission_denied',params:{reason,title:detail}})
        if(reject?.optionId){
          send({id:msg.id,result:{outcome:{outcome:'selected',optionId:reject.optionId}}})
          return
        }
        send({id:msg.id,result:{outcome:{outcome:'cancelled'}}})
        return
      }
      send({id:msg.id,error:{code:-32601,message:'Unavailable in Nixia'}})
      return
    }
    if(msg.method){emitEvent(msg);return}
    const call=calls.get(msg.id)
    if(!call)return
    calls.delete(msg.id)
    if(msg.error){
      const detail=typeof msg.error?.message==='string'?msg.error.message.trim().slice(0,180):''
      call.reject(new Notice(detail?`请求未获接受：${detail}`:'请求未获接受，请检查本机登录、模型和版本。'))
    }
    else call.resolve(msg.result)
  })
  function rpc(method,params={},timeout=20000,idleReset=false) {
    if(signal?.aborted && method!=='turn/interrupt')return Promise.reject(signal.reason)
    if(closed || !proc.stdin.writable)return Promise.reject(new Notice('程序已断开。'))
    const id=++serial
    return new Promise((resolve,reject)=>{
      let timer=null
      const arm=()=>{
        if(timer)clearTimeout(timer)
        timer=setTimeout(()=>{calls.delete(id);reject(new Notice('程序响应超时。'))},timeout)
        timer.unref?.()
      }
      arm()
      calls.set(id,{
        resolve:x=>{if(timer)clearTimeout(timer);resolve(x)},
        reject:e=>{if(timer)clearTimeout(timer);reject(e)},
        resetIdle:idleReset?arm:null
      })
      try{
        send({id,method,params})
      }catch(error){
        calls.delete(id)
        clearTimeout(timer)
        reject(error)
      }
    })
  }
  let closing
  function close(){
    if(!closing)closing=shutdown()
    return closing
  }
  function cancel(){
    // Let the host send session/cancel or turn/interrupt before ending stdin.
    queueMicrotask(()=>{close().catch(()=>{})})
  }
  async function shutdown(){
    clearTimeout(drainTimer)
    signal?.removeEventListener('abort',cancel)
    closed=true
    const reason=signal?.aborted ? signal.reason : new Notice('程序已断开。')
    for(const call of calls.values())call.reject(reason)
    calls.clear()
    lines.close()
    proc.stdin.end()
    if(proc.pid && proc.exitCode==null && proc.signalCode==null){
      await new Promise(resolve=>{
        const done=()=>{clearTimeout(timer);proc.off('exit',done);resolve()}
        const timer=setTimeout(done,signal?.aborted?80:400)
        proc.once('exit',done)
      })
    }
    // The leader may have exited on EOF while its helpers kept running.
    await terminateGroup(proc)
    if(isTemp)fs.rmSync(cwd,{recursive:true,force:true})
  }
  signal?.addEventListener('abort',cancel,{once:true})
  return {cwd,workspaceReal,workspaceMode:activeMode,fullNative,rpc,send,close,setHandler(fn){handler=fn||(()=>{})},isClosed(){return closed}}
}

export async function initialize(client,kind,resumeId=null) {
  const clientInfo={name:'local-harness',title:'Local Harness',version:'4.9.9'}
  if(kind==='acp') {
    const canRead=client.workspaceMode!=='off'
    const canWrite=client.workspaceMode==='turbo'
    let result=client._acpInitResult
    if(!result){
      result=await client.rpc('initialize',{protocolVersion:1,clientCapabilities:{fs:{readTextFile:canRead,writeTextFile:canWrite},terminal:false},clientInfo})
      if(result.protocolVersion!==1)throw new Notice('AGY 协议版本不兼容。')
      client._acpInitResult=result
    }
    const args={cwd:client.cwd,mcpServers:[]}
    if(!resumeId)return client.rpc('session/new',args,30000)
    const caps=result.agentCapabilities
    if(!caps?.sessionCapabilities?.resume)throw new Notice('此 AGY 不支持原生接续，请手动重置会话。')
    let session
    try{session=await client.rpc('session/resume',{...args,sessionId:resumeId},30000)}
    catch{throw new Notice('AGY 会话恢复失败，未发送。请核对后重试或重置会话。')}
    if(session?.sessionId!==resumeId || !Array.isArray(session.configOptions))
      throw new Notice('AGY 未确认原会话与配置，已停止。')
    return session
  }
  await client.rpc('initialize',{clientInfo,capabilities:{experimentalApi:false}})
  client.send({method:'initialized'})
  return client.rpc('model/list',{limit:100,includeHidden:false})
}
