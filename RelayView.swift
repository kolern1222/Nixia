import SwiftUI
import AppKit
import UniformTypeIdentifiers

let paper=NixiaTheme.surface
let line=NixiaTheme.hairline

struct Paper:ViewModifier {
    func body(content:Content)->some View{
        content.padding(12).background(paper,in:RoundedRectangle(cornerRadius:13))
            .overlay(RoundedRectangle(cornerRadius:13).strokeBorder(line,lineWidth:1))
    }
}

enum HarnessAlert:Identifiable {
    case queue,charge,brain,duplicate
    case delete(UUID,Bool)
    case quotaSingle(String)
    case quotaParallel(String)
    case quotaExec(RelayStep,Runner,String)
    case quotaResume(UUID,String?,String?,String?,String)
    case quotaRevise(UUID,String?,String)
    case quotaVerifyFix(RelayStep,Runner,String)
    case quotaRetry(UUID,String)
    var id:String {
        switch self {
        case .queue: return "queue"
        case .charge: return "charge"
        case .brain: return "brain"
        case .delete(let id,_): return "delete:\(id.uuidString)"
        case .duplicate: return "duplicate"
        case .quotaSingle(let r): return "quotaSingle:\(r)"
        case .quotaParallel(let r): return "quotaParallel:\(r)"
        case .quotaExec(let s,let runner,let r): return "quotaExec:\(s.id.uuidString):\(runner.rawValue):\(r)"
        case .quotaResume(let id,_,_,_,let r): return "quotaResume:\(id.uuidString):\(r)"
        case .quotaRevise(let id,_,let r): return "quotaRevise:\(id.uuidString):\(r)"
        case .quotaVerifyFix(let s,let runner,let r): return "quotaVerifyFix:\(s.id.uuidString):\(runner.rawValue):\(r)"
        case .quotaRetry(let id,let r): return "quotaRetry:\(id.uuidString):\(r)"
        }
    }
}

struct RelayView:View {
    @ObservedObject var desk:Coordinator
    // 不在根视图订阅 Model，将 6 秒额度心跳限制在底部状态条与按钮叶子视图内，避免整窗重绘。
    let m:Model
    @State var workflowSettings=false
    @State var choosingRoute=false
    @State private var showQueue=false
    @State private var showInbox=false
    @State private var showStudio=false
    @State private var showWorkspace=false
    @State var showContextPopover=false
    @State var showCapture=false
    @State var capture=""
    @State var search=""
    @State private var namingSpace=false
    @State private var spaceName=""
    @State private var spaceRoute=false
    @State var editingMemory:Workspace?
    @State private var folded=Set<UUID>()
    @State var activeAlert:HarnessAlert?
    // Harness 窗口交互与弹窗状态
    @State private var showSidebar=true
    @StateObject var workbench=WorkbenchController()
    @State var detailStepId:UUID?
    @State private var pinned=pet.harnessPinned
    @State var sideTarget:RelayStep?
    @State var customSideSheet=false
    @State var forkTarget:RelayStep?
    @State var bringBackTarget:RelayStep?
    @State var gateCriteria=""
    @State var gateProposal=""
    @State var gatePacket=""
    @State var gateEditKey=""
    @State var holdEditKey=""
    @State var holdFeedback=""
    @State var expandedStages:Set<String>=[]
    @State var expandedTools:Set<String>=[]
    @State var rollbackTarget:RelayStep?
    @State private var renamingJobId:UUID?
    @State private var showRenamePopover=false
    @State private var renameText=""
    @State var showExcerptFull=false
    @State var dropHover=false

    private func openRename(for item:Job){
        renamingJobId=item.id
        renameText=item.name
        showRenamePopover=true
    }

    private static let slashCommands:[(cmd:String,label:String,template:String)]=[
        ("/compact","压缩上下文",""),
        ("/review","代码审阅","请审阅当前工程的改动与关键代码，重点指出潜在 bug、边界条件和可简化点："),
        ("/test","补充测试","请为当前改动编写并运行针对性的单元测试，汇报结果："),
        ("/fix","排查修复","请排查以下报错或异常的根因，直接修复并验证："),
        ("/explain","解释代码","请用简洁中文解释这段代码/架构的执行流程与关键设计："),
        ("/refactor","重构优化","请在保持对外行为不变的前提下，精简重构以下模块并运行测试："),
        ("/commit","提交说明","请基于当前 git diff 总结变更并生成简洁的中文 commit message：")
    ]

    var adaptiveEditorHeight:CGFloat {
        let lines=desk.draft.text.split(separator:"\n",omittingEmptySubsequences:false).count
        let estLines=max(lines,Int(ceil(Double(desk.draft.text.count)/38.0)))
        return min(180,max(72,CGFloat(estLines)*18+24))
    }

    func bringCommandOutputToDraft(_ snippet:String){
        guard desk.editable else{return}
        if desk.draft.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            desk.draft.text=snippet
        } else {
            desk.draft.text += "\n\n"+snippet
        }
        desk.banner="已将命令输出带入编辑框"
    }

    var activeSlashMatches:[(cmd:String,label:String,template:String)] {
        let t=desk.draft.text
        guard t.hasPrefix("/"),!t.contains("\n"),t.count<=18 else{return []}
        let q=t.lowercased()
        return Self.slashCommands.filter{$0.cmd.hasPrefix(q) || $0.label.localizedCaseInsensitiveContains(String(q.dropFirst()))}
    }

    var activeHashQuery:String? {
        guard desk.effectiveWorkspacePath != nil else{return nil}
        let t=desk.draft.text
        guard let idx=t.lastIndex(of:"#") else{return nil}
        let tail=t[t.index(after:idx)...]
        guard !tail.isEmpty,tail.count<=40,!tail.contains(where:{$0.isWhitespace || $0.isNewline}) else{return nil}
        if idx > t.startIndex {
            let prev=t[t.index(before:idx)]
            if !prev.isWhitespace && !prev.isNewline && prev != "(" && prev != "[" {return nil}
        }
        return String(tail)
    }

    func insertQuickFile(_ entry:WorkspaceFileEntry){
        let t=desk.draft.text
        if let idx=t.lastIndex(of:"#") {
            desk.draft.text=String(t[..<idx])+"`"+entry.relPath+"` "
        } else {
            desk.draft.text += "`"+entry.relPath+"` "
        }
        let url=URL(fileURLWithPath:entry.fullPath)
        _ = desk.attachFile(url)
    }

    private func exportToFile(){
        let md=desk.exportMarkdown()
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.plainText]
        panel.nameFieldStringValue=desk.job.name.replacingOccurrences(of:"/",with:"-")+".md"
        panel.title="导出多模型复盘记录"
        let handle:(NSApplication.ModalResponse)->Void={resp in
            guard resp == .OK,let url=panel.url else{return}
            do{
                try md.write(to:url,atomically:true,encoding:.utf8)
                desk.banner="已导出复盘 Markdown：\(url.lastPathComponent)"
            }catch{desk.banner="导出失败，请重试。"}
        }
        if pet.relayWindow.isVisible {
            panel.beginSheetModal(for:pet.relayWindow,completionHandler:handle)
        } else {
            panel.begin(completionHandler:handle)
        }
    }

    func pickLocalFiles(){
        let panel=NSOpenPanel()
        panel.canChooseFiles=true
        panel.canChooseDirectories=false
        panel.allowsMultipleSelection=true
        panel.prompt="附加到本轮"
        panel.message="选择要给本轮模型参考的文本/代码文件（≤128 KB）或图片（≤15 MB）。"
        if let ws=desk.effectiveWorkspacePath {panel.directoryURL=URL(fileURLWithPath:ws)}
        let handle:(NSApplication.ModalResponse)->Void={resp in
            guard resp == .OK else{return}
            for url in panel.urls {
                if Coordinator.isImageFile(url) {
                    _ = desk.attachImage(from:url)
                } else {
                    _ = desk.attachFile(url)
                }
            }
        }
        if pet.relayWindow.isVisible {
            panel.beginSheetModal(for:pet.relayWindow,completionHandler:handle)
        } else {
            panel.begin(completionHandler:handle)
        }
    }

    // MARK: - 顶部工具栏（精简 48pt 三组结构）
    var topBar:some View{
        HStack(spacing:8){
            Spacer().frame(width:68)
            Button{showSidebar.toggle()}label:{
                Image(systemName:"sidebar.left")
                    .font(.system(size:12.5)).foregroundStyle(showSidebar ? quiet:rust)
                    .frame(width:26,height:26).contentShape(Rectangle())
                    .background(showSidebar ? Color.clear:oatColor(0xfbe5d3),in:RoundedRectangle(cornerRadius:7))
            }.keyboardShortcut("\\",modifiers:.command)
            .help(showSidebar ? "收起左侧任务栏 (⌘\\)":"展开左侧任务栏 (⌘\\)")
            if let face=pet.headerImage{Image(nsImage:face).resizable().scaledToFit().frame(width:28,height:28)}
            if desk.job.isSideChat,let parent=desk.parentJob {
                HStack(spacing:6){
                    Button{desk.switchTo(parent)}label:{
                        HStack(spacing:3){
                            Image(systemName:"arrow.uturn.left")
                            Text(parent.name).lineLimit(1)
                        }.font(.system(size:11,weight:.medium)).foregroundStyle(rust)
                        .padding(.horizontal,7).padding(.vertical,2.5)
                        .background(oatColor(0xfbe5d3),in:Capsule())
                    }.disabled(desk.isScan).help("返回主工程时间轴")
                    Text("›").foregroundStyle(quiet)
                    Text(desk.job.name).font(.system(size:13,weight:.semibold,design:.rounded)).foregroundStyle(ink).lineLimit(1)
                        .onTapGesture(count:2){if desk.saved {openRename(for:desk.job)}}
                        .help(desk.saved ? "双击重命名私聊":"" )
                    Text("私聊").font(.system(size:10,weight:.medium)).foregroundStyle(rust)
                        .padding(.horizontal,5).padding(.vertical,1.5)
                        .background(rust.opacity(0.1),in:Capsule())
                }
                .background(alignment:.bottomLeading){renameAnchor}
            } else {
                HStack(spacing:6){
                    Text(desk.job.title.isEmpty ? "Nixia" : desk.job.name)
                        .font(.system(size:14,weight:.semibold,design:.rounded)).lineLimit(1)
                        .onTapGesture(count:2){if desk.saved {openRename(for:desk.job)}}
                        .help(desk.saved ? "双击重命名任务":"" )
                    if let wsName=desk.space?.name {
                        Text(wsName).font(.system(size:10.5,weight:.medium)).foregroundStyle(quiet).lineLimit(1)
                            .padding(.horizontal,6).padding(.vertical,1.5)
                            .background(oatColor(0xf3e8dc),in:Capsule())
                    }
                }
                .background(alignment:.bottomLeading){renameAnchor}
            }
            Spacer(minLength:4)
            // 组 1：权限与工程目录胶囊
            Button{showWorkspace=true}label:{
                HStack(spacing:4){
                    Image(systemName:desk.effectiveWorkspaceTurbo ? "bolt.fill" : desk.effectiveWorkspacePath != nil ? "folder.fill" : desk.effectiveWorkspaceRead ? "eye.fill" : "folder.badge.plus")
                    Text((desk.effectiveWorkspacePath != nil
                         ? (desk.effectiveWorkspaceName + (desk.effectiveWorkspaceTurbo ? " · Turbo" : desk.effectiveWorkspaceRead ? " · 只读" : ""))
                         : (desk.effectiveWorkspaceTurbo ? "整机 Turbo" : desk.effectiveWorkspaceRead ? "整机只读" : "仅文字"))
                         + (desk.effectiveFullNative ? " · 满血" : "")
                         + (desk.vmRelaxedMode ? " · VM" : "")).lineLimit(1)
                }.font(.system(size:11.5,weight:.medium))
                .foregroundStyle(desk.effectiveWorkspaceTurbo ? rust : desk.effectiveWorkspaceRead ? sage : quiet)
                .padding(.horizontal,9).frame(height:26)
                .background(desk.effectiveWorkspaceTurbo ? oatColor(0xfbe5d3) : desk.effectiveWorkspaceRead ? sage.opacity(0.13):paper.opacity(0.85),in:Capsule())
                .overlay(Capsule().stroke(desk.effectiveWorkspaceTurbo ? rust.opacity(0.45) : desk.effectiveWorkspaceRead ? sage.opacity(0.45):line))
            }.fixedSize().popover(isPresented:$showWorkspace){
                WorkspacePanel(desk:desk,close:{showWorkspace=false},onPreviewFile:{url in workbench.openFile(url)})
            }.help("查看权限、绑定工程目录或切换访问模式")

            // 组 2：合并三段工作台切换胶囊（文件 | 变更 | 浏览器）
            HStack(spacing:1){
                let previewOn=workbench.isOpen && workbench.tab == .preview
                let changesOn=workbench.isOpen && workbench.tab == .changes
                let browserOn=workbench.isOpen && workbench.tab == .browser
                Button{workbench.togglePreviewTab()}label:{
                    Label("文件",systemImage:"doc.text.magnifyingglass")
                        .font(.system(size:11,weight:previewOn ? .semibold:.medium))
                        .foregroundStyle(previewOn ? rust:ink.opacity(0.75))
                        .padding(.horizontal,6.5).frame(height:22)
                        .background(previewOn ? Color.white:Color.clear,in:Capsule())
                        .contentShape(Capsule())
                }.buttonStyle(.plain).help(previewOn ? "收起文件预览":"打开文件预览")
                Button{workbench.toggleChangesTab(workspace:desk.effectiveWorkspacePath)}label:{
                    HStack(spacing:3){
                        Image(systemName:"plus.forwardslash.minus").font(.system(size:10))
                        Text("变更")
                        if !workbench.gitChanges.isEmpty {
                            Text("\(workbench.gitChanges.count)")
                                .font(.system(size:9,weight:.bold).monospacedDigit())
                                .foregroundStyle(rust)
                        }
                    }
                    .font(.system(size:11,weight:changesOn ? .semibold:.medium))
                    .foregroundStyle(changesOn ? rust:ink.opacity(0.75))
                    .padding(.horizontal,6.5).frame(height:22)
                    .background(changesOn ? Color.white:Color.clear,in:Capsule())
                    .contentShape(Capsule())
                }.buttonStyle(.plain).keyboardShortcut("g",modifiers:[.command,.shift])
                .help(changesOn ? "收起 Git 变更 Diff (⇧⌘G)":"查看当前工程 Git 变更与 Diff (⇧⌘G)")
                Button{workbench.toggleBrowserTab()}label:{
                    Label("浏览器",systemImage:"globe")
                        .font(.system(size:11,weight:browserOn ? .semibold:.medium))
                        .foregroundStyle(browserOn ? rust:ink.opacity(0.75))
                        .padding(.horizontal,6.5).frame(height:22)
                        .background(browserOn ? Color.white:Color.clear,in:Capsule())
                        .contentShape(Capsule())
                }.buttonStyle(.plain).keyboardShortcut("b",modifiers:.command)
                .help(browserOn ? "关闭内置浏览器并释放内存 (⌘B)":"打开内置浏览器，按需启动 (⌘B)")
            }.padding(2).frame(height:26).background(oatColor(0xf3e8dc),in:Capsule()).fixedSize()

            // 组 3：用量图标与更多菜单
            HStack(spacing:4){
                Button{pet.openUsage()}label:{
                    Image(systemName:"chart.bar")
                        .font(.system(size:12.5,weight:.medium)).foregroundStyle(rust)
                        .frame(width:26,height:26).contentShape(Rectangle())
                        .background(paper.opacity(0.85),in:RoundedRectangle(cornerRadius:7))
                        .overlay(RoundedRectangle(cornerRadius:7).stroke(line))
                }.help("查看模型用量与额度")

                Menu {
                    Button{
                        pinned.toggle()
                        pet.harnessPinned=pinned
                    }label:{
                        Label(pinned ? "取消窗口置顶":"窗口置顶",systemImage:pinned ? "pin.slash":"pin")
                    }
                    if !desk.job.isSideChat {
                        Button{desk.setStepGate(!desk.job.gateEnabled)}label:{
                            Label(desk.job.gateEnabled ? "关闭步间暂停":"开启步间暂停",systemImage:desk.job.gateEnabled ? "pause.circle.fill":"pause.circle")
                        }.disabled(!desk.editable)
                    }
                    Divider()
                    Button{
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(desk.exportMarkdown(),forType:.string)
                        desk.banner="已复制完整复盘 Markdown"
                    }label:{
                        Label("复制 Markdown 复盘",systemImage:"doc.on.doc")
                    }.disabled(desk.job.steps.isEmpty)
                    Button{exportToFile()}label:{
                        Label("保存为 .md 文件…",systemImage:"square.and.arrow.up")
                    }.disabled(desk.job.steps.isEmpty)
                    if desk.saved {
                        Divider()
                        Button{openRename(for:desk.job)}label:{
                            Label("重命名任务…",systemImage:"pencil")
                        }.disabled(desk.isScan)
                        Button{desk.finish()}label:{
                            Label(desk.job.finished ? "重新打开任务":"标记任务完成",systemImage:desk.job.finished ? "arrow.uturn.left.circle":"checkmark.circle")
                        }.disabled(desk.busy || desk.job.queuedAt != nil)
                        Button(role:.destructive){activeAlert = .delete(desk.job.id,desk.job.isSideChat)}label:{
                            Label(desk.job.isSideChat ? "删除此私聊":"删除此任务",systemImage:"trash")
                        }.disabled(desk.busy || desk.job.queuedAt != nil)
                    }
                    Divider()
                    Button{pet.showPocket()}label:{
                        Label("打开快聊浮窗",systemImage:"bubble.left.and.bubble.right")
                    }
                }label:{
                    Image(systemName:"ellipsis")
                        .font(.system(size:12.5,weight:.semibold)).foregroundStyle(ink.opacity(0.8))
                        .frame(width:26,height:26).contentShape(Rectangle())
                        .background(paper.opacity(0.85),in:RoundedRectangle(cornerRadius:7))
                        .overlay(RoundedRectangle(cornerRadius:7).stroke(line))
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("置顶、步间暂停、导出与任务管理")
            }
        }.padding(.trailing,12).frame(height:48)
        .background(LinearGradient(colors:[oatColor(0xffecd9),oatColor(0xfffaf2)],startPoint:.leading,endPoint:.trailing))
    }

    private var renameAnchor:some View {
        Color.clear.frame(width:1,height:1)
            .popover(isPresented:$showRenamePopover){
                VStack(alignment:.leading,spacing:10){
                    Text("重命名任务").font(.headline)
                    TextField("输入新的任务名称",text:$renameText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit{
                            if let id=renamingJobId {desk.renameJob(id,title:renameText)}
                            showRenamePopover=false
                        }
                    Text("手动命名后不会被自动智能命名覆盖。").font(.caption).foregroundStyle(quiet)
                    HStack{
                        Button("取消"){showRenamePopover=false}
                        Spacer()
                        Button("保存"){
                            if let id=renamingJobId {desk.renameJob(id,title:renameText)}
                            showRenamePopover=false
                        }.buttonStyle(WarmAction())
                        .disabled(renameText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                }.padding(15).frame(width:280).background(cream).foregroundStyle(ink).environment(\.colorScheme,.light)
            }
    }

    private var sidebarPopoverAnchors:some View {
        HStack(spacing:0){
            Spacer()
            Color.clear.frame(width:1,height:1)
                .popover(isPresented:$showQueue){QueuePanel(desk:desk)}
            Color.clear.frame(width:1,height:1)
                .popover(isPresented:$namingSpace){
                    VStack(alignment:.leading,spacing:10){
                        Text(desk.space==nil ? "用当前任务创建工作区":"重命名工作区").font(.headline)
                        TextField("工作区名称",text:$spaceName).textFieldStyle(.roundedBorder)
                        Text("共用工程目录、成员和已确认的记忆。对话与附件各自保留。").font(.caption).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
                        if desk.space != nil && !desk.job.isSideChat {
                            Button("移出当前任务及私聊，保留目录与配置"){desk.detachTask();namingSpace=false}.font(.caption).foregroundStyle(rust)
                        }
                        HStack{
                            Button("取消"){namingSpace=false}
                            Spacer()
                            Button("保存"){desk.nameSpace(spaceName);namingSpace=false;search=""}
                                .buttonStyle(WarmAction()).disabled(spaceName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                        }
                    }.padding(16).frame(width:280).background(cream).foregroundStyle(ink).environment(\.colorScheme,.light)
                }
            Color.clear.frame(width:1,height:1)
                .popover(isPresented:$spaceRoute){
                    if let value=desk.space {
                        RoutePanel(desk:desk,initial:value.route){spaceRoute=false}
                    }
                }
        }
    }
    @ViewBuilder private func spaceHeader(_ value:Workspace)->some View {
        HStack(spacing:4){
            Button{
                if !folded.insert(value.id).inserted {folded.remove(value.id)}
            }label:{
                HStack(spacing:5){
                    Image(systemName:folded.contains(value.id) && search.isEmpty ? "chevron.right":"chevron.down").font(.system(size:9))
                    Text(value.name).lineLimit(1).font(.system(size:12,weight:.semibold))
                }
            }.help(value.path ?? value.name)
            Spacer()
            if !desk.jobs.contains(where:{$0.workspaceID==value.id}) {
                Button{desk.removeEmptySpace(value.id)}label:{Image(systemName:"minus.circle")}.help("移除空工作区").disabled(desk.busy)
            }
            Button{
                folded.remove(value.id);search="";desk.newSpaceTask(value)
            }label:{Image(systemName:"plus.circle").font(.system(size:14))}
                .disabled(desk.isScan).help("在此工作区新建任务 · "+value.route.design+" → "+value.route.review+" → "+value.route.lead)
        }.padding(.horizontal,7).padding(.top,6).foregroundStyle(rust)
    }

    private func isExpanded(_ group:Coordinator.TaskGroup)->Bool {
        guard let id=group.id else{return true}
        return !folded.contains(id)
    }
    @ViewBuilder private var taskGroups:some View {
        let groups=desk.groups(matching:search)
        if groups.isEmpty && desk.saved {
            Text("没有匹配的任务或工作区").font(.caption).foregroundStyle(quiet).padding(12)
        }
        ForEach(groups){group in
            if let value=group.space {spaceHeader(value)}
            else if !desk.spaces.isEmpty {Text("独立任务").font(.caption).foregroundStyle(quiet).padding(.leading,7)}
            if search.isEmpty == false || isExpanded(group) {
                ForEach(group.tasks){root in taskRow(root)}
            }
        }
    }
    @ViewBuilder private func taskRow(_ root:Job)->some View {
        let selected = !desk.observingQueue && desk.job.id == root.id
        let rootRunning = desk.isJobBusy(root.id)
        Button{desk.switchTo(root)}label:{
            VStack(alignment:.leading,spacing:3){
                HStack(spacing:5){
                    if rootRunning {
                        ProgressView().controlSize(.mini).scaleEffect(0.65).frame(width:10,height:10)
                    } else {
                        Circle().fill(root.finished ? sage : root.steps.last?.verdict=="hold" ? rust : oatColor(0xd5b396)).frame(width:6,height:6)
                    }
                    Text(root.name).font(.system(size:12,weight:selected ? .semibold:.medium)).lineLimit(1)
                    Spacer(minLength:2)
                    if rootRunning {
                        Text("运行中").font(.system(size:9,weight:.semibold)).foregroundStyle(rust)
                            .padding(.horizontal,5).padding(.vertical,1)
                            .background(oatColor(0xfbe5d3),in:Capsule())
                    } else if root.workspacePath != nil {
                        Image(systemName:"folder.fill").font(.system(size:9)).foregroundStyle(sage.opacity(0.85))
                    }
                }
                HStack{
                    Text(root.label)
                    Text("· \(root.steps.count)步")
                    Spacer()
                    Text(root.updated.formatted(.dateTime.month().day().hour().minute()))
                }.font(.system(size:10)).foregroundStyle(quiet)
                if let snippet=desk.searchSnippet(for:root,matching:search) {
                    Text(snippet).font(.system(size:10)).foregroundStyle(rust.opacity(0.85)).lineLimit(1)
                }
            }.padding(.horizontal,9).padding(.vertical,7).frame(maxWidth:.infinity,alignment:.leading)
            .background(selected ? oatColor(0xfbe5d3) : rootRunning ? oatColor(0xf9efe3) : Color.clear,in:RoundedRectangle(cornerRadius:9))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(desk.isScan)
        .contextMenu {
            Button("重命名…"){openRename(for:root)}.disabled(desk.isScan)
            Button(root.finished ? "重新打开任务":"标记任务完成"){
                desk.finish(jobId:root.id)
            }.disabled(desk.isScan || rootRunning || root.queuedAt != nil)
            Divider()
            Button(role:.destructive){
                activeAlert = .delete(root.id,false)
            }label:{
                Label("删除此任务",systemImage:"trash")
            }.disabled(desk.isScan || rootRunning || root.queuedAt != nil)
        }

        let sides=desk.sideChats(for:root.id).filter{
            search.isEmpty ||
            $0.name.localizedCaseInsensitiveContains(search) ||
            root.name.localizedCaseInsensitiveContains(search) ||
            desk.searchSnippet(for:$0,matching:search) != nil
        }
        ForEach(sides){side in
            let sideSel = !desk.observingQueue && desk.job.id == side.id
            let sideRunning = desk.isJobBusy(side.id)
            Button{desk.switchTo(side)}label:{
                HStack(spacing:5){
                    if sideRunning {
                        ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width:10,height:10)
                    } else {
                        Text("↳").font(.caption).foregroundStyle(rust.opacity(0.75))
                    }
                    VStack(alignment:.leading,spacing:2){
                        Text(side.name).font(.system(size:11.5,weight:sideSel ? .semibold:.regular)).lineLimit(1)
                        Text(sideRunning ? "运行中 · \(side.steps.count) 步" : "\(side.steps.count) 步 · \(side.label)").font(.system(size:9.5)).foregroundStyle(sideRunning ? rust:quiet)
                        if let snippet=desk.searchSnippet(for:side,matching:search) {
                            Text(snippet).font(.system(size:9.5)).foregroundStyle(rust.opacity(0.85)).lineLimit(1)
                        }
                    }
                    Spacer()
                }.padding(.leading,16).padding(.trailing,8).padding(.vertical,5)
                .frame(maxWidth:.infinity,alignment:.leading)
                .background(sideSel ? oatColor(0xf5e2cf) : sideRunning ? oatColor(0xf9efe3) : Color.clear,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(desk.isScan)
            .contextMenu {
                Button("重命名…"){openRename(for:side)}.disabled(desk.isScan)
                Button(side.finished ? "重新打开私聊":"标记私聊完成"){
                    desk.finish(jobId:side.id)
                }.disabled(desk.isScan || sideRunning || side.queuedAt != nil)
                Divider()
                Button(role:.destructive){
                    activeAlert = .delete(side.id,true)
                }label:{
                    Label("删除此私聊",systemImage:"trash")
                }.disabled(desk.isScan || sideRunning || side.queuedAt != nil)
            }
        }
    }

    // MARK: - 左侧边栏（两行紧凑头部 + 任务树）
    var sidebar:some View {
        VStack(alignment:.leading,spacing:0){
            VStack(spacing:7){
                HStack(spacing:5){
                    Button{desk.startNewProject()}label:{
                        Label("新建任务",systemImage:"plus")
                            .font(.system(size:12,weight:.semibold)).foregroundStyle(.white)
                            .frame(maxWidth:.infinity).frame(height:28)
                            .background(rust,in:RoundedRectangle(cornerRadius:8))
                    }.keyboardShortcut("n",modifiers:.command)
                    .disabled(desk.isScan).help("新建独立任务，保留当前对话 (⌘N)")

                    if !desk.job.isSideChat && desk.openMailCount > 0 {
                        Button{showInbox=true}label:{
                            HStack(spacing:2){
                                Image(systemName:"tray.fill")
                                Text("\(desk.openMailCount)").monospacedDigit()
                            }.font(.system(size:11,weight:.semibold)).foregroundStyle(sage)
                            .padding(.horizontal,6).frame(height:28)
                            .background(sage.opacity(0.14),in:RoundedRectangle(cornerRadius:8))
                        }.disabled(desk.isScan).help("成员收件箱 · \(desk.openMailCount) 条未处理留言")
                    }

                    if desk.count > 0 || desk.automatic {
                        Button{showQueue=true}label:{
                            HStack(spacing:2){
                                Image(systemName:desk.automatic ? "play.fill":"list.number")
                                Text("\(desk.count)").monospacedDigit()
                            }.font(.system(size:11,weight:.semibold)).foregroundStyle(rust)
                            .padding(.horizontal,6).frame(height:28)
                            .background(oatColor(0xfbe5d3),in:RoundedRectangle(cornerRadius:8))
                        }.help("打开后台执行队列")
                    }

                    Menu {
                        if !desk.job.isSideChat && desk.job.queuedAt==nil {
                            Button{showStudio=true}label:{
                                Label("协作中心…",systemImage:"person.3")
                            }.disabled(desk.isScan)
                        }
                        if !desk.job.isSideChat {
                            Button{showInbox=true}label:{
                                let n=desk.openMailCount
                                Label(n>0 ? "成员收件箱（\(n)）":"成员收件箱",systemImage:"tray")
                            }.disabled(desk.isScan)
                        }
                        Button{showQueue=true}label:{
                            Label(desk.count>0 ? "后台执行队列（\(desk.count)）":"后台执行队列",systemImage:desk.automatic ? "play.fill":"list.number")
                        }
                        Divider()
                        if !(desk.space==nil && desk.job.isSideChat) {
                            Button{
                                spaceName=desk.space?.name ?? desk.effectiveWorkspaceName
                                namingSpace=true
                            }label:{
                                Label(desk.space==nil ? "用当前任务创建工作区…":"重命名工作区…",systemImage:"square.stack.3d.up")
                            }.disabled(desk.busy)
                        }
                        if desk.space != nil {
                            Button{spaceRoute=true}label:{
                                Label("工作区成员链路…",systemImage:"link")
                            }.disabled(desk.busy || !desk.editable)
                        } else if !desk.spaces.isEmpty && !desk.job.isSideChat {
                            Menu("加入工作区"){
                                ForEach(desk.spaces){value in
                                    Button(value.name+" · "+(value.path ?? "未绑定目录")){
                                        desk.joinSpace(value);folded.remove(value.id);search=""
                                    }.disabled(desk.job.workspacePath != nil && desk.job.workspacePath != value.path)
                                }
                            }.disabled(desk.busy)
                        }
                    }label:{
                        Image(systemName:"ellipsis")
                            .font(.system(size:12,weight:.semibold)).foregroundStyle(ink.opacity(0.78))
                            .frame(width:28,height:28).contentShape(Rectangle())
                            .background(paper,in:RoundedRectangle(cornerRadius:8))
                            .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(line.opacity(0.85)))
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("协作中心、收件箱、队列与工作区管理")
                }.background(alignment:.bottomTrailing){sidebarPopoverAnchors}

                HStack(spacing:5){
                    Image(systemName:"magnifyingglass").font(.caption).foregroundStyle(quiet)
                    TextField("搜索任务或工作区",text:$search).textFieldStyle(.plain).font(.system(size:12))
                    if !search.isEmpty {
                        Button{search=""}label:{Image(systemName:"xmark.circle.fill").font(.caption).foregroundStyle(quiet)}
                    }
                }.padding(.horizontal,8).padding(.vertical,5).background(paper,in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(line.opacity(0.7)))
            }.padding(10)

            // 后台队列运行状态条
            if let current=desk.active {
                VStack(alignment:.leading,spacing:5){
                    HStack(spacing:5){
                        Circle().fill(sage).frame(width:7,height:7)
                        Text("队列执行中").font(.system(size:10.5,weight:.semibold)).foregroundStyle(sage)
                        Spacer()
                        if let start=desk.activeQueueStarted {
                            TimelineView(.periodic(from:start,by:1)){ctx in
                                Text("\(max(0,Int(ctx.date.timeIntervalSince(start))))s").font(.system(size:10.5).monospacedDigit()).foregroundStyle(quiet)
                            }
                        }
                    }
                    Text(current.name).font(.system(size:12,weight:.semibold)).lineLimit(1)
                    QueueLivePhaseText(live:desk.queueLive,fallback:"正在运行…",font:.system(size:10.5),color:quiet)
                    HStack(spacing:6){
                        Button{desk.observingQueue.toggle()}label:{
                            Text(desk.observingQueue ? "返回编辑区":"旁观直播")
                                .font(.system(size:10.5,weight:.semibold)).foregroundStyle(desk.observingQueue ? ink:rust)
                                .padding(.horizontal,8).padding(.vertical,3)
                                .background(oatColor(0xfbe5d3),in:Capsule())
                        }
                        Spacer()
                        Button("停止"){desk.stopQueue()}.font(.system(size:10.5)).foregroundStyle(rust)
                    }
                }.padding(9).background(oatColor(0xf6f0e6),in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(sage.opacity(0.45)))
                .padding(.horizontal,10).padding(.bottom,8)
            }

            Divider().overlay(line.opacity(0.6))

            // 工作区与任务/私聊树（切换时自动保留未发送草稿，绝不锁定）
            ScrollView {
                LazyVStack(alignment:.leading,spacing:4){
                    if !desk.saved && !desk.observingQueue {
                        HStack(spacing:6){
                            Image(systemName:"sparkles").font(.system(size:10.5)).foregroundStyle(rust)
                            VStack(alignment:.leading,spacing:2){
                                Text(desk.draft.valid ? String(desk.draft.clean.prefix(18)) : "新任务（待发送）")
                                    .font(.system(size:12,weight:.semibold)).foregroundStyle(ink).lineLimit(1)
                                Text("当前空白对话 · 发送后自动保存").font(.system(size:9.5)).foregroundStyle(quiet)
                            }
                            Spacer()
                        }.padding(.horizontal,9).padding(.vertical,7)
                        .background(oatColor(0xfbe5d3),in:RoundedRectangle(cornerRadius:9))
                        .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(rust.opacity(0.35)))
                    }

                    taskGroups
                }.padding(8)
            }

            Divider().overlay(line.opacity(0.6))
            let footerUsage=desk.taskUsageSummary()
            HStack(spacing:4){
                if !desk.activeJobIds.isEmpty {
                    Text("运行中 \(desk.activeJobIds.count) ·").font(.system(size:10.5,weight:.medium)).foregroundStyle(rust)
                }
                Text("\(desk.rootJobs.count) 任务").font(.system(size:10.5)).foregroundStyle(quiet)
                Spacer(minLength:4)
                if footerUsage.totalTokens > 0 {
                    let costPart=footerUsage.deepseekCostCNY>0 ? " · "+Coordinator.formatCNY(footerUsage.deepseekCostCNY) : " tok"
                    Text(Coordinator.formatTokenCount(footerUsage.totalTokens)+costPart)
                        .font(.system(size:10).monospacedDigit())
                        .foregroundStyle(quiet)
                        .lineLimit(1)
                        .help("本任务累计：入 \(Coordinator.formatTokenCount(footerUsage.totalInput)) / 出 \(Coordinator.formatTokenCount(footerUsage.totalOutput)) / 缓存 \(Coordinator.formatTokenCount(footerUsage.totalCached))" + (footerUsage.deepseekCostCNY>0 ? " · DeepSeek 估算 \(Coordinator.formatCNY(footerUsage.deepseekCostCNY))" : ""))
                }
            }.padding(.horizontal,11).padding(.vertical,7)
        }.frame(width:208).background(oatColor(0xfcf5eb))
        .sheet(isPresented:$showInbox){InboxPanel(desk:desk)}
        .sheet(isPresented:$showStudio){Studio(desk:desk)}
    }

    // MARK: - 后台队列中栏旁观视图
    var queueObserver:some View {
        VStack(alignment:.leading,spacing:10){
            if let current=desk.active {
                HStack{
                    Label("后台队列直播旁观 · \(current.name)",systemImage:"dot.radiowaves.left.and.right")
                        .font(.system(size:13,weight:.semibold)).foregroundStyle(sage)
                    Spacer()
                    Button("返回我的编辑区"){desk.observingQueue=false}
                        .font(.caption.weight(.medium)).foregroundStyle(rust)
                        .padding(.horizontal,10).padding(.vertical,4).background(oatColor(0xfbe5d3),in:Capsule())
                }.padding(11).background(paper,in:RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(sage.opacity(0.45)))

                VStack(alignment:.leading,spacing:8){
                    HStack{
                        Text(current.draft.runner.label).font(.caption.weight(.semibold)).padding(.horizontal,8).padding(.vertical,2).background(oatColor(0xfbe5d3),in:Capsule()).foregroundStyle(rust)
                        QueueLivePhaseText(live:desk.queueLive,fallback:"",font:.caption,color:quiet)
                        Spacer()
                        if let start=desk.activeQueueStarted {
                            TimelineView(.periodic(from:start,by:1)){ctx in
                                Text("已运行 \(max(0,Int(ctx.date.timeIntervalSince(start)))) 秒").font(.caption.monospacedDigit()).foregroundStyle(quiet)
                            }
                        }
                    }
                    Text("输入：\(current.draft.clean)").font(.system(size:12)).foregroundStyle(quiet).lineLimit(3)
                    Divider()
                    ScrollView {
                        QueueLiveOutputView(
                            live:desk.queueLive,
                            workspacePath:desk.active?.workspacePath ?? desk.effectiveWorkspacePath,
                            onPreviewHTML:{workbench.openHTMLSnippet($0,baseDir:desk.active?.workspacePath ?? desk.effectiveWorkspacePath)}
                        )
                    }
                }.modifier(Paper()).frame(maxHeight:.infinity)
            }
        }.padding(13)
    }


    // MARK: - 三栏响应式主布局
    var layout:some View {
        VStack(spacing:0){
            topBar
            Divider().overlay(line.opacity(0.7))
            GeometryReader{geo in
                let totalW=max(320,geo.size.width)
                let sidebarSpace:CGFloat = showSidebar ? 209 : 0
                let workArea=max(320,totalW-sidebarSpace)
                let minChat=min(300,workArea*0.34)
                let minPane=min(320,workArea*0.42)
                let maxPane=max(minPane,workArea-minChat)
                let paneW:CGFloat = workbench.isOpen ? min(maxPane,max(minPane,workArea*workbench.paneFraction)) : 0
                let chatW=max(0,workArea-paneW)
                let actualFrac=paneW/max(workArea,1)
                HStack(spacing:0){
                    if showSidebar {
                        sidebar
                        Divider().overlay(line.opacity(0.7))
                    }
                    VStack(spacing:0){
                        if desk.observingQueue && desk.active != nil {
                            queueObserver
                        } else {
                            timeline.padding(.horizontal,13).padding(.top,10).padding(.bottom,6)
                            composer
                        }
                    }
                    .frame(width:chatW,height:geo.size.height)
                    .clipped()
                    if workbench.isOpen {
                        WorkbenchPane(controller:workbench,desk:desk,workArea:workArea,paneWidth:paneW,actualFraction:actualFrac)
                            .frame(width:paneW,height:geo.size.height)
                            .clipped()
                    }
                }
                .frame(width:totalW,height:geo.size.height,alignment:.leading)
                .clipped()
            }
        }.frame(minWidth:840,minHeight:530).background(cream).foregroundStyle(ink).font(.system(size:13))
        .ignoresSafeArea(.container,edges:.top)
        .buttonStyle(.plain).environment(\.colorScheme,.light)
        .onChange(of:workbench.isOpen){_,open in
            pet.adjustRelayWidthForWorkbench(open:open)
        }
        .environment(\.openURL,OpenURLAction{url in
            let scheme=url.scheme?.lowercased() ?? ""
            if scheme == "http" || scheme == "https" {
                workbench.openURL(url)
                return .handled
            }
            if scheme == "file" {
                if let resolved=FileLinkResolver.decodeFileURL(url,vmRelaxed:desk.vmRelaxedMode) {
                    workbench.openFile(resolved.url,lineRange:resolved.lineRange)
                } else {
                    desk.banner="已拦截敏感或无效文件路径"
                }
                return .handled
            }
            return .systemAction
        })
        .onReceive(NotificationCenter.default.publisher(for:nixiaRelayWindowDidHide)){_ in workbench.teardownBrowser()}
        .onAppear{
            workbench.vmRelaxedMode=desk.vmRelaxedMode
            desk.onTurboStepCompleted={
                MarkdownParser.clearInlineCache()
                if workbench.isOpen && workbench.tab == .changes {
                    workbench.refreshGitChanges(workspace:workbench.overrideGitPath ?? desk.effectiveWorkspacePath)
                }
            }
        }
        .onChange(of:desk.vmRelaxedMode){_,relaxed in
            workbench.vmRelaxedMode=relaxed
        }
        .onDisappear{
            desk.onTurboStepCompleted=nil
            workbench.teardownBrowser()
        }
    }

    var body:some View{
        layout
        .alert(item:$activeAlert){kind in
            switch kind {
            case .queue:
                return Alert(
                    title:Text(desk.duplicateQueue ? "重复任务也要排队吗？":"加入 \(desk.draft.runner.label) 队列？"),
                    message:Text((desk.automatic ? "队列正在运行，轮到时自动提交。":"点击开始执行后，按顺序自动提交。")+"使用所选模型，可能计费。DSH 不受 API 每日限额保护。"),
                    primaryButton:.default(Text("确认排队")){desk.enqueue();showQueue=true},
                    secondaryButton:.cancel(Text("取消"))
                )
            case .charge:
                let out=desk.outgoing
                return Alert(
                    title:Text((desk.isDuplicate ? "再次发送给 ":"发送给 ")+(out.runner == .dsh ? "DSH":out.model)+"？"),
                    message:Text(out.runner == .dsh
                        ? (desk.effectiveWorkspaceTurbo ? "将新建 DSH Turbo 会话并按所选模型计费。API 每日限额不覆盖 DSH。":"将新建 DSH 只读会话并按所选模型计费。API 每日限额不覆盖 DSH。")
                        : "此模型按 DeepSeek API 价格计费，费用可能高于 Flash。"),
                    primaryButton:.default(Text("确认发送")){desk.submit(asyncGit:true)},
                    secondaryButton:.cancel(Text("取消"))
                )
            case .brain:
                return Alert(
                    title:Text(desk.isDuplicate ? "再次生成计划？":"开始协作规划？"),
                    message:Text(desk.outgoing.chain.confirmation + (desk.job.gateEnabled ? " 已开启步间暂停，第 1 步完成后先停下核对。":"")),
                    primaryButton:.default(Text("开始规划")){desk.submit(asyncGit:true)},
                    secondaryButton:.cancel(Text("取消"))
                )
            case .delete(let id,let isSide):
                return Alert(
                    title:Text(isSide ? "删除这个私聊分支？" : "删除这项任务、全部接力记录及名下私聊？"),
                    message:Text("删除后无法恢复。"),
                    primaryButton:.destructive(Text("删除")){desk.delete(jobId:id)},
                    secondaryButton:.cancel(Text("取消"))
                )
            case .duplicate:
                return Alert(
                    title:Text("这段任务已交给过同一入口"),
                    message:Text("请先确认上次运行是否结束，重复提交可能再次计费。"),
                    primaryButton:.default(Text("再次提交")){desk.submit(asyncGit:true)},
                    secondaryButton:.cancel(Text("取消"))
                )
            case .quotaSingle(let reason):
                let out=desk.outgoing
                var notes=[reason+"\n\n确认后将忽略本次额度保护线直接提交。"]
                if out.runner == .brain {notes.append(out.chain.confirmation)}
                else if out.runner == .dsh || (out.runner == .deepseek && !out.model.isEmpty && out.model != Choice.flash.id) {
                    notes.append("将按所选模型产生费用。")
                }
                if desk.isDuplicate {notes.append("（提示：这段任务曾交给过同一入口）")}
                return Alert(
                    title:Text("越过额度保护并发送？"),
                    message:Text(notes.joined(separator:"\n")),
                    primaryButton:.default(Text("确认越过并发送")){desk.submit(bypassQuota:true,asyncGit:true)},
                    secondaryButton:.cancel(Text("取消"))
                )
            case .quotaParallel(let reason):
                return Alert(
                    title:Text("越过额度保护并并发运行？"),
                    message:Text("\(reason)\n\n确认后将忽略本次额度保护线，并发运行 \(desk.parallelModelCount) 个模型（分别消耗对应额度或费用）。"),
                    primaryButton:.default(Text("确认越过并运行")){desk.submitParallel(bypassQuota:true,asyncGit:true)},
                    secondaryButton:.cancel(Text("取消"))
                )
            case .quotaExec(let step,let runner,let reason):
                return Alert(
                    title:Text("越过额度保护并用 \(runner == .acp ? "Neon":"Codex") 执行？"),
                    message:Text("\(reason)\n\n确认后将忽略本次额度保护线，按此工程计划直接落地执行。"),
                    primaryButton:.default(Text("确认越过并执行")){desk.executePlan(from:step,via:runner,bypassQuota:true)},
                    secondaryButton:.cancel(Text("取消"))
                )
            case .quotaResume(let id,let c,let p,let k,let reason):
                return Alert(
                    title:Text("越过额度保护并继续下一步？"),
                    message:Text("\(reason)\n\n确认后将忽略本次额度保护线，继续执行协作流水线的下一阶段。"),
                    primaryButton:.default(Text("确认越过并放行")){gateEditKey="";desk.resumeBrainStep(id,editedCriteria:c,editedProposal:p,editedPacket:k,bypassQuota:true)},
                    secondaryButton:.cancel(Text("取消"))
                )
            case .quotaRevise(let id,let fb,let reason):
                return Alert(
                    title:Text("越过额度保护并退回修订？"),
                    message:Text("\(reason)\n\n确认后将忽略本次额度保护线，携审阅质询退回第 2 步修订方案。"),
                    primaryButton:.default(Text("确认越过并修订")){holdEditKey="";desk.reviseHeldBrainStep(id,feedback:fb,bypassQuota:true)},
                    secondaryButton:.cancel(Text("取消"))
                )
            case .quotaVerifyFix(let step,let runner,let reason):
                return Alert(
                    title:Text("越过额度保护并用 \(runner == .acp ? "Neon":"Codex") 定向修复？"),
                    message:Text("\(reason)\n\n确认后将忽略本次额度保护线，仅针对未通过的验收项执行修复。"),
                    primaryButton:.default(Text("确认越过并修复")){desk.fixVerificationIssues(from:step,via:runner,bypassQuota:true)},
                    secondaryButton:.cancel(Text("取消"))
                )
            case .quotaRetry(let id,let reason):
                return Alert(
                    title:Text("越过额度保护并重试？"),
                    message:Text("\(reason)\n\n确认后将忽略本次额度保护线，按原模型、档位与提示词重试本步。"),
                    primaryButton:.default(Text("确认越过并重试")){desk.retryStep(id,bypassQuota:true)},
                    secondaryButton:.cancel(Text("取消"))
                )
            }
        }
        .sheet(item:$sideTarget){s in
            SideChatSheet(
                sourceLabel:"主线 #\(desk.stepIndex(s.id)) · \(s.speakerTitle)",
                excerpt:s.packet ?? s.output,
                titleHint:"",
                onCancel:{sideTarget=nil},
                onConfirm:{excerpt,title,runner in
                    sideTarget=nil
                    desk.openSideChat(from:s,excerpt:excerpt,titleHint:title,runner:runner)
                }
            )
        }
        .sheet(isPresented:$customSideSheet){
            SideChatSheet(
                sourceLabel:"当前草稿局部摘录",
                excerpt:desk.draft.clean,
                titleHint:"",
                onCancel:{customSideSheet=false},
                onConfirm:{excerpt,title,runner in
                    customSideSheet=false
                    desk.openSideChat(from:nil,excerpt:excerpt,titleHint:title,runner:runner)
                }
            )
        }
        .sheet(item:$forkTarget){s in
            ForkStepSheet(
                desk:desk,
                step:s,
                onCancel:{forkTarget=nil},
                onConfirm:{r,mod,eff,prompt,bypass in
                    forkTarget=nil
                    desk.forkStep(s.id,runner:r,model:mod,effort:eff,editedText:prompt,bypassQuota:bypass)
                }
            )
        }
        .sheet(item:$bringBackTarget){s in
            BringBackSheet(
                sideTitle:desk.job.name,
                summary:s.output,
                onCancel:{bringBackTarget=nil},
                onConfirm:{summary in
                    bringBackTarget=nil
                    desk.bringBackToMain(step:s,customSummary:summary)
                }
            )
        }
        .sheet(item:$editingMemory){space in
            MemoryPanel(desk:desk,space:space)
        }
        .alert(item:$rollbackTarget){step in
            Alert(
                title:Text("回滚到此步之前？"),
                message:Text((step.untrackedBackupFull == true ? "快照备份空间不足，未备份的内容无法恢复。\n":"")+"将恢复已跟踪文件及有备份的未跟踪文件（\(step.untrackedBackup?.count ?? 0) / \(step.preUntracked?.count ?? 0)）。新增文件移入废纸篓，快照列表不全时跳过清理。"),
                primaryButton:.destructive(Text("确认回滚")){desk.rollbackStep(step.id,async:true)},
                secondaryButton:.cancel(Text("取消"))
            )
        }
        .popover(isPresented:$showCapture){
            VStack(alignment:.leading){
                Text("粘贴在 AGY 桌面中收到的回复").fontWeight(.medium)
                TextEditor(text:$capture).frame(width:365,height:150)
                HStack{
                    Button("取消"){capture="";showCapture=false}
                    Spacer()
                    Button("保存到本机"){desk.addResult(capture);showCapture=false;capture=""}
                        .disabled(capture.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || capture.count>60000)
                }
            }.padding().background(cream).environment(\.colorScheme,.light)
        }
    }
}

private struct QueueLivePhaseText:View {
    @ObservedObject var live:QueueLiveBuffer
    let fallback:String
    let font:Font
    let color:Color
    var body:some View {
        let text=live.phase.isEmpty ? fallback : live.phase
        if !text.isEmpty {
            Text(text).font(font).foregroundStyle(color).lineLimit(1)
        }
    }
}

private struct QueueLiveOutputView:View {
    @ObservedObject var live:QueueLiveBuffer
    let workspacePath:String?
    let onPreviewHTML:(String)->Void
    var body:some View {
        if live.output.isEmpty {
            Text("正在等待模型返回首字…")
                .font(.system(size:13)).lineSpacing(4).foregroundStyle(quiet)
                .frame(maxWidth:.infinity,alignment:.leading)
        } else {
            MarkdownTextView(
                live.output,
                fontSize:13,
                lineSpacing:4,
                isStreaming:true,
                workspacePath:workspacePath,
                onPreviewHTML:onPreviewHTML
            )
        }
    }
}
