import AppKit
import SwiftUI

extension Coordinator {
    // MARK: - 执行前轻量 Git 快照与一键回滚
    private static func runGitSync(cwd:String,args:[String],timeout:Double=1.5,maxBytes:Int=4_194_304)->(code:Int32,stdout:String,truncated:Bool)? {
        guard FileManager.default.isExecutableFile(atPath:"/usr/bin/git") else{return nil}
        let proc=Process()
        proc.executableURL=URL(fileURLWithPath:"/usr/bin/git")
        proc.arguments=["-C",cwd]+args
        let pipe=Pipe()
        proc.standardOutput=pipe
        proc.standardError=FileHandle.nullDevice
        do{try proc.run()}catch{return nil}
        let deadline=DispatchWorkItem{if proc.isRunning {proc.terminate()}}
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+timeout,execute:deadline)
        let reader=pipe.fileHandleForReading
        var data=Data()
        var truncated=false
        while true {
            let chunk=reader.availableData
            if chunk.isEmpty {break}
            if data.count < maxBytes {
                let remain=maxBytes-data.count
                if chunk.count <= remain {data.append(chunk)}
                else {
                    data.append(chunk.prefix(remain))
                    truncated=true
                    try? reader.close()
                    if proc.isRunning {proc.terminate()}
                    break
                }
            } else {
                truncated=true
                try? reader.close()
                if proc.isRunning {proc.terminate()}
                break
            }
        }
        proc.waitUntilExit()
        deadline.cancel()
        return (proc.terminationStatus,String(decoding:data,as:UTF8.self),truncated)
    }

    typealias GitSnapshot=(ref:String,indexRef:String?,untracked:[String],truncated:Bool,identity:String,backup:[String:UntrackedBackup],full:Bool)

    static func repositoryIdentity(_ root:String)->String? {
        let url=URL(fileURLWithPath:root).standardizedFileURL.resolvingSymlinksInPath()
        guard let attrs=try? FileManager.default.attributesOfItem(atPath:url.appendingPathComponent(".git").path),
              let device=attrs[.systemNumber] as? NSNumber,let inode=attrs[.systemFileNumber] as? NSNumber else{return nil}
        return "\(device)-\(inode):"+url.path
    }

    static func captureGitSnapshot(workspace:String)->GitSnapshot? {
        guard let root=GitDiffHelper.findGitRoot(workspace),let identity=repositoryIdentity(root) else{return nil}
        var ref=""
        var indexRef:String?=nil
        guard let stash=runGitSync(cwd:root,args:["stash","create"]),stash.code==0 else{return nil}
        ref=stash.stdout.trimmingCharacters(in:.whitespacesAndNewlines)
        if !ref.isEmpty {
            if let idxRes=runGitSync(cwd:root,args:["rev-parse","\(ref)^2"]),idxRes.code==0 {
                let idxVal=idxRes.stdout.trimmingCharacters(in:.whitespacesAndNewlines)
                if !idxVal.isEmpty {indexRef=idxVal}
            }
        } else if let head=runGitSync(cwd:root,args:["rev-parse","HEAD"]),head.code==0 {
            ref=head.stdout.trimmingCharacters(in:.whitespacesAndNewlines)
            if !ref.isEmpty {indexRef=ref}
        }
        guard !ref.isEmpty,indexRef != nil else{return nil}
        let maxUntracked=5000
        var untracked:[String]=[]
        var isTruncated=false
        if let ut=runGitSync(cwd:root,args:["ls-files","--others","--exclude-standard","-z"]),ut.code==0 {
            if ut.truncated {
                isTruncated=true
            } else {
                let items=ut.stdout.split(separator:"\0").map(String.init)
                if items.count > maxUntracked {
                    isTruncated=true
                } else {
                    untracked=items
                }
            }
        } else {isTruncated=true}
        guard repositoryIdentity(root)==identity else{return nil}
        let backup=UntrackedBackup.captureReport(untracked,root:URL(fileURLWithPath:root))
        return (ref,indexRef,untracked,isTruncated,identity,backup.items,backup.full)
    }

    func applySnapshot(_ snap:GitSnapshot,to step:inout RelayStep){
        step.preSnapshotIdentity=snap.identity
        step.preSnapshotRef=snap.ref
        step.preIndexRef=snap.indexRef
        step.untrackedBackup=snap.backup.isEmpty ? nil:snap.backup
        step.untrackedBackupFull=snap.full ? true:nil
        step.preUntracked=snap.untracked
        step.preUntrackedTruncated=snap.truncated
    }

    private static func performRollback(workspace:String,identity:String,ref:String,indexRef:String?,preUntracked:[String]?,preUntrackedTruncated:Bool?,backup:[String:UntrackedBackup]?)->(ok:Bool,banner:String){
        guard let rootRes=runGitSync(cwd:workspace,args:["rev-parse","--show-toplevel"]),rootRes.code==0 else{
            return (false,"当前目录不是有效的 Git 仓库。")
        }
        let root=rootRes.stdout.trimmingCharacters(in:.whitespacesAndNewlines)
        guard repositoryIdentity(root)==identity else{
            return (false,"当前仓库与快照来源不一致，未执行回滚。")
        }
        let idx=indexRef ?? ref
        func paths(_ args:[String])->Set<String>? {
            guard let res=runGitBytes(cwd:root,args:args,timeout:5),res.code==0,!res.truncated,
                  let list=String(data:res.data,encoding:.utf8) else{return nil}
            return Set(list.split(separator:"\0").map(String.init))
        }
        guard let snapshot=paths(["ls-tree","-r","--name-only","-z",ref]),
              let staged=paths(["ls-tree","-r","--name-only","-z",idx]),
              let repoDir=runGitSync(cwd:root,args:["rev-parse","--absolute-git-dir"]),repoDir.code==0,
              !FileManager.default.fileExists(atPath:repoDir.stdout.trimmingCharacters(in:.newlines)+"/index.lock")
        else{return (false,"快照不可用、文件列表不完整或 Git 已锁定，未开始回滚。")}
        let wasTruncated=preUntracked==nil || preUntrackedTruncated==true || (preUntrackedTruncated==nil && (preUntracked?.count ?? 0)>=500)
        let fm=FileManager.default
        let base=URL(fileURLWithPath:root).standardizedFileURL.resolvingSymlinksInPath()
        let original=Set(preUntracked ?? [])
        var files=[(path:String,url:URL,data:Data,mode:Int)]()
        for (path,blob) in backup ?? [:] {
            guard original.contains(path),!snapshot.contains(path),!staged.contains(path),
                  let url=UntrackedBackup.target(path,in:base),let data=blob.verifiedData() else{
                return (false,"未跟踪文件备份缺失、损坏或路径冲突，未开始回滚。")
            }
            files.append((path,url,data,blob.mode))
        }
        var trashed=0
        func moveAside(_ rel:String)->Bool {
            let target=base.appendingPathComponent(rel)
            let parent=target.deletingLastPathComponent()
            guard parent.standardizedFileURL.path==parent.resolvingSymlinksInPath().path else{return false}
            do {
                let attrs=try fm.attributesOfItem(atPath:target.path)
                guard let kind=attrs[.type] as? FileAttributeType,kind == .typeRegular || kind == .typeSymbolicLink else{return false}
                try fm.trashItem(at:target,resultingItemURL:nil)
                trashed+=1
                return true
            } catch let error as NSError {
                return error.domain==NSCocoaErrorDomain && error.code==NSFileReadNoSuchFileError
            }
        }
        // Restore only entries present in the snapshot. Never discard newly staged files with reset --hard.
        if !snapshot.isEmpty {
            guard runGitSync(cwd:root,args:["restore","--source="+ref,"--worktree","--overlay","--","."],timeout:8)?.code==0
            else{return (false,"恢复工作区失败，部分文件可能已变化，请检查 Git 状态。")}
        }
        guard runGitSync(cwd:root,args:["read-tree",idx],timeout:5)?.code==0 else{
            return (false,"暂存区恢复失败，已暂停后续清理，请检查 Git 状态。")
        }
        // Present in the original index but absent on disk means an unstaged deletion.
        for rel in staged.subtracting(snapshot) where !moveAside(rel) {
            return (false,"无法恢复快照中的删除状态，请检查 "+rel)
        }
        guard runGitSync(cwd:root,args:["diff","--cached","--quiet",idx,"--"],timeout:6)?.code==0,
              runGitSync(cwd:root,args:["diff","--quiet",ref,"--"],timeout:6)?.code==0 else{
            return (false,"工作区或暂存区与快照不一致，已暂停清理，请检查 Git 状态。")
        }
        for file in files {
            guard UntrackedBackup.target(file.path,in:base) != nil else{return (false,"文件路径已变化，已暂停恢复。")}
            do {
                if let attrs=try? fm.attributesOfItem(atPath:file.url.path) {
                    if attrs[.type] as? FileAttributeType == .typeRegular,
                       (attrs[.size] as? NSNumber)?.intValue==file.data.count,
                       (attrs[.posixPermissions] as? NSNumber)?.intValue==file.mode,
                       (try? Data(contentsOf:file.url))==file.data {continue}
                    guard moveAside(file.path) else{return (false,"无法保留当前版本，已暂停恢复 "+file.path)}
                }
                try fm.createDirectory(at:file.url.deletingLastPathComponent(),withIntermediateDirectories:true)
                try file.data.write(to:file.url,options:.withoutOverwriting)
                try fm.setAttributes([.posixPermissions:file.mode & 0o777],ofItemAtPath:file.url.path)
            }catch{return (false,"未跟踪文件恢复失败，备份仍保留："+file.path)}
        }
        if wasTruncated {
            return (true,"已回滚已跟踪文件（原始未跟踪文件列表不完整，已跳过自动清理）。")
        }
        guard let current=paths(["ls-files","--others","--exclude-standard","-z"]) else{
            return (false,"已恢复已跟踪文件，无法完整读取新增文件列表，未自动清理。")
        }
        for rel in current.subtracting(Set(preUntracked ?? [])) where !moveAside(rel) {
            return (false,"已恢复已跟踪文件，新增文件未全部移入废纸篓，请检查 "+rel)
        }
        if original.count>files.count {
            return (true,"已回滚跟踪文件。未跟踪文件已核对 \(files.count) 个，另有 \(original.count-files.count) 个无内容备份。")
        }
        return (true,trashed>0 ? "已核对工作区和暂存区，已将 \(trashed) 个文件移入废纸篓。":"已回滚并核对工作区和暂存区。")
    }

    func rollbackStep(_ stepId:UUID,async:Bool=false){
        guard canMutateGit else{banner="请等待模型运行和 Git 操作完成。";return}
        guard let ws=effectiveWorkspacePath,let step=job.steps.first(where:{$0.id==stepId}),
              (step.worktreePath == nil || step.worktreeApplied == true),
              let ref=step.preSnapshotRef,!ref.isEmpty else{
            if !rollingBack {banner="该步骤没有可回滚的 Git 快照。"}
            return
        }
        guard let identity=step.preSnapshotIdentity else{banner="旧快照缺少仓库身份，已停用一键回滚。";return}
        let targetId=job.id
        let idxRef=step.preIndexRef
        let preUT=step.preUntracked
        let preTrunc=step.preUntrackedTruncated
        if !async {
            let result=Self.performRollback(workspace:ws,identity:identity,ref:ref,indexRef:idxRef,preUntracked:preUT,preUntrackedTruncated:preTrunc,backup:step.untrackedBackup)
            if result.ok {workspaceCache=nil;onTurboStepCompleted?()}
            banner=result.banner
            return
        }
        rollingBack=true;refreshBusyState()
        banner="正在回滚工作区…"
        DispatchQueue.global(qos:.userInitiated).async{
            let result=Self.performRollback(workspace:ws,identity:identity,ref:ref,indexRef:idxRef,preUntracked:preUT,preUntrackedTruncated:preTrunc,backup:step.untrackedBackup)
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.rollingBack=false;self.refreshBusyState()
                guard self.job.id==targetId else{return}
                if result.ok {self.workspaceCache=nil;self.onTurboStepCompleted?()}
                self.banner=result.banner
            }
        }
    }

    static var worktreeRootDir:URL {
        if let override=ProcessInfo.processInfo.environment["NIXIA_WORKTREE_ROOT"],!override.isEmpty {
            let url=URL(fileURLWithPath:override,isDirectory:true)
            try? FileManager.default.createDirectory(at:url,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            return url
        }
        let base=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("NixiaPublic/worktrees",isDirectory:true)
        try? FileManager.default.createDirectory(at:base,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        return base
    }

    private static func runGitBytes(cwd:String,args:[String],timeout:Double=6.0,maxBytes:Int=8_388_608)->(code:Int32,data:Data,truncated:Bool)? {
        guard FileManager.default.isExecutableFile(atPath:"/usr/bin/git") else{return nil}
        let proc=Process()
        proc.executableURL=URL(fileURLWithPath:"/usr/bin/git")
        proc.arguments=["-C",cwd]+args
        let pipe=Pipe()
        proc.standardOutput=pipe
        proc.standardError=FileHandle.nullDevice
        do{try proc.run()}catch{return nil}
        let deadline=DispatchWorkItem{if proc.isRunning {proc.terminate()}}
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+timeout,execute:deadline)
        let reader=pipe.fileHandleForReading
        var data=Data()
        var truncated=false
        while true {
            let chunk=reader.availableData
            if chunk.isEmpty {break}
            if data.count < maxBytes {
                let remain=maxBytes-data.count
                if chunk.count <= remain {data.append(chunk)}
                else {
                    data.append(chunk.prefix(remain))
                    truncated=true
                    try? reader.close()
                    if proc.isRunning {proc.terminate()}
                    break
                }
            } else {
                truncated=true
                try? reader.close()
                if proc.isRunning {proc.terminate()}
                break
            }
        }
        proc.waitUntilExit()
        deadline.cancel()
        return (proc.terminationStatus,data,truncated)
    }

    static func createIsolatedWorktree(repoRoot:String,baseRef:String,groupId:UUID,tag:String)->String? {
        let target=worktreeRootDir.appendingPathComponent("\(groupId.uuidString.prefix(8))-\(tag)")
        let fm=FileManager.default
        if fm.fileExists(atPath:target.path) {
            removeIsolatedWorktree(repoRoot:repoRoot,worktreePath:target.path)
        }
        guard let add=runGitSync(cwd:repoRoot,args:["worktree","add","--detach","-q",target.path,baseRef],timeout:8.0),
              add.code==0,fm.fileExists(atPath:target.path) else{return nil}
        return target.standardizedFileURL.resolvingSymlinksInPath().path
    }

    static func removeIsolatedWorktree(repoRoot:String?,worktreePath:String){
        if let repo=repoRoot,!repo.isEmpty,FileManager.default.fileExists(atPath:repo) {
            _ = runGitSync(cwd:repo,args:["worktree","remove","--force",worktreePath],timeout:4.0)
            _ = runGitSync(cwd:repo,args:["worktree","prune"],timeout:3.0)
        }
        let rootReal=worktreeRootDir.standardizedFileURL.resolvingSymlinksInPath().path
        let targetReal=URL(fileURLWithPath:worktreePath).standardizedFileURL.resolvingSymlinksInPath().path
        if targetReal.hasPrefix(rootReal+"/"),FileManager.default.fileExists(atPath:targetReal) {
            try? FileManager.default.removeItem(atPath:targetReal)
        }
    }

    static func pruneStaleWorktrees(activePaths:Set<String>,maxAge:TimeInterval=86400){
        let fm=FileManager.default
        let root=worktreeRootDir
        guard let items=try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:[.contentModificationDateKey,.isDirectoryKey],options:[.skipsHiddenFiles]),!items.isEmpty else{return}
        let now=Date()
        var candidates:[(url:URL,date:Date)]=[]
        for url in items {
            let real=url.standardizedFileURL.resolvingSymlinksInPath().path
            if activePaths.contains(real) {continue}
            let date=(try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            candidates.append((url,date))
        }
        candidates.sort{$0.date>$1.date}
        for (idx,entry) in candidates.enumerated() {
            if now.timeIntervalSince(entry.date)>maxAge || idx>=16 {
                var mainRepo:String?=nil
                let dotGit=entry.url.appendingPathComponent(".git")
                if let raw=try? String(contentsOf:dotGit,encoding:.utf8),
                   let line=raw.split(whereSeparator:{$0.isNewline}).first,
                   line.hasPrefix("gitdir:") {
                    let gitDir=String(line.dropFirst(7)).trimmingCharacters(in:.whitespaces)
                    if let range=gitDir.range(of:"/.git/worktrees/") {
                        mainRepo=String(gitDir[..<range.lowerBound])
                    }
                }
                removeIsolatedWorktree(repoRoot:mainRepo,worktreePath:entry.url.path)
            }
        }
    }

    private static func runGitChecked(cwd:String,args:[String],timeout:Double=6.0)->(code:Int32,stdout:String,stderr:String)? {
        guard FileManager.default.isExecutableFile(atPath:"/usr/bin/git") else{return nil}
        let proc=Process()
        proc.executableURL=URL(fileURLWithPath:"/usr/bin/git")
        proc.arguments=["-C",cwd]+args
        let outPipe=Pipe(), errPipe=Pipe()
        proc.standardOutput=outPipe
        proc.standardError=errPipe
        do{try proc.run()}catch{return nil}
        let deadline=DispatchWorkItem{if proc.isRunning {proc.terminate()}}
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+timeout,execute:deadline)
        let group=DispatchGroup()
        let lock=NSLock()
        var outData=Data(), errData=Data()
        group.enter()
        DispatchQueue.global(qos:.utility).async{
            let fh=outPipe.fileHandleForReading
            while true {
                let chunk=fh.availableData
                if chunk.isEmpty {break}
                lock.lock()
                if outData.count<1_048_576 {outData.append(chunk.prefix(1_048_576-outData.count))}
                lock.unlock()
            }
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos:.utility).async{
            let fh=errPipe.fileHandleForReading
            while true {
                let chunk=fh.availableData
                if chunk.isEmpty {break}
                lock.lock()
                if errData.count<4096 {errData.append(chunk.prefix(4096-errData.count))}
                lock.unlock()
            }
            group.leave()
        }
        proc.waitUntilExit()
        deadline.cancel()
        _ = group.wait(timeout:.now()+1.0)
        return (proc.terminationStatus,String(decoding:outData,as:UTF8.self),String(decoding:errData,as:UTF8.self))
    }

    private static func isSafeInsideRoot(_ dst:URL,rootReal:String)->Bool {
        let fm=FileManager.default
        var cur=dst.deletingLastPathComponent()
        while cur.path != "/" && !cur.path.isEmpty {
            if fm.fileExists(atPath:cur.path) {
                let resolved=cur.standardizedFileURL.resolvingSymlinksInPath().path
                guard resolved==rootReal || resolved.hasPrefix(rootReal+"/") else{return false}
                break
            }
            let parent=cur.deletingLastPathComponent()
            if parent.path == cur.path {return false}
            cur=parent
        }
        if let attrs=try? fm.attributesOfItem(atPath:dst.path),
           (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
            return false
        }
        return dst.standardizedFileURL.path.hasPrefix(rootReal+"/")
    }

    static func performApplyWorktree(repoRoot:String,worktreePath:String,baseRef:String?=nil,vmRelaxed:Bool=false)->(ok:Bool,trackedFiles:Int,copiedFiles:Int,banner:String){
        let blocked:(String)->Bool = vmRelaxed ? FileLinkResolver.isCoreProtected : isSensitivePath
        let fm=FileManager.default
        guard fm.fileExists(atPath:repoRoot),fm.fileExists(atPath:worktreePath) else{
            return (false,0,0,"主仓库或隔离目录已不存在。")
        }
        var diffBase="HEAD"
        if let base=baseRef,!base.isEmpty,
           let chk=runGitSync(cwd:worktreePath,args:["rev-parse","--verify",base],timeout:2.0),chk.code==0 {
            diffBase=base
        }
        let allTracked:[String]
        if let nameRes=runGitSync(cwd:worktreePath,args:["diff","--name-only","-z",diffBase]),nameRes.code==0,!nameRes.truncated {
            allTracked=Array(Set(nameRes.stdout.split(separator:"\0").map(String.init).filter{!$0.isEmpty})).sorted()
        } else {
            return (false,0,0,"无法读取隔离目录的已跟踪改动列表。")
        }
        let safeTracked=allTracked.filter{!blocked($0)}
        let sensitiveTracked=allTracked.filter{blocked($0)}
        let patchData:Data
        if safeTracked.isEmpty {
            patchData=Data()
        } else {
            let diffArgs = sensitiveTracked.isEmpty ? ["diff","--binary",diffBase] : ["diff","--binary",diffBase,"--"]+safeTracked
            guard let patchRes=runGitBytes(cwd:worktreePath,args:diffArgs),patchRes.code==0,!patchRes.truncated else{
                return (false,0,0,"无法读取隔离目录的变更补丁（可能过大）。")
            }
            patchData=patchRes.data
        }
        let untrackedList:[String]
        if let utRes=runGitSync(cwd:worktreePath,args:["ls-files","--others","--exclude-standard","-z"]),utRes.code==0,!utRes.truncated {
            untrackedList=utRes.stdout.split(separator:"\0").map(String.init).filter{!$0.isEmpty && !blocked($0)}
        } else {
            return (false,0,0,"无法读取隔离目录的新增文件列表，已取消合入以防遗漏文件。")
        }
        if patchData.isEmpty && untrackedList.isEmpty {
            if !sensitiveTracked.isEmpty {
                return (false,0,0,"改动仅涉及敏感凭据文件，已自动拦截合入。")
            }
            return (false,0,0,"该模型隔离目录未产生任何文件改动，无需合入。")
        }
        // 在真正执行 git apply 前先完成未跟踪文件的软链越界与同名冲突预检，避免部分合入污染主工作区。
        let wtReal=URL(fileURLWithPath:worktreePath).standardizedFileURL.resolvingSymlinksInPath().path
        let repoReal=URL(fileURLWithPath:repoRoot).standardizedFileURL.resolvingSymlinksInPath().path
        var filesToCopy:[(rel:String,src:URL,dst:URL)]=[]
        for rel in untrackedList {
            let src=URL(fileURLWithPath:wtReal).appendingPathComponent(rel).standardizedFileURL.resolvingSymlinksInPath()
            guard src.path.hasPrefix(wtReal+"/"),
                  let attrs=try? fm.attributesOfItem(atPath:src.path),
                  (attrs[.type] as? FileAttributeType) == .typeRegular else{continue}
            let dst=URL(fileURLWithPath:repoReal).appendingPathComponent(rel).standardizedFileURL
            guard isSafeInsideRoot(dst,rootReal:repoReal) else{
                return (false,0,0,"合入已拦截：目标路径包含指向仓库外的符号链接（\(rel)）。")
            }
            if fm.fileExists(atPath:dst.path) {
                if let srcData=try? Data(contentsOf:src),let dstData=try? Data(contentsOf:dst),srcData==dstData {
                    continue
                }
                return (false,0,0,"合入冲突：主工作区已存在同名未跟踪文件「\(rel)」，请先处理后再合入。")
            }
            filesToCopy.append((rel,src,dst))
        }
        var appliedPatchURL:URL?=nil
        defer{if let u=appliedPatchURL {try? fm.removeItem(at:u)}}
        if !patchData.isEmpty {
            let patchURL=fm.temporaryDirectory.appendingPathComponent("nixia-wt-\(UUID().uuidString).patch")
            do{try patchData.write(to:patchURL)}catch{
                return (false,0,0,"无法写入临时补丁文件。")
            }
            let checkRes=runGitChecked(cwd:repoRoot,args:["apply","--check",patchURL.path],timeout:6.0)
            guard let check=checkRes,check.code==0 else{
                try? fm.removeItem(at:patchURL)
                let errLine=String(appliedErrFirstLine(checkRes?.stderr ?? ""))
                return (false,0,0,errLine.isEmpty ? "合入冲突：主工作区与该模型改动存在冲突，请先点「查看变更」对比后再处理。":"合入冲突：\(errLine)")
            }
            let appliedRes=runGitChecked(cwd:repoRoot,args:["apply",patchURL.path],timeout:6.0)
            guard let applied=appliedRes,applied.code==0 else{
                try? fm.removeItem(at:patchURL)
                let errLine=String(appliedErrFirstLine(appliedRes?.stderr ?? ""))
                return (false,0,0,errLine.isEmpty ? "应用补丁失败，主工作区未被修改。":"应用补丁失败：\(errLine)")
            }
            appliedPatchURL=patchURL
        }
        var copied=0
        var copiedURLs:[URL]=[]
        var failedFiles:[String]=[]
        for item in filesToCopy {
            do{
                try fm.createDirectory(at:item.dst.deletingLastPathComponent(),withIntermediateDirectories:true)
                try fm.copyItem(at:item.src,to:item.dst)
                copiedURLs.append(item.dst)
                copied+=1
            }catch{
                failedFiles.append(item.rel)
            }
        }
        let trackedCount=safeTracked.count
        if !failedFiles.isEmpty {
            for u in copiedURLs {try? fm.removeItem(at:u)}
            var reversed=true
            if let u=appliedPatchURL {
                let revRes=runGitChecked(cwd:repoRoot,args:["apply","-R",u.path],timeout:6.0)
                reversed=(revRes?.code == 0)
            }
            let list=failedFiles.joined(separator:"、")
            return (false,0,0,reversed ? "新增文件复制失败（\(list)），已自动回滚本次补丁，主工作区保持原状。":"补丁已应用但新增文件复制失败（\(list)），且自动回滚未完成，请核对工作区。")
        }
        let skippedNote=sensitiveTracked.isEmpty ? "":"（已自动跳过 \(sensitiveTracked.count) 个敏感文件）"
        return (true,trackedCount,copied,"已合入主工作区（改动 \(trackedCount) 个文件，新增 \(copied) 个文件）\(skippedNote)。")
    }

    private static func appliedErrFirstLine(_ raw:String)->Substring {
        raw.split(whereSeparator:{$0.isNewline}).first?.prefix(120) ?? ""
    }

    // Filesystem effects have already happened. Retry the ledger write only.
    private func saveWorktreeState(_ value:Job,steps:Set<UUID>)->Bool {
        guard persist(value,changedSteps:steps,finishing:true) else{
            if job.id==value.id {banner="磁盘操作已完成，记录尚未保存。请重试保存，无需重复操作。"}
            return false
        }
        return true
    }

    func applyWorktree(_ stepId:UUID,async:Bool=false){
        guard canMutateGit,
              let idx=job.steps.firstIndex(where:{$0.id==stepId}),
              let wt=job.steps[idx].worktreePath,!wt.isEmpty,
              let repo=job.steps[idx].worktreeBaseRepo ?? effectiveGitRoot else{
            banner="该步骤没有可合入的隔离目录。";return
        }
        guard let ws=effectiveWorkspacePath,let current=GitDiffHelper.findGitRoot(ws),
              let source=Self.repositoryIdentity(repo),source==Self.repositoryIdentity(current),
              job.steps[idx].worktreeCleaned != true,job.steps[idx].worktreeApplied != true else{
            banner="请核对原仓库和隔离目录，未合入改动。";return
        }
        let targetJobId=job.id
        let finalize:(GitSnapshot?,(ok:Bool,trackedFiles:Int,copiedFiles:Int,banner:String))->Void={ [weak self] preSnap,result in
            guard let self else{return}
            self.applyingWorktreeStepId=nil;self.refreshBusyState()
            if result.ok {
                if let updated=self.mutateJob(targetJobId,{target in
                    if let i=target.steps.firstIndex(where:{$0.id==stepId}) {
                        target.steps[i].worktreeApplied=true
                        if let preSnap {self.applySnapshot(preSnap,to:&target.steps[i])}
                    }
                    target.updated=Date()
                }) {
                    guard self.saveWorktreeState(updated,steps:[stepId]) else{return}
                }
                self.workspaceCache=nil
                self.onTurboStepCompleted?()
            }
            if self.job.id == targetJobId {
                self.banner=result.banner
            }
        }
        let baseRef=job.steps[idx].worktreeBaseRef
        let relaxed=vmRelaxedMode
        if !async {
            let preSnap=Self.captureGitSnapshot(workspace:repo)
            let res=preSnap?.identity==source ? Self.performApplyWorktree(repoRoot:repo,worktreePath:wt,baseRef:baseRef,vmRelaxed:relaxed) : (ok:false,trackedFiles:0,copiedFiles:0,banner:"无法创建合入前快照，已取消合入。")
            finalize(preSnap,res)
            return
        }
        applyingWorktreeStepId=stepId;refreshBusyState()
        banner="正在校验并合入隔离改动…"
        DispatchQueue.global(qos:.userInitiated).async{
            let preSnap=Self.captureGitSnapshot(workspace:repo)
            let res=preSnap?.identity==source ? Self.performApplyWorktree(repoRoot:repo,worktreePath:wt,baseRef:baseRef,vmRelaxed:relaxed) : (ok:false,trackedFiles:0,copiedFiles:0,banner:"无法创建合入前快照，已取消合入。")
            DispatchQueue.main.async{
                finalize(preSnap,res)
            }
        }
    }

    func cleanupWorktree(_ stepId:UUID,async:Bool=false){
        guard canMutateGit,let idx=job.steps.firstIndex(where:{$0.id==stepId}),
              let wt=job.steps[idx].worktreePath,!wt.isEmpty else{return}
        let repo=job.steps[idx].worktreeBaseRepo ?? effectiveGitRoot
        let targetJobId=job.id
        if !async {
            Self.removeIsolatedWorktree(repoRoot:repo,worktreePath:wt)
            if FileManager.default.fileExists(atPath:wt) {
                banner="隔离目录清理未完成，请稍后重试。"
                return
            }
            var copy=job
            if let i=copy.steps.firstIndex(where:{$0.id==stepId}) {copy.steps[i].worktreeCleaned=true}
            copy.updated=Date()
            guard let updated=mutateJob(targetJobId,{$0=copy}),saveWorktreeState(updated,steps:[stepId]) else{return}
            banner="已清理该模型的临时隔离目录。"
            return
        }
        preparingGit=true;refreshBusyState()
        banner="正在清理隔离目录…"
        DispatchQueue.global(qos:.userInitiated).async{
            Self.removeIsolatedWorktree(repoRoot:repo,worktreePath:wt)
            let gone = !FileManager.default.fileExists(atPath:wt)
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.preparingGit=false;self.refreshBusyState()
                guard gone else{
                    if self.job.id==targetJobId {self.banner="隔离目录清理未完成，请稍后重试。"}
                    return
                }
                if let updated=self.mutateJob(targetJobId,{target in
                    if let i=target.steps.firstIndex(where:{$0.id==stepId}) {target.steps[i].worktreeCleaned=true}
                    target.updated=Date()
                }) {
                    guard self.saveWorktreeState(updated,steps:[stepId]) else{return}
                }
                if self.job.id==targetJobId {self.banner="已清理该模型的临时隔离目录。"}
            }
        }
    }

    func cleanupParallelWorktrees(_ groupId:UUID,async:Bool=false){
        guard canMutateGit else{return}
        let targets:[(id:UUID,repo:String?,path:String)]=job.steps.compactMap{s in
            guard s.parallelGroupId==groupId,s.worktreeCleaned != true,let wt=s.worktreePath,!wt.isEmpty else{return nil}
            return (s.id,s.worktreeBaseRepo ?? effectiveGitRoot,wt)
        }
        guard !targets.isEmpty else{return}
        let targetJobId=job.id
        if !async {
            var copy=job
            var cleanedIds:[UUID]=[]
            var failed=0
            for t in targets {
                Self.removeIsolatedWorktree(repoRoot:t.repo,worktreePath:t.path)
                if FileManager.default.fileExists(atPath:t.path) {
                    failed+=1
                } else if let i=copy.steps.firstIndex(where:{$0.id==t.id}) {
                    copy.steps[i].worktreeCleaned=true
                    cleanedIds.append(t.id)
                }
            }
            guard !cleanedIds.isEmpty else{
                if failed>0 {banner="隔离目录清理未完成，请稍后重试。"}
                return
            }
            copy.updated=Date()
            guard let updated=mutateJob(targetJobId,{$0=copy}),saveWorktreeState(updated,steps:Set(cleanedIds)) else{return}
            banner=failed>0 ? "已清理 \(cleanedIds.count) 个隔离目录（\(failed) 个未完成）。" : "已清理 \(cleanedIds.count) 个临时隔离目录。"
            return
        }
        preparingGit=true;refreshBusyState()
        banner="正在清理隔离目录…"
        DispatchQueue.global(qos:.userInitiated).async{
            var cleanedIds:[UUID]=[]
            var failed=0
            for t in targets {
                Self.removeIsolatedWorktree(repoRoot:t.repo,worktreePath:t.path)
                if FileManager.default.fileExists(atPath:t.path) {failed+=1}
                else {cleanedIds.append(t.id)}
            }
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.preparingGit=false;self.refreshBusyState()
                guard !cleanedIds.isEmpty else{
                    if failed>0 && self.job.id==targetJobId {self.banner="隔离目录清理未完成，请稍后重试。"}
                    return
                }
                let cleanedSet=Set(cleanedIds)
                if let updated=self.mutateJob(targetJobId,{target in
                    for i in target.steps.indices where cleanedSet.contains(target.steps[i].id) {
                        target.steps[i].worktreeCleaned=true
                    }
                    target.updated=Date()
                }) {
                    guard self.saveWorktreeState(updated,steps:cleanedSet) else{return}
                }
                if self.job.id==targetJobId {
                    self.banner=failed>0 ? "已清理 \(cleanedIds.count) 个隔离目录（\(failed) 个未完成）。" : "已清理 \(cleanedIds.count) 个临时隔离目录。"
                }
            }
        }
    }

    @discardableResult
    func attachFile(_ url:URL)->Bool {
        let resolved=url.standardizedFileURL.resolvingSymlinksInPath()
        let full=resolved.path
        if attachedFiles.contains(where:{$0.fullPath==full}){
            banner="已附加该文件：\(resolved.lastPathComponent)";return true
        }
        if attachedFiles.count>=8 {
            banner="单轮最多附加 8 个只读文件。";return false
        }
        var rel=resolved.lastPathComponent
        if let ws=effectiveWorkspacePath {
            let wsReal=URL(fileURLWithPath:ws).standardizedFileURL.resolvingSymlinksInPath().path
            if full.hasPrefix(wsReal+"/") {rel=String(full.dropFirst(wsReal.count+1))}
        }
        let isBlocked:Bool = vmRelaxedMode
            ? FileLinkResolver.isCoreProtected(full)
            : (isSensitivePath(full) || isSensitivePath(rel) || isSensitivePath(resolved.lastPathComponent))
        if isBlocked {
            banner=vmRelaxedMode ? "已保护 Nixia 核心任务数据库。":"已拒绝读取敏感或凭据文件：\(resolved.lastPathComponent)";return false
        }
        guard let info=try? resolved.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
              info.isRegularFile==true else{
            banner="只能附加普通文本或代码文件。";return false
        }
        let bytes=info.fileSize ?? 0
        guard bytes>0 else{banner="文件内容为空。";return false}
        guard bytes<=131072 else{banner="单个附加文件不能超过 128 KB（\(resolved.lastPathComponent)），大模型请直接开启只读工程目录。";return false}
        let existingBytes=attachedFiles.reduce(0){$0+$1.bytes}
        guard existingBytes+bytes<=262144 else{banner="单轮附加文件总计不能超过 256 KB。";return false}
        guard let data=try? Data(contentsOf:resolved),!data.contains(0),
              let content=String(data:data,encoding:.utf8) else{
            banner="仅支持 UTF-8 文本或源码文件。";return false
        }
        attachedFiles.append(AttachedFile(path:rel,fullPath:full,content:content,bytes:bytes))
        banner="已附加只读文件：\(rel)"
        return true
    }

    func removeAttachedFile(_ id:UUID){
        attachedFiles.removeAll{$0.id==id}
    }

    private static let workspaceSkipDirs:Set<String>=[
        ".git","node_modules",".build","DerivedData","dist","build",".next","target",
        "__pycache__",".venv","venv",".swiftpm","Pods","Carthage",".cache",".turbo",
        "coverage","out",".nuxt",".output",".gradle",".idea","vendor","bower_components",
        "env",".tox",".pytest_cache",".mypy_cache",".parcel-cache",".expo",
        "Library","Applications","Movies","Music","Pictures"
    ]
    private static let workspaceAllowedExts:Set<String>=DraftFile.formats.union([
        "sh","zsh","rb","php","sql","xml","vue","svelte","tsx","jsx","kt","scala","lua","r","makefile","dockerfile"
    ])
    private static let workspaceSpecialNames:Set<String>=["Makefile","Dockerfile","README","LICENSE"]

    func trimTransientMemory(){
        workspaceCache=nil
    }

    private static func scanViaGit(root:URL,maxFiles:Int,vmRelaxed:Bool=false)->(entries:[WorkspaceFileEntry],truncated:Bool)? {
        let blocked:(String)->Bool = vmRelaxed ? FileLinkResolver.isCoreProtected : isSensitivePath
        let gitMarker=root.appendingPathComponent(".git").path
        guard FileManager.default.fileExists(atPath:gitMarker),
              FileManager.default.isExecutableFile(atPath:"/usr/bin/git") else{return nil}
        let proc=Process()
        proc.executableURL=URL(fileURLWithPath:"/usr/bin/git")
        proc.arguments=["-C",root.path,"ls-files","--cached","--others","--exclude-standard","-z"]
        let pipe=Pipe()
        proc.standardOutput=pipe
        proc.standardError=FileHandle.nullDevice
        do{try proc.run()}catch{return nil}
        let maxBytes=2_097_152
        var overLimit=false
        let deadline=DispatchWorkItem{
            if proc.isRunning {proc.terminate()}
        }
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+1.5,execute:deadline)
        let reader=pipe.fileHandleForReading
        var data=Data()
        while true {
            let chunk=reader.availableData
            if chunk.isEmpty {break}
            data.append(chunk)
            if data.count>maxBytes {
                overLimit=true
                try? reader.close()
                if proc.isRunning {proc.terminate()}
                break
            }
        }
        proc.waitUntilExit()
        deadline.cancel()
        guard !overLimit,proc.terminationReason == .exit,proc.terminationStatus==0 else{return nil}
        let fm=FileManager.default
        var entries:[WorkspaceFileEntry]=[]
        entries.reserveCapacity(256)
        var truncated=false
        for slice in data.split(separator:0) {
            guard let rel=String(data:slice,encoding:.utf8),!rel.isEmpty else{continue}
            let slashCount=rel.reduce(0){$0+($1=="/" ? 1:0)}
            if slashCount>=8 {continue}
            let url=root.appendingPathComponent(rel)
            let name=url.lastPathComponent
            if name.hasPrefix(".") && !(vmRelaxed && name.hasPrefix(".env")) {continue}
            let ext=url.pathExtension.lowercased()
            if !ext.isEmpty && !workspaceAllowedExts.contains(ext) && !workspaceSpecialNames.contains(name) {continue}
            if blocked(rel) {continue}
            guard let attrs=try? fm.attributesOfItem(atPath:url.path),
                  (attrs[.type] as? FileAttributeType) == .typeRegular,
                  let size=(attrs[.size] as? NSNumber)?.intValue,size>0,size<=131072 else{continue}
            entries.append(WorkspaceFileEntry(url:url,rel:rel,lowerRel:rel.lowercased()))
            if entries.count>=maxFiles {truncated=true;break}
        }
        entries.sort{$0.rel<$1.rel}
        return (entries,truncated)
    }

    private static func scanWorkspaceEntries(rootPath:String,maxVisited:Int=4000,maxFiles:Int=3000,vmRelaxed:Bool=false)->(entries:[WorkspaceFileEntry],truncated:Bool) {
        let blocked:(String)->Bool = vmRelaxed ? FileLinkResolver.isCoreProtected : isSensitivePath
        let root=URL(fileURLWithPath:rootPath).standardizedFileURL.resolvingSymlinksInPath()
        if let fast=scanViaGit(root:root,maxFiles:maxFiles,vmRelaxed:vmRelaxed) {return fast}
        let rootPrefix=root.path+"/"
        let fm=FileManager.default
        guard let enumerator=fm.enumerator(at:root,includingPropertiesForKeys:[.isRegularFileKey,.isDirectoryKey,.fileSizeKey],options:[.skipsHiddenFiles,.skipsPackageDescendants]) else{return ([],false)}
        var entries:[WorkspaceFileEntry]=[]
        entries.reserveCapacity(256)
        var visited=0
        var truncated=false
        while let item=enumerator.nextObject() as? URL {
            visited+=1
            if visited>maxVisited {truncated=true;break}
            let name=item.lastPathComponent
            if let vals=try? item.resourceValues(forKeys:[.isDirectoryKey,.isRegularFileKey,.fileSizeKey]) {
                if vals.isDirectory == true {
                    if workspaceSkipDirs.contains(name) || enumerator.level >= 8 || name.hasSuffix(".xcassets") || name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace") {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard vals.isRegularFile == true,let size=vals.fileSize,size>0,size<=131072 else{continue}
                let ext=item.pathExtension.lowercased()
                if !ext.isEmpty && !workspaceAllowedExts.contains(ext) && !workspaceSpecialNames.contains(name) {continue}
                let rel=item.path.hasPrefix(rootPrefix) ? String(item.path.dropFirst(rootPrefix.count)) : name
                if blocked(rel) {continue}
                entries.append(WorkspaceFileEntry(url:item,rel:rel,lowerRel:rel.lowercased()))
                if entries.count>=maxFiles {truncated=true;break}
            }
        }
        entries.sort{$0.rel<$1.rel}
        return (entries,truncated)
    }

    private func filterWorkspaceEntries(_ entries:[WorkspaceFileEntry],filter:String)->[URL] {
        let q=filter.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if q.isEmpty {return entries.prefix(200).map(\.url)}
        var out:[URL]=[]
        out.reserveCapacity(min(200,entries.count))
        for e in entries where e.lowerRel.contains(q) {
            out.append(e.url)
            if out.count>=200 {break}
        }
        return out
    }

    func listWorkspaceFiles(filter:String="")->[URL] {
        guard let ws=effectiveWorkspacePath else{return []}
        if let cache=workspaceCache,cache.root==ws,Date().timeIntervalSince(cache.builtAt)<15 {
            return filterWorkspaceEntries(cache.entries,filter:filter)
        }
        let scanned=Self.scanWorkspaceEntries(rootPath:ws,vmRelaxed:vmRelaxedMode)
        workspaceCache=WorkspaceScanCache(root:ws,builtAt:Date(),entries:scanned.entries,truncated:scanned.truncated)
        workspaceCacheVersion &+= 1
        return filterWorkspaceEntries(scanned.entries,filter:filter)
    }

    func loadWorkspaceFilesAsync(filter:String="",forceRefresh:Bool=false,completion:@escaping ([URL],Bool)->Void) {
        guard let ws=effectiveWorkspacePath else{completion([],false);return}
        if !forceRefresh,let cache=workspaceCache,cache.root==ws,Date().timeIntervalSince(cache.builtAt)<15 {
            completion(filterWorkspaceEntries(cache.entries,filter:filter),cache.truncated)
            return
        }
        requestWorkspaceScan(ws,force:forceRefresh){[weak self] entries,truncated in
            completion(self?.filterWorkspaceEntries(entries,filter:filter) ?? [],truncated)
        }
    }

    private func requestWorkspaceScan(_ root:String,force:Bool=false,callback:(([WorkspaceFileEntry],Bool)->Void)?=nil){
        let relaxed=vmRelaxedMode
        if !force,let pending=workspaceScan,pending.root==root,pending.relaxed==relaxed {
            if let callback {pending.callbacks.append(callback)}
            return
        }
        let pending=WorkspaceScan(root:root,relaxed:relaxed)
        if let callback {pending.callbacks.append(callback)}
        workspaceScan=pending
        DispatchQueue.global(qos:.userInitiated).async {
            let scanned=Self.scanWorkspaceEntries(rootPath:root,vmRelaxed:relaxed)
            DispatchQueue.main.async{[weak self] in
                let callbacks=pending.callbacks
                pending.callbacks=[]
                guard let self,self.workspaceScan === pending else{
                    for callback in callbacks {callback([],false)}
                    return
                }
                self.workspaceScan=nil
                guard self.effectiveWorkspacePath==root,self.vmRelaxedMode==relaxed else{
                    for callback in callbacks {callback([],false)}
                    return
                }
                self.workspaceCache=WorkspaceScanCache(root:root,builtAt:Date(),entries:scanned.entries,truncated:scanned.truncated)
                self.workspaceCacheVersion &+= 1
                for callback in callbacks {callback(scanned.entries,scanned.truncated)}
            }
        }
    }

    func quickSearchFiles(_ query:String,limit:Int=6)->[WorkspaceFileEntry] {
        guard limit>0,let ws=effectiveWorkspacePath,!ws.isEmpty else{return []}
        let q=query.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard let cache=workspaceCache,cache.root==ws,Date().timeIntervalSince(cache.builtAt)<30 else{
            requestWorkspaceScan(ws)
            return []
        }
        if q.isEmpty {return Array(cache.entries.prefix(limit))}
        var exactName:[WorkspaceFileEntry]=[]
        var prefixName:[WorkspaceFileEntry]=[]
        var contains:[WorkspaceFileEntry]=[]
        for entry in cache.entries {
            if entry.lowerName == q {exactName.append(entry)}
            else if entry.lowerName.hasPrefix(q) {
                if prefixName.count<limit {prefixName.append(entry)}
            }
            else if contains.count<limit && entry.lowerRel.contains(q) {contains.append(entry)}
            if exactName.count>=limit {break}
        }
        return Array((exactName+prefixName+contains).prefix(limit))
    }

}
