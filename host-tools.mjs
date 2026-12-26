import {textPrefix} from './text.mjs'
import {readJailedFile} from './connections.mjs'
export function runBatchReadFiles(base,items,readJailed,vmRelaxed){
  if(!Array.isArray(items)||!items.length)return {error:'请提供要读取的文件列表 items'}
  const slice=items.slice(0,6)
  let remainJson=20000
  const maxFull=vmRelaxed?1024*1024:262144
  const suffix='\n…（批量读取已截断）'
  const files=[]
  for(const item of slice){
    if(!item||typeof item.path!=='string'||!item.path.trim()){
      files.push({error:'无效路径项'})
      continue
    }
    const r=readJailedFile(base,item.path,item.start_line,item.max_lines,readJailed,maxFull,vmRelaxed)
    if(r.error){files.push({path:item.path,error:r.error});continue}
    const entry=r.truncated?{...r,nextLine:r.endLine+1}:{...r}
    const fullJsonLen=r.content.length>remainJson?Infinity:JSON.stringify(entry).length
    if(fullJsonLen<=remainJson){
      remainJson-=fullJsonLen
      files.push(entry)
      continue
    }
    if(remainJson<=220){
      files.push({relPath:r.relPath,totalLines:r.totalLines,bytes:r.bytes,batchTruncated:true,error:'批量输出预算已满，请单独读取此文件'})
      continue
    }
    const startLine=Number.isInteger(r.startLine)&&r.startLine>0?r.startLine:1
    // JSON escapes can only increase length. A cut through the last line
    // cannot fit as a whole line because the prefix already fills the budget.
    const allLines=r.content.slice(0,remainJson).split('\n')
    const makeClipped=(lineCount,singleLineLen=null)=>{
      const kept=singleLineLen!=null
        ? [textPrefix(allLines[0],singleLineLen)]
        : allLines.slice(0,lineCount)
      const endLine=kept.length>0?(startLine+kept.length-1):Math.max(0,startLine-1)
      const singleLineClipped=singleLineLen!=null && singleLineLen<allLines[0].length
      return {...r,content:kept.join('\n')+suffix,endLine,nextLine:singleLineClipped?startLine:endLine+1,...(singleLineClipped?{lineTruncated:true}:{}),truncated:true,batchTruncated:true}
    }
    let lo=1,hi=allLines.length,best=null
    while(lo<=hi){
      const mid=(lo+hi)>>1
      const cand=makeClipped(mid)
      if(JSON.stringify(cand).length<=remainJson){best=cand;lo=mid+1}
      else hi=mid-1
    }
    if(!best){
      let clo=1,chi=allLines[0].length
      while(clo<=chi){
        const mid=(clo+chi)>>1
        const cand=makeClipped(1,mid)
        if(JSON.stringify(cand).length<=remainJson){best=cand;clo=mid+1}
        else chi=mid-1
      }
    }
    if(!best){
      files.push({relPath:r.relPath,totalLines:r.totalLines,bytes:r.bytes,batchTruncated:true,error:'批量输出预算已满，请单独读取此文件'})
      continue
    }
    remainJson=Math.max(0,remainJson-JSON.stringify(best).length)
    files.push(best)
  }
  return {files,count:files.length}
}

export function buildDeepSeekTools(isTurbo){
  const tools=[
    {type:'function',function:{name:'list_dir',description:'列出本机目录中的文件和子目录',parameters:{type:'object',properties:{path:{type:'string',description:'目录路径，相对当前工作目录或绝对路径，可用 ~ 表示用户主目录'}},required:['path']}}},
    {type:'function',function:{name:'read_file',description:'只读查看本机文本或源码文件',parameters:{type:'object',properties:{path:{type:'string',description:'文件路径'},start_line:{type:'integer',description:'起始行号（从1开始，可选）'},max_lines:{type:'integer',description:'最多读取行数（可选）'}},required:['path']}}},
    {type:'function',function:{name:'read_files',description:'批量只读查看多个本机文本或源码文件（单次最多 6 个，减少工具往返和 Token 消耗）',parameters:{type:'object',properties:{items:{type:'array',items:{type:'object',properties:{path:{type:'string'},start_line:{type:'integer'},max_lines:{type:'integer'}},required:['path']}}},required:['items']}}},
    {type:'function',function:{name:'search_files',description:'在指定目录内按文件名或文本关键词搜索（最多40条）',parameters:{type:'object',properties:{dir:{type:'string',description:'搜索目录路径'},query:{type:'string',description:'搜索关键词'}},required:['dir','query']}}}
  ]
  if(isTurbo){
    tools.push({type:'function',function:{name:'write_file',description:'写入或创建本机文本/源码文件',parameters:{type:'object',properties:{path:{type:'string',description:'文件路径（相对当前工作目录或绝对路径，可用 ~）'},content:{type:'string',description:'完整文件内容'}},required:['path','content']}}})
    tools.push({type:'function',function:{name:'edit_file',description:'精确替换本机文件中的指定文本片段',parameters:{type:'object',properties:{path:{type:'string',description:'文件路径'},target:{type:'string',description:'要替换的原始文本'},replacement:{type:'string',description:'替换后的新文本'},replace_all:{type:'boolean',description:'为 true 时替换全部匹配项；默认 false，若匹配多处将报错以避免误改'}},required:['path','target','replacement']}}})
    tools.push({type:'function',function:{name:'run_command',description:'在本机终端执行 shell 命令（用于编译、测试、git 等）',parameters:{type:'object',properties:{command:{type:'string',description:'要执行的 shell 命令'},cwd:{type:'string',description:'执行目录（可选，默认当前工作目录）'},timeout_sec:{type:'integer',description:'超时秒数（5–300，默认 90）'}},required:['command']}}})
  }
  return tools
}
