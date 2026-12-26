import AppKit
import ServiceManagement

struct Residency {
    var follows:Bool
    var attached=false
    enum Action {case show,hide,quit}
    mutating func action(hostHidden:Bool?)->Action {
        guard follows else{attached=false;return .show}
        guard let hidden=hostHidden else{return attached ? .quit:.show}
        attached=true
        return hidden ? .hide:.show
    }
}

extension Pet {
    func syncHost()->Bool {
        guard residency.follows else{return true}
        switch residency.action(hostHidden:activeHost()?.isHidden) {
        case .quit:app.terminate(nil);return false
        case .hide:
            if window.isVisible {window.orderOut(nil);hideBoard()}
            return false
        case .show:
            if !window.isVisible{window.orderFrontRegardless()}
            return true
        }
    }
    func launchDesktop(_ url:URL) {
        NSWorkspace.shared.openApplication(at:url,configuration:NSWorkspace.OpenConfiguration()){run,error in
            if run==nil || error != nil {
                DispatchQueue.main.async {self.note("未能启动 "+url.lastPathComponent)}
            }
        }
    }
    func toggleLogin() {
        let service=SMAppService.mainApp
        do {
            if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
                note("已关闭登录时启动")
            } else {
                try service.register()
                if service.status == .requiresApproval {SMAppService.openSystemSettingsLoginItems()}
                else {note("已开启登录时启动")}
            }
        } catch {
            let alert=NSAlert()
            alert.messageText="登录项未能更新"
            alert.informativeText=error.localizedDescription
            alert.addButton(withTitle:"打开登录项设置")
            alert.addButton(withTitle:"关闭")
            if alert.runModal() == .alertFirstButtonReturn {SMAppService.openSystemSettingsLoginItems()}
        }
    }
    func residencyMenu(_ menu:NSMenu) {
        let group=NSMenuItem(title:"常驻与启动",action:nil,keyEquivalent:"")
        let sub=NSMenu()
        func add(_ title:String,_ id:Int,_ on:Bool=false){
            let row=sub.addItem(withTitle:title,action:#selector(choose(_:)),keyEquivalent:"")
            row.tag=id;row.target=self;row.state=on ? .on:.off
        }
        add("独立常驻",20,!residency.follows)
        add("跟随 Codex 隐藏和退出",21,residency.follows)
        sub.addItem(.separator())
        let status=SMAppService.mainApp.status
        add(status == .requiresApproval ? "登录时启动（待批准）":"登录时启动",22,status == .enabled || status == .requiresApproval)
        if status == .requiresApproval {add("打开登录项设置…",25)}
        group.submenu=sub;menu.addItem(group)
    }
    func settingsForLogin(){SMAppService.openSystemSettingsLoginItems()}
}
