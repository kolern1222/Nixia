import Foundation

// @点名仅对本轮生效，绝不改写任务已保存的路由偏好。
enum Member:String,CaseIterable,Identifiable {
    case astra="Astra", neon="Neon", helium="Helium", flash="Flash"
    case lead="主控", design="设计", review="审阅", team="协作"
    var id:String {rawValue}
    func resolve(_ route:ProjectRoute)->Member {
        switch self {
        case .lead:return route.neonLead ? .neon:.astra
        case .design:return route.light ? .helium:.neon
        case .review:return route.heliumReview ? .helium:.flash
        default:return self
        }
    }
    func description(_ route:ProjectRoute)->String {
        switch self {
        case .astra:return "Codex"
        case .neon:return "AGY · 深入"
        case .helium:return "AGY · 快速"
        case .flash:return "DeepSeek API"
        case .team:return [route.design,route.review,route.lead].joined(separator:" → ")
        default:return resolve(route).rawValue
        }
    }
}
struct Address {
    let member:Member?
    let body:String
    let error:String?
    init?(_ input:String) {
        guard let first=input.first(where:{!$0.isWhitespace}),first=="@" || first=="＠" else{return nil}
        let clean=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.hasPrefix("@@") else{return nil}
        let tail=clean.dropFirst()
        let separators=CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"，,：:、"))
        let names=Member.allCases.map{($0.rawValue,$0)}+[("全体",Member.team),("Codex",.astra)]
        let match=names.first{ name,_ in
            guard tail.prefix(name.count).lowercased()==name.lowercased() else{return false}
            guard let c=tail.dropFirst(name.count).first else{return true}
            return c.isWhitespace || "，,：:、".contains(c) || (name.first?.isASCII==true && c.unicodeScalars.first.map{(0x3400...0x9FFF).contains($0.value)}==true)
        }
        member=match?.1
        if let match {
            body=String(tail.dropFirst(match.0.count).drop(while:{$0.unicodeScalars.allSatisfy{separators.contains($0)}}))
            if body.isEmpty {error="请补充本轮任务。"}
            else if body.hasPrefix("@") || body.hasPrefix("＠") {error="一次只点名一位。需要完整链路时请选择 @协作。"}
            else {error=nil}
        } else {
            body=String(tail.drop(while: {!$0.isWhitespace})).trimmingCharacters(in:.whitespacesAndNewlines)
            error="请选择成员。要按原文发送开头的 @，请写成 @@。"
        }
    }
}

extension Coordinator {
    var address:Address? { job.queuedAt == nil ? Address(draft.text):nil }
    var sendingParallel:Bool {parallelMode && address==nil}
    var addressError:String? {
        guard let address else{return nil}
        if address.member == .team && job.isSideChat {return "私聊只支持单个成员，请回主线发起协作。"}
        return address.error
    }
    func addressTo(_ member:Member?) {
        guard editable else{return}
        let body=address?.body ?? draft.text
        draft.text=(member.map{"@"+$0.rawValue+" "} ?? "")+body
        banner=""
    }
    var outgoing:Plan {
        guard let address,let member=address.member else{
            if draft.clean.hasPrefix("@@") {
                var escaped=draft
                escaped.text=String(draft.clean.dropFirst())
                return escaped
            }
            return draft
        }
        var plan=draft
        plan.text=address.body
        let chain=draft.chain
        plan.route=chain
        let target=member.resolve(chain)
        let runner:Runner
        var model=""
        switch target {
        case .astra:
            runner = .codex
            if draft.runner == .codex {model=draft.model}
        case .flash:
            runner = .deepseek
            model=Choice.flash.id
        case .neon,.helium:
            runner = .acp
            let suffix="-"+target.rawValue.lowercased()
            if draft.runner == runner && draft.model.lowercased().hasSuffix(suffix) {model=draft.model}
            else {
                model=choices(for:runner).first{$0.id.lowercased().hasSuffix(suffix)}?.id ?? "gemini"+suffix
            }
        case .team:runner = .brain
        default:return draft
        }
        if draft.runner != runner || (runner == .acp && model != draft.model) {plan.effort=""}
        plan.runner=runner
        plan.model=model
        return plan
    }
}
