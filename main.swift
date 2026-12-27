import Cocoa
import SwiftUI
typealias Info=[String:Any]
let defaults=UserDefaults.standard
let resources=Bundle.main.resourceURL!
let app=NSApplication.shared
let nixiaRelayWindowDidHide=Notification.Name("nixia.relayWindowDidHide")
let nixiaPasteImage=Notification.Name("nixia.pasteImage")
func activeHost()->NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier:"com.openai.codex").first }
class KeyPanel:NSPanel {
    override var canBecomeKey:Bool{true}
    override func performKeyEquivalent(with e:NSEvent)->Bool{
        if e.keyCode==53 {pet.hideBoard();return true}
        if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,let s=e.charactersIgnoringModifiers,let action=["v":"paste:","a":"selectAll:","c":"copy:","x":"cut:","z":"undo:"][s] {
            return NSApp.sendAction(NSSelectorFromString(action),to:nil,from:self)
        }
        return super.performKeyEquivalent(with:e)
    }
}
class HarnessWindow:NSWindow {
    override var canBecomeKey:Bool{true}
    override var canBecomeMain:Bool{true}
    override func performKeyEquivalent(with e:NSEvent)->Bool{
        if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,let s=e.charactersIgnoringModifiers {
            if s=="w" {
                if attachedSheet != nil {return super.performKeyEquivalent(with:e)}
                pet.closeRelayWindow();return true
            }
            if s=="v" {
                let pb=NSPasteboard.general
                let text=pb.string(forType:.string)?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
                let imageExts:Set<String>=["png","jpg","jpeg","webp","heic","gif","tiff","tif","bmp"]
                let hasFileImage=(pb.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL])?.contains(where:{imageExts.contains($0.pathExtension.lowercased())}) == true
                let hasRawImage=pb.data(forType:.png) != nil || pb.data(forType:.tiff) != nil
                if text.isEmpty && (hasRawImage || hasFileImage) {
                    NotificationCenter.default.post(name:nixiaPasteImage,object:nil)
                    return true
                }
            }
            if let action=["v":"paste:","a":"selectAll:","c":"copy:","x":"cut:","z":"undo:"][s] {
                return NSApp.sendAction(NSSelectorFromString(action),to:nil,from:self)
            }
        }
        return super.performKeyEquivalent(with:e)
    }
}
func makeHarnessWindow(_ width:Double,_ height:Double)->NSWindow {
    let w=HarnessWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
    w.titleVisibility = .hidden
    w.titlebarAppearsTransparent=true
    w.isMovableByWindowBackground=true
    w.minSize=NSSize(width:840,height:560)
    w.level = defaults.bool(forKey:"harnessPinned") ? .floating : .normal
    w.isReleasedWhenClosed=false
    w.hidesOnDeactivate=false
    w.backgroundColor=NSColor(red:1.0,green:0.98,blue:0.95,alpha:1.0)
    w.collectionBehavior=[.managed,.fullScreenPrimary]
    return w
}
func makePetPanel(_ width:Double,_ height:Double,_ key:Bool=false)->NSPanel {
    let type:NSPanel.Type=key ? KeyPanel.self:NSPanel.self
    let p=type.init(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    p.level = .floating;p.isOpaque=false;p.backgroundColor = .clear;p.hidesOnDeactivate=false
    p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
    p.isReleasedWhenClosed=false
    return p
}
struct Note:View{
    @ObservedObject var m:Model
    var body:some View{
        HStack{Image(systemName:"sparkles").foregroundStyle(rust);Text(m.toast).lineLimit(1).minimumScaleFactor(0.8)}
          .foregroundStyle(ink).font(.system(size:13,weight:.medium)).frame(width:238,height:40).background(cream,in:Capsule()).onTapGesture{pet.showBoard()}
    }
}
class Pet:NSObject,NSApplicationDelegate,NSWindowDelegate {
    override init(){
        super.init()
        signal(SIGPIPE,SIG_IGN)
    }
    let window=makePetPanel(120,140)
    private var _board:NSPanel?
    private var _bubble:NSPanel?
    private var _pocket:NSPanel?
    private var _relayWindow:NSWindow?
    var board:NSPanel {
        if let p=_board {return p}
        let p=makePetPanel(350,476,true);p.title="妮夏工作台";_board=p;return p
    }
    var bubble:NSPanel {
        if let p=_bubble {return p}
        let p=makePetPanel(238,40);_bubble=p;return p
    }
    var pocket:NSPanel {
        if let p=_pocket {return p}
        let p=makePetPanel(322,150,true);p.title="妮夏快聊";_pocket=p;return p
    }
    var relayWindow:NSWindow {
        if let w=_relayWindow {return w}
        let w=makeHarnessWindow(980,660);w.title="妮夏 · Nixia Harness";w.delegate=self;_relayWindow=w;return w
    }
    private var boardVisible:Bool {_board?.isVisible == true}
    private var pocketVisible:Bool {_pocket?.isVisible == true}
    private var bubbleVisible:Bool {_bubble?.isVisible == true}
    private var relayVisible:Bool {_relayWindow?.isVisible == true}
    let sprite=Sprite(),m=Model()
    var harnessPositioned=false
    private var widthBeforeWorkbench:CGFloat?
    func adjustRelayWidthForWorkbench(open:Bool){
        guard let win=_relayWindow,!win.styleMask.contains(.fullScreen),
              let screen=win.screen ?? NSScreen.main ?? NSScreen.screens.first else{return}
        let v=screen.visibleFrame
        var frame=win.frame
        if open {
            guard frame.width<1240 else{return}
            if widthBeforeWorkbench == nil {widthBeforeWorkbench=frame.width}
            let targetW=min(v.width-40,max(frame.width+440,1280))
            let midX=frame.midX
            frame.size.width=targetW
            frame.origin.x=min(max(v.minX+12,midX-targetW/2),v.maxX-targetW-12)
            win.setFrame(frame,display:true,animate:true)
        } else if let prev=widthBeforeWorkbench {
            widthBeforeWorkbench=nil
            let targetW=min(v.width-40,max(840,prev))
            let midX=frame.midX
            frame.size.width=targetW
            frame.origin.x=min(max(v.minX+12,midX-targetW/2),v.maxX-targetW-12)
            win.setFrame(frame,display:true,animate:true)
        }
    }
    var harnessPinned:Bool {
        get {defaults.bool(forKey:"harnessPinned")}
        set {
            defaults.set(newValue,forKey:"harnessPinned")
            _relayWindow?.level = newValue ? .floating : .normal
        }
    }
    var coordinator:Coordinator?
    var pauseStart=Date(),lastAwake=Date(),lastTouch=Date()
    var pendingClick:DispatchWorkItem?
    private var poseFrames:[NSImage?]?
    private var nightFrames:[NSImage?]?
    private var faceCache:[Int:NSImage]=[:]
    private var memoryPressureSource:DispatchSourceMemoryPressure?
    var lowUntil=Date.distantPast
    private func loadFace(_ idx:Int)->NSImage? {
        if let cached=faceCache[idx] {return cached}
        let url=resources.appendingPathComponent(String(format:"assets/expressions/expression-%02d.png",idx))
        guard let img=Pose.decodeTight(url,maxPixels:280) else{return nil}
        faceCache[idx]=img
        return img
    }
    private func loadPoses()->[NSImage?] {
        if let cached=poseFrames {return cached}
        let loaded=Pose.load(resources.appendingPathComponent("poses.png"))
        poseFrames=loaded
        return loaded
    }
    private func loadNight()->[NSImage?] {
        if let cached=nightFrames {return cached}
        let loaded=Pose.load(resources.appendingPathComponent("night.png"))
        nightFrames=loaded
        return loaded
    }
    func releaseNightIfAwake(_ activeIdx:Int){
        if activeIdx<Pose.reading && nightFrames != nil {nightFrames=nil}
    }
    func picture(_ idx:Int)->NSImage? {
        if idx>=Pose.reading {
            let frames=loadNight()
            if frames.indices.contains(idx-Pose.reading){return frames[idx-Pose.reading] ?? loadFace(1)}
        }
        if idx>=16 {
            let frames=loadPoses()
            if frames.indices.contains(idx-16){return frames[idx-16] ?? loadFace(1)}
        }
        return (0..<16).contains(idx) ? (loadFace(idx) ?? loadFace(1)) : loadFace(1)
    }
    var headerImage:NSImage? {
        if m.pending || m.relayBusy{return picture(Pose.thinking)}
        if m.low{return picture(Pose.low)}
        if m.working || m.str("agy")=="工作中" {return picture(Pose.typing)}
        return loadFace(1)
    }
    private func installMemoryPressureMonitor(){
        let src=DispatchSource.makeMemoryPressureSource(eventMask:[.warning,.critical],queue:.main)
        src.setEventHandler{[weak self] in
            guard let self else{return}
            let ev=src.data
            self.nightFrames=nil
            self.poseFrames=nil
            let keepFace=self.sprite.face
            self.faceCache=self.faceCache.filter{$0.key==keepFace || $0.key==1}
            self.coordinator?.trimTransientMemory()
            if self._relayWindow?.isVisible != true || ev.contains(.critical) {
                NotificationCenter.default.post(name:nixiaRelayWindowDidHide,object:nil)
            }
        }
        src.resume()
        memoryPressureSource=src
    }
    var residency=Residency(follows:defaults.bool(forKey:"followHost"))
    var until=Date.distantPast,noteUntil=Date.distantPast
    var overrideFace=1,sound:NSSound?,monitor:Process?,input:Pipe?,query:Process?,buffer=Data()
    var size:CGFloat {CGFloat(defaults.integer(forKey:"size"))}
    var exiting=false
    private var monitorLaunchFailed=false
    var quotaTick=Date.distantPast
    func applicationDidFinishLaunching(_ notification:Notification){
        // 仅对正式发行包启用单实例保护，避免双开叠加内存占用（不影响菜单测试包）。
        if Bundle.main.bundleIdentifier=="org.nixia.harness.public" {
            let me=ProcessInfo.processInfo.processIdentifier
            if let existing=NSRunningApplication.runningApplications(withBundleIdentifier:"org.nixia.harness.public").first(where:{$0.processIdentifier != me}) {
                existing.activate()
                app.terminate(nil)
                return
            }
        }
        defaults.register(defaults:["size":120,"opacity":1.0,"sound":false])
        // 旧版启动插件即使在显式启动时也会传入 --follow-codex，此处以用户本机保存的偏好为准。
        residency.follows=defaults.bool(forKey:"followHost")
        window.title="妮夏";window.contentView=sprite;window.hasShadow=false;sprite.build()
        window.alphaValue=CGFloat(defaults.double(forKey:"opacity"))
        let defaultPoint:NSPoint
        if let v=(NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            defaultPoint=NSPoint(x:v.maxX-size-18,y:v.minY+28)
        } else {
            defaultPoint=NSPoint(x:200,y:200)
        }
        place(defaults.string(forKey:"position").map{NSPointFromString($0)} ?? defaultPoint)
        window.orderFrontRegardless();update()
        // 监听 Dock 启动器（~/Applications/Nixia.app）的唤起通知，运行中点击图标直接拉起主窗。
        DistributedNotificationCenter.default().addObserver(self,selector:#selector(openHarnessFromLauncher(_:)),name:Notification.Name("org.nixia.harness.public.showHarness"),object:nil,suspensionBehavior:.deliverImmediately)
        installMemoryPressureMonitor()
        // 延迟 0.4 秒拉起 monitor.mjs，先完成桌宠首帧渲染，错开冷启动内存尖峰。
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4){[weak self] in
            guard let self,!self.exiting else{return}
            self.startMonitor()
        }
        if CommandLine.arguments.contains("--show-board"){showBoard()}
        if !CommandLine.arguments.contains("--pet-only"){showRelay()}
        if CommandLine.arguments.contains("--quick"){showPocket()}
        if CommandLine.arguments.contains("--preview-night"){previewNight()}
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(motionChanged),name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        Timer.scheduledTimer(withTimeInterval:1,repeats:true){_ in self.update()}
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(hostChanged),name:NSWorkspace.didTerminateApplicationNotification,object:nil)
    }
    @objc private func openHarnessFromLauncher(_ note:Notification){
        guard !exiting else{return}
        if let token=note.object as? String,UUID(uuidString:token) != nil {
            DistributedNotificationCenter.default().postNotificationName(Notification.Name("org.nixia.harness.public.accepted"),object:token,userInfo:nil,deliverImmediately:true)
        }
        if let w=_relayWindow,w.isVisible {
            if w.isMiniaturized {w.deminiaturize(nil)}
            NSApp.unhide(nil)
            NSApp.activate(ignoringOtherApps:true)
            w.makeKeyAndOrderFront(nil)
            w.attachedSheet?.makeKeyAndOrderFront(nil)
        }else{
            NSApp.unhide(nil)
            showRelay()
        }
    }
    @objc func motionChanged(_ n:Notification){sprite.breathe()}
    @objc func hostChanged(_ n:Notification){if residency.follows {_=syncHost()}}
    func applicationWillTerminate(_ notification:Notification){
        DistributedNotificationCenter.default().removeObserver(self)
        coordinator?.autoSaveDraftIfNeeded()
        exiting=true;coordinator?.stopQueue();coordinator?.stopAll();if query?.isRunning==true{query?.terminate()};if monitor?.isRunning==true{monitor?.terminate()}
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{showRelay();return true}
    func process(_ script:String)->Process{
        let p=Process()
        let paths=["/opt/homebrew/bin/node","/usr/local/bin/node"]
        p.executableURL=URL(fileURLWithPath:paths.first{FileManager.default.isExecutableFile(atPath:$0)} ?? paths[0])
        var args:[String]=[]
        if script=="monitor" {args.append(contentsOf:["--max-old-space-size=24","--optimize-for-size"])}
        else {args.append(contentsOf:["--max-old-space-size=96","--optimize-for-size"])}
        args.append(resources.appendingPathComponent(script+".mjs").path)
        p.arguments=args
        p.standardError=FileHandle.nullDevice
        return p
    }
    private func scheduleMonitorRetry(_ previous:Process){
        DispatchQueue.main.asyncAfter(deadline:.now()+15){[weak self,weak previous] in
            guard let self,let previous,self.monitor===previous else{return}
            self.startMonitor()
        }
    }
    func startMonitor(){
        guard !exiting,monitor?.isRunning != true else{return}
        let p=process("monitor"),out=Pipe()
        input=Pipe();p.standardInput=input!;p.standardOutput=out;monitor=p
        buffer.removeAll()
        out.fileHandleForReading.readabilityHandler={[weak self,weak p] file in
            let bytes=file.availableData
            if bytes.isEmpty{file.readabilityHandler=nil;return}
            DispatchQueue.main.async{[weak self] in
                guard let self,let p,self.monitor===p else{return}
                self.buffer.append(bytes)
                while let end=self.buffer.firstIndex(of:10){
                    let line=self.buffer.prefix(upTo:end);self.buffer.removeSubrange(...end)
                    if let data=(try? JSONSerialization.jsonObject(with:line)) as? Info,data["at"] != nil{self.receive(data)}
                }
            }
        }
        p.terminationHandler={[weak self] ended in
            DispatchQueue.main.async{[weak self] in self?.scheduleMonitorRetry(ended)}
        }
        do{try p.run();syncLimits()}catch{
            p.terminationHandler=nil
            out.fileHandleForReading.readabilityHandler=nil
            try? out.fileHandleForReading.close()
            try? out.fileHandleForWriting.close()
            try? input?.fileHandleForWriting.close()
            try? input?.fileHandleForReading.close()
            input=nil
            if !monitorLaunchFailed {m.record("未能启动本地统计服务")}
            monitorLaunchFailed=true
            scheduleMonitorRetry(p)
            return
        }
        monitorLaunchFailed=false
    }
    func receive(_ data:Info){
        let first=m.info.isEmpty,old=m.n("done"),low=m.low,was=m.working
        let previousDS=m.guardReason(.deepseek)
        let previousAGY=m.guardReason(.acp)
        let agy=m.str("agy")
        m.info=data
        coordinator?.syncCatalog(data)
        coordinator?.advance()
        if !first && agy != m.str("agy") {
            switch m.str("agy") {
            case "工作中":m.record("AGY 开始工作")
            case "等待操作":note("AGY 正在等你确认")
            case "空闲":if agy=="工作中" {celebrate("AGY 已回到空闲状态")}
            default:break
            }
        }
        if first{m.record("已连接本机会话记录")}
        if !first && was != m.working && m.working {m.record("Codex 开始工作")}
        if !first && m.n("done")>old && Date().timeIntervalSince1970-m.n("done")/1000<25 && !m.working {
            if data["aborted"] as? Bool==true {m.record("本轮已停止")}
            else {
                celebrate("本轮完成 · "+m.str("delta")+" Token")
            }
        }
        if m.low && !low {lowUntil=Date().addingTimeInterval(12);note(m.n("weekly")==0 ? "Codex 本周额度已用尽":"5 小时额度剩余 "+pct(m.n("left")))}
        if !first && previousDS==nil,let reason=m.guardReason(.deepseek),!m.stale {
            note(reason=="今日 Token 保护中" ? "已达 DeepSeek 今日保护线":reason)
        }
        if !first && previousAGY != m.guardReason(.acp) && m.guardReason(.acp)=="AGY 接力额度保护中"{
            note("AGY 接力已达到保护线")
        }
        sprite.paintBars()
        sprite.toolTip="5h "+pct(m.n("left"))+"   ·   每周 "+pct(m.n("weekly"))+"   ·   单击快聊，右键或长按菜单"
        update()
    }
    func openAGY(_ question:String){
        let url=Handoff.application
        guard Bundle(url:url)?.bundleIdentifier=="com.google.antigravity" else{
            m.reply="找不到本机的 Antigravity.app。";return
        }
        let config=NSWorkspace.OpenConfiguration()
        config.activates=true
        m.pending=true
        let done:(NSRunningApplication?,Error?)->Void={running,error in
            DispatchQueue.main.async {
                self.m.pending=false
                guard running != nil,error==nil else{
                    self.m.reply="无法打开 AGY，提问仍保留在这里。";return
                }
                self.m.reply=question.isEmpty ? "已打开 AGY。":"已打开 AGY。若问题没有带入，可点下方「复制问题」后粘贴。"
                self.m.record("已打开 Antigravity")
                self.hideBoard()
            }
        }
        if question.isEmpty {
            NSWorkspace.shared.openApplication(at:url,configuration:config,completionHandler:done)
        } else if let link=Handoff.link(question) {
            NSWorkspace.shared.open([link],withApplicationAt:url,configuration:config,completionHandler:done)
        } else {m.pending=false;m.reply="无法生成 AGY 链接，请复制问题。"}
    }
    func ask(bypassQuota:Bool=false){
        guard bypassQuota ? m.canSendIgnoringQuota : m.canSend else{return}
        let recommend=m.channel == .smart
        lastTouch=Date()
        let text=m.question,channel=m.channel
        if recommend {m.resetRoute()}
        if !recommend {m.sent(text)}
        if !recommend && channel == .agy {openAGY(text);return}
        let p=process("ask"),out=Pipe(),stream=Pipe()
        p.arguments?.append(contentsOf:recommend ? ["deepseek","off","recommend"]:[channel.rawValue,m.effort,"chat"])
        p.arguments?.append(bypassQuota ? "0":String(m.limits.dsTokens))
        if recommend{p.arguments?.append(m.routeChoices.map{$0.rawValue}.joined(separator:","))}
        let payload=recommend ? Data(text.utf8):m.payload(text)
        p.standardInput=stream;p.standardOutput=out
        do{try p.run()}catch{
            if recommend{m.routeError="无法启动推荐服务"}else{m.reply="无法启动本地问答。"}
            return
        }
        query=p;m.recommending=recommend;m.pending=true
        if !recommend {m.reply=""}
        until=Date.distantPast;update()
        m.record(recommend ? "已请求 DeepSeek 推荐":"已发送给 "+channel.title)
        DispatchQueue.global(qos:.utility).async{
            try? stream.fileHandleForWriting.write(contentsOf:payload);try? stream.fileHandleForWriting.close()
            let result=ProcessOutput.drain(p,streams:[(out.fileHandleForReading,Int.max)])[0].data
            p.waitUntilExit()
            DispatchQueue.main.async{
                guard self.query===p else{return}
                self.query=nil;self.m.pending=false
                if channel == .deepseek || recommend {self.requestQuota("sync")}
                if recommend {
                    self.m.recommending=false
                    guard self.m.channel==channel,self.m.question==text else{return}
                    let value=String(decoding:result,as:UTF8.self)
                    if p.terminationStatus==0,let pick=Channel(rawValue:value),pick != .smart {
                        if self.m.routeChoices.contains(pick){self.m.suggestion=pick}
                        else{self.m.routeError="额度已变化，请重新推荐"}
                    }else{
                        self.m.routeError=p.terminationStatus==3 ? value:"未收到推荐结果"
                    }
                    return
                }
                if p.terminationStatus==0,let answer=String(data:result,encoding:.utf8),!answer.isEmpty{
                    self.m.answered(text,answer);self.celebrate(channel.title+" 已回复，点开查看")
                }else {
                    let message=p.terminationStatus==3 ? String(data:result,encoding:.utf8):nil
                    self.m.reply=message ?? (channel == .codex ? "请检查网络或 Codex 登录状态。":"未收到 DeepSeek 回复。")
                    self.note(channel.title+" 问答未完成")
                }
            }
        }
    }
    func stopAsk(){
        if let p=query,p.isRunning{p.terminate()}
        query=nil;m.pending=false
        if m.recommending {m.recommending=false;m.record("已停止等待推荐，可能已计费");return}
        m.reply=m.channel == .deepseek ? "已停止等待，已发出的请求可能计费。":"已停止。";m.record("已停止单次问答")
    }
    func place(_ p:NSPoint){
        guard let screen=NSScreen.screens.first(where:{$0.frame.contains(NSPoint(x:p.x+size/2,y:p.y+size/2))}) ?? NSScreen.main ?? NSScreen.screens.first else{return}
        let v=screen.visibleFrame
        let pt=NSPoint(x:min(max(v.minX,p.x),v.maxX-size),y:min(max(v.minY,p.y),v.maxY-size-20))
        window.setFrame(NSRect(origin:pt,size:NSSize(width:size,height:size+20)),display:true)
        defaults.set(NSStringFromPoint(pt),forKey:"position")
    }
    func position(_ win:NSPanel){
        guard let screen=window.screen ?? NSScreen.main ?? NSScreen.screens.first else{return}
        let f=window.frame,v=screen.visibleFrame,sz=win.frame.size
        let x=f.minX-sz.width-8>=v.minX ? f.minX-sz.width-8:f.maxX+8
        win.setFrameOrigin(NSPoint(x:max(v.minX,min(x,v.maxX-sz.width)),y:min(max(v.minY,f.midY-sz.height/2),v.maxY-sz.height)))
    }
    func fitPocket(){
        guard let p=_pocket else{return}
        p.setContentSize(NSSize(width:322,height:m.pocketHeight))
        position(p)
    }
    // AppKit supplies a blank NSView on first open. Only a matching SwiftUI host is ready.
    func showPocket(){
        if m.channel == .smart {requestQuota()}
        lastTouch=Date()
        _board?.orderOut(nil);_board?.contentView=nil
        _bubble?.orderOut(nil);_bubble?.contentView=nil
        let p=pocket
        if !(p.contentView is NSHostingView<Pocket>) {p.contentView=NSHostingView(rootView:Pocket(m:m))}
        fitPocket();p.makeKeyAndOrderFront(nil)
    }
    func showNotebook(){m.tab=3;showBoard()}
    func saveBook(_ value:Notebook){
        var clean=value
        clean.name=String(clean.name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(16))
        let changed=clean.provider != m.book.provider
        m.book=clean;clean.save()
        if changed && !m.pending {m.channel=clean.channel}
        pauseStart=Date();m.tab=0
        m.record(clean == Notebook() ? "本地记忆已清除":"本地记忆已更新")
    }
    func showBoard(){
        lastTouch=Date()
        _pocket?.orderOut(nil);_pocket?.contentView=nil
        _bubble?.orderOut(nil);_bubble?.contentView=nil
        let b=board
        if !(b.contentView is NSHostingView<Board>) {b.contentView=NSHostingView(rootView:Board(m:m))}
        position(b)
        b.makeKeyAndOrderFront(nil)
        if m.tab==1{requestQuota()}
    }
    func launchDSH(){
        let url=URL(fileURLWithPath:"/Applications/DeepSeek Harness.app")
        guard Bundle(url:url)?.bundleIdentifier=="com.deepseek.dsh" else {note("未找到 DeepSeek Harness");return}
        launchDesktop(url)
    }
    func enterWorkflow(_ target:Runner,carryPocket:Bool=false){
        let seed=carryPocket ? m.draft:""
        showRelay()
        coordinator?.switchWorkflow(target,carrying:seed)
    }
    func showRelay(importText:String=""){
        let needModels = coordinator == nil || coordinator?.catalogs[.codex]?.isEmpty != false || coordinator?.catalogs[.acp]?.isEmpty != false || coordinator?.cached.isEmpty == false
        if needModels {requestQuota("models")}
        let needQuota = !m.account("codex").current || (m.limits.agy > 0 && !m.account("gemini").current) || !m.account("ds").current
        if needQuota {requestQuota()}
        lastTouch=Date()
        let win=relayWindow
        if coordinator == nil {
            coordinator=Coordinator()
        }
        if !(win.contentView is NSHostingView<RelayView>),let owner=coordinator {
            let host=NSHostingView(rootView:RelayView(desk:owner,m:m))
            host.sizingOptions=[]
            win.contentView=host
        }
        if !harnessPositioned {
            if !win.setFrameUsingName("nixia.harness.frame"),let v=(window.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
                let w=min(980.0,v.width-60),h=min(660.0,v.height-60)
                win.setFrame(NSRect(x:v.midX-w/2,y:v.midY-h/2,width:w,height:h),display:true)
            }
            win.setFrameAutosaveName("nixia.harness.frame")
            harnessPositioned=true
        }
        coordinator?.syncCatalog(m.info)
        if let desk=coordinator,!importText.isEmpty{
            if desk.canImport {
                let origin=m.channel == .smart ? m.suggestion:m.channel
                let target:Runner=origin == .codex ? .codex:origin == .agy ? .agy:.deepseek
                desk.newDraft(text:importText,via:target)
                desk.banner="已带入文字，请检查后再保存或发送。"
            }else{desk.banner="任务正在处理或有未保存的编辑，未覆盖草稿。"}
        }
        hideBoard()
        if win.isMiniaturized {win.deminiaturize(nil)}
        NSApp.activate(ignoringOtherApps:true)
        win.makeKeyAndOrderFront(nil)
    }
    func closeRelayWindow(){
        if _relayWindow?.attachedSheet != nil {return}
        _relayWindow?.orderOut(nil)
        releaseHiddenRelayResources()
    }
    func windowWillClose(_ notification:Notification){
        if let win=notification.object as? NSWindow,win === _relayWindow {
            releaseHiddenRelayResources()
        }
    }
    // 窗口关闭时无条件广播销毁内置浏览器释放 WebKit 进程；无活跃任务时同步清空视图树。
    private func releaseHiddenRelayResources(){
        coordinator?.autoSaveDraftIfNeeded()
        NotificationCenter.default.post(name:nixiaRelayWindowDidHide,object:nil)
        coordinator?.trimTransientMemory()
        if _relayWindow?.attachedSheet != nil {return}
        if let desk=coordinator,!desk.anyBusy,desk.count==0 {
            _relayWindow?.contentView=nil
        }
    }
    func hideBoard(){
        _pocket?.orderOut(nil);_pocket?.contentView=nil
        _board?.orderOut(nil);_board?.contentView=nil
        _bubble?.orderOut(nil);_bubble?.contentView=nil
    }
    func celebrate(_ text:String){
        overrideFace=Pose.cheer;until=Date().addingTimeInterval(4);lastTouch=Date();sprite.setFace(overrideFace);sprite.pop(stars:true);note(text)
    }
    func note(_ text:String){
        m.record(text)
        if _relayWindow?.isKeyWindow == true || boardVisible || pocketVisible || !window.isVisible || defaults.bool(forKey:"quiet"){return}
        m.toast=text
        let b=bubble
        if !(b.contentView is NSHostingView<Note>) {b.contentView=NSHostingView(rootView:Note(m:m))}
        position(b);noteUntil=Date().addingTimeInterval(7);b.orderFrontRegardless()
    }
    func update(){
        guard syncHost() else{return}
        if bubbleVisible && Date()>noteUntil {_bubble?.orderOut(nil);_bubble?.contentView=nil}
        guard !sprite.dragged else{return}
        let now=Date()
        let idle=m.book.breaks && [CGEventType.mouseMoved,.leftMouseDown,.keyDown,.scrollWheel].allSatisfy{
            CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:$0)>300
        }
        if now.timeIntervalSince(lastAwake)>60 || idle {
            pauseStart=now
        }
        lastAwake=now
        if m.book.breaks && now.timeIntervalSince(pauseStart)>=Double(m.book.minutes*60){
            pauseStart=now
            note((m.book.name.isEmpty ? "":String(m.book.name.prefix(5))+"，")+"起来活动一下吧")
        }
        if now.timeIntervalSince(quotaTick)>120 {
            quotaTick=now
            if (boardVisible && m.tab==1) || (pocketVisible && m.channel == .smart) || relayVisible {requestQuota()}
            if relayVisible && coordinator?.cached.isEmpty == false {requestQuota("models")}
            if coordinator?.automatic==true {requestQuota()}
        }
        let inactive=now.timeIntervalSince(lastTouch)
        let idx:Int
        if now<until{idx=overrideFace}
        else if m.pending || m.relayBusy{idx=Pose.thinking}
        else if sprite.over{idx=Pose.wave}
        else if m.low && now<lowUntil{idx=Pose.low}
        else if m.working || m.str("agy")=="工作中"{idx=Pose.typing;lastTouch=now}
        else if m.str("agy")=="等待操作" {idx=Pose.thinking}
        else if inactive>=106{idx=Pose.asleep}
        else if inactive>=90{idx=Pose.reading}
        else if m.low{idx=Pose.low}
        else{idx=1}
        sprite.setFace(idx)
        releaseNightIfAwake(idx)
    }
    func previewNight(){
        sprite.setFace(Pose.wave)
        overrideFace=Pose.reading;until=Date().addingTimeInterval(Pose.nightDuration+2)
        lastTouch=Date().addingTimeInterval(-90)
        update()
    }
    func poke(_ count:Int){
        lastTouch=Date()
        pendingClick?.cancel()
        overrideFace=count>=3 ? Pose.cheer:Pose.wave
        until=Date().addingTimeInterval(1.3);sprite.pop(stars:count>=3);update()
        if defaults.bool(forKey:"sound"){
            sound=NSSound(contentsOf:resources.appendingPathComponent(count>=3 ? "assets/sounds/combo_chime.wav":"assets/sounds/dragon_poke.wav"),byReference:true);sound?.play()
        }
        if count>=3{hideBoard();note("今天也辛苦啦！")}
        else if count==2{m.tab=0;showBoard()}
        else{
            let work=DispatchWorkItem{[weak self] in
                guard let self else{return}
                if self.pocketVisible {self.hideBoard()}else{self.showPocket()}
            }
            pendingClick=work
            DispatchQueue.main.asyncAfter(deadline:.now()+min(0.27,NSEvent.doubleClickInterval),execute:work)
        }
    }
    func menu(_ event:NSEvent?=nil,fromPocket:Bool=false){
        pendingClick?.cancel()
        pendingClick=nil
        let m=NSMenu()
        func add(_ label:String,_ tag:Int,_ selected:Bool=false){
            let item=NSMenuItem(title:label,action:#selector(choose(_:)),keyEquivalent:"")
            item.tag=tag;item.target=self;item.state=selected ? .on:.off;m.addItem(item)
        }
        add("快聊",10);add("Brain 协作",31);add("统一额度",29);add("任务中心…",28);add("妮夏工作台",1);add("完整问答",9);add("本地记忆…",11)
        if !self.m.book.folder.isEmpty{add("打开常用项目",12)}
        m.addItem(.separator())
        add("打开 Codex",23);add("打开 AGY",24);add("打开 DSH",30)
        add("智能调度",26)
        add("夜读小憩 · 预览",27)
        residencyMenu(m)
        m.addItem(.separator())
        for n in [88,120,164]{add("尺寸   \(n) pt",n,size==CGFloat(n))}
        add("半透明",2,window.alphaValue<0.9)
        add("显示额度条",5,!defaults.bool(forKey:"hideBars"))
        add("减少动态效果",6,self.m.reduced)
        add("静默模式",7,defaults.bool(forKey:"quiet"))
        add("互动音效",3,defaults.bool(forKey:"sound"))
        m.addItem(.separator());add("退出桌宠",4)
        if let event {
            NSMenu.popUpContextMenu(m,with:event,for:sprite)
        }else if fromPocket,let view=_pocket?.contentView {
            let anchor=NSPoint(x:15,y:view.isFlipped ? 42:view.bounds.height-42)
            m.popUp(positioning:nil,at:anchor,in:view)
        }else{
            m.popUp(positioning:nil,at:NSPoint(x:sprite.bounds.midX,y:sprite.bounds.midY),in:sprite)
        }
    }
    @objc func choose(_ item:NSMenuItem){
        switch item.tag {
        case 20,21:
            residency=Residency(follows:item.tag==21)
            defaults.set(residency.follows,forKey:"followHost")
            update()
        case 31:enterWorkflow(.brain,carryPocket:pocketVisible)
        case 30:launchDSH()
        case 29:openUsage()
        case 28:showRelay()
        case 27:previewNight()
        case 26:if !m.pending {m.channel = .smart};showPocket()
        case 22:toggleLogin()
        case 23:launchDesktop(URL(fileURLWithPath:"/Applications/ChatGPT.app"))
        case 24:launchDesktop(Handoff.application)
        case 25:settingsForLogin()
        case 10:showPocket()
        case 11:showNotebook()
        case 12:NSWorkspace.shared.open(URL(fileURLWithPath:m.book.folder))
        case 1:m.tab=0;showBoard()
        case 5:defaults.set(!defaults.bool(forKey:"hideBars"),forKey:"hideBars");sprite.paintBars()
        case 6:m.reduced.toggle();defaults.set(m.reduced,forKey:"reduceMotion");sprite.breathe()
        case 7:defaults.set(!defaults.bool(forKey:"quiet"),forKey:"quiet")
        case 9:m.tab=2;showBoard()
        case 2:window.alphaValue=window.alphaValue>0.9 ? 0.66:1;defaults.set(Double(window.alphaValue),forKey:"opacity")
        case 3:defaults.set(!defaults.bool(forKey:"sound"),forKey:"sound")
        case 4:app.terminate(nil)
        default:defaults.set(item.tag,forKey:"size");hideBoard();place(window.frame.origin)
        }
    }
}
let pet=Pet()
app.setActivationPolicy(.regular)
app.delegate=pet
app.run()
