import SwiftUI
import AppKit
import WebKit

struct ResolvedFileLink:Equatable {
    let url:URL
    let lineRange:ClosedRange<Int>?
}

enum FileLinkResolver {
    private static let sensitiveRegex = try! NSRegularExpression(
        pattern:"(?:^|/)(?:\\.ssh(?:/|$)|\\.aws(?:/|$)|\\.gnupg(?:/|$)|\\.kube(?:/|$)|\\.dsh(?:/|$)|Library/Keychains(?:/|$)|Library/Application Support/Nixia(?:Public)?/tasks\\.sqlite(?:-[a-z]+)?$|\\.codex/auth\\.json$|\\.config/gh/hosts\\.yml$|\\.npmrc$|\\.netrc$|\\.git-credentials$|\\.zsh_history$|\\.bash_history$|\\.docker/config\\.json$|\\.pypirc$|\\.env(?:\\.(?!(?:example|sample|template|dist)(?=$|[\\s'\"`;|&)]))[^/\\s'\"`;|&)]+)?(?=$|[\\s'\"`;|&)])|secrets?\\.json$|credentials?(?:\\.(?:json|ya?ml|toml|ini|conf|txt|plist|xml|env))?(?=$|[\\s'\"`;|&)])|id_(?:rsa|ed25519|ecdsa)[^/]*$|[^/]*\\.(?:pem|key|p12|pfx|keystore|jks)$)",
        options:[.caseInsensitive]
    )
    private static let fragmentLineRegex = try! NSRegularExpression(
        pattern:"^L(\\d+)(?:-L?(\\d+))?$",
        options:[.caseInsensitive]
    )
    private static let suffixLineRegex = try! NSRegularExpression(
        pattern:"^(.*?)(?:#L(\\d+)(?:-L?(\\d+))?|:(\\d+)(?:-(\\d+)|:\\d+)?)$",
        options:[.caseInsensitive]
    )
    private static let actionPrefixes=["读取: ","写入: ","编辑: ","改动: ","Turbo: ","只读: ","目录: ","工具: "]

    static func isCoreProtected(_ path:String)->Bool {
        let normalized=path.replacingOccurrences(of:"\\",with:"/").lowercased()
        return normalized.range(of:#"(?:^|/)(?:library/application support/nixia(?:public)?/tasks\.sqlite(?:-[a-z]+)?|\.config/nixia/secrets\.json)$"#,options:.regularExpression) != nil
    }

    static func isSensitive(_ path:String)->Bool {
        let normalized=path.replacingOccurrences(of:"\\",with:"/")
        let range=NSRange(normalized.startIndex..<normalized.endIndex,in:normalized)
        return sensitiveRegex.firstMatch(in:normalized,options:[],range:range) != nil
    }

    private static func parseLineFragment(_ fragment:String?)->ClosedRange<Int>? {
        guard let fragment,!fragment.isEmpty else{return nil}
        let ns=NSRange(fragment.startIndex..<fragment.endIndex,in:fragment)
        guard let m=fragmentLineRegex.firstMatch(in:fragment,options:[],range:ns),
              let r1=Range(m.range(at:1),in:fragment),
              let start=Int(fragment[r1]),start>0 else{return nil}
        if m.range(at:2).location != NSNotFound,
           let r2=Range(m.range(at:2),in:fragment),
           let end=Int(fragment[r2]),end>=start {
            return start...end
        }
        return start...start
    }

    private static func splitPathAndLines(_ raw:String)->(path:String,lineRange:ClosedRange<Int>?) {
        let ns=NSRange(raw.startIndex..<raw.endIndex,in:raw)
        guard let m=suffixLineRegex.firstMatch(in:raw,options:[],range:ns),
              let pathRange=Range(m.range(at:1),in:raw) else{
            return (raw,nil)
        }
        let base=String(raw[pathRange])
        guard !base.isEmpty else{return (raw,nil)}
        if m.range(at:2).location != NSNotFound,
           let sRange=Range(m.range(at:2),in:raw),
           let start=Int(raw[sRange]),start>0 {
            if m.range(at:3).location != NSNotFound,
               let eRange=Range(m.range(at:3),in:raw),
               let end=Int(raw[eRange]),end>=start {
                return (base,start...end)
            }
            return (base,start...start)
        }
        if m.range(at:4).location != NSNotFound,
           let sRange=Range(m.range(at:4),in:raw),
           let start=Int(raw[sRange]),start>0 {
            if m.range(at:5).location != NSNotFound,
               let eRange=Range(m.range(at:5),in:raw),
               let end=Int(raw[eRange]),end>=start {
                return (base,start...end)
            }
            return (base,start...start)
        }
        return (raw,nil)
    }

    private static func stripPrefixes(_ raw:String)->String {
        var s=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        for prefix in actionPrefixes where s.hasPrefix(prefix) {
            s=String(s.dropFirst(prefix.count)).trimmingCharacters(in:.whitespacesAndNewlines)
            break
        }
        let verbs=["Read ","View ","Open ","List ","Reading ","Viewing "]
        for v in verbs where s.lowercased().hasPrefix(v.lowercased()) {
            s=String(s.dropFirst(v.count)).trimmingCharacters(in:.whitespacesAndNewlines)
            break
        }
        return s
    }

    static func decodeFileURL(_ url:URL,vmRelaxed:Bool=false)->ResolvedFileLink? {
        guard url.isFileURL else{return nil}
        let resolved=url.standardizedFileURL.resolvingSymlinksInPath()
        let path=resolved.path
        let home=NSHomeDirectory()
        let blocked=vmRelaxed ? isCoreProtected(path) : isSensitive(path)
        guard path != "/",(vmRelaxed || path != home),!blocked,
              FileManager.default.fileExists(atPath:path) else{return nil}
        return ResolvedFileLink(url:resolved,lineRange:parseLineFragment(url.fragment))
    }

    static func makeFileURL(_ resolved:ResolvedFileLink)->URL {
        var comps=URLComponents(url:resolved.url,resolvingAgainstBaseURL:false) ?? URLComponents()
        comps.scheme="file"
        comps.path=resolved.url.path
        if let range=resolved.lineRange {
            comps.fragment = range.lowerBound == range.upperBound
                ? "L\(range.lowerBound)"
                : "L\(range.lowerBound)-L\(range.upperBound)"
        }
        return comps.url ?? resolved.url
    }

    static func parseTarget(_ raw:String,workspace:String?,vmRelaxed:Bool=false)->ResolvedFileLink? {
        let s=stripPrefixes(raw)
        guard !s.isEmpty,s.count<=320,!s.contains("\n"),!s.contains("\r") else{return nil}
        if s.lowercased().hasPrefix("file://"),let url=URL(string:s) {
            return decodeFileURL(url,vmRelaxed:vmRelaxed)
        }
        let lower=s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") {
            return nil
        }
        let (pathPart,lineRange)=splitPathAndLines(s)
        var expanded=pathPart.trimmingCharacters(in:.whitespaces)
        guard !expanded.isEmpty else{return nil}
        if expanded.hasPrefix("~/") {
            expanded=NSHomeDirectory()+String(expanded.dropFirst(1))
        }
        let candidate:URL
        if expanded.hasPrefix("/") {
            candidate=URL(fileURLWithPath:expanded)
        } else if let ws=workspace,!ws.isEmpty {
            candidate=URL(fileURLWithPath:ws).appendingPathComponent(expanded)
        } else {
            return nil
        }
        let resolved=candidate.standardizedFileURL.resolvingSymlinksInPath()
        let full=resolved.path
        let home=NSHomeDirectory()
        let blocked=vmRelaxed ? isCoreProtected(full) : isSensitive(full)
        guard full != "/",(vmRelaxed || full != home),!blocked,
              FileManager.default.fileExists(atPath:full) else{return nil}
        return ResolvedFileLink(url:resolved,lineRange:lineRange)
    }
}

enum BrowserTarget:Equatable {
    case url(URL)
    case html(String,baseURL:URL?)
}

struct BrowserRequest:Equatable {
    let id=UUID()
    let target:BrowserTarget
}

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
    private static func runGit(cwd:String,args:[String],timeout:Double=2.0,maxBytes:Int=2_097_152)->(code:Int32,stdout:String,truncated:Bool)? {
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
        guard let raw=runGit(cwd:root,args:args),raw.code==0,!raw.truncated,
              !raw.stdout.contains("\u{FFFD}") else{return nil}
        return raw.stdout.split(separator:"\0").map(String.init)
    }

    static func resolvedTree(_ root:String,ref:String)->String? {
        guard let result=runGit(cwd:root,args:["rev-parse","--verify","--end-of-options",ref+"^{tree}"]),
              result.code==0,!result.truncated else{return nil}
        let tree=result.stdout.trimmingCharacters(in:.whitespacesAndNewlines)
        return tree.isEmpty ? nil:tree
    }

    static func loadChanges(_ root:String,baseRef:String?=nil,vmRelaxed:Bool=false)->[GitChangeFile] {
        let isBlocked:(String)->Bool = vmRelaxed ? FileLinkResolver.isCoreProtected : FileLinkResolver.isSensitive
        let origin=URL(fileURLWithPath:root).standardizedFileURL.resolvingSymlinksInPath().path
        guard let identity=Coordinator.repositoryIdentity(origin),
              let status=records(root,["status","--porcelain=v1","-z","-uall"]) else{return []}
        var base:String?
        if let ref=baseRef,!ref.isEmpty {
            guard let tree=resolvedTree(root,ref:ref) else{return []}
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
            guard let fields=records(root,["diff","--name-status","-z","-M",base,"--"]) else{return []}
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
            let code=String(row.prefix(2))
            let previous=(code.contains("R") || code.contains("C")) ? it.next():nil
            if base==nil || code=="??" {append(String(row.dropFirst(3)),code,code.contains("R") ? previous:nil)}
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
        let fallback=(head?.code == 0 && !(head?.stdout.isEmpty ?? true)) ? head : runGit(cwd:root,args:args+["--"]+paths)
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

final class WorkbenchController:ObservableObject {
    enum Tab:String {
        case preview
        case changes
        case browser
    }

    @Published var isOpen=false
    @Published var tab:Tab = .preview
    @Published var paneFraction:CGFloat=0.48

    // Git 变更与 Diff 状态（按需拉取，零后台轮询）
    @Published var gitRoot:String?
    @Published var gitBranch=""
    @Published var gitChanges:[GitChangeFile]=[]
    @Published var selectedDiffPath:String?
    @Published var selectedDiffText="" {
        didSet {
            selectedDiffLines = selectedDiffText.isEmpty ? [] : selectedDiffText.components(separatedBy:"\n")
        }
    }
    @Published var selectedDiffLines:[String]=[]
    @Published var gitLoading=false
    @Published var gitError:String?
    @Published var overrideGitPath:String?=nil
    @Published var overrideGitLabel:String?=nil
    @Published var overrideGitBaseRef:String?=nil

    // 文件预览状态
    @Published var previewURL:URL?
    @Published var previewLines:[String]=[]
    @Published var previewImage:NSImage?
    @Published var previewError:String?
    @Published var highlightRange:ClosedRange<Int>?
    @Published var previewAsMarkdown=false
    @Published var recentFiles:[URL]=[]

    // 内置浏览器状态（主动导航与 WebView 回报状态完全解耦，杜绝双加载与重定向死循环）
    @Published var browserURLText=""
    @Published var currentURL:URL?
    @Published var lastVisitedURL:URL?
    @Published var pageTitle=""
    @Published var isLoading=false
    @Published var progress:Double=0
    @Published var canGoBack=false
    @Published var canGoForward=false
    @Published var browserError:String?
    @Published var navRequest:BrowserRequest?
    @Published var hasBrowserSession=false
    @Published var isEditingAddress=false
    @Published var pageZoom:CGFloat=1.0
    @Published var autoFitWidth=true
    var detectedNaturalWidth:CGFloat?
    private(set) var lastViewportWidth:CGFloat=0
    private(set) var lastMeasuredViewportWidth:CGFloat=0
    var onRequestMeasure:(()->Void)?

    weak var activeWebView:WKWebView?

    private static let imageExts:Set<String>=["png","jpg","jpeg","gif","webp","heic","tiff","bmp"]
    private static let browserLocalExts:Set<String>=["html","htm","svg","pdf"]

    var previewRawText:String {previewLines.joined(separator:"\n")}
    var isPreviewMarkdown:Bool {
        guard let ext=previewURL?.pathExtension.lowercased() else{return false}
        return ext == "md" || ext == "markdown"
    }
    var isPreviewWebRenderable:Bool {
        guard let ext=previewURL?.pathExtension.lowercased() else{return false}
        return Self.browserLocalExts.contains(ext)
    }

    func togglePreviewTab(){
        if isOpen && tab == .preview {closePane()}
        else {tab = .preview;isOpen=true}
    }

    func toggleBrowserTab(){
        if isOpen && tab == .browser {closePane()}
        else {tab = .browser;isOpen=true}
    }

    func toggleChangesTab(workspace:String?){
        if isOpen && tab == .changes && overrideGitPath == nil {closePane()}
        else {
            overrideGitPath=nil
            overrideGitLabel=nil
            overrideGitBaseRef=nil
            tab = .changes
            isOpen=true
            refreshGitChanges(workspace:workspace)
        }
    }

    func openChangesForDirectory(_ dir:String,label:String,baseRef:String?=nil){
        overrideGitPath=dir
        overrideGitLabel=label
        overrideGitBaseRef=baseRef
        diffLoadTicket=UUID()
        tab = .changes
        isOpen=true
        refreshGitChanges(workspace:dir)
    }

    func clearOverrideGit(workspace:String?){
        overrideGitPath=nil
        overrideGitLabel=nil
        overrideGitBaseRef=nil
        diffLoadTicket=UUID()
        refreshGitChanges(workspace:workspace)
    }

    var vmRelaxedMode:Bool=false
    private var gitRefreshTicket=UUID()
    private var diffLoadTicket=UUID()
    private var previewLoadTicket=UUID()
    private var lastRequestedWorkspace:String?

    func refreshGitChanges(workspace:String?){
        let ticket=UUID()
        gitRefreshTicket=ticket
        guard let ws=workspace,!ws.isEmpty else{
            lastRequestedWorkspace=nil
            gitRoot=nil;gitBranch="";gitChanges=[];selectedDiffPath=nil;selectedDiffText=""
            gitError="请先在顶栏绑定 Git 工程目录，即可实时查看文件变更与 Diff。"
            gitLoading=false
            return
        }
        if lastRequestedWorkspace != ws {
            gitRoot=nil;gitBranch="";gitChanges=[];selectedDiffPath=nil;selectedDiffText=""
            diffLoadTicket=UUID()
        }
        lastRequestedWorkspace=ws
        let keepPath=selectedDiffPath
        let relaxed=vmRelaxedMode
        let activeBase=overrideGitPath != nil ? overrideGitBaseRef : nil
        gitLoading=true
        gitError=nil
        DispatchQueue.global(qos:.userInitiated).async{ [weak self] in
            guard let root=GitDiffHelper.findGitRoot(ws) else{
                DispatchQueue.main.async{
                    guard let self,self.gitRefreshTicket==ticket else{return}
                    self.gitRoot=nil;self.gitBranch="";self.gitChanges=[]
                    self.selectedDiffPath=nil;self.selectedDiffText=""
                    self.gitError="当前目录不是 Git 仓库。"
                    self.gitLoading=false
                }
                return
            }
            let branch=GitDiffHelper.branchName(root)
            let files=GitDiffHelper.loadChanges(root,baseRef:activeBase,vmRelaxed:relaxed)
            let pick=files.first(where:{$0.path==keepPath}) ?? files.first
            let diff=pick.map{GitDiffHelper.loadDiff(root,file:$0,baseRef:activeBase)} ?? ""
            DispatchQueue.main.async{
                guard let self,self.gitRefreshTicket==ticket else{return}
                self.gitRoot=root
                self.gitBranch=branch
                self.gitChanges=files
                let userChangedPick = self.selectedDiffPath != keepPath && self.selectedDiffPath != nil && files.contains(where:{$0.path == self.selectedDiffPath})
                if !userChangedPick {
                    self.selectedDiffPath=pick?.path
                    self.selectedDiffText=diff
                }
                self.gitLoading=false
            }
        }
    }

    func selectDiffFile(_ file:GitChangeFile,workspace:String?){
        selectedDiffPath=file.path
        let ticket=UUID()
        diffLoadTicket=ticket
        let activeBase=overrideGitPath != nil ? overrideGitBaseRef : nil
        guard let root=gitRoot ?? workspace.flatMap({GitDiffHelper.findGitRoot($0)}) else{return}
        DispatchQueue.global(qos:.userInitiated).async{ [weak self] in
            let diff=GitDiffHelper.loadDiff(root,file:file,baseRef:activeBase)
            DispatchQueue.main.async{
                guard let self,self.diffLoadTicket==ticket,self.selectedDiffPath==file.path else{return}
                self.selectedDiffText=diff
            }
        }
    }

    func revertGitFile(_ file:GitChangeFile,workspace:String?)->Bool {
        guard file.comparisonBase==overrideGitBaseRef,let expectedRoot=workspace.flatMap({GitDiffHelper.findGitRoot($0)}) else{return false}
        if let cached=gitRoot,cached != expectedRoot {
            refreshGitChanges(workspace:workspace)
            return false
        }
        let ok=GitDiffHelper.revertFile(expectedRoot,file:file)
        if ok {refreshGitChanges(workspace:workspace)}
        return ok
    }

    func revertGitFileAsync(_ file:GitChangeFile,workspace:String?,completion:@escaping (Bool)->Void){
        guard file.comparisonBase==overrideGitBaseRef else{completion(false);return}
        let cached=gitRoot
        let ticket=gitRefreshTicket
        DispatchQueue.global(qos:.userInitiated).async{ [weak self] in
            guard let expectedRoot=workspace.flatMap({GitDiffHelper.findGitRoot($0)}) else{
                DispatchQueue.main.async{completion(false)}
                return
            }
            if let cached,cached != expectedRoot {
                DispatchQueue.main.async{
                    if self?.gitRefreshTicket==ticket {self?.refreshGitChanges(workspace:workspace)}
                    completion(false)
                }
                return
            }
            let ok=GitDiffHelper.revertFile(expectedRoot,file:file)
            DispatchQueue.main.async{
                if ok && self?.gitRefreshTicket==ticket {self?.refreshGitChanges(workspace:workspace)}
                completion(ok)
            }
        }
    }

    func toggleWide(){
        paneFraction = paneFraction >= 0.64 ? 0.48 : 0.72
    }

    func zoomIn(){
        autoFitWidth=false
        pageZoom = min(2.0, ((pageZoom + 0.1) * 10).rounded() / 10)
    }

    func zoomOut(){
        autoFitWidth=false
        pageZoom = max(0.45, ((pageZoom - 0.1) * 10).rounded() / 10)
    }

    func resetZoom(){
        autoFitWidth=false
        pageZoom = 1.0
    }

    func toggleAutoFit(){
        if autoFitWidth {
            autoFitWidth=false
            pageZoom=1.0
        } else {
            autoFitWidth=true
            detectedNaturalWidth=nil
            pageZoom=1.0
            if let wv=activeWebView {
                wv.pageZoom=1.0
                DispatchQueue.main.async{ [weak self] in
                    self?.onRequestMeasure?()
                }
            }
        }
    }

    func resetForNewNavigation(){
        detectedNaturalWidth=nil
        lastMeasuredViewportWidth=0
        if autoFitWidth {
            pageZoom=1.0
        }
    }

    // 仅在检测到真实横向溢出时锁存自然宽度，避免缩小后随 innerWidth 虚高覆盖。
    func applyAutoFit(measuredContentWidth:CGFloat,viewportWidth:CGFloat){
        guard autoFitWidth,viewportWidth>80 else{return}
        lastMeasuredViewportWidth=viewportWidth
        if measuredContentWidth>viewportWidth+8,measuredContentWidth<=1920 {
            detectedNaturalWidth=max(detectedNaturalWidth ?? 0,measuredContentWidth)
        }
        recomputeAutoFitZoom(for:viewportWidth)
    }

    func recomputeAutoFitZoom(for width:CGFloat){
        lastViewportWidth=width
        guard autoFitWidth,width>80 else{return}
        if let nat=detectedNaturalWidth,nat>width+6 {
            let target=max(0.25,min(1.0,(width-4)/nat))
            if abs(pageZoom-target)>0.008 {
                pageZoom=target
            }
        } else if abs(pageZoom-1.0)>0.008 {
            pageZoom=1.0
        }
    }

    func updateViewportWidth(_ width:CGFloat){
        guard width>80,abs(width-lastViewportWidth)>0.5 else{return}
        let shrank=lastMeasuredViewportWidth>0 && width<lastMeasuredViewportWidth-16
        recomputeAutoFitZoom(for:width)
        if autoFitWidth && detectedNaturalWidth==nil && shrank {
            onRequestMeasure?()
        }
    }

    func closePane(){
        isOpen=false
        overrideGitPath=nil
        overrideGitLabel=nil
        teardownBrowser()
    }

    func openFile(_ url:URL,lineRange:ClosedRange<Int>?=nil){
        let resolved=url.standardizedFileURL.resolvingSymlinksInPath()
        let path=resolved.path
        let ticket=UUID()
        previewLoadTicket=ticket
        let blocked=vmRelaxedMode ? FileLinkResolver.isCoreProtected(path) : FileLinkResolver.isSensitive(path)
        if blocked {
            previewURL=nil
            previewLines=[]
            previewImage=nil
            highlightRange=nil
            previewError=vmRelaxedMode ? "已保护 Nixia 核心任务数据库，拒绝预览。":"已拦截敏感文件路径，拒绝预览。"
            tab = .preview
            isOpen=true
            return
        }
        var isDir:ObjCBool=false
        guard FileManager.default.fileExists(atPath:path,isDirectory:&isDir) else{
            previewURL=nil
            previewLines=[]
            previewImage=nil
            highlightRange=nil
            previewError="文件不存在或已移动：\(resolved.lastPathComponent)"
            tab = .preview
            isOpen=true
            return
        }
        if isDir.boolValue {
            NSWorkspace.shared.activateFileViewerSelecting([resolved])
            return
        }
        recentFiles.removeAll{$0.path == path}
        recentFiles.insert(resolved,at:0)
        if recentFiles.count>12 {recentFiles=Array(recentFiles.prefix(12))}

        previewURL=resolved
        previewError=nil
        highlightRange=lineRange
        let ext=resolved.pathExtension.lowercased()
        if Self.imageExts.contains(ext) {
            previewLines=[]
            previewImage=nil
            previewAsMarkdown=false
            tab = .preview
            isOpen=true
            DispatchQueue.global(qos:.userInitiated).async{ [weak self] in
                let loaded=NSImage(contentsOf:resolved)
                DispatchQueue.main.async{
                    guard let self,self.previewLoadTicket==ticket else{return}
                    self.previewImage=loaded
                    if loaded == nil {self.previewError="无法加载该图片文件。"}
                }
            }
            return
        } else {
            previewImage=nil
            let previewCap=vmRelaxedMode ? 2*1024*1024 : 512*1024
            guard let attrs=try? FileManager.default.attributesOfItem(atPath:path),
                  let size=(attrs[.size] as? NSNumber)?.intValue,size<=previewCap else{
                previewLines=[]
                previewError=vmRelaxedMode ? "文件超过 2 MB 预览上限，请点「外部打开」查看。":"文件超过 512 KB 预览上限，请点「外部打开」查看。"
                tab = .preview
                isOpen=true
                return
            }
            if size > 65_536 {
                previewLines=[]
                previewAsMarkdown=false
                tab = .preview
                isOpen=true
                let isMD=(ext == "md" || ext == "markdown") && lineRange == nil
                DispatchQueue.global(qos:.userInitiated).async{ [weak self] in
                    let parsed:[String]? = {
                        guard let data=try? Data(contentsOf:resolved),!data.contains(0),let text=String(data:data,encoding:.utf8) else{return nil}
                        return text.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
                    }()
                    DispatchQueue.main.async{
                        guard let self,self.previewLoadTicket==ticket else{return}
                        if let lines=parsed {
                            self.previewLines=lines
                            self.previewAsMarkdown=isMD
                        } else {
                            self.previewLines=[]
                            self.previewError="该文件为二进制或非 UTF-8 编码，请点「外部打开」查看。"
                        }
                    }
                }
                return
            }
            guard let data=try? Data(contentsOf:resolved),!data.contains(0),let text=String(data:data,encoding:.utf8) else{
                previewLines=[]
                previewError="该文件为二进制或非 UTF-8 编码，请点「外部打开」查看。"
                tab = .preview
                isOpen=true
                return
            }
            previewLines=text.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
            previewAsMarkdown=(ext == "md" || ext == "markdown") && lineRange == nil
        }
        tab = .preview
        isOpen=true
    }

    private static func makeSafeURL(_ raw:String)->URL? {
        if let direct=URL(string:raw),direct.scheme != nil {return direct}
        if let encoded=raw.addingPercentEncoding(withAllowedCharacters:.urlFragmentAllowed),
           let url=URL(string:encoded),url.scheme != nil {
            return url
        }
        return nil
    }

    func openURL(_ url:URL){
        let blocked=vmRelaxedMode ? FileLinkResolver.isCoreProtected(url.path) : FileLinkResolver.isSensitive(url.path)
        if url.isFileURL && blocked {
            browserError=vmRelaxedMode ? "已保护 Nixia 核心任务数据库。":"已拦截敏感本地路径。"
            tab = .browser
            isOpen=true
            return
        }
        browserError=nil
        currentURL=url
        lastVisitedURL=url
        browserURLText=url.absoluteString
        hasBrowserSession=true
        navRequest=BrowserRequest(target:.url(url))
        tab = .browser
        isOpen=true
    }

    func openAddress(_ raw:String){
        let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty else{return}
        let lower=trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("file://") {
            if let url=Self.makeSafeURL(trimmed) {
                openURL(url)
                return
            }
        }
        if lower.hasPrefix("localhost") || lower.hasPrefix("127.0.0.1") || lower.hasPrefix("[::1]") {
            if let url=Self.makeSafeURL("http://"+trimmed) {
                openURL(url)
                return
            }
        }
        if trimmed.hasPrefix("~/") || trimmed.hasPrefix("/") {
            let path=trimmed.hasPrefix("~/") ? NSHomeDirectory()+String(trimmed.dropFirst(1)) : trimmed
            let url=URL(fileURLWithPath:path).standardizedFileURL.resolvingSymlinksInPath()
            let blocked=vmRelaxedMode ? FileLinkResolver.isCoreProtected(url.path) : FileLinkResolver.isSensitive(url.path)
            if !blocked,
               FileManager.default.fileExists(atPath:url.path),
               Self.browserLocalExts.contains(url.pathExtension.lowercased()) {
                openURL(url)
                return
            }
        }
        if trimmed.contains(".") && !trimmed.contains(" "),let url=Self.makeSafeURL("https://"+trimmed) {
            openURL(url)
            return
        }
        var comps=URLComponents(string:"https://www.bing.com/search")!
        comps.queryItems=[URLQueryItem(name:"q",value:trimmed)]
        if let url=comps.url {
            openURL(url)
        }
    }

    func openHTMLSnippet(_ html:String,baseDir:String?){
        currentURL=nil
        browserError=nil
        pageTitle="HTML 预览"
        browserURLText="本地 HTML 实时预览"
        let baseURL=baseDir.map{URL(fileURLWithPath:$0)}
        hasBrowserSession=true
        navRequest=BrowserRequest(target:.html(html,baseURL:baseURL))
        tab = .browser
        isOpen=true
    }

    func goBack(){activeWebView?.goBack()}
    func goForward(){activeWebView?.goForward()}
    func reloadOrStop(){
        guard let wv=activeWebView else{return}
        if isLoading {wv.stopLoading()}
        else if let req=navRequest,case .html(let html,let base)=req.target,wv.url?.absoluteString == "about:blank" || currentURL == nil {
            wv.loadHTMLString(html,baseURL:base)
        } else {
            wv.reload()
        }
    }

    func extractPageContext(completion:@escaping (String)->Void){
        guard let wv=activeWebView else{
            if let url=currentURL {completion("[网页] \(url.absoluteString)")}
            else {completion("")}
            return
        }
        let js="""
        (() => {
          const sel = String(window.getSelection() || '').trim();
          const body = String(document.body?.innerText || '').trim().replace(/\\n{3,}/g, '\\n\\n');
          return {title: document.title || '', url: location.href || '', text: (sel || body).slice(0, 1500)};
        })()
        """
        wv.evaluateJavaScript(js){result,_ in
            DispatchQueue.main.async{
                guard let dict=result as? [String:Any] else{
                    completion(self.currentURL.map{"[网页] \($0.absoluteString)"} ?? "")
                    return
                }
                let title=(dict["title"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                let url=(dict["url"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                let text=(dict["text"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                var parts:[String]=[]
                if !title.isEmpty {parts.append("标题：\(title)")}
                if !url.isEmpty && url != "about:blank" {parts.append("链接：\(url)")}
                if !text.isEmpty {parts.append(text)}
                completion(parts.joined(separator:"\n"))
            }
        }
    }

    func teardownBrowser(){
        if let wv=activeWebView {
            wv.stopLoading()
            wv.navigationDelegate=nil
            wv.uiDelegate=nil
            wv.loadHTMLString("",baseURL:nil)
        }
        activeWebView=nil
        hasBrowserSession=false
        navRequest=nil
        isLoading=false
        progress=0
        canGoBack=false
        canGoForward=false
        browserError=nil
        detectedNaturalWidth=nil
        lastMeasuredViewportWidth=0
        onRequestMeasure=nil
    }

    static func performLoad(_ req:BrowserRequest,into wv:WKWebView,vmRelaxed:Bool=false){
        switch req.target {
        case .html(let html,let baseURL):
            wv.loadHTMLString(html,baseURL:baseURL)
        case .url(let url):
            if url.isFileURL {
                let blocked=vmRelaxed ? FileLinkResolver.isCoreProtected(url.path) : FileLinkResolver.isSensitive(url.path)
                if blocked {return}
                wv.loadFileURL(url,allowingReadAccessTo:url.deletingLastPathComponent())
            } else {
                wv.load(URLRequest(url:url))
            }
        }
    }

    static func friendlyLoadError(_ error:Error)->String? {
        let ns=error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {return nil}
        if ns.domain == "WebKitErrorDomain" && (ns.code == 102 || ns.code == 204) {return nil}
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet:return "当前无网络连接，请检查网络设置。"
            case NSURLErrorCannotFindHost:return "找不到该域名，请检查网址是否正确。"
            case NSURLErrorCannotConnectToHost:return "无法连接到目标服务器，请确认本地服务或端口已启动。"
            case NSURLErrorTimedOut:return "加载超时，请点刷新或外部浏览器打开。"
            case NSURLErrorAppTransportSecurityRequiresSecureConnection:return "系统安全策略阻止了 HTTP 连接，请改用 HTTPS 或外部打开。"
            default:break
            }
        }
        return error.localizedDescription
    }

    private static let urlRegex = try! NSRegularExpression(pattern:"https?://[^\\s\\)\\]>\"'，。！？；：、（）「」『』【】《》]+")

    static func extractURLs(from steps:[RelayStep])->[URL] {
        let regex=urlRegex
        var seen=Set<String>()
        var out:[URL]=[]
        for step in steps.reversed() {
            let text=step.output
            let ns=NSRange(text.startIndex..<text.endIndex,in:text)
            for m in regex.matches(in:text,range:ns) {
                guard let r=Range(m.range,in:text) else{continue}
                var s=String(text[r])
                while let last=s.last,[".",",",";"].contains(last) {s.removeLast()}
                if seen.insert(s).inserted,let url=URL(string:s) {
                    out.append(url)
                    if out.count>=8 {return out}
                }
            }
        }
        return out
    }
}

// 原生 AppKit 分割线手柄：禁止触发窗口拖动，使用实际分栏比例避免死区，支持双击还原。
