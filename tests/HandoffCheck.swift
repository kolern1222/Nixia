import AppKit
@main struct Check {
    static func main() {
        let app=Handoff.application
        precondition(Bundle(url:app)?.bundleIdentifier=="com.google.antigravity")
        for input in ["中文 #&a=1+2?%= 😀\n换行", "a&prompt=injection",String(repeating:"龙",count:3000)] {
            let link=Handoff.link(input)!
            let parts=URLComponents(url:link,resolvingAgainstBaseURL:false)!
            precondition(parts.scheme=="antigravity" && parts.host=="open")
            precondition(parts.queryItems==[URLQueryItem(name:"prompt",value:input)])
            precondition(!link.absoluteString.contains("+"))
            precondition(NSWorkspace.shared.urlsForApplications(toOpen:link).contains(where:{$0.path==app.path}))
        }
        print("Registered Antigravity handler and URL round trips OK")
    }
}
