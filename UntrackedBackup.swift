import Foundation
import CryptoKit

// Content-addressed files are kept out of Git and out of the task payload.
struct UntrackedBackup:Codable,Equatable {
    let digest:String
    let mode:Int
    private static let limit=2*1024*1024
    private static let lock=NSLock()
    private static var folder:URL {
        if let root=ProcessInfo.processInfo.environment["NIXIA_WORKTREE_ROOT"],!root.isEmpty {
            return URL(fileURLWithPath:root).deletingLastPathComponent().appendingPathComponent("UntrackedBackup")
        }
        return Ledger.folder.appendingPathComponent("UntrackedBackup")
    }
    private static func hash(_ bytes:Data)->String {
        SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()
    }
    static func target(_ path:String,in root:URL)->URL? {
        guard !path.isEmpty,!path.hasPrefix("/"),!path.split(separator:"/").contains("..") else{return nil}
        let url=root.appendingPathComponent(path)
        let parent=url.deletingLastPathComponent()
        guard parent.standardizedFileURL.path==parent.resolvingSymlinksInPath().path else{return nil}
        return url
    }
    private static func remainingSpace(in directory:URL)->Int {
        var failed=false
        guard let items=FileManager.default.enumerator(at:directory,
            includingPropertiesForKeys:[.fileSizeKey],options:[.skipsSubdirectoryDescendants],
            errorHandler:{_,_ in failed=true;return false}) else{return 0}
        var free=128*1024*1024
        for case let item as URL in items {
            guard let values=try? item.resourceValues(forKeys:[.fileSizeKey]),
                  let size=values.fileSize else{return 0}
            let cost=max(4096,size)
            if cost>free {return 0}
            free-=cost
            if free<4096 {return 0}
        }
        return failed ? 0:free
    }
    static func capture(_ paths:[String],root:URL)->[String:Self] {
        captureReport(paths,root:root).items
    }
    static func captureReport(_ paths:[String],root:URL)->(items:[String:Self],full:Bool) {
        guard !paths.isEmpty else{return ([:],false)}
        var full=false
        let root=root.standardizedFileURL.resolvingSymlinksInPath()
        lock.lock();defer{lock.unlock()}
        let fm=FileManager.default,dir=folder
        var result=[String:Self]()
        do{
            try fm.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            var free=remainingSpace(in:dir)
            var budget=8*1024*1024
            for path in paths {
                guard let url=target(path,in:root),!FileLinkResolver.isSensitive(url.path),
                      !url.path.hasPrefix(Ledger.folder.path+"/"),
                      let attrs=try? fm.attributesOfItem(atPath:url.path),
                      attrs[.type] as? FileAttributeType == .typeRegular,
                      let size=attrs[.size] as? NSNumber,size.intValue<=limit else{continue}
                guard size.intValue<=budget else{full=true;continue}
                guard let data=BoundedFile.read(url,limit:size.intValue),data.count==size.intValue else{continue}
                let key=hash(data),file=dir.appendingPathComponent(key)
                if fm.fileExists(atPath:file.path) {
                    guard let stored=try? file.resourceValues(forKeys:[.fileSizeKey]),
                          stored.fileSize==data.count,(BoundedFile.read(file,limit:data.count))==data else{continue}
                } else {
                    let cost=max(4096,data.count)
                    guard cost<=free else{full=true;continue}
                    do {
                        try data.write(to:file,options:.atomic)
                        free-=cost
                        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
                    } catch {continue}
                }
                budget-=data.count
                result[path]=Self(digest:key,mode:(attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o600)
            }
        }catch{return (result,full)}
        return (result,full)
    }
    func verifiedData()->Data? {
        guard digest.count==64,digest.allSatisfy({$0.isHexDigit}),
              let data=BoundedFile.read(Self.folder.appendingPathComponent(digest),limit:Self.limit),
              data.count<=Self.limit,Self.hash(data)==digest else{return nil}
        return data
    }
}
