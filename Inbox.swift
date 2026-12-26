import SwiftUI

struct WorkMail:Identifiable,Codable,Equatable {
    var id=UUID()
    var created=Date()
    var recipient:String
    var body:String
    var source:String?
    var excerpt:String
    var closed=false
    var prompt:String {
        guard !excerpt.isEmpty else{return body}
        return body+"\n\n以下为交接摘录，仅作参考，以本轮要求为准。\n"+(source ?? "")+"\n"+excerpt
    }
    var addressed:String {"@"+recipient+" "+prompt}
}

struct MailRow:Identifiable {
    let owner:UUID
    let title:String
    let mail:WorkMail
    let result:RelayStep?
    let prepared:Bool
    var id:UUID {mail.id}
    var delivered:Bool {result?.status == .received}
    var label:String {
        if mail.closed {return "已归档"}
        if prepared {return "待发送"}
        if delivered {return "待验收"}
        if result?.status == .running {return "处理中"}
        return result == nil ? "待处理":"待核对"
    }
}

extension Coordinator {
    var openMailCount:Int {
        guard !job.isSideChat else{return 0}
        var total=0
        for item in jobs where !item.isSideChat && (item.id==job.id || (job.workspaceID != nil && item.workspaceID==job.workspaceID)) {
            if let messages=item.mail {
                for msg in messages where !msg.closed {total+=1}
            }
        }
        return total
    }
    var mailRows:[MailRow] {
        guard !job.isSideChat else{return []}
        var rows:[MailRow]=[]
        for item in jobs where !item.isSideChat && (item.id==job.id || (job.workspaceID != nil && item.workspaceID==job.workspaceID)) {
            guard let messages=item.mail,!messages.isEmpty else{continue}
            var replies=[UUID:RelayStep]()
            for step in item.steps {
                if let id=step.plan.mailID {replies[id]=step}
            }
            let staged=item.id==job.id ? draft.mailID:item.draft.mailID
            for message in messages {
                rows.append(MailRow(owner:item.id,title:item.name,mail:message,result:replies[message.id],prepared:staged==message.id))
            }
        }
        return rows.sorted{$0.mail.created>$1.mail.created}
    }
    var activeMail:WorkMail? {
        guard let id=draft.mailID else{return nil}
        return job.mail?.first{$0.id==id && !$0.closed}
    }
    var validMail:Bool {
        draft.mailID==nil || (activeMail != nil && address?.member?.rawValue==activeMail?.recipient)
    }
    func cancelMailDraft(){
        guard editable,draft.mailID != nil else{return}
        var copy=job
        copy.draft=draft
        let edited=draft.text != activeMail?.addressed
        copy.draft.mailID=nil
        if !edited {copy.draft.text=""}
        if persist(copy){
            draft=copy.draft
            banner=edited ? "交接已退回，修改过的文字保留为普通草稿。":"已退回收件箱，没有发送。"
        }
    }
    func postMail(_ mail:WorkMail)->String? {
        guard editable,!job.isSideChat,["Astra","Neon","Helium","Flash"].contains(mail.recipient),
              !mail.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,mail.addressed.unicodeScalars.count<=3000 else{
            return "请检查收件人和正文，含摘录最多 3000 字。"
        }
        if let err=Address(mail.addressed)?.error {
            return "正文开头请勿直接使用 @（与收件人点名冲突）：\(err)"
        }
        var copy=job
        if copy.mail?.contains(where:{$0.id==mail.id})==true{return "这条留言已保存。"}
        copy.mail=(copy.mail ?? [])+[mail]
        copy.draft=draft
        copy.updated=Date()
        if copy.title.isEmpty {copy.title=draft.valid ? String(draft.clean.prefix(32)):"交接 · "+mail.recipient}
        return persist(copy) ? nil:"写入失败，留言未保存。"
    }
    func openMail(_ id:UUID,prepare:Bool)->String? {
        guard !isScan,let row=mailRows.first(where:{$0.id==id}),
              var owner=jobs.first(where:{$0.id==row.owner}),owner.queuedAt==nil,owner.id != active?.id else{return "任务在队列中或暂不可用。"}
        if prepare && isJobBusy(owner.id) {return "目标任务正在运行，请等待完成后再带入交接草稿。"}
        if owner.id != job.id {
            guard !hasPendingAttachments && (draft.text.isEmpty || saved || draft.valid) else{return "请先处理当前附件或草稿。"}
            autoSaveDraftIfNeeded()
            guard fault.isEmpty else{return fault}
        } else {owner.draft=draft}
        if prepare {
            guard !owner.finished && !row.mail.closed && !row.delivered && row.result?.status != .running else{return "请先重开任务或检查已有交付。"}
            if owner.draft.mailID != id {
                guard owner.draft.text.isEmpty && owner.draft.mailID==nil && !hasPendingAttachments && parkedAttachments[owner.id]==nil else{return "任务中已有草稿或附件，未覆盖。"}
                owner.draft.text=row.mail.addressed
                owner.draft.mailID=id
                owner.updated=Date()
                guard persist(owner) else{return "无法保存草稿。"}
            }
        }
        if owner.id != job.id {select(owner)} else {draft=owner.draft}
        if prepare {
            clearContext()
            banner="交接草稿已就绪。检查收件人、权限和材料后再发送。"
        } else if let step=row.result {shown=step.id}
        return nil
    }
    func archiveMail(_ id:UUID)->String? {
        guard !busy,let row=mailRows.first(where:{$0.id==id}),!row.prepared,
              var owner=jobs.first(where:{$0.id==row.owner}),!isJobBusy(owner.id),owner.id != active?.id,owner.queuedAt==nil,
              let i=owner.mail?.firstIndex(where:{$0.id==id}) else{return "请先处理草稿或等待任务完成。"}
        owner.mail?[i].closed.toggle()
        if owner.id==job.id {owner.draft=draft}
        return persist(owner) ? nil:"未能保存归档状态。"
    }
}

struct InboxPanel:View {
    @ObservedObject var desk:Coordinator
    @Environment(\.dismiss) private var dismiss
    @State private var writing=false
    @State private var archived=false
    @State private var filter="全部"
    @State private var recipient="Flash"
    @State private var note=""
    @State private var excerpt=""
    @State private var source:String?
    @State private var warning=""
    private let members=["Astra","Neon","Helium","Flash"]
    private var message:WorkMail {
        WorkMail(recipient:recipient,body:note.trimmingCharacters(in:.whitespacesAndNewlines),source:source,excerpt:excerpt.trimmingCharacters(in:.whitespacesAndNewlines))
    }
    private var rows:[MailRow] {
        desk.mailRows.filter{$0.mail.closed==archived && (filter=="全部" || $0.mail.recipient==filter)}
    }
    private func write(_ step:RelayStep?=nil,title:String="") {
        warning="";note="";source=nil;excerpt=""
        if let step {
            source=String(title.prefix(32))+" · "+step.recipientLabel
            excerpt=String((step.packet?.isEmpty==false ? step.packet ?? "":step.output).prefix(600))
            recipient=step.plan.runner == .deepseek ? "Astra":"Flash"
        }
        writing=true
    }
    private func open(_ row:MailRow,_ prepare:Bool) {
        if let error=desk.openMail(row.id,prepare:prepare){warning=error}
        else {dismiss()}
    }
    private func editor(_ title:String,_ value:Binding<String>,height:CGFloat)->some View {
        VStack(alignment:.leading,spacing:6){
            Text(title).font(.caption).foregroundStyle(quiet)
            TextEditor(text:value).font(.system(size:13)).scrollContentBackground(.hidden)
                .padding(8).frame(height:height).background(Color.white,in:RoundedRectangle(cornerRadius:10))
        }
    }
    private var compose:some View {
        VStack(alignment:.leading,spacing:11){
            Picker("交给",selection:$recipient){
                ForEach(members,id:\.self){Text("@"+$0).tag($0)}
            }.pickerStyle(.segmented)
            editor("希望对方完成什么？",$note,height:96)
            if let source {
                editor("交接摘录 · "+source+" · 可编辑",$excerpt,height:90)
                Button("移除摘录"){self.source=nil;excerpt=""}
            } else if let step=desk.step,step.status == .received || step.status == .note || step.status == .manual {
                Button("摘录选中步骤的前 600 字"){
                    let keep=note,who=recipient
                    write(step,title:desk.job.name)
                    note=keep;recipient=who
                }
            }
            Spacer()
            Text("留言保存在本机。带入草稿后仍需手动发送，使用任务原有权限和额度。")
                .font(.caption).foregroundStyle(quiet).fixedSize(horizontal:false,vertical:true)
            HStack{
                Text(String(message.addressed.unicodeScalars.count)+" / 3000").font(.caption).foregroundStyle(quiet)
                Spacer()
                Button("取消"){writing=false;warning=""}
                Button("放入收件箱"){
                    if let error=desk.postMail(message){warning=error}
                    else {writing=false;filter="全部";archived=false;warning=""}
                }.buttonStyle(WarmAction()).disabled(message.body.isEmpty || message.addressed.unicodeScalars.count>3000)
            }
        }
    }
    private func card(_ row:MailRow)->some View {
        VStack(alignment:.leading,spacing:7){
            HStack{
                Text("@"+row.mail.recipient).fontWeight(.semibold).foregroundStyle(rust)
                Text(row.title).lineLimit(1).foregroundStyle(quiet)
                Spacer()
                Text(row.label).foregroundStyle(sage).fontWeight(.medium)
            }
            Text(verbatim:row.mail.body).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            if !row.mail.excerpt.isEmpty {
                DisclosureGroup("摘录 · "+(row.mail.source ?? "交接材料")){
                    Text(verbatim:row.mail.excerpt).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                }.font(.caption).foregroundStyle(quiet)
            }
            if let step=row.result {
                Text(verbatim:step.output.isEmpty ? step.note:step.output).lineLimit(3).foregroundStyle(quiet)
            }
            HStack{
                Text(row.mail.created.formatted(.dateTime.month().day().hour().minute())).font(.caption).foregroundStyle(quiet)
                Spacer()
                if row.result != nil {Button("看结果"){open(row,false)}}
                if row.delivered && desk.editable {
                    Button("转交"){write(row.result,title:row.title)}
                }
                if !row.prepared {
                    Button(archived ? "恢复":row.delivered ? "验收归档":"归档"){
                        warning=desk.archiveMail(row.id) ?? ""
                    }
                }
                if !archived && !row.delivered {
                    Button(row.prepared ? "回到草稿":"带入草稿"){open(row,true)}.buttonStyle(WarmAction())
                }
            }.controlSize(.small)
        }.padding(12).background(Color.white,in:RoundedRectangle(cornerRadius:12))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                Label(writing ? "新交接":"成员收件箱",systemImage:"tray").font(.headline).foregroundStyle(rust)
                Text(desk.space?.name ?? "当前任务").lineLimit(1).foregroundStyle(quiet)
                Spacer()
                if !writing {
                    Button("写留言"){write()}.buttonStyle(WarmAction()).disabled(!desk.editable)
                    Button{dismiss()}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain).foregroundStyle(quiet)
                }
            }
            if writing {compose}
            else {
                HStack {
                    Picker("成员",selection:$filter){
                        ForEach(["全部"]+members,id:\.self){Text($0).tag($0)}
                    }.labelsHidden().pickerStyle(.segmented)
                    Toggle("归档",isOn:$archived).toggleStyle(.checkbox)
                }
                if rows.isEmpty {
                    Spacer()
                    Text(archived ? "还没有归档记录":"暂无交接。点「写留言」给成员留下任务，或摘录选中步骤。")
                        .foregroundStyle(quiet).frame(maxWidth:.infinity).multilineTextAlignment(.center)
                    Spacer()
                } else {
                    ScrollView{LazyVStack(spacing:9){ForEach(rows){row in card(row)}}}
                }
                Text("仅本地记录 · 带入草稿不会调用模型 · 转交到当前任务").font(.caption).foregroundStyle(quiet)
            }
            if !warning.isEmpty {Text(warning).font(.caption).foregroundStyle(rust)}
        }.font(.system(size:12.5)).frame(width:462,height:422).padding(18)
        .background(cream).foregroundStyle(ink).environment(\.colorScheme,.light)
    }
}
