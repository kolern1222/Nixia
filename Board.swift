import SwiftUI
import AppKit

func oatColor(_ value:Int)->Color {Color(red:Double(value>>16)/255,green:Double((value>>8)&255)/255,blue:Double(value&255)/255)}
let ink=oatColor(0x30251e),rust=oatColor(0xa74b22),quiet=oatColor(0x786555),cream=oatColor(0xfffaf2),sage=oatColor(0x377360)
let labels=["此刻","用量","问一问"]
func pct(_ v:Double)->String {v<0 ? "—":String(format:v.rounded()==v ? "%.0f%%":"%.1f%%",v)}
func meter(_ v:Double)->Color {v<0 ? quiet:v<=10 ? oatColor(0xb4352b):v<=25 ? rust:sage}

final class Model:ObservableObject {
    @Published var info:Info=[:]
    @Published var tab=0
    @Published var limits=Limits.read()
    @Published var events:[String]=[]
    @Published var book=Notebook.read()
    @Published var suggestion:Channel?
    @Published var routeError=""
    @Published var recommending=false
    func resetRoute(){suggestion=nil;routeError=""}
    @Published var channel=Notebook.read().channel
    @Published var continuous=false {didSet{if !continuous{turns=[]}}}
    @Published private(set) var turns:[Turn]=[]
    @Published private var previous:[Channel:String]=[:]
    var lastQuestion:String {previous[channel] ?? ""}
    var expanded:Bool {(pending && !recommending) || !reply.isEmpty}
    var hasHistory:Bool {channel == .deepseek && !turns.isEmpty}
    func clearChat(){
        guard !pending else{return}
        if channel == .deepseek {turns=[]}
        draft="";reply="";previous[channel]=nil
    }
    func sent(_ question:String){previous[channel]=question}
    func answered(_ question:String,_ answer:String){
        if channel == .deepseek && continuous {
            turns=Array((turns+[Turn(question:question,answer:answer)]).suffix(3))
        }
        draft="";reply=answer
    }
    func payload(_ text:String)->Data {
        if channel != .deepseek{return Data(text.utf8)}
        let history=continuous ? turns.map{["question":$0.question,"answer":$0.answer]}:[]
        return (try? JSONSerialization.data(withJSONObject:["text":text,"history":history])) ?? Data()
    }
    @Published var effort="off"
    @Published var drafts:[Channel:String]=[:]
    @Published private var replies:[Channel:String]=[:]
    var draft:String {
        get {drafts[channel] ?? ""}
        set {if channel == .smart && newValue != draft {resetRoute()};drafts[channel]=newValue}
    }
    var reply:String {
        get {replies[channel] ?? ""}
        set {replies[channel]=newValue}
    }
    var question:String {draft.trimmingCharacters(in:.whitespacesAndNewlines)}
    var canSendIgnoringQuota:Bool {
        if pending || relayBusy || question.unicodeScalars.count>3000{return false}
        switch channel {
        case .smart:return !question.isEmpty && suggestion==nil
        case .codex:return !question.isEmpty
        case .agy:return true
        case .deepseek:return !question.isEmpty
        }
    }
    var canSend:Bool {
        askGuard == nil && canSendIgnoringQuota
    }
    var hint:String {
        if relayBusy{return "任务接力中，请稍候"}
        if let reason=askGuard{return reason}
        if question.unicodeScalars.count>3000{return "最多 3000 字符"}
        switch channel {
        case .smart:return "DeepSeek 推荐 · API 计费"
        case .codex:return stale || n("left")<0 ? "等待额度记录":low ? "低额度保护已开启":"使用 Codex 额度"
        case .agy:return "本机 Antigravity"
        case .deepseek:return continuous ? "API 计费 · 带上 "+String(turns.count)+" 轮":"Flash · API 单独计费"
        }
    }
    @Published var relayBusy=false
    @Published var pending=false
    @Published var toast=""
    @Published var reduced=defaults.bool(forKey:"reduceMotion")
    func n(_ key:String)->Double{(info[key] as? NSNumber)?.doubleValue ?? -1}
    func str(_ key:String)->String{info[key] as? String ?? "—"}
    var stale:Bool{Date().timeIntervalSince1970-n("at")/1000>30}
    var working:Bool{!stale && n("working")>0}
    var low:Bool{(n("left")>=0 && n("left")<=Double(limits.codex)) || n("weekly")==0}
    var headline:String{
        if relayBusy{return "任务接力正在处理…"}
        if recommending{return "DeepSeek 正在推荐入口…"}
        if pending{return channel == .agy ? "正在打开 AGY…":channel.title+" 正在思考…"}
        if stale{return "等一等，正在连接…"}
        if low{return "额度不多了，先歇歇？"}
        if working{return "正在和 Codex 一起工作"}
        if str("agy")=="工作中"{return "AGY 正在工作"}
        if info["idle"] as? Bool==true{return "在这里等你回来"}
        return "准备好啦"}
    private static let clockFormatter:DateFormatter = {
        let f=DateFormatter();f.dateFormat="HH:mm";return f
    }()
    func record(_ s:String){
        events=Array(([Self.clockFormatter.string(from:Date())+"    "+s]+events).prefix(6))
    }
}
struct Hills: View {
    var body: some View {
        Canvas { ctx,size in draw(&ctx,size) }
    }
    func draw(_ ctx:inout GraphicsContext,_ size:CGSize){
            let w=size.width,h=size.height
            ctx.fill(Path(CGRect(origin:.zero,size:size)),with:.linearGradient(Gradient(colors:[oatColor(0xf9e5ca),oatColor(0xfff6df)]),startPoint:.zero,endPoint:CGPoint(x:0,y:h)))
            let sun=CGPoint(x:w*0.674,y:32)
            for (r,alpha) in [(27.0,0.13),(21.0,0.22),(15.0,0.92)] {
                ctx.fill(Path(ellipseIn:CGRect(x:sun.x-r,y:sun.y-r,width:r*2,height:r*2)),with:.color(oatColor(0xf8a254).opacity(alpha)))
            }
            for (i,color) in [0xf0c299,0xe2a278,0xbc7450].enumerated(){
                let phase=CGFloat(i)*2
                var p=Path();p.move(to:CGPoint(x:0,y:h))
                for j in 0...120 {
                    let f=CGFloat(j)/120
                    let wave:CGFloat=sin(11*f+phase)*6+cos(19*f-phase)*3
                    p.addLine(to:CGPoint(x:f*w,y:h-21-26*f+CGFloat(i)*15+wave))
                }
                p.addLine(to:CGPoint(x:w,y:h));p.closeSubpath();ctx.fill(p,with:.color(oatColor(color)))
            }
            for (x,y,k) in [(0.48,24.0,4.0),(0.53,32.0,3.0),(0.51,17.0,2.5)] {
                let cx=Double(w)*x
                var p=Path();p.move(to:CGPoint(x:cx-k,y:y));p.addQuadCurve(to:CGPoint(x:cx,y:y+2),control:CGPoint(x:cx-1,y:y));p.addQuadCurve(to:CGPoint(x:cx+k,y:y-1),control:CGPoint(x:cx+1,y:y-1))
                ctx.stroke(p,with:.color(quiet.opacity(0.75)),lineWidth:1)
            }
    }
}
struct Gauge:View {
    var title:String
    var value:Double
    var reset:String
    var body:some View{
        VStack(alignment:.leading,spacing:6){
            Text(title).font(.system(size:12,weight:.medium)).foregroundStyle(quiet)
            Text(pct(value)).font(.system(size:23,weight:.semibold,design:.rounded)).monospacedDigit()
            GeometryReader{g in
                Capsule().fill(oatColor(0xede3d5)).overlay(alignment:.leading){Capsule().fill(meter(value)).frame(width:g.size.width*max(0,value)/100)}
            }.frame(height:5)
            Text(reset).font(.system(size:11)).foregroundStyle(quiet).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
struct Board:View {
    @ObservedObject var m:Model
    @State private var confirmQuotaOverride=false
    func row(_ title:String,_ text:String,_ icon:String)->some View{
        HStack(spacing:9){
            Image(systemName:icon).frame(width:16).foregroundStyle(rust)
            Text(title).fontWeight(.medium)
            Spacer();Text(text).foregroundStyle(quiet).font(.system(size:12))
        }.frame(height:25)
    }
    var overview:some View {
        VStack(spacing:8){
            WorkflowStrip {pet.enterWorkflow($0)}
                .disabled(m.pending || m.relayBusy)
            HStack(spacing:22){
                Gauge(title:"5 小时剩余",value:m.n("left"),reset:m.str("reset"))
                Gauge(title:"本周剩余",value:m.n("weekly"),reset:m.str("next"))
            }
            Divider()
            VStack(spacing:3){
                row("Codex",m.stale ? "记录不可用":(m.working ? "生成中":"最近无活动")+" · 上下文 "+pct(m.n("ctx")),"terminal")
                row("Antigravity",m.str("agy"),"paperplane")
                row("DeepSeek",m.pending && m.channel == .deepseek ? "生成中":m.balanceSummary,"point.3.connected.trianglepath.dotted")
            }
            Divider()
            VStack(alignment:.leading,spacing:4){
                Text("最近动态").fontWeight(.semibold)
                ForEach(Array(m.events.prefix(2).enumerated()),id:\.offset){ e in
                    Text(e.element).font(.system(size:11.5)).monospacedDigit().foregroundStyle(quiet).lineLimit(1)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    var usage:some View{QuotaPage(m:m)}
    var ask:some View {
        VStack(alignment:.leading,spacing:9){
            Picker("选择服务",selection:$m.channel){
                ForEach(Channel.allCases,id:\.self){c in Text(c.title).tag(c)}
            }.labelsHidden().pickerStyle(.segmented).disabled(m.pending)
            HStack(spacing:3) {
                Text(m.channel == .smart ? "只发送当前草稿，推荐后由你确认转交。":m.channel == .agy ? "将提问交给桌面程序，在 AGY 内查看回复。":m.channel == .deepseek ? (m.continuous ? "最多带上最近 3 轮":"仅发送下方文字"):"只发送下方文字，不附带对话和文件。")
                if m.channel == .deepseek {
                    Spacer()
                    Picker("推理",selection:$m.effort){
                        Text("关闭").tag("off")
                        Text("低").tag("low")
                        Text("高").tag("high")
                        Text("最高").tag("max")
                    }.fixedSize().disabled(m.pending)
                }
            }.font(.system(size:12)).foregroundStyle(quiet)
            TextField(m.channel == .smart ? "描述你想完成的任务…":m.channel == .agy ? "输入问题，或留空直接打开 AGY":"想让我帮你想点什么？",text:$m.draft,axis:.vertical)
              .textFieldStyle(.plain).lineLimit(2...4).padding(11).background(Color.white,in:RoundedRectangle(cornerRadius:10))
              .disabled(m.pending).id(m.channel)
            HStack {
                Text(m.hint).font(.caption).foregroundStyle(quiet)
                Spacer()
                if m.pending {
                    if m.channel != .agy {Button("停止"){pet.stopAsk()}.buttonStyle(.bordered)}
                } else {
                    let overrideAsk = !m.canSend && m.canSendIgnoringQuota && m.askGuard != nil
                    Button(overrideAsk ? (m.channel == .smart ? "越过保护推荐":"越过保护发送") : (m.channel == .smart ? "获取推荐":m.channel.action)){
                        if m.canSend {pet.ask()}
                        else if defaults.bool(forKey:"vmRelaxedMode") {pet.ask(bypassQuota:true)}
                        else {confirmQuotaOverride=true}
                    }.buttonStyle(.borderedProminent).tint(rust).disabled(!m.canSendIgnoringQuota)
                }
            }
            Divider()
            if m.showRouter {SuggestionRow(m:m)}
            ScrollView{
                if m.channel != .smart && !m.pending && !m.reply.isEmpty {
                    MarkdownTextView(m.reply,fontSize:13,lineSpacing:3.5)
                } else {
                    Text(m.channel == .smart ? m.smartStatus:m.pending ? m.headline:m.reply.isEmpty ? (m.channel == .agy ? "妮夏不会读取 AGY 的回复。":"妮夏只在本次运行期间保留问答。"):m.reply)
                      .textSelection(.enabled).foregroundStyle(m.reply.isEmpty ? quiet:ink).frame(maxWidth:.infinity,alignment:.leading)
                }
            }
            if m.channel == .deepseek || (!m.pending && (!m.reply.isEmpty || !m.draft.isEmpty)) {
                HStack {
                    if !m.question.isEmpty || !m.reply.isEmpty {
                        Button("转入接力"){pet.showRelay(importText:m.question.isEmpty ? m.reply:m.draft)}
                            .help("优先带入当前草稿，草稿为空时带入回复，不发送").disabled(m.pending || m.relayBusy)
                    }
                    Button("清空"){m.clearChat()}.disabled(m.pending)
                    if m.channel == .deepseek {ContextToggle(m:m)}
                    Spacer()
                    if m.channel == .agy && !m.question.isEmpty {
                        Button("复制问题"){
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(m.question,forType:.string)
                            m.reply="已复制，可在 AGY 中粘贴。"
                        }
                    }
                }.foregroundStyle(rust)
            }
        }
    }
    var body:some View{
        VStack(spacing:0){
            ZStack(alignment:.topLeading){
                Hills()
                VStack(alignment:.leading,spacing:4){
                    Text("妮夏  Nixia").font(.system(size:20,weight:.semibold,design:.rounded))
                    Text(m.headline).font(.system(size:12)).lineLimit(1)
                }.padding(.leading,19).padding(.top,20)
                if let image=pet.headerImage {
                    Image(nsImage:image).resizable().scaledToFit().frame(width:87,height:87).offset(x:229,y:10)
                }
                HStack{Spacer();Button{pet.hideBoard()}label:{Image(systemName:"xmark").font(.system(size:11,weight:.semibold)).frame(width:23,height:23).background(Color.white.opacity(0.65),in:Circle())}.help("收起")}.padding(9)
            }.frame(height:93).clipped()
            HStack(spacing:22){
                ForEach(0..<3,id:\.self){idx in
                    Button{m.tab=idx;if idx==1{pet.requestQuota()}}label:{
                        Text(labels[idx]).font(.system(size:13,weight:m.tab==idx ? .semibold:.regular)).foregroundStyle(m.tab==idx ? rust:quiet)
                          .padding(.vertical,12).overlay(alignment:.bottom){if m.tab==idx{Capsule().fill(rust).frame(height:2)}}
                    }
                }
                Spacer()
                Button{pet.showRelay()}label:{Image(systemName:"rectangle.stack").foregroundStyle(m.relayBusy ? rust:quiet)}.help("任务中心")
                Button{pet.showNotebook()}label:{Image(systemName:"book.closed").foregroundStyle(m.tab==3 ? rust:quiet)}.help("本地记忆")
            }.padding(.horizontal,19)
            Divider()
            Group{if m.tab==0{overview}else if m.tab==1{usage}else if m.tab==3{MemoryPage(m:m,item:m.book)}else{ask}}
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(.horizontal,19).padding(.vertical,16)
        }.frame(width:350,height:476).background(cream).foregroundStyle(ink).font(.system(size:13))
          .buttonStyle(.plain).environment(\.colorScheme,.light).clipShape(RoundedRectangle(cornerRadius:19))
          .overlay(RoundedRectangle(cornerRadius:19).strokeBorder(oatColor(0xeadbc6),lineWidth:1))
          .alert("越过额度保护并发送？",isPresented:$confirmQuotaOverride){
              Button("确认越过并发送"){pet.ask(bypassQuota:true)}
              Button("取消",role:.cancel){}
          } message: {
              Text((m.askGuard ?? "额度保护中")+"\n\n确认后将忽略本次额度保护线直接发送。")
          }
    }
}

struct Heatmap: View {
    let data:[Double]
    func tile(_ index:Int,_ top:Double)->some View{
        let v:Double=data.indices.contains(index) ? data[index] : 0
        let day=Calendar.current.date(byAdding:.day,value:index-125,to:Date()) ?? Date()
        let fill:Color = v==0 ? oatColor(0xeee3d5) : rust.opacity(0.24+0.76*sqrt(v/top))
        let hint=day.formatted(date:.abbreviated,time:.omitted)+" · "+String(Int(v))+" Token"
        return RoundedRectangle(cornerRadius:3).fill(fill).frame(height:12).help(hint)
    }
    var body:some View{
        let top=max(1.0,data.max() ?? 1)
        return HStack(spacing:3) {
            ForEach(0..<18,id:\.self){ w in
                VStack(spacing:3){
                    ForEach(0..<7,id:\.self){ d in tile(w*7+d,top) }
                }
            }
        }
    }
}
