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
    static func capture(_ paths:[String],root:URL)->[String:Self] {
        guard !paths.isEmpty else{return [:]}
        let root=root.standardizedFileURL.resolvingSymlinksInPath()
        lock.lock();defer{lock.unlock()}
        let fm=FileManager.default,dir=folder
        var result=[String:Self]()
        do{
            try fm.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let existing=try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.fileSizeKey])
            var free=128*1024*1024
            for item in existing {free-=max(4096,try item.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)}
            var budget=8*1024*1024
            for path in paths {
                guard let url=target(path,in:root),!FileLinkResolver.isSensitive(url.path),
                      !url.path.hasPrefix(Ledger.folder.path+"/"),
                      let attrs=try? fm.attributesOfItem(atPath:url.path),
                      attrs[.type] as? FileAttributeType == .typeRegular,
                      let size=attrs[.size] as? NSNumber,size.intValue<=min(limit,budget),
                      let data=try? Data(contentsOf:url),data.count==size.intValue else{continue}
                let key=hash(data),file=dir.appendingPathComponent(key)
                budget-=data.count
                if !fm.fileExists(atPath:file.path) {
                    let cost=max(4096,data.count)
                    guard cost<=free else{continue}
                    try data.write(to:file,options:.atomic)
                    try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
                    free-=cost
                }
                result[path]=Self(digest:key,mode:(attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o600)
            }
        }catch{return result}
        return result
    }
    func verifiedData()->Data? {
        guard digest.count==64,digest.allSatisfy({$0.isHexDigit}),
              let data=try? Data(contentsOf:Self.folder.appendingPathComponent(digest)),
              data.count<=Self.limit,Self.hash(data)==digest else{return nil}
        return data
    }
}
