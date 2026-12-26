import SwiftUI
import AppKit

extension Model {
    var showRouter:Bool {channel == .smart && (suggestion != nil || !routeError.isEmpty)}
    var routeChoices:[Channel] {
        var choices:[Channel]=[]
        if guardReason(.codex)==nil{choices.append(.codex)}
        if guardReason(.acp)==nil{choices.append(.agy)}
        if guardReason(.deepseek)==nil{choices.append(.deepseek)}
        return choices
    }
    var smartStatus:String {
        if recommending{return headline}
        if !routeError.isEmpty{return routeError}
        if suggestion != nil{return "原稿会留在这里。修改后，可重新获取推荐。"}
        let names=routeChoices.map{$0.title}.joined(separator:"、")
        return "可推荐 "+names+"。已排除触发额度保护的入口，只推荐，不自动发送。"
    }
    var pocketHeight:CGFloat {(expanded ? 346:187)+(showRouter ? 35:0)}
    func stageDraft(_ target:Channel)->Bool {
        guard !pending,!question.isEmpty,channel == .smart,target != .smart else{return false}
        let source=draft
        guard (drafts[target] ?? "").isEmpty || drafts[target]==source else{return false}
        drafts[target]=source
        channel=target
        return true
    }
}

struct SuggestionRow:View {
    @ObservedObject var m:Model
    @State private var clash=false
    var body:some View {
        HStack(spacing:5){
            Image(systemName:"arrow.triangle.branch")
            if let target=m.suggestion {
                Text("推荐 "+target.title)
                Spacer()
                if !m.routeChoices.contains(target){
                    Button("额度变化 · 重新选择"){m.resetRoute()}
                }else if target == .codex {
                    Button("复制并打开 Codex"){pet.copyForCodex()}
                } else {
                    Button("转到 "+target.title+" 草稿"){clash = !m.stageDraft(target)}
                }
            } else {
                Text(m.routeError).lineLimit(1).help(m.routeError)
                Spacer()
            }
        }.font(.system(size:11.5)).foregroundStyle(rust).padding(.horizontal,9)
        .frame(height:26).background(oatColor(0xfae9d7),in:RoundedRectangle(cornerRadius:9))
        .alert("目标入口已有草稿",isPresented:$clash){Button("知道了",role:.cancel){}}message:{Text("已保留两边的内容。可以从顶部切换入口，先处理已有草稿。")}
    }
}

extension Pet {
    func copyForCodex(_ plan:String?=nil,neon:Bool=false){
        let payload=plan.map{"以下是待核对的工程计划，按本项目授权范围执行。若与原始约束冲突请暂停。\n\n"+$0} ?? m.question
        let url=neon ? Handoff.application:URL(fileURLWithPath:"/Applications/ChatGPT.app")
        guard !m.pending,!payload.isEmpty,Bundle(url:url)?.bundleIdentifier==(neon ? "com.google.antigravity":"com.openai.codex") else{
            let error=NSAlert();error.messageText="目标应用不可用或正忙，草稿已保留。";error.runModal();return
        }
        let pasteboard=NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(payload,forType:.string) else{NSSound.beep();return}
        hideBoard()
        launchDesktop(url)
        note(neon ? "已复制，在 AGY 原项目选择 Neon 后粘贴":"已复制，按 ⌘V 粘贴到 Codex")
    }
}

struct WorkflowStrip:View {
    var active:Runner?=nil
    var allowBrain=true
    let select:(Runner)->Void
    @State private var hover:Runner?
    private var targets:[Runner] {allowBrain ? [.brain,.dsh,.codex,.acp]:[.dsh,.codex,.acp]}
    var body:some View {
        HStack(spacing:2){
            ForEach(targets,id:\.self){target in
                let selected=active==target
                let title=target == .brain ? "协作":target == .acp ? "AGY":target.label
                let fullTitle=target == .brain ? "Brain 协作":title
                Button{select(target)}label:{
                    HStack(spacing:4){
                        if target == .brain {Image(systemName:"person.2.fill").font(.system(size:10))}
                        Text(title).font(.system(size:11.5,weight:.semibold,design:.rounded))
                    }.lineLimit(1).fixedSize()
                    .foregroundStyle(selected ? rust:target == .brain ? sage:ink.opacity(0.79))
                    .frame(minWidth:target == .brain ? 62:44,maxWidth:.infinity).frame(height:24)
                    .background(selected ? Color.white:hover==target ? Color.white.opacity(0.58):Color.clear,in:Capsule())
                    .contentShape(Capsule())
                }.buttonStyle(.plain).onHover{hover=$0 ? target:nil}
                    .accessibilityLabel(fullTitle+" 工作流").accessibilityAddTraits(selected ? .isSelected:[])
                    .help("切换至 "+fullTitle+" 工作流，保留草稿，不发送")
            }
        }.padding(2).background(oatColor(0xf2e6d9),in:Capsule())
    }
}
