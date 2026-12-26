import SwiftUI
import AppKit
import WebKit

struct ResolvedFileLink:Equatable {
    let url:URL
    let lineRange:ClosedRange<Int>?
}

enum FileLinkResolver {
    private static let sensitiveRegex = try! NSRegularExpression(
        pattern:"(?:^|/)(?:\\.ssh(?:/|$)|\\.aws(?:/|$)|\\.gnupg(?:/|$)|\\.kube(?:/|$)|\\.dsh(?:/|$)|Library/Keychains(?:/|$)|Library/Application Support/Nixia(?:Public)?/tasks\\.sqlite(?:-[a-z]+)?$|\\.codex/auth\\.json$|\\.config/gh/hosts\\.yml$|\\.npmrc$|\\.netrc$|\\.git-credentials$|\\.zsh_history$|\\.bash_history$|\\.docker/config\\.json$|\\.pypirc$|\\.env(?:\\.(?!(?:example|sample|template|dist)(?=$|[\\s'\"`;|&)]))[^/\\s'\"`;|&)]+)?(?=$|[\\s'\"`;|&)])|secrets?\\.json$|credentials?(?:\\.(?:json|ya?ml|toml|ini|conf|txt|plist|xml|env))?(?=$|[\\s'\"`;|&)])|id_(?:rsa|ed25519|ecdsa)[^/]*$|[^/]*\\.(?:pem|key|p12|pfx|keystore|jks)$)",
        options:[.caseInsensitive]
    )
    private static let fragmentLineRegex = try! NSRegularExpression(
        pattern:"^L(\\d+)(?:-L?(\\d+))?$",
        options:[.caseInsensitive]
    )
    private static let suffixLineRegex = try! NSRegularExpression(
        pattern:"^(.*?)(?:#L(\\d+)(?:-L?(\\d+))?|:(\\d+)(?:-(\\d+)|:\\d+)?)$",
        options:[.caseInsensitive]
    )
    private static let actionPrefixes=["读取: ","写入: ","编辑: ","改动: ","Turbo: ","只读: ","目录: ","工具: "]

    static func isCoreProtected(_ path:String)->Bool {
        let normalized=path.replacingOccurrences(of:"\\",with:"/").lowercased()
        return normalized.range(of:#"(?:^|/)(?:library/application support/nixia(?:public)?/tasks\.sqlite(?:-[a-z]+)?|\.config/nixia/secrets\.json)$"#,options:.regularExpression) != nil
    }

    static func isSensitive(_ path:String)->Bool {
        let normalized=path.replacingOccurrences(of:"\\",with:"/")
        let range=NSRange(normalized.startIndex..<normalized.endIndex,in:normalized)
        return sensitiveRegex.firstMatch(in:normalized,options:[],range:range) != nil
    }

    private static func parseLineFragment(_ fragment:String?)->ClosedRange<Int>? {
        guard let fragment,!fragment.isEmpty else{return nil}
        let ns=NSRange(fragment.startIndex..<fragment.endIndex,in:fragment)
        guard let m=fragmentLineRegex.firstMatch(in:fragment,options:[],range:ns),
              let r1=Range(m.range(at:1),in:fragment),
              let start=Int(fragment[r1]),start>0 else{return nil}
        if m.range(at:2).location != NSNotFound,
           let r2=Range(m.range(at:2),in:fragment),
           let end=Int(fragment[r2]),end>=start {
            return start...end
        }
        return start...start
    }

    private static func splitPathAndLines(_ raw:String)->(path:String,lineRange:ClosedRange<Int>?) {
        let ns=NSRange(raw.startIndex..<raw.endIndex,in:raw)
        guard let m=suffixLineRegex.firstMatch(in:raw,options:[],range:ns),
              let pathRange=Range(m.range(at:1),in:raw) else{
            return (raw,nil)
        }
        let base=String(raw[pathRange])
        guard !base.isEmpty else{return (raw,nil)}
        if m.range(at:2).location != NSNotFound,
           let sRange=Range(m.range(at:2),in:raw),
           let start=Int(raw[sRange]),start>0 {
            if m.range(at:3).location != NSNotFound,
               let eRange=Range(m.range(at:3),in:raw),
               let end=Int(raw[eRange]),end>=start {
                return (base,start...end)
            }
            return (base,start...start)
        }
        if m.range(at:4).location != NSNotFound,
           let sRange=Range(m.range(at:4),in:raw),
           let start=Int(raw[sRange]),start>0 {
            if m.range(at:5).location != NSNotFound,
               let eRange=Range(m.range(at:5),in:raw),
               let end=Int(raw[eRange]),end>=start {
                return (base,start...end)
            }
            return (base,start...start)
        }
        return (raw,nil)
    }

    private static func stripPrefixes(_ raw:String)->String {
        var s=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        for prefix in actionPrefixes where s.hasPrefix(prefix) {
            s=String(s.dropFirst(prefix.count)).trimmingCharacters(in:.whitespacesAndNewlines)
            break
        }
        let verbs=["Read ","View ","Open ","List ","Reading ","Viewing "]
        for v in verbs where s.lowercased().hasPrefix(v.lowercased()) {
            s=String(s.dropFirst(v.count)).trimmingCharacters(in:.whitespacesAndNewlines)
            break
        }
        return s
    }

    static func decodeFileURL(_ url:URL,vmRelaxed:Bool=false)->ResolvedFileLink? {
        guard url.isFileURL else{return nil}
        let resolved=url.standardizedFileURL.resolvingSymlinksInPath()
        let path=resolved.path
        let home=NSHomeDirectory()
        let blocked=vmRelaxed ? isCoreProtected(path) : isSensitive(path)
        guard path != "/",(vmRelaxed || path != home),!blocked,
              FileManager.default.fileExists(atPath:path) else{return nil}
        return ResolvedFileLink(url:resolved,lineRange:parseLineFragment(url.fragment))
    }

    static func makeFileURL(_ resolved:ResolvedFileLink)->URL {
        var comps=URLComponents(url:resolved.url,resolvingAgainstBaseURL:false) ?? URLComponents()
        comps.scheme="file"
        comps.path=resolved.url.path
        if let range=resolved.lineRange {
            comps.fragment = range.lowerBound == range.upperBound
                ? "L\(range.lowerBound)"
                : "L\(range.lowerBound)-L\(range.upperBound)"
        }
        return comps.url ?? resolved.url
    }

    static func parseTarget(_ raw:String,workspace:String?,vmRelaxed:Bool=false)->ResolvedFileLink? {
        let s=stripPrefixes(raw)
        guard !s.isEmpty,s.count<=320,!s.contains("\n"),!s.contains("\r") else{return nil}
        if s.lowercased().hasPrefix("file://"),let url=URL(string:s) {
            return decodeFileURL(url,vmRelaxed:vmRelaxed)
        }
        let lower=s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") {
            return nil
        }
        let (pathPart,lineRange)=splitPathAndLines(s)
        var expanded=pathPart.trimmingCharacters(in:.whitespaces)
        guard !expanded.isEmpty else{return nil}
        if expanded.hasPrefix("~/") {
            expanded=NSHomeDirectory()+String(expanded.dropFirst(1))
        }
        let candidate:URL
        if expanded.hasPrefix("/") {
            candidate=URL(fileURLWithPath:expanded)
        } else if let ws=workspace,!ws.isEmpty {
            candidate=URL(fileURLWithPath:ws).appendingPathComponent(expanded)
        } else {
            return nil
        }
        let resolved=candidate.standardizedFileURL.resolvingSymlinksInPath()
        let full=resolved.path
        let home=NSHomeDirectory()
        let blocked=vmRelaxed ? isCoreProtected(full) : isSensitive(full)
        guard full != "/",(vmRelaxed || full != home),!blocked,
              FileManager.default.fileExists(atPath:full) else{return nil}
        return ResolvedFileLink(url:resolved,lineRange:lineRange)
    }
}
