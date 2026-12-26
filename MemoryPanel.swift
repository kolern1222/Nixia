import SwiftUI

struct MemoryPanel:View {
    @ObservedObject var desk:Coordinator
    let space:Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var memory:ProjectMemory
    @State private var enabled:Bool
    @State private var field:MemoryField = .goal
    @State private var error=""
    @State private var clear=false

    init(desk:Coordinator,space:Workspace){
        self.desk=desk
        self.space=space
        _memory=State(initialValue:space.memory ?? ProjectMemory())
        _enabled=State(initialValue:desk.includesMemory)
    }
    private var excerpt:String {
        guard let step=desk.step,[Outcome.received,.note,.manual,.paused].contains(step.status) else{return ""}
        let body=step.packet?.isEmpty == false ? step.packet ?? "" : step.output
        return String(body.trimmingCharacters(in:.whitespacesAndNewlines).prefix(260))
    }
    private func appendExcerpt(){
        let existing=memory[field]
        let n=desk.step.map{desk.stepIndex($0.id)} ?? 0
        let source="〔"+String(desk.job.name.prefix(24))+" · 第 "+String(n)+" 步〕"
        memory[field]=existing+(existing.isEmpty ? "":"\n")+source+"\n"+excerpt
    }
    private var editor:some View {
        VStack(alignment:.leading,spacing:9){
            Picker("栏目",selection:$field){
                ForEach(MemoryField.allCases){item in
                    Text(item.rawValue+(memory[item].isEmpty ? "":" ·")).tag(item)
                }
            }.labelsHidden().pickerStyle(.segmented)
            TextEditor(text:Binding(get:{memory[field]},set:{memory[field]=$0}))
                .id(field).font(.system(size:13)).scrollContentBackground(.hidden)
                .padding(9).frame(height:108).background(Color.white,in:RoundedRectangle(cornerRadius:10))
            HStack {
                Button("摘录选中步骤"){appendExcerpt()}.disabled(excerpt.isEmpty)
                    .help("将所选计划或回复的前 260 字加入当前栏目，编辑后再保存")
                Spacer()
                Text("仅保存确认过的内容").font(.caption).foregroundStyle(quiet)
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                Label("工程记忆",systemImage:"book.closed").font(.headline).foregroundStyle(rust)
                Text(space.name).lineLimit(1)
                Spacer()
                if let time=memory.updated {
                    Text("v"+String(memory.revision)+" · "+time.formatted(date:.abbreviated,time:.shortened))
                        .font(.caption).foregroundStyle(quiet)
                }
            }
            editor
            Divider()
            HStack{
                Text("共享内容预览").fontWeight(.medium)
                Spacer()
                Text(String(memory.text.utf16.count)+" / 1400").monospacedDigit().foregroundStyle(memory.valid ? quiet:rust)
            }
            ScrollView{
                Text(verbatim:memory.text.isEmpty ? "暂无记忆。保存后，工作区内的普通任务默认附带这份摘要。":memory.text)
                    .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            }.font(.system(size:12)).padding(10).frame(height:102).background(sage.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
            Toggle("本任务发送时附带工作区记忆",isOn:$enabled).toggleStyle(.checkbox)
            Text("保存会更新整个工作区。私聊和 AGY 桌面跳转不附带记忆。已排队或暂停的步骤沿用原快照，清空不会删除历史记录。")
                .font(.caption).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
            if !error.isEmpty {Text(error).font(.caption).foregroundStyle(rust)}
            HStack {
                Button("清空内容"){clear=true}.disabled(memory.text.isEmpty)
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("保存"){
                    if let message=desk.saveMemory(memory,workspace:space.id,enabled:enabled){error=message}
                    else {dismiss()}
                }.buttonStyle(WarmAction()).disabled(!memory.valid || desk.busy)
            }
        }.frame(width:440).padding(20).background(cream).foregroundStyle(ink)
        .environment(\.colorScheme,.light)
        .alert("清空五项内容？",isPresented:$clear){
            Button("取消",role:.cancel){}
            Button("清空",role:.destructive){memory.fields=[:]}
        }message:{Text("仍需点击保存才会更新工作区。")}
    }
}
