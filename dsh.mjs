import {textPrefix} from './text.mjs'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import {Notice,validateWorkspace,buildChildEnv,terminateGroup,spawnManaged} from './connections.mjs'

export const executable='/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh'
const ledger=path.join(os.homedir(),'.dsh','.dshw-usage.json')
export function usageDSH(file=ledger,now=new Date(),onReadError){
  const result={installed:fs.existsSync(executable)}
  try {
    const info=fs.lstatSync(file)
    if(!info.isFile() || info.uid!==process.getuid() || info.size>2*1024*1024)return result
    const data=JSON.parse(fs.readFileSync(file,'utf8'))
    const book=data.accounting?.books?.[data.accounting?.active]
    if(!['CNY','USD'].includes(book?.currency))return result
    result.currency=book.currency
    result.stamp=info.mtimeMs
    if(Number.isFinite(data.lastBalance))result.balance=data.lastBalance
    if(data.date===now.toLocaleDateString('sv-SE') && Number.isFinite(data.todayUsage) && data.todayUsage>=0)result.today=data.todayUsage
  }catch(err){
    if(err?.code && err.code!=='ENOENT')onReadError?.()
  }
  return result
}

// 每次显式提交均新建独立会话，绝不接管桌面端前台会话。
export async function runDSH(text,emit,signal,bin=executable,model='',effort='',options={}){
  model ||= 'deepseek-flash'
  if(model!=='deepseek-flash'||!['','low','high'].includes(effort))
    throw new Notice('请重新选择 DSH 模型和推理强度。')
  const start=Date.now()
  if(!options?.bypassQuota){
    const status=usageDSH()
    if(status.balance<=0 && Date.now()-status.stamp<300000)throw new Notice('DSH 近期记录显示余额不足，请在客户端核对。')
  }
  if(!fs.existsSync(bin))throw new Notice('未找到 DeepSeek Harness 客户端。')
  signal?.throwIfAborted()
  const wsMode=options?.workspaceMode||'off'
  const workspaceReal=(wsMode==='turbo'||wsMode==='readonly')?validateWorkspace(options?.workspacePath,options?.vmRelaxed===true):null
  const isMachineRead=!workspaceReal && wsMode==='machine-readonly'
  const isTurbo=wsMode==='turbo'
  const tmpDir=fs.mkdtempSync(path.join(os.tmpdir(),'nixia-dsh-'))
  const runCwd=workspaceReal || ((isTurbo || isMachineRead) ? os.homedir() : tmpDir)
  try{
    // 临时配置文件放在独立临时目录，避免污染用户工程的 git 状态。
    const patch=path.join(tmpDir,'account.yml')
    fs.writeFileSync(patch,`- id: agent-default-model
  name: "@deepseek-ai/dsh-agent-default-model"
  config:
    provider: deepseek-account
    model: ${model}
    reasoningEffort: ${effort||'null'}
- id: authorization
  disabled: false
- id: deepseek-account
  disabled: false
- id: credentials
  disabled: false
`,{mode:0o600,flag:'wx'})
    const permArgs=isTurbo
      ? ['--permission-mode','workspace-write','--approval-policy','never']
      : (workspaceReal || isMachineRead)
        ? ['--permission-mode','read-only','--approval-policy','never']
        : ['--permission-mode','read-only','--approval-policy','ask']
    const reply=await new Promise((resolve,reject)=>{
      const proc=spawnManaged(bin,['headless','--patch',patch,...permArgs,'-'],{
        cwd:runCwd,detached:true,env:buildChildEnv(),
        stdio:['pipe','pipe','pipe']
      })
      let awaitingApproval=false,body='',detail='',truncated=false,killer,stopped=false,settled=false,idleTimer=null
      function cancel(){
        if(stopped || settled)return
        stopped=true
        killer??=terminateGroup(proc)
      }
      const resetIdle=()=>{
        options?.onActivity?.()
        if(idleTimer)clearTimeout(idleTimer)
        idleTimer=setTimeout(cancel,360000)
        idleTimer.unref?.()
      }
      resetIdle()
      signal?.addEventListener('abort',cancel,{once:true})
      proc.stdin.on('error',()=>{})
      proc.stderr.setEncoding('utf8')
      proc.stderr.on('data',data=>{
        resetIdle()
        detail=(detail+data).slice(-4096)
        if(!stopped && permArgs.includes('ask') &&
          /(?:\b(?:waiting for (?:user )?approval|approval required|approve\b[^\n]{0,100})|等待审批|是否批准)\s*[:?？]?\s*[\[(]y(?:es)?\/n(?:o)?[\])]\s*[:?？]?\s*$/i.test(detail)){
          awaitingApproval=true
          cancel()
        }
      })
      proc.stdout.setEncoding('utf8')
      proc.stdout.on('data',data=>{
        if(signal?.aborted)return
        resetIdle()
        if(truncated)return
        const outCap=options?.vmRelaxed===true?160000:65000
        const part=textPrefix(data,outCap-body.length)
        if(part.length<data.length)truncated=true
        if(part){
          body+=part
          emit?.({delta:part})
        }
      })
      proc.once('error',()=>{
        if(settled)return
        settled=true;stopped=true
        if(idleTimer)clearTimeout(idleTimer)
        signal?.removeEventListener('abort',cancel)
        reject(new Notice('无法启动 DSH 程序，请检查安装。'))
      })
      // A helper can inherit stdout and delay close after the headless CLI exits.
      proc.once('exit',()=>{killer??=terminateGroup(proc)})
      proc.once('close',async code=>{
        if(settled)return
        settled=true
        if(idleTimer)clearTimeout(idleTimer)
        signal?.removeEventListener('abort',cancel)
        if(killer)await killer
        if(stopped || signal?.aborted){
          if(signal?.aborted){const err=new Error('DSH 已中断，请核对后再试。');err.name='AbortError';return reject(err)}
          if(awaitingApproval){
            const hint='DSH 正在等待审批，请在 DSH 桌面处理。'
            return body.trim()?resolve(body.trim()+'\n（任务中断，'+hint+'）'):reject(new Notice(hint))
          }
          return reject(new Notice('DSH 已中断或超时，请核对后再试。'))
        }
        if(!body.trim()){
          let reason='DSH 未返回正文，请检查账户登录、模型权限和推理档位。'
          if(/auth|401|sign.in|login|api.?key|credential/i.test(detail))reason='请检查 DSH 的登录和模型配置。'
          else if(/402|insufficient balance/i.test(detail))reason='DSH 账户余额不足。'
          else if(/permission|approval|sandbox/i.test(detail))reason='任务需要额外权限，请在 DSH 桌面处理。'
          return reject(new Notice(reason))
        }
        resolve(body.trim()+(truncated?'\n（长回复已截断）':'')+(code!==0?'\n（DSH 异常中断，仅保留已收到的内容，请核对执行结果。）':''))
      })
      const phaseLabel=isTurbo?(workspaceReal?'DSH 正在处理 · 工程 Turbo 模式':'DSH 正在处理 · 整机 Turbo 模式'):workspaceReal?'DSH 正在处理 · 工程只读模式':isMachineRead?'DSH 正在处理 · 整机只读模式':'DSH 正在处理 · 本机只读会话'
      emit?.({phase:phaseLabel,model})
      const sys=isTurbo
        ? '你是运行在用户本机 macOS 环境中的工程协作智能体（Turbo 模式），直接向用户汇报，默认使用中文。可直接读写文件与执行验证命令，汇报实际改动与结果，不要把用户称呼为“妮夏”。'
        : (workspaceReal || isMachineRead)
          ? '你是运行在用户本机 macOS 环境中的只读分析智能体，直接向用户汇报，默认使用中文。可只读查看本机文件与目录结构，不要修改文件，不要把用户称呼为“妮夏”。'
          : '你是用户的文字协作智能体，直接向用户作答，默认使用中文。只处理下方材料，不要调用工具或读取文件，不要把用户称呼为“妮夏”。'
      proc.stdin.end(sys+'\n\n'+text)
    })
    return {text:reply,model,elapsedMs:Date.now()-start}
  } finally{fs.rmSync(tmpDir,{recursive:true,force:true})}
}
