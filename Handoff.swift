import Foundation

enum Channel:String, CaseIterable {
    case smart, deepseek, codex, agy
    var title:String {
        switch self {
        case .smart: return "智能调度"
        case .codex: return "Codex"
        case .agy: return "AGY"
        case .deepseek: return "DeepSeek"
        }
    }
    var action:String {
        self == .smart ? "请 DeepSeek 推荐" : self == .agy ? "在 AGY 中打开" : "发送给 "+title
    }
}

enum Handoff {
    static let application=URL(fileURLWithPath:"/Applications/Antigravity.app")
    static func link(_ text:String) -> URL? {
        let safe=CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard !text.isEmpty,let encoded=text.addingPercentEncoding(withAllowedCharacters:safe) else{return nil}
        return URL(string:"antigravity://open?prompt="+encoded)
    }
}
