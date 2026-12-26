import SwiftUI
import AppKit
import UniformTypeIdentifiers

private struct QueueLiveRowMeta:View {
    @ObservedObject var live:QueueLiveBuffer
    let fallback:String
    var body:some View {
        if !live.phase.isEmpty {
            Text(live.phase).font(.caption).foregroundStyle(sage).lineLimit(1)
        } else {
            Text(fallback).font(.caption).foregroundStyle(quiet).lineLimit(1)
        }
    }
}

struct QueuePanel:View {
    @ObservedObject var desk:Coordinator
    @State private var stopping=false
    func row(_ job:Job,_ index:Int)->some View {
        HStack(spacing:10){
            Text(index==0 ? "▶":String(index)).font(.caption.bold()).foregroundStyle(index==0 ? sage:rust)
                .frame(width:24,height:24).background(oatColor(0xffecd9),in:Circle())
            VStack(alignment:.leading,spacing:4){
                Text(job.name).fontWeight(.medium).lineLimit(1)
                let plan=job.draft
                if index==0 {
                    QueueLiveRowMeta(live:desk.queueLive,fallback:[plan.runner.label,plan.model.isEmpty ? "默认模型":plan.model,plan.effort].filter{!$0.isEmpty}.joined(separator:" · "))
                } else {
                    Text([plan.runner.label,plan.model.isEmpty ? "默认模型":plan.model,plan.effort].filter{!$0.isEmpty}.joined(separator:" · "))
                        .font(.caption).foregroundStyle(quiet).lineLimit(1)
                }
            }
            Spacer()
            if index==0{
                Button("旁观"){desk.observingQueue=true}.foregroundStyle(sage)
                Button("停止"){stopping=true}.foregroundStyle(rust)
            }else{
                Button("移出"){desk.withdraw(job.id)}.help("移回历史，保留草稿")
            }
        }.padding(10).background(paper,in:RoundedRectangle(cornerRadius:11))
    }
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text("执行队列").font(.headline)
                Text("待执行 "+String(desk.waiting.count)).font(.caption).foregroundStyle(quiet)
                Spacer()
                if desk.automatic {
                    Button("暂停队列"){desk.pauseQueue()}.buttonStyle(.bordered)
                }else{
                    Button("开始执行"){desk.beginQueue()}.buttonStyle(.borderedProminent).tint(rust).disabled(desk.waiting.isEmpty)
                }
            }
            if let current=desk.active {row(current,0)}
            ScrollView{
                LazyVStack(spacing:6){
                    ForEach(Array(desk.waiting.enumerated()),id:\.element.id){i,job in row(job,i+1)}
                    if desk.count==0{Text("在编辑区点「排队」，可连续添加任务。").foregroundStyle(quiet).padding(.top,28)}
                }
            }
            Divider()
            Text(desk.queueNote.isEmpty ? (desk.automatic ? "按顺序发送，暂停不打断当前任务。":"移出后可在历史中修改。重启后需手动开始。"):desk.queueNote)
                .font(.caption).foregroundStyle(rust).fixedSize(horizontal:false,vertical:true)
            Toggle("额度恢复后自动继续",isOn:$desk.resumeOnQuota).font(.caption).toggleStyle(.checkbox)
            Text("按所选入口计费。收起窗口可继续，需保持妮夏运行。").font(.caption).foregroundStyle(quiet)
        }.frame(width:356,height:336).padding(16).background(cream).foregroundStyle(ink).environment(\.colorScheme,.light)
        .alert("停止当前任务并暂停队列？",isPresented:$stopping){
            Button("停止",role:.destructive){desk.stopQueue()}
            Button("取消",role:.cancel){}
        }message:{Text("已经发送的请求可能仍会计费。")}
    }
}

struct RestingPage:View {
    let planning:Bool
    let lead:String
    var isSideChat:Bool=false
    var workspaceName:String=""
    var body:some View{
        HStack(spacing:14){
            VStack(alignment:.leading,spacing:8){
                Text(isSideChat ? "局部私聊已就绪" : planning ? "透明多步规划已就绪":"新工程对话已就绪").font(.system(size:16,weight:.semibold)).foregroundStyle(ink)
                Text(isSideChat ? "只围绕上方摘录自由沟通，不污染主工程上下文；得出结论后点「带回主流程」。" : planning ? "标准 → 设计 → 审阅三阶段将实时流式展开，可开启「步间暂停」逐段把关，通过后交给 "+lead+"。" : "点顶栏选择工程目录与权限，或用「附文件」补充材料。连续对话会带上近期勾选的步骤。")
                    .font(.system(size:12.5)).foregroundStyle(quiet).lineSpacing(3.5)
                if !workspaceName.isEmpty {
                    Label("已绑定工程目录：\(workspaceName)",systemImage:"folder.fill")
                        .font(.system(size:11.5,weight:.medium)).foregroundStyle(sage)
                }
            }
            Spacer(minLength:0)
            ZStack(alignment:.bottom){
                Hills().frame(width:146,height:96).clipShape(RoundedRectangle(cornerRadius:32))
                if let image=pet.headerImage{Image(nsImage:image).resizable().scaledToFit().frame(width:62,height:62).offset(x:-14,y:-2)}
            }.accessibilityHidden(true)
        }.padding(18).frame(maxWidth:.infinity,minHeight:130)
        .background(paper,in:RoundedRectangle(cornerRadius:14))
        .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(line.opacity(0.65)))
    }
}

extension ProjectRoute {
    var confirmation:String {
        let channels=heliumReview ? "本步仅发送到 AGY。":"本步将发送到 AGY 和 DeepSeek。"
        let tail=verifyEnabled ? "（含第 5 步独立验收）":""
        return channels+review+" 先定标准，再审阅 "+design+" 的方案。"+cost+"。核对后手动交给 "+lead+"。"+tail
    }
}

struct RoutePanel:View {
    @ObservedObject var desk:Coordinator
    @State private var route:ProjectRoute
    let close:()->Void
    init(desk:Coordinator,initial:ProjectRoute,close:@escaping ()->Void){
        self.desk=desk
        _route=State(initialValue:initial)
        self.close=close
    }
    private func choice(_ title:String,_ first:String,_ second:String,_ value:Binding<Bool>)->some View{
        HStack{
            Text(title).fontWeight(.medium)
            Spacer()
            Picker(title,selection:value){
                Text(first).tag(false)
                Text(second).tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width:202)
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            HStack{
                Label(desk.space == nil ? "项目链路":"工作区成员",systemImage:"link").font(.headline)
                Spacer()
                Button("全用 AGY"){route=ProjectRoute(heliumReview:true,neonLead:true)}.foregroundStyle(rust)
            }
            Text(desk.space == nil ? "仅对本条任务及后续步骤生效。额度不足时不会换线。":"应用到工作区内所有任务的后续步骤。历史记录保留，额度不足时不会换线。").font(.caption).foregroundStyle(quiet)
            choice("主控交接","Astra","Neon",$route.neonLead)
                .onChange(of:route.neonLead){_,_ in route.leadEffort=nil}
            HStack{
                Text("主控档位").fontWeight(.medium)
                Spacer()
                let effortBinding=Binding<String>(
                    get:{route.leadEffort ?? ""},
                    set:{route.leadEffort = $0.isEmpty ? nil : $0}
                )
                Picker("主控档位",selection:effortBinding){
                    Text("默认").tag("")
                    if route.neonLead {
                        Text("low").tag("low")
                        Text("high").tag("high")
                    } else {
                        Text("low").tag("low")
                        Text("med").tag("medium")
                        Text("high").tag("high")
                        Text("xhigh").tag("xhigh")
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(width:228)
            }
            choice("方案设计","Neon · 深入","Helium · 快速",$route.light)
            choice("独立审阅","Flash","Helium",$route.heliumReview)
            Toggle("第 5 步独立验收（Turbo 落地后核查改动）",isOn:Binding(get:{route.verifyEnabled},set:{route.verifyDelivery = $0 ? true:nil}))
                .toggleStyle(.checkbox).font(.system(size:12))
            Divider()
            Text(route.cost).fontWeight(.medium).foregroundStyle(rust)
            Text(desk.effectiveWorkspaceTurbo ? "Turbo 下审阅通过后由 "+route.lead+"（\(route.effectiveLeadEffort)）执行，可开启步间暂停。" : "手动交接时打开 "+route.appName+"，在原工程选择 "+route.lead+" 后粘贴计划。").font(.caption).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
            if route.light && route.heliumReview{
                Text("设计和审阅同用 Helium，分别新建会话。").font(.caption).foregroundStyle(rust)
            }
            HStack{
                Button("取消",action:close)
                Spacer()
                Button("应用链路"){desk.assign(route);close()}.buttonStyle(WarmAction())
            }
        }.buttonStyle(.plain).frame(width:348).padding(18).background(cream).foregroundStyle(ink)
        .environment(\.colorScheme,.light)
    }
}
