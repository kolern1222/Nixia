import SwiftUI
import AppKit
import WebKit

enum BrowserTarget:Equatable {
    case url(URL)
    case html(String,baseURL:URL?)
}

struct BrowserRequest:Equatable {
    let id=UUID()
    let target:BrowserTarget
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
    @Published var previewLines:[String]=[] {
        didSet {cachedPreviewBlocks=nil}
    }
    private var cachedPreviewBlocks:[MarkdownBlock]?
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

    struct PreviewTarget:Equatable {
        let url:URL
        let range:ClosedRange<Int>
    }

    // A background read publishes the URL and highlight before the lines exist.
    var previewTarget:PreviewTarget? {
        guard let url=previewURL,let range=highlightRange,range.lowerBound>0,
              range.lowerBound<=previewLines.count else{return nil}
        return PreviewTarget(url:url,range:range)
    }

    // Retain at most the active preview. Large files stay out of the global cache.
    var previewMarkdownBlocks:[MarkdownBlock] {
        if let cachedPreviewBlocks {return cachedPreviewBlocks}
        let blocks=MarkdownParser.blocks(previewLines.joined(separator:"\n"),useCache:false)
        cachedPreviewBlocks=blocks
        return blocks
    }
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

    private func resetComparison(){
        overrideGitPath=nil
        overrideGitLabel=nil
        overrideGitBaseRef=nil
        diffLoadTicket=UUID()
    }

    func toggleChangesTab(workspace:String?){
        if isOpen && tab == .changes && overrideGitPath == nil {closePane()}
        else {
            resetComparison()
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
        resetComparison()
        refreshGitChanges(workspace:workspace)
    }

    var vmRelaxedMode:Bool=false
    private var gitRefreshTicket=UUID()
    private var diffLoadTicket=UUID()
    private var previewLoadTicket=UUID()
    private var lastRequestedWorkspace:String?
    private var lastRequestedBase:String?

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
        let activeBase=overrideGitPath != nil ? overrideGitBaseRef : nil
        if lastRequestedWorkspace != ws || lastRequestedBase != activeBase {
            gitRoot=nil;gitBranch="";gitChanges=[];selectedDiffPath=nil;selectedDiffText=""
            diffLoadTicket=UUID()
        }
        lastRequestedWorkspace=ws
        lastRequestedBase=activeBase
        let keepPath=selectedDiffPath
        let relaxed=vmRelaxedMode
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
            guard let files=GitDiffHelper.readChanges(root,baseRef:activeBase,vmRelaxed:relaxed) else{
                DispatchQueue.main.async{
                    guard let self,self.gitRefreshTicket==ticket else{return}
                    self.diffLoadTicket=UUID()
                    self.gitRoot=root;self.gitBranch=branch;self.gitChanges=[]
                    self.selectedDiffPath=nil;self.selectedDiffText=""
                    self.gitError="未能完整读取 Git 变更，请检查仓库和比较基线后刷新。"
                    self.gitLoading=false
                }
                return
            }
            let pick=files.first(where:{$0.path==keepPath}) ?? files.first
            let diff=pick.map{GitDiffHelper.loadDiff(root,file:$0,baseRef:activeBase)} ?? ""
            DispatchQueue.main.async{
                guard let self,self.gitRefreshTicket==ticket else{return}
                self.gitRoot=root
                self.gitBranch=branch
                self.gitChanges=files
                let userChangedPick = self.selectedDiffPath != keepPath && self.selectedDiffPath != nil && files.contains(where:{$0.path == self.selectedDiffPath})
                if !userChangedPick {
                    self.diffLoadTicket=UUID()
                    self.selectedDiffPath=pick?.path
                    self.selectedDiffText=diff
                }
                self.gitLoading=false
            }
        }
    }

    func selectDiffFile(_ file:GitChangeFile,workspace:String?){
        if selectedDiffPath != file.path {selectedDiffText=""}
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
        cachedPreviewBlocks=nil
        isOpen=false
        resetComparison()
        gitRefreshTicket=UUID()
        gitLoading=false
        lastRequestedWorkspace=nil
        teardownBrowser()
    }

    static func loadPreviewLines(_ url:URL,limit:Int)->[String]? {
        guard let data=BoundedFile.read(url,limit:limit),!data.contains(0),
              let text=String(data:data,encoding:.utf8) else{return nil}
        return text.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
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
                    let parsed=Self.loadPreviewLines(resolved,limit:previewCap)
                    let blocks=isMD ? parsed.map{MarkdownParser.blocks($0.joined(separator:"\n"),useCache:false)} : nil
                    DispatchQueue.main.async{
                        guard let self,self.previewLoadTicket==ticket else{return}
                        if let lines=parsed {
                            self.previewLines=lines
                            if self.isOpen {self.cachedPreviewBlocks=blocks}
                            self.previewAsMarkdown=isMD
                        } else {
                            self.previewLines=[]
                            self.previewError="文件不可读、超过预览上限或不是 UTF-8 文本，请点「外部打开」查看。"
                        }
                    }
                }
                return
            }
            guard let lines=Self.loadPreviewLines(resolved,limit:previewCap) else{
                previewLines=[]
                previewError="文件不可读、超过预览上限或不是 UTF-8 文本，请点「外部打开」查看。"
                tab = .preview
                isOpen=true
                return
            }
            previewLines=lines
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
