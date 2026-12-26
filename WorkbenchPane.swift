import SwiftUI
import AppKit
import WebKit

final class SplitDividerNSView:NSView {
    weak var controller:WorkbenchController?
    var workArea:CGFloat=800
    var actualFraction:CGFloat=0.48
    private var dragStartScreenX:CGFloat=0
    private var dragStartFraction:CGFloat=0.48
    private var isDragging=false
    private let lineLayer=CALayer()

    override var mouseDownCanMoveWindow:Bool {false}

    override init(frame frameRect:NSRect){
        super.init(frame:frameRect)
        wantsLayer=true
        lineLayer.backgroundColor=NSColor(red:0.92,green:0.85,blue:0.78,alpha:0.9).cgColor
        layer?.addSublayer(lineLayer)
    }
    required init?(coder:NSCoder){fatalError()}

    override func layout(){
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lineLayer.frame=CGRect(x:bounds.midX-0.5,y:0,width:1,height:bounds.height)
        CATransaction.commit()
    }

    override func resetCursorRects(){
        addCursorRect(bounds,cursor:.resizeLeftRight)
    }

    override func mouseDown(with event:NSEvent){
        if event.clickCount >= 2 {
            controller?.paneFraction=0.48
            return
        }
        isDragging=true
        dragStartScreenX=NSEvent.mouseLocation.x
        dragStartFraction=actualFraction
        lineLayer.backgroundColor=NSColor(red:0.75,green:0.35,blue:0.20,alpha:0.75).cgColor
    }

    override func mouseDragged(with event:NSEvent){
        guard isDragging,let controller else{return}
        let deltaX=NSEvent.mouseLocation.x-dragStartScreenX
        let next=dragStartFraction - deltaX / max(workArea,1)
        controller.paneFraction=min(0.82,max(0.24,next))
    }

    override func mouseUp(with event:NSEvent){
        isDragging=false
        lineLayer.backgroundColor=NSColor(red:0.92,green:0.85,blue:0.78,alpha:0.9).cgColor
    }
}

struct SplitDividerView:NSViewRepresentable {
    let controller:WorkbenchController
    let workArea:CGFloat
    let actualFraction:CGFloat

    func makeNSView(context:Context)->SplitDividerNSView {
        let v=SplitDividerNSView(frame:.zero)
        v.controller=controller
        v.workArea=workArea
        v.actualFraction=actualFraction
        return v
    }

    func updateNSView(_ nsView:SplitDividerNSView,context:Context){
        nsView.controller=controller
        nsView.workArea=workArea
        nsView.actualFraction=actualFraction
    }
}

// 纯 Frame 同步容器：杜绝 NSViewRepresentable 与 Auto Layout 冲突，并在宽度变化时实时通知自适应缩放。
final class BrowserContainerNSView:NSView {
    let webView:WKWebView
    var onWidthChange:((CGFloat)->Void)?
    private var lastReportedWidth:CGFloat=0
    override var mouseDownCanMoveWindow:Bool {false}

    init(webView:WKWebView){
        self.webView=webView
        super.init(frame:.zero)
        autoresizingMask=[.width,.height]
        wantsLayer=true
        layer?.masksToBounds=true
        webView.translatesAutoresizingMaskIntoConstraints=true
        webView.autoresizingMask=[.width,.height]
        webView.frame=bounds
        addSubview(webView)
    }
    required init?(coder:NSCoder){fatalError()}

    private func syncWebViewFrame(){
        if webView.frame != bounds {
            webView.frame=bounds
        }
        let w=bounds.width
        if w>80 && abs(w-lastReportedWidth)>0.5 {
            lastReportedWidth=w
            onWidthChange?(w)
        }
    }

    override func layout(){
        super.layout()
        syncWebViewFrame()
    }

    override func setFrameSize(_ newSize:NSSize){
        super.setFrameSize(newSize)
        syncWebViewFrame()
    }
}

struct EmbeddedBrowserView:NSViewRepresentable {
    @ObservedObject var controller:WorkbenchController

    final class Coordinator:NSObject,WKNavigationDelegate,WKUIDelegate {
        let controller:WorkbenchController
        var lastHandledRequestId:UUID?
        private var observations:[NSKeyValueObservation]=[]
        private var navGeneration:Int=0
        private var pendingShrinkMeasure:DispatchWorkItem?
        private weak var boundWebView:WKWebView?

        init(controller:WorkbenchController){
            self.controller=controller
        }

        // 只同步 WebView 实际状态到 UI，绝不修改 navRequest，避免双重加载与重定向死循环。
        func observe(_ webView:WKWebView){
            boundWebView=webView
            controller.onRequestMeasure={[weak self] in
                self?.scheduleDebouncedMeasure()
            }
            observations=[
                webView.observe(\.estimatedProgress,options:[.new]){[weak self] wv,_ in
                    DispatchQueue.main.async{self?.controller.progress=wv.estimatedProgress}
                },
                webView.observe(\.isLoading,options:[.new]){[weak self] wv,_ in
                    DispatchQueue.main.async{self?.controller.isLoading=wv.isLoading}
                },
                webView.observe(\.canGoBack,options:[.new]){[weak self] wv,_ in
                    DispatchQueue.main.async{self?.controller.canGoBack=wv.canGoBack}
                },
                webView.observe(\.canGoForward,options:[.new]){[weak self] wv,_ in
                    DispatchQueue.main.async{self?.controller.canGoForward=wv.canGoForward}
                },
                webView.observe(\.title,options:[.new]){[weak self] wv,_ in
                    DispatchQueue.main.async{
                        if let t=wv.title,!t.isEmpty {self?.controller.pageTitle=t}
                    }
                },
                webView.observe(\.url,options:[.new]){[weak self] wv,_ in
                    DispatchQueue.main.async{
                        guard let self,let url=wv.url,url.absoluteString != "about:blank" else{return}
                        if case .html(_,let base)=self.controller.navRequest?.target {
                            if url == base || (url.isFileURL && url.hasDirectoryPath) {return}
                        }
                        self.controller.currentURL=url
                        self.controller.lastVisitedURL=url
                        if !self.controller.isEditingAddress {
                            self.controller.browserURLText=url.absoluteString
                        }
                    }
                }
            ]
        }

        func stopObserving(){
            pendingShrinkMeasure?.cancel()
            pendingShrinkMeasure=nil
            for obs in observations {obs.invalidate()}
            observations.removeAll()
        }

        private static let measureWidthJS="""
        (() => {
          const vw = window.innerWidth || 0;
          const docSW = document.documentElement ? document.documentElement.scrollWidth : 0;
          const bodySW = document.body ? document.body.scrollWidth : 0;
          let maxW = Math.max(docSW, bodySW);
          const queue = [];
          if (document.documentElement) queue.push([document.documentElement, 0]);
          if (document.body) queue.push([document.body, 0]);
          let visited = 0;
          while (queue.length && visited < 40) {
            const [el, depth] = queue.shift();
            visited++;
            const cs = getComputedStyle(el);
            if (cs.display === 'none' || cs.visibility === 'hidden') continue;
            const mw = parseFloat(cs.minWidth);
            if (Number.isFinite(mw) && mw > maxW && mw <= 1680) maxW = Math.ceil(mw);
            const rect = el.getBoundingClientRect();
            if (rect.width > maxW && rect.width <= 1680 && cs.position !== 'fixed') maxW = Math.ceil(rect.width);
            if (depth < 2 && el.children) {
              for (let i = 0; i < Math.min(el.children.length, 10); i++) queue.push([el.children[i], depth + 1]);
            }
          }
          return { vw, maxW };
        })()
        """

        func scheduleDebouncedMeasure(){
            pendingShrinkMeasure?.cancel()
            let gen=navGeneration
            let work=DispatchWorkItem{[weak self] in
                guard let self,let wv=self.boundWebView,self.navGeneration==gen,self.controller.autoFitWidth else{return}
                self.probeContentWidth(in:wv,generation:gen)
            }
            pendingShrinkMeasure=work
            DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:work)
        }

        func scheduleAutoFitProbes(for webView:WKWebView,generation gen:Int,delays:[Double]=[0.05,0.45,1.4]){
            for delay in delays {
                DispatchQueue.main.asyncAfter(deadline:.now()+delay){[weak self,weak webView] in
                    guard let self,let webView,self.navGeneration==gen,self.controller.autoFitWidth else{return}
                    self.probeContentWidth(in:webView,generation:gen)
                }
            }
        }

        private func probeContentWidth(in webView:WKWebView,generation gen:Int){
            let viewportW=webView.bounds.width
            guard viewportW>80 else{return}
            webView.evaluateJavaScript(Self.measureWidthJS){[weak self,weak webView] result,_ in
                DispatchQueue.main.async{
                    guard let self,let webView,self.navGeneration==gen,self.controller.autoFitWidth,
                          let dict=result as? [String:Any],
                          let vwNum=(dict["vw"] as? NSNumber)?.doubleValue,
                          let maxNum=(dict["maxW"] as? NSNumber)?.doubleValue else{return}
                    let vw=CGFloat(vwNum)
                    let maxW=CGFloat(maxNum)
                    let currentViewport=webView.bounds.width
                    if maxW>vw+8 {
                        self.controller.applyAutoFit(measuredContentWidth:maxW,viewportWidth:currentViewport)
                        if abs(webView.pageZoom-self.controller.pageZoom)>0.008 {
                            webView.pageZoom=self.controller.pageZoom
                        }
                    } else if self.controller.detectedNaturalWidth==nil {
                        self.controller.applyAutoFit(measuredContentWidth:vw,viewportWidth:currentViewport)
                    }
                }
            }
        }

        func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void){
            guard let url=navigationAction.request.url else{decisionHandler(.allow);return}
            let scheme=url.scheme?.lowercased() ?? ""
            if scheme == "http" || scheme == "https" || scheme == "about" || scheme == "data" || scheme == "blob" || scheme == "javascript" {
                decisionHandler(.allow)
                return
            }
            if scheme == "file" {
                let blocked=self.controller.vmRelaxedMode ? FileLinkResolver.isCoreProtected(url.path) : FileLinkResolver.isSensitive(url.path)
                decisionHandler(blocked ? .cancel : .allow)
                return
            }
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        }

        func webView(_ webView:WKWebView,didStartProvisionalNavigation navigation:WKNavigation!){
            DispatchQueue.main.async{
                self.controller.browserError=nil
            }
        }

        func webView(_ webView:WKWebView,didCommit navigation:WKNavigation!){
            navGeneration += 1
            let gen=navGeneration
            DispatchQueue.main.async{
                self.controller.resetForNewNavigation()
                if self.controller.autoFitWidth {
                    webView.pageZoom=1.0
                    // 在 didCommit 阶段提前探测一次，避免重型站点图片/广告阻塞 didFinish 时右侧长期被裁切。
                    self.scheduleAutoFitProbes(for:webView,generation:gen,delays:[0.3,0.9,1.8])
                }
            }
        }

        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){
            let gen=navGeneration
            DispatchQueue.main.async{
                self.controller.progress=1.0
                if let url=webView.url,url.absoluteString != "about:blank" {
                    var skipHTMLBase=false
                    if case .html(_,let base)=self.controller.navRequest?.target {
                        if url == base || (url.isFileURL && url.hasDirectoryPath) {skipHTMLBase=true}
                    }
                    if !skipHTMLBase {
                        self.controller.currentURL=url
                        self.controller.lastVisitedURL=url
                        if !self.controller.isEditingAddress {
                            self.controller.browserURLText=url.absoluteString
                        }
                    }
                }
                if self.controller.autoFitWidth {
                    self.scheduleAutoFitProbes(for:webView,generation:gen)
                }
            }
        }

        func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){
            guard let msg=WorkbenchController.friendlyLoadError(error) else{return}
            DispatchQueue.main.async{self.controller.browserError=msg}
        }

        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){
            guard let msg=WorkbenchController.friendlyLoadError(error) else{return}
            DispatchQueue.main.async{self.controller.browserError=msg}
        }

        func webView(_ webView:WKWebView,createWebViewWith configuration:WKWebViewConfiguration,for navigationAction:WKNavigationAction,windowFeatures:WKWindowFeatures)->WKWebView? {
            if navigationAction.targetFrame == nil,let req=navigationAction.request.url {
                let blocked=self.controller.vmRelaxedMode ? FileLinkResolver.isCoreProtected(req.path) : FileLinkResolver.isSensitive(req.path)
                if req.isFileURL && blocked {return nil}
                webView.load(navigationAction.request)
            }
            return nil
        }

        func webView(_ webView:WKWebView,runJavaScriptAlertPanelWithMessage message:String,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping ()->Void){
            let alert=NSAlert()
            alert.messageText=message
            alert.addButton(withTitle:"好")
            if let win=webView.window {
                alert.beginSheetModal(for:win){_ in completionHandler()}
            } else {
                alert.runModal()
                completionHandler()
            }
        }

        func webView(_ webView:WKWebView,runJavaScriptConfirmPanelWithMessage message:String,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping (Bool)->Void){
            let alert=NSAlert()
            alert.messageText=message
            alert.addButton(withTitle:"确认")
            alert.addButton(withTitle:"取消")
            if let win=webView.window {
                alert.beginSheetModal(for:win){resp in completionHandler(resp == .alertFirstButtonReturn)}
            } else {
                completionHandler(alert.runModal() == .alertFirstButtonReturn)
            }
        }

        func webView(_ webView:WKWebView,runJavaScriptTextInputPanelWithPrompt prompt:String,defaultText:String?,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping (String?)->Void){
            let alert=NSAlert()
            alert.messageText=prompt
            let field=NSTextField(frame:NSRect(x:0,y:0,width:240,height:24))
            field.stringValue=defaultText ?? ""
            alert.accessoryView=field
            alert.addButton(withTitle:"确认")
            alert.addButton(withTitle:"取消")
            if let win=webView.window {
                alert.beginSheetModal(for:win){resp in
                    completionHandler(resp == .alertFirstButtonReturn ? field.stringValue : nil)
                }
            } else {
                completionHandler(alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil)
            }
        }

        func webView(_ webView:WKWebView,runOpenPanelWith parameters:WKOpenPanelParameters,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping ([URL]?)->Void){
            let panel=NSOpenPanel()
            panel.allowsMultipleSelection=parameters.allowsMultipleSelection
            panel.canChooseDirectories=parameters.allowsDirectories
            panel.canChooseFiles=true
            if let win=webView.window {
                panel.beginSheetModal(for:win){resp in
                    completionHandler(resp == .OK ? panel.urls : nil)
                }
            } else {
                panel.begin{resp in
                    completionHandler(resp == .OK ? panel.urls : nil)
                }
            }
        }
    }

    func makeCoordinator()->Coordinator {
        Coordinator(controller:controller)
    }

    func makeNSView(context:Context)->BrowserContainerNSView {
        let config=WKWebViewConfiguration()
        config.applicationNameForUserAgent="Version/18.2 Safari/605.1.15"
        config.defaultWebpagePreferences.allowsContentJavaScript=true
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.preferences.isElementFullscreenEnabled=true
        config.preferences.javaScriptCanOpenWindowsAutomatically=true
        let wv=WKWebView(frame:.zero,configuration:config)
        wv.allowsBackForwardNavigationGestures=true
        wv.allowsMagnification=true
        wv.pageZoom=controller.pageZoom
        wv.navigationDelegate=context.coordinator
        wv.uiDelegate=context.coordinator
        if #available(macOS 13.3,*) {wv.isInspectable=true}
        context.coordinator.observe(wv)
        controller.activeWebView=wv
        if let req=controller.navRequest {
            context.coordinator.lastHandledRequestId=req.id
            WorkbenchController.performLoad(req,into:wv,vmRelaxed:controller.vmRelaxedMode)
        }
        let container=BrowserContainerNSView(webView:wv)
        container.onWidthChange={[weak controller,weak wv] width in
            guard let controller else{return}
            // 拖拽期间直接同步 WKWebView 缩放保证跟手，再异步回写 @Published 避免视图更新警告。
            if controller.autoFitWidth,let nat=controller.detectedNaturalWidth,nat>width+6,let wv {
                let immediate=max(0.25,min(1.0,(width-4)/nat))
                if abs(wv.pageZoom-immediate)>0.008 {wv.pageZoom=immediate}
            } else if controller.autoFitWidth,let wv,abs(wv.pageZoom-1.0)>0.008 {
                wv.pageZoom=1.0
            }
            DispatchQueue.main.async{
                controller.updateViewportWidth(width)
            }
        }
        return container
    }

    func sizeThatFits(_ proposal:ProposedViewSize,nsView:BrowserContainerNSView,context:Context)->CGSize? {
        CGSize(width:max(1,proposal.width ?? 600),height:max(1,proposal.height ?? 480))
    }

    func updateNSView(_ container:BrowserContainerNSView,context:Context){
        let wv=container.webView
        if abs(wv.pageZoom-controller.pageZoom)>0.001 {
            wv.pageZoom=controller.pageZoom
        }
        if let req=controller.navRequest,req.id != context.coordinator.lastHandledRequestId {
            context.coordinator.lastHandledRequestId=req.id
            WorkbenchController.performLoad(req,into:wv,vmRelaxed:controller.vmRelaxedMode)
        }
    }

    static func dismantleNSView(_ container:BrowserContainerNSView,coordinator:Coordinator){
        let wv=container.webView
        container.onWidthChange=nil
        coordinator.controller.onRequestMeasure=nil
        coordinator.stopObserving()
        wv.stopLoading()
        wv.navigationDelegate=nil
        wv.uiDelegate=nil
        wv.loadHTMLString("",baseURL:nil)
        wv.removeFromSuperview()
        if coordinator.controller.activeWebView === wv {
            coordinator.controller.activeWebView=nil
        }
    }
}

struct WorkbenchPane:View {
    @ObservedObject var controller:WorkbenchController
    @ObservedObject var desk:Coordinator
    let workArea:CGFloat
    let paneWidth:CGFloat
    let actualFraction:CGFloat
    @FocusState private var addressFocused:Bool

    private let wbPaper=oatColor(0xfffefd)
    private let wbLine=oatColor(0xead8c6)
    @State private var revertTarget:GitChangeFile?
    @State private var quickFiles:[URL]=[]

    var body:some View {
        HStack(spacing:0){
            SplitDividerView(controller:controller,workArea:workArea,actualFraction:actualFraction)
                .frame(width:6)

            VStack(spacing:0){
                // 顶栏三标签 + 宽屏切换 + 关闭释放
                HStack(spacing:4){
                    Button{controller.tab = .preview}label:{
                        Label("文件",systemImage:"doc.text.magnifyingglass")
                            .font(.system(size:11.5,weight:controller.tab == .preview ? .semibold:.medium))
                            .foregroundStyle(controller.tab == .preview ? rust:quiet)
                            .padding(.horizontal,8).padding(.vertical,4.5)
                            .background(controller.tab == .preview ? oatColor(0xfbe5d3):Color.clear,in:Capsule())
                            .contentShape(Capsule())
                    }.buttonStyle(.plain)
                    Button{
                        controller.tab = .changes
                        controller.refreshGitChanges(workspace:controller.overrideGitPath ?? desk.effectiveWorkspacePath)
                    }label:{
                        HStack(spacing:3){
                            Image(systemName:"plus.forwardslash.minus").font(.system(size:10.5))
                            Text("变更")
                            if !controller.gitChanges.isEmpty {
                                Text("\(controller.gitChanges.count)")
                                    .font(.system(size:9.5,weight:.bold).monospacedDigit())
                                    .foregroundStyle(controller.tab == .changes ? .white:rust)
                                    .padding(.horizontal,4).padding(.vertical,0.5)
                                    .background(controller.tab == .changes ? rust:oatColor(0xfbe5d3),in:Capsule())
                            }
                        }
                        .font(.system(size:11.5,weight:controller.tab == .changes ? .semibold:.medium))
                        .foregroundStyle(controller.tab == .changes ? rust:quiet)
                        .padding(.horizontal,8).padding(.vertical,4.5)
                        .background(controller.tab == .changes ? oatColor(0xfbe5d3):Color.clear,in:Capsule())
                        .contentShape(Capsule())
                    }.buttonStyle(.plain)
                    Button{controller.tab = .browser}label:{
                        Label("浏览器",systemImage:"globe")
                            .font(.system(size:11.5,weight:controller.tab == .browser ? .semibold:.medium))
                            .foregroundStyle(controller.tab == .browser ? rust:quiet)
                            .padding(.horizontal,8).padding(.vertical,4.5)
                            .background(controller.tab == .browser ? oatColor(0xfbe5d3):Color.clear,in:Capsule())
                            .contentShape(Capsule())
                    }.buttonStyle(.plain)
                    Spacer()
                    Button{controller.toggleWide()}label:{
                        Image(systemName:controller.paneFraction >= 0.64 ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right")
                            .font(.system(size:10.5,weight:.semibold)).foregroundStyle(quiet)
                            .frame(width:24,height:22).contentShape(Rectangle())
                            .background(wbPaper.opacity(0.8),in:Circle())
                    }.buttonStyle(.plain).help(controller.paneFraction >= 0.64 ? "恢复默认宽度":"加宽右侧面板")
                    Button{controller.closePane()}label:{
                        Image(systemName:"xmark").font(.system(size:11,weight:.semibold)).foregroundStyle(quiet)
                            .frame(width:24,height:22).contentShape(Rectangle())
                            .background(wbPaper.opacity(0.8),in:Circle())
                    }.buttonStyle(.plain).help("关闭右侧工作台并释放浏览器内存")
                }
                .padding(.horizontal,10).padding(.vertical,6)
                .background(oatColor(0xfcf5eb))

                Divider().overlay(wbLine.opacity(0.75))

                // 浏览网页时按需卸载 filePreviewBody / changesBody 避免隐藏视图树撑宽布局；browserBody 保持挂载以保活页面状态。
                ZStack(alignment:.topLeading){
                    if controller.tab == .preview {
                        filePreviewBody
                            .clipped()
                    } else if controller.tab == .changes {
                        changesBody
                            .clipped()
                    }
                    if controller.tab == .browser || controller.hasBrowserSession {
                        browserBody
                            .opacity(controller.tab == .browser ? 1:0)
                            .allowsHitTesting(controller.tab == .browser)
                            .clipped()
                    }
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .clipped()
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .clipped()
        }
        .frame(width:paneWidth)
        .frame(maxHeight:.infinity)
        .background(oatColor(0xfcf7f0))
        .clipped()
        .alert(item:$revertTarget){file in
            Alert(
                title:Text(file.isUntracked ? "将新增文件移入废纸篓？" : file.comparisonBase != nil ? "将工作区文件还原到对比基准？" : "还原此文件的未提交改动？"),
                message:Text([file.sourceRoot,file.path].compactMap{$0}.joined(separator:" / ")),
                primaryButton:.destructive(Text("确认还原")){
                    let target=controller.overrideGitPath ?? desk.effectiveWorkspacePath
                    controller.revertGitFileAsync(file,workspace:target){ok in
                        desk.banner=ok ? "已还原 \(file.path)" : "还原失败：\(file.path)"
                    }
                },
                secondaryButton:.cancel(Text("取消"))
            )
        }
        .onAppear{controller.vmRelaxedMode=desk.vmRelaxedMode}
        .onChange(of:desk.vmRelaxedMode){_,relaxed in
            controller.vmRelaxedMode=relaxed
            if controller.isOpen && controller.tab == .changes {
                controller.refreshGitChanges(workspace:controller.overrideGitPath ?? desk.effectiveWorkspacePath)
            }
        }
        .onChange(of:desk.effectiveWorkspacePath){_,newWS in
            if controller.overrideGitPath == nil {
                controller.refreshGitChanges(workspace:newWS)
            }
        }
    }

    @ViewBuilder private var changesBody:some View {
        let activeGitTarget = controller.overrideGitPath ?? desk.effectiveWorkspacePath
        VStack(spacing:0){
            HStack(spacing:6){
                Image(systemName:controller.overrideGitLabel != nil ? "square.split.2x2":"point.3.connected.trianglepath.dotted")
                    .font(.system(size:11)).foregroundStyle(controller.overrideGitLabel != nil ? rust:sage)
                if let ovLabel=controller.overrideGitLabel {
                    Text("隔离 · \(ovLabel)")
                        .font(.system(size:11,weight:.semibold)).foregroundStyle(rust).lineLimit(1).truncationMode(.tail)
                } else {
                    Text(controller.gitBranch.isEmpty ? "Git 变更" : controller.gitBranch)
                        .font(.system(size:11.5,weight:.semibold,design:.monospaced)).lineLimit(1)
                    if let root=controller.gitRoot {
                        Text(URL(fileURLWithPath:root).lastPathComponent)
                            .font(.system(size:10.5)).foregroundStyle(quiet).lineLimit(1)
                    }
                }
                Spacer()
                if controller.overrideGitLabel != nil {
                    Button("回主目录"){controller.clearOverrideGit(workspace:desk.effectiveWorkspacePath)}
                        .font(.system(size:10.5,weight:.medium)).foregroundStyle(sage).buttonStyle(.plain)
                }
                if controller.gitLoading {
                    ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width:14,height:14)
                }
                Button{controller.refreshGitChanges(workspace:activeGitTarget)}label:{
                    Label("刷新",systemImage:"arrow.clockwise").font(.system(size:10.5,weight:.medium)).foregroundStyle(rust)
                }.buttonStyle(.plain)
            }
            .padding(.horizontal,11).padding(.vertical,7)
            .background(wbPaper)
            Divider().overlay(wbLine.opacity(0.65))

            if let err=controller.gitError {
                VStack(spacing:8){
                    Image(systemName:"tray").font(.system(size:22)).foregroundStyle(quiet)
                    Text(err).font(.system(size:12)).foregroundStyle(quiet).multilineTextAlignment(.center)
                }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if controller.gitChanges.isEmpty && !controller.gitLoading {
                VStack(spacing:8){
                    Image(systemName:"checkmark.seal").font(.system(size:24)).foregroundStyle(sage)
                    Text(controller.overrideGitLabel != nil ? "该隔离目录暂无改动":"工作区干净，无未提交变更").font(.system(size:12.5)).foregroundStyle(quiet)
                }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView{
                    LazyVStack(spacing:3){
                        ForEach(controller.gitChanges){file in
                            let selected = controller.selectedDiffPath == file.path
                            HStack(spacing:6){
                                Button{controller.selectDiffFile(file,workspace:activeGitTarget)}label:{
                                    HStack(spacing:5){
                                        Text(file.status)
                                            .font(.system(size:9.5,weight:.bold,design:.monospaced))
                                            .foregroundStyle(file.status == "D" ? .red : file.status == "A" || file.status == "U" ? sage : rust)
                                            .frame(width:16,height:16)
                                            .background((file.status == "D" ? Color.red : file.status == "A" || file.status == "U" ? sage : rust).opacity(0.14),in:RoundedRectangle(cornerRadius:4))
                                        Text(file.path).font(.system(size:11,design:.monospaced)).lineLimit(1).truncationMode(.head)
                                        Spacer(minLength:4)
                                        if file.added>0 || file.deleted>0 {
                                            HStack(spacing:3){
                                                if file.added>0 {Text("+\(file.added)").foregroundStyle(sage)}
                                                if file.deleted>0 {Text("-\(file.deleted)").foregroundStyle(Color.red.opacity(0.85))}
                                            }.font(.system(size:10,weight:.medium,design:.monospaced))
                                        }
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Button{revertTarget=file}label:{
                                    Text("还原").font(.system(size:10,weight:.medium)).foregroundStyle(quiet)
                                        .padding(.horizontal,5).padding(.vertical,2)
                                        .background(oatColor(0xf3e8dc),in:Capsule())
                                }.buttonStyle(.plain).help("撤销该文件未提交改动")
                            }
                            .padding(.horizontal,8).padding(.vertical,4.5)
                            .background(selected ? oatColor(0xfbe5d3):Color.clear,in:RoundedRectangle(cornerRadius:7))
                        }
                    }.padding(8)
                }.frame(maxHeight:176).background(oatColor(0xfcf7f0))

                Divider().overlay(wbLine.opacity(0.7))

                ScrollView([.vertical,.horizontal]){
                    let diffLines=controller.selectedDiffLines
                    LazyVStack(alignment:.leading,spacing:0){
                        ForEach(Array(diffLines.enumerated()),id:\.offset){_,dl in
                            let bg:Color = dl.hasPrefix("+++") || dl.hasPrefix("---") ? oatColor(0xf5eee4)
                                : dl.hasPrefix("@@") ? oatColor(0xf1e8de)
                                : dl.hasPrefix("+") ? sage.opacity(0.13)
                                : dl.hasPrefix("-") ? Color.red.opacity(0.09)
                                : Color.clear
                            let fg:Color = dl.hasPrefix("@@") ? rust
                                : dl.hasPrefix("+") && !dl.hasPrefix("+++") ? oatColor(0x2d5e3b)
                                : dl.hasPrefix("-") && !dl.hasPrefix("---") ? oatColor(0x9a2c2c)
                                : ink.opacity(0.88)
                            Text(dl.isEmpty ? " " : dl)
                                .font(.system(size:11,design:.monospaced))
                                .foregroundStyle(fg)
                                .padding(.horizontal,10).padding(.vertical,1)
                                .frame(minWidth:max(0,paneWidth-6),maxWidth:.infinity,alignment:.leading)
                                .background(bg)
                        }
                    }
                    .frame(minWidth:max(0,paneWidth-6),alignment:.leading)
                    .padding(.vertical,6)
                }
                .textSelection(.enabled)
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                .background(wbPaper)
            }
        }
    }

    @ViewBuilder private var filePreviewBody:some View {
        if let err=controller.previewError {
            VStack(spacing:10){
                Image(systemName:"exclamationmark.shield").font(.system(size:24)).foregroundStyle(rust)
                Text(err).font(.system(size:12.5)).foregroundStyle(ink).multilineTextAlignment(.center)
            }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity)
        } else if let url=controller.previewURL {
            VStack(spacing:0){
                HStack(spacing:6){
                    Image(systemName:"doc.text").font(.system(size:11.5)).foregroundStyle(sage)
                    Text(url.lastPathComponent).font(.system(size:12,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    if let r=controller.highlightRange {
                        Text(r.lowerBound == r.upperBound ? "L\(r.lowerBound)":"L\(r.lowerBound)-L\(r.upperBound)")
                            .font(.system(size:10,weight:.semibold).monospacedDigit())
                            .foregroundStyle(rust)
                            .padding(.horizontal,6).padding(.vertical,1.5)
                            .background(oatColor(0xfbe5d3),in:Capsule())
                    }
                    Spacer()
                    if controller.recentFiles.count>1 {
                        Menu{
                            ForEach(controller.recentFiles,id:\.self){item in
                                Button(item.lastPathComponent){controller.openFile(item)}
                            }
                        }label:{
                            Image(systemName:"clock").font(.system(size:11)).foregroundStyle(quiet)
                        }.menuStyle(.borderlessButton).fixedSize().help("最近打开的文件")
                    }
                }
                .padding(.horizontal,11).padding(.vertical,7)
                .background(wbPaper)

                ScrollView(.horizontal,showsIndicators:false){
                    HStack(spacing:6){
                        Button{NSWorkspace.shared.activateFileViewerSelecting([url])}label:{
                            Label("Finder",systemImage:"folder").font(.system(size:10.5))
                        }
                        Button{NSWorkspace.shared.open(url)}label:{
                            Label("外部打开",systemImage:"arrow.up.forward.app").font(.system(size:10.5))
                        }
                        Button{desk.attachFile(url)}label:{
                            Label("附入本轮",systemImage:"paperclip").font(.system(size:10.5)).foregroundStyle(sage)
                        }.disabled(!desk.editable)
                        Button{
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.path,forType:.string)
                            desk.banner="已复制文件路径"
                        }label:{
                            Label("复制路径",systemImage:"doc.on.doc").font(.system(size:10.5))
                        }
                        if controller.isPreviewMarkdown {
                            Button(controller.previewAsMarkdown ? "源码":"排版"){
                                controller.previewAsMarkdown.toggle()
                            }.font(.system(size:10.5,weight:.medium)).foregroundStyle(rust)
                        }
                        if controller.isPreviewWebRenderable {
                            Button{controller.openURL(url)}label:{
                                Label("浏览器运行",systemImage:"play.fill").font(.system(size:10.5,weight:.semibold)).foregroundStyle(.white)
                                    .padding(.horizontal,8).padding(.vertical,2.5).background(rust,in:Capsule())
                            }
                        }
                    }
                    .foregroundStyle(ink)
                    .padding(.horizontal,11).padding(.vertical,6)
                }
                .background(oatColor(0xf8f0e6))
                Divider().overlay(wbLine.opacity(0.65))

                if let img=controller.previewImage {
                    ScrollView([.vertical,.horizontal]){
                        Image(nsImage:img).resizable().scaledToFit().padding(14)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity).background(wbPaper)
                } else if controller.previewAsMarkdown {
                    ScrollView{
                        MarkdownTextView(
                            controller.previewRawText,
                            fontSize:12.5,
                            lineSpacing:3.5,
                            workspacePath:url.deletingLastPathComponent().path,
                            onPreviewHTML:{controller.openHTMLSnippet($0,baseDir:url.deletingLastPathComponent().path)}
                        )
                        .padding(12)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity).background(wbPaper)
                } else {
                    ScrollViewReader{proxy in
                        ScrollView([.vertical,.horizontal]){
                            LazyVStack(alignment:.leading,spacing:0){
                                ForEach(Array(controller.previewLines.enumerated()),id:\.offset){idx,line in
                                    let lineNo=idx+1
                                    let highlighted=controller.highlightRange?.contains(lineNo) == true
                                    HStack(alignment:.firstTextBaseline,spacing:10){
                                        Text("\(lineNo)")
                                            .font(.system(size:10.5,design:.monospaced).monospacedDigit())
                                            .foregroundStyle(highlighted ? rust:quiet.opacity(0.7))
                                            .frame(minWidth:34,alignment:.trailing)
                                        Text(line.isEmpty ? " ":line)
                                            .font(.system(size:11.5,design:.monospaced))
                                            .foregroundStyle(ink)
                                            .textSelection(.enabled)
                                    }
                                    .padding(.horizontal,10).padding(.vertical,1.5)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                                    .background(highlighted ? oatColor(0xfff0d9):Color.clear)
                                    .id(lineNo)
                                }
                            }.padding(.vertical,8).frame(maxWidth:.infinity,alignment:.leading)
                        }
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                        .background(wbPaper)
                        .onAppear{
                            if let target=controller.highlightRange?.lowerBound,controller.previewLines.count>20 {
                                DispatchQueue.main.async{proxy.scrollTo(target,anchor:.center)}
                            }
                        }
                        .onChange(of:controller.highlightRange){_,next in
                            if let target=next?.lowerBound {
                                withAnimation(.easeOut(duration:0.2)){proxy.scrollTo(target,anchor:.center)}
                            }
                        }
                    }
                }
            }
        } else {
            previewEmptyState
        }
    }

    private var previewEmptyState:some View {
        ScrollView{
            VStack(alignment:.leading,spacing:10){
                VStack(alignment:.leading,spacing:5){
                    Label("点击对话中的文件链接直接预览",systemImage:"doc.text.magnifyingglass")
                        .font(.system(size:12.5,weight:.semibold)).foregroundStyle(ink)
                    Text("支持 Markdown 链接、行内代码（如 Coordinator.swift:42）、卡片「已读文件」胶囊与附件。")
                        .font(.system(size:11.5)).foregroundStyle(quiet).lineSpacing(3)
                }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                .background(wbPaper,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(wbLine.opacity(0.65)))

                if !quickFiles.isEmpty,let ws=desk.effectiveWorkspacePath {
                    Text("工程文件快选").font(.system(size:11.5,weight:.semibold)).foregroundStyle(quiet)
                    LazyVStack(alignment:.leading,spacing:3){
                        ForEach(quickFiles,id:\.self){url in
                            let rel=url.path.hasPrefix(ws+"/") ? String(url.path.dropFirst(ws.count+1)) : url.lastPathComponent
                            Button{controller.openFile(url)}label:{
                                HStack(spacing:6){
                                    Image(systemName:"doc.text").font(.system(size:10.5)).foregroundStyle(sage)
                                    Text(rel).font(.system(size:11.5,design:.monospaced)).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                }.padding(.horizontal,8).padding(.vertical,5)
                                .background(wbPaper,in:RoundedRectangle(cornerRadius:7))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.padding(12)
        }
        .task(id:desk.effectiveWorkspacePath){
            guard desk.effectiveWorkspacePath != nil else{quickFiles=[];return}
            desk.loadWorkspaceFilesAsync{urls,_ in
                quickFiles=Array(urls.prefix(30))
            }
        }
    }

    private var browserBody:some View {
        VStack(spacing:0){
            HStack(spacing:4){
                Button{controller.goBack()}label:{
                    Image(systemName:"chevron.left").frame(width:26,height:24).contentShape(Rectangle())
                }.disabled(!controller.canGoBack)
                Button{controller.goForward()}label:{
                    Image(systemName:"chevron.right").frame(width:26,height:24).contentShape(Rectangle())
                }.disabled(!controller.canGoForward)
                Button{controller.reloadOrStop()}label:{
                    Image(systemName:controller.isLoading ? "xmark":"arrow.clockwise").frame(width:26,height:24).contentShape(Rectangle())
                }.disabled(!controller.hasBrowserSession)

                TextField("输入网址、localhost:3000 或关键词…",text:$controller.browserURLText)
                    .textFieldStyle(.plain)
                    .font(.system(size:11.5,design:.monospaced))
                    .focused($addressFocused)
                    .frame(minWidth:50,maxWidth:.infinity)
                    .layoutPriority(-1)
                    .padding(.horizontal,8).padding(.vertical,4.5)
                    .background(wbPaper,in:RoundedRectangle(cornerRadius:7))
                    .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(addressFocused ? rust.opacity(0.6):wbLine))
                    .onChange(of:addressFocused){_,focused in
                        controller.isEditingAddress=focused
                        if !focused,let url=controller.currentURL {
                            controller.browserURLText=url.absoluteString
                        }
                    }
                    .onSubmit{
                        let target=controller.browserURLText
                        addressFocused=false
                        controller.openAddress(target)
                    }

                // 自适应宽屏开关 + 紧凑缩放控件
                Button{controller.toggleAutoFit()}label:{
                    Text("适配")
                        .font(.system(size:10,weight:.semibold))
                        .foregroundStyle(controller.autoFitWidth ? rust:quiet)
                        .padding(.horizontal,6).frame(height:22)
                        .background(controller.autoFitWidth ? oatColor(0xfbe5d3):oatColor(0xf6ede2),in:RoundedRectangle(cornerRadius:6))
                        .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(controller.autoFitWidth ? rust.opacity(0.35):Color.clear))
                        .contentShape(Rectangle())
                }.fixedSize().help(controller.autoFitWidth ? "已开启自动适配宽度（点击恢复 100% 原始比例）":"开启自动适配宽度，让桌面网页完整显示在分栏内")

                HStack(spacing:0){
                    Button{controller.zoomOut()}label:{
                        Text("−").font(.system(size:12,weight:.semibold)).frame(width:18,height:22).contentShape(Rectangle())
                    }.fixedSize().help("缩小页面")
                    Button{controller.resetZoom()}label:{
                        Text("\(Int((controller.pageZoom*100).rounded()))%")
                            .font(.system(size:9.5,weight:.medium).monospacedDigit())
                            .frame(minWidth:30,minHeight:22).contentShape(Rectangle())
                    }.fixedSize().help("重置缩放为 100%")
                    Button{controller.zoomIn()}label:{
                        Text("+").font(.system(size:12,weight:.semibold)).frame(width:18,height:22).contentShape(Rectangle())
                    }.fixedSize().help("放大页面")
                }
                .foregroundStyle(quiet)
                .background(oatColor(0xf6ede2),in:RoundedRectangle(cornerRadius:6))
                .fixedSize()

                Button{
                    controller.extractPageContext{ctx in
                        guard !ctx.isEmpty else{return}
                        if desk.draft.text.isEmpty {desk.draft.text=ctx}
                        else {desk.draft.text += "\n\n"+ctx}
                        desk.banner="已将当前网页内容带入输入框"
                    }
                }label:{
                    Image(systemName:"text.badge.plus").frame(width:26,height:24).contentShape(Rectangle())
                }.disabled(!desk.editable || !controller.hasBrowserSession)
                .help("抓取网页标题、链接与正文（或选中文本）带入对话")

                if let url=controller.currentURL {
                    Button{NSWorkspace.shared.open(url)}label:{
                        Image(systemName:"arrow.up.forward.app").frame(width:26,height:24).contentShape(Rectangle())
                    }.help("在系统默认浏览器打开")
                }
            }
            .font(.system(size:11.5)).foregroundStyle(ink)
            .padding(.horizontal,8).padding(.vertical,6)
            .background(wbPaper)

            if controller.isLoading {
                GeometryReader{g in
                    Rectangle().fill(rust).frame(width:g.size.width*max(0.08,min(1,controller.progress)),height:2)
                }.frame(height:2)
            } else {
                Divider().overlay(wbLine.opacity(0.65))
            }

            if let err=controller.browserError {
                HStack(spacing:6){
                    Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(rust)
                    Text(err).font(.system(size:11)).foregroundStyle(ink).lineLimit(2)
                    Spacer()
                    Button{controller.reloadOrStop()}label:{
                        Text("重试").font(.system(size:10.5,weight:.medium)).foregroundStyle(rust)
                    }.buttonStyle(.plain)
                }.padding(.horizontal,10).padding(.vertical,6).background(oatColor(0xfff1e2))
            }

            if controller.hasBrowserSession {
                EmbeddedBrowserView(controller:controller)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                browserEmptyState
            }
        }
    }

    private var browserEmptyState:some View {
        let urls=WorkbenchController.extractURLs(from:desk.job.steps)
        let columns=[GridItem(.adaptive(minimum:112),spacing:6)]
        return ScrollView{
            VStack(alignment:.leading,spacing:12){
                VStack(alignment:.leading,spacing:5){
                    Label("内置浏览器（按需启动，关闭即释放内存）",systemImage:"globe")
                        .font(.system(size:12.5,weight:.semibold)).foregroundStyle(ink)
                    Text("点击 AI 回复中的网页链接、HTML 代码块「浏览器预览」，或直接输入 localhost 端口/关键词。切到「文件预览」期间网页保持加载不丢失。")
                        .font(.system(size:11.5)).foregroundStyle(quiet).lineSpacing(3)
                }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                .background(wbPaper,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(wbLine.opacity(0.65)))

                if let last=controller.lastVisitedURL {
                    Button{controller.openURL(last)}label:{
                        HStack(spacing:6){
                            Image(systemName:"arrow.counterclockwise").font(.system(size:11)).foregroundStyle(rust)
                            Text("继续上次访问：\(last.absoluteString)").font(.system(size:11,design:.monospaced)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                        }.padding(.horizontal,10).padding(.vertical,6)
                        .background(oatColor(0xfbe5d3),in:RoundedRectangle(cornerRadius:8))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }

                VStack(alignment:.leading,spacing:6){
                    Text("本机开发服务快捷入口").font(.system(size:11.5,weight:.semibold)).foregroundStyle(quiet)
                    LazyVGrid(columns:columns,alignment:.leading,spacing:6){
                        ForEach(["localhost:3000","localhost:5173","localhost:8000","localhost:8080"],id:\.self){addr in
                            Button{controller.openAddress(addr)}label:{
                                Text(addr)
                                    .font(.system(size:11,design:.monospaced)).foregroundStyle(rust)
                                    .frame(maxWidth:.infinity).padding(.vertical,5)
                                    .background(wbPaper,in:RoundedRectangle(cornerRadius:7))
                                    .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(wbLine))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }

                if !urls.isEmpty {
                    VStack(alignment:.leading,spacing:5){
                        Text("本对话中的链接").font(.system(size:11.5,weight:.semibold)).foregroundStyle(quiet)
                        ForEach(urls,id:\.self){url in
                            Button{controller.openURL(url)}label:{
                                HStack(spacing:6){
                                    Image(systemName:"link").font(.system(size:10.5)).foregroundStyle(rust)
                                    Text(url.absoluteString).font(.system(size:11,design:.monospaced)).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                }.padding(.horizontal,8).padding(.vertical,5)
                                .background(wbPaper,in:RoundedRectangle(cornerRadius:7))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.padding(12)
        }
    }
}
