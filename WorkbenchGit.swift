import SwiftUI
import AppKit
import WebKit

struct GitChangeFile:Identifiable,Equatable {
    var id:String {path}
    let path:String
    let status:String
    let added:Int
    let deleted:Int
    let isUntracked:Bool
    var oldPath:String?=nil
    var sourceRoot:String?=nil
    var comparisonBase:String?=nil
    var comparisonTree:String?=nil
    var sourceIdentity:String?=nil
}

enum GitDiffHelper {
    private static func runGit(cwd:String,args:[String],timeout:Double=2.0,maxBytes:Int=2_097_152,strictUTF8:Bool=false)->(code:Int32,stdout:String,truncated:Bool)? {
        guard FileManager.default.isExecutableFile(atPath:"/usr/bin/git") else{return nil}
        let proc=Process()
        proc.executableURL=URL(fileURLWithPath:"/usr/bin/git")
        proc.arguments=["-c","core.quotepath=false","-C",cwd]+args
        let pipe=Pipe()
        proc.standardOutput=pipe
        proc.standardError=FileHandle.nullDevice
        do{try proc.run()}catch{return nil}
        let deadline=DispatchWorkItem{if proc.isRunning {proc.terminate()}}
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+timeout,execute:deadline)
        let output=ProcessOutput.drain(proc,streams:[(pipe.fileHandleForReading,maxBytes)])[0]
        proc.waitUntilExit()
        deadline.cancel()
        if strictUTF8 {
            guard let text=String(data:output.data,encoding:.utf8) else{return nil}
            return (proc.terminationStatus,text,output.truncated)
        }
        return (proc.terminationStatus,String(decoding:output.data,as:UTF8.self),output.truncated)
    }

    static func findGitRoot(_ dir:String)->String? {
        guard !dir.isEmpty else{return nil}
        let fm=FileManager.default
        var isDir:ObjCBool=false
        guard fm.fileExists(atPath:dir,isDirectory:&isDir) else{return nil}
        var cur=URL(fileURLWithPath:dir).standardizedFileURL.resolvingSymlinksInPath()
        if !isDir.boolValue {cur=cur.deletingLastPathComponent()}
        while true {
            let dotGit=cur.appendingPathComponent(".git")
            var gitIsDir:ObjCBool=false
            if fm.fileExists(atPath:dotGit.path,isDirectory:&gitIsDir) {
                if gitIsDir.boolValue {
                    if fm.fileExists(atPath:dotGit.appendingPathComponent("HEAD").path) {
                        return cur.path
                    }
                } else if let raw=try? String(contentsOf:dotGit,encoding:.utf8),
                          let first=raw.split(whereSeparator:{$0.isNewline}).first?.trimmingCharacters(in:.whitespaces),
                          first.hasPrefix("gitdir:") {
                    let targetRaw=String(first.dropFirst(7)).trimmingCharacters(in:.whitespaces)
                    if !targetRaw.isEmpty {
                        let targetURL=targetRaw.hasPrefix("/")
                            ? URL(fileURLWithPath:targetRaw)
                            : cur.appendingPathComponent(targetRaw)
                        let resolvedTarget=targetURL.standardizedFileURL.resolvingSymlinksInPath()
                        if fm.fileExists(atPath:resolvedTarget.path) {
                            return cur.path
                        }
                    }
                }
            }
            if cur.path == "/" || cur.path.isEmpty {break}
            let parent=cur.deletingLastPathComponent().standardizedFileURL
            if parent.path == cur.path {break}
            cur=parent
        }
        return nil
    }

    static func branchName(_ root:String)->String {
        guard let res=runGit(cwd:root,args:["rev-parse","--abbrev-ref","HEAD"]),res.code==0 else{return "HEAD"}
        let b=res.stdout.trimmingCharacters(in:.whitespacesAndNewlines)
        return b.isEmpty ? "HEAD" : b
    }

    // Parse -z output so tabs, quotes, newlines and literal arrows stay in paths.
    private static func records(_ root:String,_ args:[String])->[String]? {
        guard let raw=runGit(cwd:root,args:args,strictUTF8:true),raw.code==0,!raw.truncated else{return nil}
        return raw.stdout.split(separator:"\0").map(String.init)
    }

    static func resolvedTree(_ root:String,ref:String)->String? {
        guard let result=runGit(cwd:root,args:["rev-parse","--verify","--end-of-options",ref+"^{tree}"]),
              result.code==0,!result.truncated else{return nil}
        let tree=result.stdout.trimmingCharacters(in:.whitespacesAndNewlines)
        return tree.isEmpty ? nil:tree
    }

    static func loadChanges(_ root:String,baseRef:String?=nil,vmRelaxed:Bool=false)->[GitChangeFile] {
        readChanges(root,baseRef:baseRef,vmRelaxed:vmRelaxed) ?? []
    }

    static func readChanges(_ root:String,baseRef:String?=nil,vmRelaxed:Bool=false)->[GitChangeFile]? {
        let isBlocked:(String)->Bool = vmRelaxed ? FileLinkResolver.isCoreProtected : FileLinkResolver.isSensitive
        let origin=URL(fileURLWithPath:root).standardizedFileURL.resolvingSymlinksInPath().path
        guard let identity=Coordinator.repositoryIdentity(origin),
              let status=records(root,["status","--porcelain=v1","-z","-uall"]) else{return nil}
        var base:String?
        if let ref=baseRef,!ref.isEmpty {
            guard let tree=resolvedTree(root,ref:ref) else{return nil}
            base=tree
        }
        var counts:[String:(Int,Int)]=[:]
        let sources=base.map{[[$0]]} ?? [[],["--cached"]]
        for source in sources {
            guard let fields=records(root,["diff","--numstat","-z","-M"]+source+["--"]) else{continue}
            var parts=fields.makeIterator()
            while let raw=parts.next(){
                let stat=raw.split(separator:"\t",maxSplits:2,omittingEmptySubsequences:false)
                guard stat.count==3 else{break}
                var path=String(stat[2])
                if path.isEmpty {
                    guard parts.next() != nil,let destination=parts.next() else{break}
                    path=destination
                }
                let previous=counts[path] ?? (0,0)
                counts[path]=(previous.0+(Int(stat[0]) ?? 0),previous.1+(Int(stat[1]) ?? 0))
            }
        }
        var items:[GitChangeFile]=[]
        var seen=Set<String>()
        func append(_ path:String,_ code:String,_ old:String?){
            guard items.count<120,!path.isEmpty,!isBlocked(path),old.map({!isBlocked($0)}) ?? true,
                  seen.insert(path).inserted else{return}
            let kind=code=="??" ? "U" : code.contains("R") ? "R" : code.contains("A") ? "A" : code.contains("D") ? "D" : "M"
            let stat=counts[path] ?? (0,0)
            items.append(GitChangeFile(path:path,status:kind,added:stat.0,deleted:stat.1,isUntracked:code=="??",
                                       oldPath:old,sourceRoot:origin,comparisonBase:baseRef.flatMap{$0.isEmpty ? nil:$0},comparisonTree:base,sourceIdentity:identity))
        }
        if let base {
            guard let fields=records(root,["diff","--name-status","-z","-M",base,"--"]) else{return nil}
            var it=fields.makeIterator()
            while let code=it.next(),let first=it.next(){
                if code.hasPrefix("R") || code.hasPrefix("C"){
                    guard let dest=it.next() else{break}
                    append(dest,code,code.hasPrefix("R") ? first:nil)
                }else{append(first,code,nil)}
            }
        }
        var it=status.makeIterator()
        while let row=it.next(){
            let bytes=row.utf8
            guard bytes.count>=4 else{return nil}
            let code=String(decoding:bytes.prefix(2),as:UTF8.self)
            let previous=(code.contains("R") || code.contains("C")) ? it.next():nil
            if base==nil || code=="??" {append(String(decoding:bytes.dropFirst(3),as:UTF8.self),code,code.contains("R") ? previous:nil)}
        }
        return items
    }

    static func loadDiff(_ root:String,file:GitChangeFile,baseRef:String?=nil)->String {
        if file.isUntracked {
            let url=URL(fileURLWithPath:root).appendingPathComponent(file.path)
            guard let data=BoundedFile.read(url,limit:65536),!data.contains(0),
                  let text=String(data:data,encoding:.utf8) else{
                return "（未跟踪文件：二进制或超过 64 KB，无法内联显示 Diff）"
            }
            let lines=text.components(separatedBy:"\n").prefix(200)
            return "+++ \(file.path) (新增未跟踪文件)\n" + lines.map{"+\($0)"}.joined(separator:"\n")
        }
        var targetRef="HEAD"
        if let pinned=file.comparisonTree,(baseRef==nil || baseRef==file.comparisonBase) {
            targetRef=pinned
        } else if let ref=baseRef,!ref.isEmpty {
            guard let tree=resolvedTree(root,ref:ref) else{return "（无法读取原始基线，请核对仓库状态）"}
            targetRef=tree
        }
        let paths=[file.oldPath,file.path].compactMap{$0}
        let args=["--literal-pathspecs","diff","-M"]
        let head=runGit(cwd:root,args:args+[targetRef,"--"]+paths)
        var fallback=head
        if targetRef != "HEAD" {
            guard head?.code==0 else{return "（无法读取原始基线，请核对仓库状态）"}
        } else if head?.code != 0 || head?.stdout.isEmpty == true {
            fallback=runGit(cwd:root,args:args+["--"]+paths)
        }
        if targetRef=="HEAD",head?.code != 0,fallback?.stdout.isEmpty == true {
            fallback=runGit(cwd:root,args:args+["--cached","--"]+paths)
        }
        let raw=fallback?.stdout ?? ""
        if raw.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            return "（无文本差异，可能为仅权限变化或二进制文件）"
        }
        if fallback?.truncated == true {
            return String(raw.prefix(40000))+"\n…（Diff 输出已达上限，已截断）"
        }
        return raw.count>40000 ? String(raw.prefix(40000))+"\n…（Diff 已截断）" : raw
    }

    @discardableResult
    static func revertFile(_ root:String,file:GitChangeFile)->Bool {
        let origin=URL(fileURLWithPath:root).standardizedFileURL.resolvingSymlinksInPath().path
        guard file.sourceRoot==origin,let identity=file.sourceIdentity,
              Coordinator.repositoryIdentity(origin)==identity else{return false}
        let paths=[file.path,file.oldPath].compactMap{$0}
        func git(_ args:[String])->Bool {
            runGit(cwd:root,args:["--literal-pathspecs"]+args+["--"]+paths,timeout:4)?.code==0
        }
        func trash()->Bool {
            let target=URL(fileURLWithPath:origin).appendingPathComponent(file.path)
            let parent=target.deletingLastPathComponent()
            guard parent.standardizedFileURL.path==parent.resolvingSymlinksInPath().path,
                  let type=(try? FileManager.default.attributesOfItem(atPath:target.path))?[.type] as? FileAttributeType,
                  type == .typeRegular || type == .typeSymbolicLink else{return false}
            return (try? FileManager.default.trashItem(at:target,resultingItemURL:nil)) != nil
        }
        if file.isUntracked {
            guard records(root,["--literal-pathspecs","ls-files","--others","--exclude-standard","-z","--",file.path])==[file.path] else{return false}
            return trash()
        }
        if let base=file.comparisonTree ?? file.comparisonBase {
            // Comparing committed worktree changes must not stage a deletion against HEAD.
            guard git(["diff","--cached","--quiet","HEAD"]) else{return false}
            if file.status=="A" {
                guard records(root,["--literal-pathspecs","ls-tree","-z",base,"--",file.path])==[] else{return false}
                return trash()
            }
            return git(["restore","--source="+base,"--worktree"])
        }
        if file.status=="A" {
            guard records(root,["--literal-pathspecs","diff","--cached","--name-only","--diff-filter=A","-z","--",file.path])==[file.path] else{return false}
            guard git(["rm","--cached","-f"]) else{return false}
            return trash()
        }
        return git(["restore","--source=HEAD","--staged","--worktree"])
    }
}
