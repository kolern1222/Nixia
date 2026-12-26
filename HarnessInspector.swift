import SwiftUI
import AppKit

private let inspectPaper=oatColor(0xfffefd)
private let inspectLine=oatColor(0xead8c6)

struct StepMetaPopover:View {
    @ObservedObject var desk:Coordinator
    let step:RelayStep
    let onOpenFile:(ResolvedFileLink)->Void
    @State private var showPayload=false
    @State private var expandedStage:String?
    @State private var showAllFiles=false

    private func effortName(_ e:String)->String {
        ["low":"低","medium":"中","high":"高","xhigh":"很高","max":"最高","off":"关闭"][e] ?? (e.isEmpty ? "默认":e)
    }

    private func row(_ k:String,_ v:String,_ tint:Color=ink)->some View {
        HStack(alignment:.firstTextBaseline,spacing:6){
            Text(k).foregroundStyle(quiet)
            Spacer()
            Text(v).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.8).monospacedDigit()
        }.font(.system(size:11.5))
    }

    @ViewBuilder private func inspectSources(_ s:RelayStep)->some View {
        VStack(alignment:.leading,spacing:6){
            Text(s.speakerTitle).font(.system(size:13,weight:.semibold)).foregroundStyle(ink)
            if let member=s.addressedTo {row("本轮派发","@"+member)}
            row("入口",s.plan.runner.label)
            if !s.plan.model.isEmpty {row("模型",s.plan.model)}
            row("推理档位",effortName(s.plan.effort))
            row("状态",s.status.label,s.status == .received || s.status == .note ? sage : s.status == .failed ? .red : rust)
            if s.nativeScope != nil {
                if let prev=s.continuedFrom {
                    row("原生会话","接续第 "+String(desk.stepIndex(prev))+" 步")
                } else {row("原生会话","新建")}
            }
            if let usage=s.usage {
                let hitStr = usage.input>0 && usage.cached>0 ? String(format:"（%.0f%%）",Double(usage.cached)/Double(usage.input)*100) : ""
                row("输入 Token",Coordinator.formatTokenCount(usage.input))
                row("缓存读取",Coordinator.formatTokenCount(usage.cached)+hitStr)
                if let out=usage.output {row("输出 Token",Coordinator.formatTokenCount(out))}
                if let r=usage.reasoning,r>0 {row("推理 Token",Coordinator.formatTokenCount(r))}
                if let cw=usage.contextWindow,cw>0 {row("模型上限",Coordinator.formatTokenCount(cw))}
            }
            if let ms=s.elapsedMs {row("耗时",String(format:"%.1f 秒",Double(ms)/1000))}
            if let v=s.verdict {row("审阅裁决",v=="ready" ? "通过 · ready":"暂停 · hold",v=="ready" ? sage:rust)}
            if let bi=s.branchIndex {row("分支版本","v\(bi)")}
            if let chars=s.inputChars {row("发送字数","\(chars) 字")}
        }.padding(10).background(inspectPaper,in:RoundedRectangle(cornerRadius:11))
        .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(inspectLine.opacity(0.65)))

        let summary=desk.taskUsageSummary()
        if summary.totalTokens > 0 {
            VStack(alignment:.leading,spacing:5){
                HStack{
                    Label("本任务累计消耗",systemImage:"chart.line.uptrend.xyaxis")
                        .font(.system(size:11.5,weight:.semibold)).foregroundStyle(rust)
                    Spacer()
                    if summary.estimatedSteps > 0 {
                        Text("含估算").font(.system(size:9.5)).foregroundStyle(quiet)
                            .padding(.horizontal,5).padding(.vertical,1)
                            .background(oatColor(0xf3e8dc),in:Capsule())
                    }
                }
                row("总计 Token",Coordinator.formatTokenCount(summary.totalTokens)+"（入 \(Coordinator.formatTokenCount(summary.totalInput)) / 出 \(Coordinator.formatTokenCount(summary.totalOutput))）")
                if let rate=summary.cacheHitRate {
                    row("缓存命中率",String(format:"%.1f%%",rate*100),sage)
                }
                row("估算费用",summary.deepseekCostCNY>0 ? "DeepSeek API "+Coordinator.formatCNY(summary.deepseekCostCNY) : "订阅/额度通道",summary.deepseekCostCNY>0 ? rust:quiet)
                let breakdown=[
                    summary.codexTokens>0 ? "Codex \(Coordinator.formatTokenCount(summary.codexTokens))" : nil,
                    summary.agyTokens>0 ? "AGY \(Coordinator.formatTokenCount(summary.agyTokens))" : nil,
                    (summary.deepseekInput+summary.deepseekOutput)>0 ? "DS \(Coordinator.formatTokenCount(summary.deepseekInput+summary.deepseekOutput))" : nil,
                    summary.dshTokens>0 ? "DSH \(Coordinator.formatTokenCount(summary.dshTokens))" : nil
                ].compactMap{$0}.joined(separator:" · ")
                if !breakdown.isEmpty {
                    Text(breakdown).font(.system(size:10.5).monospacedDigit()).foregroundStyle(quiet).lineLimit(1)
                }
            }.padding(10).background(inspectPaper,in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(rust.opacity(0.25)))
        }

        // 本步读写文件与命令操作记录
        if let files=s.filesRead,!files.isEmpty {
            let visibleFiles = showAllFiles || files.count <= 20 ? files : Array(files.prefix(20))
            VStack(alignment:.leading,spacing:5){
                HStack{
                    Label("本机文件与操作",systemImage:"doc.text").font(.system(size:11.5,weight:.semibold)).foregroundStyle(sage)
                    Spacer()
                    Text("\(files.count)").font(.caption.monospacedDigit()).foregroundStyle(quiet)
                }
                LazyVStack(alignment:.leading,spacing:4){
                    ForEach(visibleFiles,id:\.self){fname in
                        if let resolved=FileLinkResolver.parseTarget(fname,workspace:desk.effectiveWorkspacePath,vmRelaxed:desk.vmRelaxedMode) {
                            Button{onOpenFile(resolved)}label:{
                                HStack(spacing:5){
                                    Image(systemName:"doc.plaintext").font(.system(size:10)).foregroundStyle(sage)
                                    Text(fname).font(.system(size:11,design:.monospaced)).lineLimit(1).truncationMode(.middle).underline()
                                    Spacer()
                                }.padding(.horizontal,7).padding(.vertical,4).frame(maxWidth:.infinity,alignment:.leading)
                                .background(sage.opacity(0.09),in:RoundedRectangle(cornerRadius:7))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        } else {
                            HStack(spacing:5){
                                Image(systemName:"doc.plaintext").font(.system(size:10)).foregroundStyle(sage)
                                Text(fname).font(.system(size:11,design:.monospaced)).lineLimit(1).truncationMode(.middle)
                            }.padding(.horizontal,7).padding(.vertical,4).frame(maxWidth:.infinity,alignment:.leading)
                            .background(sage.opacity(0.09),in:RoundedRectangle(cornerRadius:7))
                        }
                    }
                }
                if files.count > 20 {
                    Button(showAllFiles ? "收起列表" : "展开其余 \(files.count - 20) 项"){showAllFiles.toggle()}
                        .font(.system(size:10.5,weight:.medium)).foregroundStyle(rust)
                }
            }.padding(10).background(inspectPaper,in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(sage.opacity(0.3)))
        }

        // 本步读取的上下文引用
        VStack(alignment:.leading,spacing:6){
            HStack{
                Label("读取的上下文",systemImage:"link").font(.system(size:11.5,weight:.semibold)).foregroundStyle(quiet)
                Spacer()
                Text("\(s.contextRefs?.count ?? 0)").font(.caption.monospacedDigit()).foregroundStyle(quiet)
            }
            if let refs=s.contextRefs,!refs.isEmpty {
                ForEach(refs){ref in
                    VStack(alignment:.leading,spacing:3){
                        HStack(spacing:4){
                            Text(ref.label).font(.system(size:11,weight:.semibold)).foregroundStyle(rust)
                            Text(ref.speaker).font(.system(size:10.5)).foregroundStyle(quiet).lineLimit(1)
                        }
                        if ref.isMemory {
                            DisclosureGroup("查看发送快照"){
                                Text(verbatim:ref.preview).font(.system(size:11)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            }.font(.caption)
                        } else {
                            Text(ref.preview).font(.system(size:11)).foregroundStyle(ink.opacity(0.85)).lineLimit(2)
                        }
                    }.padding(7).frame(maxWidth:.infinity,alignment:.leading)
                    .background(oatColor(0xfaf2e8),in:RoundedRectangle(cornerRadius:8))
                }
            } else {
                Text(s.continuedFrom==nil ? "本步未引用其他卡片。":"沿用原生线程历史，未另附对话卡片。").font(.system(size:11)).foregroundStyle(quiet)
            }
        }.padding(10).background(inspectPaper,in:RoundedRectangle(cornerRadius:11))
        .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(inspectLine.opacity(0.65)))

    }

    @ViewBuilder private func inspectStages(_ s:RelayStep)->some View {
        // 多阶段协作（3/4 步）的载荷与耗时明细
        if let stages=s.stages,!stages.isEmpty {
            VStack(alignment:.leading,spacing:7){
                Label("分阶段载荷与耗时",systemImage:"list.bullet.indent").font(.system(size:11.5,weight:.semibold)).foregroundStyle(quiet)
                ForEach(stages){st in
                    VStack(alignment:.leading,spacing:4){
                        Button{
                            expandedStage = expandedStage == st.id ? nil : st.id
                        }label:{
                            HStack(spacing:5){
                                Circle().fill(st.status=="done" ? sage : st.status=="running" ? rust : st.status=="failed" ? .red : quiet.opacity(0.5)).frame(width:6,height:6)
                                Text("\(st.index). \(st.title)").font(.system(size:11.5,weight:.medium)).lineLimit(1)
                                Spacer()
                                if let ms=st.elapsedMs {
                                    Text(String(format:"%.1fs",Double(ms)/1000)).font(.system(size:10.5).monospacedDigit()).foregroundStyle(quiet)
                                }
                                Image(systemName:expandedStage==st.id ? "chevron.up":"chevron.down").font(.system(size:9)).foregroundStyle(quiet)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        HStack(spacing:5){
                            Text(st.role).foregroundStyle(rust)
                            if let c=st.inputChars {Text("· 输入 \(c) 字").foregroundStyle(quiet)}
                        }.font(.system(size:10.5))
                        if let refs=st.refs,!refs.isEmpty {
                            Text("材料: "+refs.joined(separator:" + ")).font(.system(size:10)).foregroundStyle(quiet)
                        }
                        if expandedStage == st.id,let preview=st.inputPreview,!preview.isEmpty {
                            Text(preview).font(.system(size:10.5,design:.monospaced)).foregroundStyle(ink.opacity(0.85))
                                .textSelection(.enabled).padding(6)
                                .background(oatColor(0xf8f0e6),in:RoundedRectangle(cornerRadius:7))
                        }
                    }.padding(7).frame(maxWidth:.infinity,alignment:.leading)
                    .background(oatColor(0xfcf7f0),in:RoundedRectangle(cornerRadius:8))
                }
            }.padding(10).background(inspectPaper,in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(inspectLine.opacity(0.65)))
        }

        // 实际发送载荷预览（透明白盒核查）
        if let payload=s.payloadPreview,!payload.isEmpty {
            VStack(alignment:.leading,spacing:6){
                DisclosureGroup("实际发送载荷",isExpanded:$showPayload){
                    Text(payload).font(.system(size:10.5,design:.monospaced)).foregroundStyle(ink.opacity(0.85))
                        .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(.top,4)
                }.font(.system(size:11.5,weight:.semibold)).foregroundStyle(quiet)
            }.padding(10).background(inspectPaper,in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(inspectLine.opacity(0.65)))
        }

    }

    var body:some View {
        VStack(alignment:.leading,spacing:0){
            HStack(spacing:6){
                Image(systemName:"info.circle").foregroundStyle(rust)
                Text("本轮明细与载荷").font(.system(size:12.5,weight:.semibold))
                Spacer()
                Text("#\(desk.stepIndex(step.id))").font(.caption.monospacedDigit()).foregroundStyle(quiet)
            }.padding(.horizontal,13).padding(.vertical,10)
            Divider().overlay(inspectLine.opacity(0.6))
            ScrollView {
                VStack(alignment:.leading,spacing:10){
                    inspectSources(step)
                    inspectStages(step)
                }.padding(11)
            }
        }.frame(width:300,height:380).background(oatColor(0xfcf5eb)).foregroundStyle(ink).environment(\.colorScheme,.light)
    }
}

struct WorkspacePanel:View {
    @ObservedObject var desk:Coordinator
    let close:()->Void
    var onPreviewFile:((URL)->Void)?=nil
    @State private var filter=""
    @State private var files:[URL]=[]
    @State private var loading=false
    @State private var truncated=false
    @State private var lastValidPath:String?

    @State private var fileRequest=UUID()
    private func reloadFiles(force:Bool=false){
        let request=UUID()
        fileRequest=request
        guard desk.effectiveWorkspacePath != nil else{files=[];loading=false;truncated=false;return}
        loading=true
        desk.loadWorkspaceFilesAsync(filter:filter,forceRefresh:force){list,wasTruncated in
            guard fileRequest==request else{return}
            files=list
            truncated=wasTruncated
            loading=false
        }
    }

    private func chooseFolder(){
        let current=desk.effectiveWorkspacePath
        close()
        DispatchQueue.main.async{
            let panel=NSOpenPanel()
            panel.canChooseFiles=false
            panel.canChooseDirectories=true
            panel.allowsMultipleSelection=false
            panel.prompt="绑定为工程目录"
            panel.message="选择工程的工作目录。工作区内的任务共用此路径，各任务可单独切换权限。"
            if let cur=current {panel.directoryURL=URL(fileURLWithPath:cur)}
            let handle:(NSApplication.ModalResponse)->Void={resp in
                guard resp == .OK,let url=panel.url else{return}
                desk.bindWorkspace(url)
                desk.loadWorkspaceFilesAsync(filter:"",forceRefresh:true){_,_ in}
            }
            if pet.relayWindow.isVisible {
                panel.beginSheetModal(for:pet.relayWindow,completionHandler:handle)
            } else {
                panel.begin(completionHandler:handle)
            }
        }
    }

    private func pullFileToSideChat(_ url:URL){
        guard let data=try? Data(contentsOf:url),!data.contains(0),let text=String(data:data,encoding:.utf8) else{
            desk.banner="无法读取该文本文件。";return
        }
        var rel=url.lastPathComponent
        if let ws=desk.effectiveWorkspacePath {
            let wsReal=URL(fileURLWithPath:ws).standardizedFileURL.resolvingSymlinksInPath().path
            if url.path.hasPrefix(wsReal+"/") {rel=String(url.path.dropFirst(wsReal.count+1))}
        }
        desk.openSideChat(from:nil,excerpt:"[\(rel)]\n\(text.prefix(10000))",titleHint:"私聊 · \(url.lastPathComponent)",runner:.deepseek,sourceLabelOverride:"工程文件 · \(rel)")
        close()
    }

    var body:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                Label("工程目录 · 权限与文件",systemImage:"folder").font(.headline).foregroundStyle(rust)
                Spacer()
                Button("选择目录…"){chooseFolder()}.buttonStyle(.borderedProminent).tint(rust).controlSize(.small)
            }
            if let space=desk.space {
                Text("「"+space.name+"」内所有任务共用目录，权限仅影响当前任务。解绑后 Turbo 将使用整机访问。").font(.caption).foregroundStyle(rust).fixedSize(horizontal:false,vertical:true)
            }
            if let ws=desk.effectiveWorkspacePath {
                VStack(alignment:.leading,spacing:6){
                    HStack{
                        Text(ws).font(.system(size:10.5,design:.monospaced)).foregroundStyle(quiet).lineLimit(1).truncationMode(.head)
                        Spacer()
                        Button("解绑"){desk.unbindWorkspace();files=[]}.font(.caption).foregroundStyle(rust)
                    }
                    HStack(spacing:8){
                        Text("权限").font(.system(size:11.5,weight:.medium))
                        Picker("权限",selection:Binding(get:{desk.effectiveWorkspaceMode},set:{desk.setWorkspaceMode($0)})){
                            Text("仅文字").tag("off")
                            Text("整机只读").tag("machine-readonly")
                            Text("工程只读").tag("readonly")
                            Text("Turbo").tag("turbo")
                        }.labelsHidden().pickerStyle(.segmented)
                    }
                    Toggle("原生满血（透传 MCP / Skills / 联网）",isOn:Binding(get:{desk.effectiveFullNative},set:{desk.setFullNative($0)}))
                        .toggleStyle(.checkbox).font(.system(size:11.5,weight:.medium))
                        .disabled(desk.effectiveWorkspaceMode == "off")
                    Toggle("新任务默认开启原生满血",isOn:$desk.defaultFullNative)
                        .toggleStyle(.checkbox).font(.system(size:11)).foregroundStyle(quiet)
                    Toggle("虚拟机自由模式（放开敏感路径与 ~ · 免弹窗 · 2 MB）",isOn:$desk.vmRelaxedMode)
                        .toggleStyle(.checkbox).font(.system(size:11,weight:.medium)).foregroundStyle(NixiaTheme.active)
                    Toggle("用 AI 精修新任务标题（默认零 Token 本地规则）",isOn:$desk.aiAutoTitleEnabled)
                        .toggleStyle(.checkbox).font(.system(size:11)).foregroundStyle(quiet)
                    Text(desk.effectiveWorkspaceMode == "off"
                         ? "仅文字模式下不生效；切到只读或 Turbo 后可透传 Codex 联网/MCP/插件 与 AGY 默认 Skills/MCP。"
                         : desk.effectiveFullNative
                           ? "已开启：Codex 透传 web_search/MCP/插件/多代理，AGY 透传默认 Skills/MCP（Turbo 绑定目录允许联网，原生会话自动重建范围）。"
                           : "默认关闭：保持保守沙箱隔离，禁用默认自定义扩展与 Codex 联网。")
                        .font(.system(size:10)).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
                    Text(desk.effectiveWorkspaceTurbo
                         ? "Turbo 允许自动读写与执行。目录是工作起点，实际访问范围取决于所用工具。协作规划阶段只读，审阅通过后主控可执行。"
                         : desk.effectiveWorkspaceMode == "machine-readonly"
                           ? "整机只读：全部模型可只读查看本机非敏感目录与文件，禁止写入。"
                           : desk.effectiveWorkspaceRead
                             ? "工程只读：模型仅可查看该工程目录源码，禁止写入。"
                             : "仅文字：不开放目录访问，只发送手动附加的文件。")
                        .font(.system(size:10.5)).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
                }.padding(9).background(inspectPaper,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(inspectLine))

                HStack(spacing:5){
                    Image(systemName:"magnifyingglass").font(.caption).foregroundStyle(quiet)
                    TextField("搜索工程内代码或文档…",text:$filter).textFieldStyle(.plain).font(.system(size:12))
                        .onChange(of:filter){_,_ in reloadFiles()}
                    if loading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Button{reloadFiles(force:true)}label:{Image(systemName:"arrow.clockwise").font(.caption).foregroundStyle(quiet)}
                            .help("重新扫描当前目录")
                    }
                }.padding(.horizontal,8).padding(.vertical,5).background(inspectPaper,in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(inspectLine))

                ScrollView {
                    LazyVStack(alignment:.leading,spacing:4){
                        if loading && files.isEmpty {
                            HStack(spacing:6){
                                ProgressView().controlSize(.mini)
                                Text("正在后台扫描工程文件…").font(.caption).foregroundStyle(quiet)
                            }.padding(12)
                        } else if files.isEmpty {
                            Text("未找到匹配的文本/代码文件").font(.caption).foregroundStyle(quiet).padding(12)
                        }
                        ForEach(files,id:\.self){url in
                            let rel = url.path.hasPrefix(ws+"/") ? String(url.path.dropFirst(ws.count+1)) : url.lastPathComponent
                            HStack(spacing:6){
                                if let onPreviewFile {
                                    Button{onPreviewFile(url);close()}label:{
                                        HStack(spacing:6){
                                            Image(systemName:"doc.text").font(.caption).foregroundStyle(sage)
                                            Text(rel).font(.system(size:11.5,design:.monospaced)).lineLimit(1).truncationMode(.middle)
                                            Spacer()
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                } else {
                                    Image(systemName:"doc.text").font(.caption).foregroundStyle(quiet)
                                    Text(rel).font(.system(size:11.5,design:.monospaced)).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                }
                                Button("+ 附加"){desk.attachFile(url)}.font(.system(size:10.5,weight:.medium)).foregroundStyle(sage)
                                Button("拉出私聊"){pullFileToSideChat(url)}.font(.system(size:10.5,weight:.medium)).foregroundStyle(rust)
                            }.padding(.horizontal,8).padding(.vertical,5)
                            .background(inspectPaper,in:RoundedRectangle(cornerRadius:7))
                        }
                        if truncated {
                            Text("目录较大，已按上限安全索引；可输入关键词即时过滤。").font(.system(size:10)).foregroundStyle(quiet).padding(.horizontal,8).padding(.vertical,4)
                        }
                    }
                }.frame(height:210)
            } else {
                VStack(alignment:.leading,spacing:8){
                    HStack(spacing:8){
                        Text("默认权限").font(.system(size:11.5,weight:.medium))
                        Picker("默认权限",selection:Binding(get:{desk.effectiveWorkspaceMode},set:{desk.setWorkspaceMode($0)})){
                            Text("仅文字").tag("off")
                            Text("整机只读").tag("machine-readonly")
                            Text("整机 Turbo").tag("turbo")
                        }.labelsHidden().pickerStyle(.segmented)
                    }
                    Toggle("原生满血（透传 MCP / Skills / 联网）",isOn:Binding(get:{desk.effectiveFullNative},set:{desk.setFullNative($0)}))
                        .toggleStyle(.checkbox).font(.system(size:11.5,weight:.medium))
                        .disabled(desk.effectiveWorkspaceMode == "off")
                    Toggle("新任务默认开启原生满血",isOn:$desk.defaultFullNative)
                        .toggleStyle(.checkbox).font(.system(size:11)).foregroundStyle(quiet)
                    Toggle("虚拟机自由模式（放开敏感路径与 ~ · 免弹窗 · 2 MB）",isOn:$desk.vmRelaxedMode)
                        .toggleStyle(.checkbox).font(.system(size:11,weight:.medium)).foregroundStyle(NixiaTheme.active)
                    Toggle("用 AI 精修新任务标题（默认零 Token 本地规则）",isOn:$desk.aiAutoTitleEnabled)
                        .toggleStyle(.checkbox).font(.system(size:11)).foregroundStyle(quiet)
                    Text(desk.effectiveWorkspaceMode == "off"
                         ? "仅文字模式下不生效；切到只读或 Turbo 后可透传 Codex 联网/MCP/插件 与 AGY 默认 Skills/MCP。"
                         : desk.effectiveFullNative
                           ? "已开启：Codex 透传 web_search/MCP/插件/多代理，AGY 透传默认 Skills/MCP（原生会话自动重建范围）。"
                           : "默认关闭：保持保守沙箱隔离，禁用默认自定义扩展与 Codex 联网。")
                        .font(.system(size:10)).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
                    Text(desk.effectiveWorkspaceTurbo
                         ? "当前为「整机 Turbo（默认）」：AGY / Codex / DSH / DS API 全部开放本机读、改、写和命令执行（仍屏蔽 ~/.ssh、密钥和钥匙串），全部操作实时显示。绑定工程目录后默认以该目录为起点工作。"
                         : desk.effectiveWorkspaceMode == "machine-readonly"
                           ? "当前为「整机只读」：全部模型可只读查看本机非敏感文件，禁止修改。"
                           : "当前为「仅文字」：模型不访问本机文件系统，仅处理输入文字与手动附件。")
                        .font(.system(size:11.5)).foregroundStyle(quiet).lineSpacing(3)
                    if let last=lastValidPath {
                        Button{
                            desk.bindWorkspace(URL(fileURLWithPath:last))
                            reloadFiles(force:true)
                        }label:{
                            Label("绑定上次目录：\(URL(fileURLWithPath:last).lastPathComponent)",systemImage:"clock.arrow.circlepath")
                                .font(.system(size:11.5,weight:.medium)).foregroundStyle(rust)
                        }
                    }
                }.padding(11).frame(maxWidth:.infinity,alignment:.leading)
                .background(inspectPaper,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(inspectLine))
            }
        }.padding(14).frame(width:410).background(cream).foregroundStyle(ink).environment(\.colorScheme,.light)
        .onAppear{
            if let last=desk.lastWorkspacePath,FileManager.default.fileExists(atPath:last) {lastValidPath=last}
            reloadFiles()
        }
    }
}

struct SideChatSheet:View {
    let sourceLabel:String
    @State var excerpt:String
    @State var titleHint:String
    @State var runner:Runner = .deepseek
    let onCancel:()->Void
    let onConfirm:(String,String,Runner)->Void
    var body:some View {
        VStack(alignment:.leading,spacing:11){
            HStack{
                Label("拉出局部私聊",systemImage:"bubble.left.and.text.bubble.right").font(.headline).foregroundStyle(rust)
                Spacer()
                Text(sourceLabel).font(.caption).foregroundStyle(quiet)
            }
            Text("保留你需要单独讨论的那一段（可删掉无关部分），私聊过程不污染主线，聊完后可一键「带回主流程」。")
                .font(.caption).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
            TextField("私聊标题（可选，留空自动取首行）",text:$titleHint)
                .textFieldStyle(.roundedBorder)
            Text("拉出的摘录内容").font(.caption.weight(.medium)).foregroundStyle(quiet)
            TextEditor(text:$excerpt)
                .font(.system(size:12)).frame(height:135).padding(6)
                .background(inspectPaper,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(inspectLine))
            HStack{
                Text("初始模型").font(.caption).foregroundStyle(quiet)
                Picker("初始模型",selection:$runner){
                    Text("DS API").tag(Runner.deepseek)
                    Text("AGY 接力").tag(Runner.acp)
                    Text("Codex").tag(Runner.codex)
                    Text("DSH").tag(Runner.dsh)
                }.labelsHidden().pickerStyle(.segmented)
            }
            HStack{
                Button("取消",action:onCancel)
                Spacer()
                Button("创建私聊分支"){
                    onConfirm(excerpt,titleHint,runner)
                }.buttonStyle(.borderedProminent).tint(rust)
                .disabled(excerpt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(16).frame(width:400).background(cream).foregroundStyle(ink).environment(\.colorScheme,.light)
    }
}

struct BringBackSheet:View {
    let sideTitle:String
    @State var summary:String
    let onCancel:()->Void
    let onConfirm:(String)->Void
    var body:some View {
        VStack(alignment:.leading,spacing:11){
            Label("带回主流程",systemImage:"arrow.uturn.left.circle").font(.headline).foregroundStyle(sage)
            Text("确认或精简「\(sideTitle)」的结论，带回后会作为一张结论卡片加入主工程时间轴，并自动勾选为下一步上下文。")
                .font(.caption).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
            TextEditor(text:$summary)
                .font(.system(size:12.5)).frame(height:150).padding(6)
                .background(inspectPaper,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(inspectLine))
            HStack{
                Button("取消",action:onCancel)
                Spacer()
                Button("写入主流程"){onConfirm(summary)}
                    .buttonStyle(.borderedProminent).tint(sage)
                    .disabled(summary.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(16).frame(width:400).background(cream).foregroundStyle(ink).environment(\.colorScheme,.light)
    }
}

struct ForkStepSheet:View {
    @ObservedObject var desk:Coordinator
    let step:RelayStep
    @State private var runner:Runner
    @State private var model:String
    @State private var effort:String
    @State private var prompt:String
    @State private var confirmOverride=false
    let onCancel:()->Void
    let onConfirm:(Runner,String,String,String,Bool)->Void
    init(desk:Coordinator,step:RelayStep,onCancel:@escaping ()->Void,onConfirm:@escaping (Runner,String,String,String,Bool)->Void){
        self.desk=desk
        self.step=step
        let initialRunner:Runner = step.plan.runner == .agy ? .deepseek : step.plan.runner
        _runner=State(initialValue:initialRunner)
        _model=State(initialValue:step.plan.model)
        _effort=State(initialValue:step.plan.effort)
        _prompt=State(initialValue:step.plan.text)
        self.onCancel=onCancel
        self.onConfirm=onConfirm
    }
    var models:[Choice]{desk.choices(for:runner)}
    var levels:[String]{
        if runner == .deepseek {return Choice.flash.levels}
        if runner == .dsh {return ["low","high"]}
        if model.isEmpty {
            return runner == .acp
                ? (models.first(where:{$0.id.lowercased().hasSuffix("-helium")})?.levels ?? models.first?.levels ?? [])
                : (models.first?.levels ?? [])
        }
        return models.first{$0.id==model}?.levels ?? []
    }
    var body:some View {
        let guardReason=desk.forkQuotaReason(step,runner:runner)
        let length=prompt.trimmingCharacters(in:.whitespacesAndNewlines).unicodeScalars.count
        let limit=runner == .brain ? Plan.brainMaxLength:Plan.maxLength
        VStack(alignment:.leading,spacing:11){
            Label("从此步分叉重跑",systemImage:"arrow.triangle.branch").font(.headline).foregroundStyle(rust)
            Text("保留前序步骤及上下文引用不变，在当前位置生成新分支版本（v2）便于直接对比。").font(.caption).foregroundStyle(quiet)
            HStack(spacing:8){
                Picker("入口",selection:Binding(get:{runner},set:{runner=$0;model="";effort="";confirmOverride=false})){
                    ForEach([Runner.deepseek,.acp,.codex,.dsh,.brain],id:\.self){r in Text(r.label).tag(r)}
                }.labelsHidden().frame(width:110)
                if runner == .codex || runner == .acp {
                    Picker("模型",selection:Binding(get:{model},set:{model=$0;effort=""})){
                        Text(runner == .acp ? "默认 · Helium":"当前默认").tag("")
                        ForEach(models){row in Text(row.name).tag(row.id)}
                    }.labelsHidden().frame(width:155)
                }
                if !levels.isEmpty && runner != .brain {
                    Picker("推理",selection:$effort){
                        Text("默认").tag("")
                        ForEach(levels,id:\.self){l in Text(["low":"低","medium":"中","high":"高","xhigh":"很高","max":"最高","off":"关闭"][l] ?? l).tag(l)}
                    }.labelsHidden().frame(width:85)
                }
            }
            Text("本步提示词（可微调）").font(.caption).foregroundStyle(quiet)
            TextEditor(text:$prompt).font(.system(size:12)).frame(height:105).padding(6)
                .background(inspectPaper,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(inspectLine))
            if let reason=guardReason,!desk.vmRelaxedMode {
                VStack(alignment:.leading,spacing:5){
                    Text(reason).font(.caption).foregroundStyle(rust)
                    Toggle("确认越过本次额度保护",isOn:$confirmOverride).toggleStyle(.checkbox).font(.caption)
                }
                .padding(.horizontal,9).padding(.vertical,6)
                .frame(maxWidth:.infinity,alignment:.leading)
                .background(oatColor(0xfbe5d3),in:RoundedRectangle(cornerRadius:8))
            }
            HStack{
                Button("取消",action:onCancel)
                Spacer()
                Text("\(length) / \(limit)").font(.caption).foregroundStyle(length>limit ? rust:quiet)
                Button("生成新分支并运行"){onConfirm(runner,model,effort,prompt,guardReason != nil && (desk.vmRelaxedMode || confirmOverride))}
                    .buttonStyle(.borderedProminent).tint(rust)
                    .disabled(length==0 || length>limit || desk.invalidModel(runner,model,effort) || (!desk.vmRelaxedMode && guardReason != nil && !confirmOverride))
            }
        }.padding(16).frame(width:410).background(cream).foregroundStyle(ink).environment(\.colorScheme,.light)
    }
}
