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
