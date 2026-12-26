import SwiftUI
import AppKit

// 仅显式保存的偏好会跨重启保留，草稿、回复与连聊上下文只留在内存中。
struct Notebook: Codable, Equatable {
    var name = ""
    var folder = ""
    var provider = "smart"
    var breaks = false
    var minutes = 90
    static let key = "nixia.notebook.v1"
    static func read(_ store:UserDefaults = .standard) -> Notebook {
        guard let data=store.data(forKey:key), let item=try? JSONDecoder().decode(Self.self,from:data) else{return Self()}
        return item
    }
    func save(_ store:UserDefaults = .standard) {
        if self == Self() {store.removeObject(forKey:Self.key)}
        else if let data=try? JSONEncoder().encode(self){store.set(data,forKey:Self.key)}
    }
    var channel:Channel {Channel(rawValue:provider) ?? .smart}
    var greeting:String {name.isEmpty ? "今天想聊点什么？":name+"，我在呢。"}
}

struct Turn {
    let question:String
    let answer:String
}

struct Pocket:View {
    @ObservedObject var m:Model
    @State private var confirmQuotaOverride=false
    var body:some View {
        VStack(spacing:9) {
            HStack(spacing:9) {
                Button{pet.menu(fromPocket:true)}label:{
                    Image(systemName:"ellipsis.circle").font(.system(size:16,weight:.medium))
                        .foregroundStyle(rust).frame(width:23,height:24).contentShape(Rectangle())
                }.help("桌宠菜单").accessibilityLabel("桌宠菜单")
                Text("妮夏").font(.system(size:14,weight:.semibold))
                Menu {
                    ForEach(Channel.allCases,id:\.self){c in
                        Button {m.channel=c} label:{
                            if c==m.channel {Label(c.title,systemImage:"checkmark")} else {Text(c.title)}
                        }
                    }
                } label:{HStack(spacing:4){Text(m.channel.title);Image(systemName:"chevron.down").font(.system(size:9))}.padding(.horizontal,8).padding(.vertical,4).background(oatColor(0xf8e7d4),in:Capsule())}
                  .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(m.pending)
                Spacer()
                Button{pet.showRelay()}label:{Image(systemName:"rectangle.stack")}.help("任务中心")
                Button{pet.showNotebook()}label:{Image(systemName:"book.closed")}.help("本地记忆")
                Button{m.tab=2;pet.showBoard()}label:{Image(systemName:"arrow.up.left.and.arrow.down.right")}.help("展开问答")
                Button{pet.hideBoard()}label:{Image(systemName:"xmark")}.help("收起")
            }.foregroundStyle(ink).frame(height:24)
            WorkflowStrip {pet.enterWorkflow($0,carryPocket:true)}
                .disabled(m.pending || m.relayBusy)
            if m.expanded {
                ScrollView {
                    VStack(alignment:.leading,spacing:7) {
                        if !m.lastQuestion.isEmpty {
                            Text(m.lastQuestion).lineLimit(2).foregroundStyle(quiet).font(.system(size:11))
                            Divider()
                        }
                        if !m.pending && !m.reply.isEmpty {
                            MarkdownTextView(m.reply,fontSize:12.5,lineSpacing:3)
                        } else {
                            Text(m.pending ? m.headline:m.reply).textSelection(.enabled).lineSpacing(3)
                                .frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }
                }.id(m.reply).frame(height:150)
            }
            if m.showRouter {SuggestionRow(m:m)}
            HStack(alignment:.bottom,spacing:5){
                TextField(m.channel == .smart ? "想做什么？点右侧按钮获取推荐":m.channel == .agy ? "可留空，直接打开 AGY":m.book.greeting,text:$m.draft,axis:.vertical)
                    .textFieldStyle(.plain).lineLimit(2...2).frame(maxWidth:.infinity,alignment:.leading)
                    .disabled(m.pending).id(m.channel)
                let overrideAsk = !m.canSend && m.canSendIgnoringQuota && m.askGuard != nil
                Button{
                    if m.pending {pet.stopAsk()}
                    else if m.canSend {pet.ask()}
                    else if overrideAsk {
                        if defaults.bool(forKey:"vmRelaxedMode") {pet.ask(bypassQuota:true)}
                        else {confirmQuotaOverride=true}
                    }
                }label:{
                    Image(systemName:m.pending ? "stop.fill":m.channel == .smart ? "arrow.triangle.branch":m.channel == .agy ? "arrow.up.right":"arrow.up")
                        .font(.system(size:14,weight:.bold)).foregroundStyle(.white)
                        .frame(width:30,height:30).background(m.pending || m.canSendIgnoringQuota ? rust:oatColor(0xd8bba4),in:Circle())
                }.disabled(m.pending ? m.channel == .agy : !m.canSendIgnoringQuota)
                 .help(m.pending ? "停止等待":overrideAsk ? "越过保护发送":m.channel.action)
                 .accessibilityLabel(m.pending ? "停止等待":overrideAsk ? "越过保护发送":m.channel.action)
                 .keyboardShortcut(.return,modifiers:.command)
            }.padding(10).frame(height:61).background(.white,in:RoundedRectangle(cornerRadius:12))
              .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(oatColor(0xefdfcf)))
            HStack(spacing:6){
                Text(m.hint).lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                if m.channel == .deepseek {ContextToggle(m:m)}
                if !m.pending && (m.expanded || !m.draft.isEmpty || m.hasHistory){
                    Button{m.clearChat()} label:{Image(systemName:"trash")}.help("清空当前对话")
                }
            }.foregroundStyle(quiet).font(.system(size:11)).frame(height:18)
        }
        .font(.system(size:13)).foregroundStyle(ink).padding(.horizontal,15)
        .frame(width:322,height:m.pocketHeight)
        .background(LinearGradient(colors:[oatColor(0xfff2df),cream],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:20))
        .overlay(RoundedRectangle(cornerRadius:20).strokeBorder(oatColor(0xe6cdb5)))
        .buttonStyle(.plain).environment(\.colorScheme,.light)
        .onChange(of:m.pocketHeight){_,_ in pet.fitPocket()}
        .alert("越过额度保护并发送？",isPresented:$confirmQuotaOverride){
            Button("确认越过并发送"){pet.ask(bypassQuota:true)}
            Button("取消",role:.cancel){}
        } message: {
            Text((m.askGuard ?? "额度保护中")+"\n\n确认后将忽略本次额度保护线直接发送。")
        }
    }
}

struct ContextToggle:View {
    @ObservedObject var m:Model
    var body:some View {
        Toggle("连聊",isOn:$m.continuous).toggleStyle(.switch).controlSize(.mini).fixedSize()
            .help("开启后发送本次连聊最近 3 轮，关闭即清除上下文").disabled(m.pending)
    }
}

struct MemoryPage:View {
    @ObservedObject var m:Model
    @State var item:Notebook
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label("本地记忆",systemImage:"book.closed").font(.system(size:16,weight:.semibold))
                Spacer()
                Button("返回"){m.tab=0}
            }
            TextField("怎么称呼你？",text:$item.name).textFieldStyle(.roundedBorder)
            Picker("默认入口",selection:$item.provider){
                ForEach(Channel.allCases,id:\.self){c in Text(c.title).tag(c.rawValue)}
            }.pickerStyle(.menu)
            HStack{
                Button("常用项目…"){
                    let panel=NSOpenPanel()
                    panel.canChooseDirectories=true;panel.canChooseFiles=false
                    panel.begin{resp in
                        if resp == .OK,let folder=panel.url{item.folder=folder.path}
                    }
                }.buttonStyle(.bordered)
                if !item.folder.isEmpty {
                    Button(URL(fileURLWithPath:item.folder).lastPathComponent){NSWorkspace.shared.open(URL(fileURLWithPath:item.folder))}.lineLimit(1).help(item.folder)
                    Spacer()
                    Button{item.folder=""}label:{Image(systemName:"minus.circle")}
                }
            }
            HStack {
                Toggle("休息提醒",isOn:$item.breaks).toggleStyle(.switch).controlSize(.small)
                Picker("间隔",selection:$item.minutes) {
                    ForEach([30,60,90,120],id:\.self){v in Text("\(v) 分钟").tag(v)}
                }.labelsHidden().disabled(!item.breaks)
            }
            Text("只记住这里的设置，不发给模型。聊天记录不写入妮夏的本地记忆。").font(.caption).foregroundStyle(quiet)
            HStack {
                Button("清除记忆"){item=Notebook();pet.saveBook(item)}.foregroundStyle(rust)
                Spacer()
                Button("保存"){pet.saveBook(item)}.buttonStyle(.borderedProminent).tint(rust)
            }
        }
    }
}
