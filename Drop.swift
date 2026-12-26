import AppKit

enum DraftFile {
    static let formats:Set<String>=["txt","md","swift","py","rs","ts","js","mjs","css","html","go","java","c","cpp","h","toml","yaml","yml","json","csv"]
    static func read(_ url:URL) -> Result<String,Failure> {
        guard !url.lastPathComponent.hasPrefix("."),formats.contains(url.pathExtension.lowercased()),
              let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isRegularFile==true,info.isSymbolicLink != true else{return .failure(.format)}
        guard let bytes=info.fileSize,bytes<=12000 else{return .failure(.length)}
        guard let data=BoundedFile.read(url,limit:12000),!data.contains(0),
              let raw=String(data:data,encoding:.utf8) else{return .failure(.format)}
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if text.isEmpty{return .failure(.empty)}
        guard text.unicodeScalars.count<=3000 else{return .failure(.length)}
        return .success(text)
    }
    enum Failure:String,Error {
        case format="请拖入一个 UTF-8 文本或代码文件"
        case empty="文件内容为空"
        case length="文件太长，请选取不超过 3000 字符的片段"
    }
}

extension Sprite {
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {
        guard !pet.m.pending,sender.draggingPasteboard.canReadObject(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) else{return []}
        setFace(Pose.wave)
        return .copy
    }
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        guard !pet.m.pending,
              let files=sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],
              files.count==1 else{return false}
        switch DraftFile.read(files[0]) {
        case .success(let text):pet.review(text);return true
        case .failure(let error):pet.note(error.rawValue);return false
        }
    }
}

extension Pet {
    func review(_ text:String){
        let menu=NSMenu()
        menu.addItem(withTitle:"仅放入草稿，确认后发送",action:nil,keyEquivalent:"")
        for channel in Channel.allCases {
            let item=menu.addItem(withTitle:channel.title,action:#selector(acceptDrop(_:)),keyEquivalent:"")
            item.representedObject=(channel,text)
            item.target=self
        }
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:window.frame.height),in:sprite)
    }
    @objc func acceptDrop(_ item:NSMenuItem) {
        guard !m.pending,let (channel,text)=item.representedObject as? (Channel,String) else{return}
        m.channel=channel;m.tab=2;showBoard()
        let draft=m.draft.isEmpty ? text:m.draft+"\n"+text
        guard draft.unicodeScalars.count<=3000 else{
            m.record("草稿空间不足，未添加文件");NSSound.beep();return
        }
        m.draft=draft
    }
}
