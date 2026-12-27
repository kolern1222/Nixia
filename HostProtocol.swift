import Foundation

struct FileReadEvent:Decodable {
    var path:String
    var bytes:Int?
}

struct StageEvent:Decodable {
    var id:String
    var index:Int?
    var total:Int?
    var title:String?
    var role:String?
    var model:String?
    var effort:String?
    var status:String?
    var startedAt:Double?
    var endedAt:Double?
    var elapsedMs:Int?
    var inputChars:Int?
    var inputPreview:String?
    var refs:[String]?
    var output:String?
    var verdict:String?
    var error:String?
}

struct HostEvent:Decodable {
    var nativeSession:NativeSession?
    var usage:InputUsage?
    var phase:String?
    var delta:String?
    var stageId:String?
    var stage:StageEvent?
    var fileRead:FileReadEvent?
    var filesRead:[String]?
    var toolEvent:ToolTrace?
    var toolTraces:[ToolTrace]?
    var payloadPreview:String?
    var inputChars:Int?
    var error:String?
    var elapsedMs:Int?
    var packet:String?
    var verdict:String?
    var executed:Bool?
    var verifyVerdict:String?
    var verifyIssues:[String]?
    var paused:Bool?
    var pausedAfterStage:Int?
    var stageCriteria:String?
    var stageProposal:String?
    var stages:[StageTrace]?
    var model:String?
    var models:[Choice]?
    var done:Bool?
    var text:String?
}

struct ResumePayload:Encodable {
    var afterStage:Int
    var criteria:String?
    var proposal:String?
    var packet:String?
    var stages:[StageTrace]?
    var reviseFeedback:String?=nil
}

struct ContextItemPayload:Codable,Equatable {
    var speaker:String
    var label:String
    var text:String
    var isMemory:Bool?
}

struct FileItemPayload:Encodable {
    var path:String
    var content:String
}

struct HostRequest:Encodable {
    var dsTokens:String
    var codexFloor:String
    var action:String
    var kind:String
    var model:String
    var reviewer:String
    var lead:String?
    var leadEffort:String?=nil
    var autoExecute:Bool?
    var verifyDelivery:Bool?=nil
    var preSnapshotRef:String?=nil
    var effort:String
    var text:String
    var context:[ContextItemPayload]?
    var files:[FileItemPayload]?
    var images:[ImageItemPayload]?
    var workspacePath:String?
    var allowWorkspaceRead:Bool?
    var workspaceMode:String?
    var fullNative:Bool?=nil
    var vmRelaxed:Bool?=nil
    var stopAfterStage:Int?
    var resume:ResumePayload?
    var native:Bool?
    var priorSession:NativeSession?
    var bypassQuota:Bool?=nil
}

// Value snapshots travel with valid events. The reader owns the counters; a
// malformed line does not enqueue work on the UI thread or copy its contents.
struct HostDropSummary {
    var decode=0,oversized=0
    var diagnostic:String? {
        guard decode != 0 || oversized != 0 else{return nil}
        return "连接数据异常：解码失败 \(decode) 条，未完成记录过大 \(oversized) 条。"
    }
    func annotate(_ message:String)->String {
        diagnostic.map{message+" "+$0} ?? message
    }
    func log(_ invocation:String) {
        if decode != 0 || oversized != 0 {
            HostErrorLog.append("dropped host events \(invocation) decode=\(decode) oversized=\(oversized)")
        }
    }
}

// One instance per host invocation. Only the unfinished record crosses reads.
enum HostEventReader {
    @discardableResult
    static func read(_ file:FileHandle,process:Process,limit:Int,receive:(HostEvent,HostDropSummary)->Void)->HostDropSummary {
        var dropped=HostDropSummary()
        let decoder=JSONDecoder()
        var pending=Data()
        func deliver(_ line:Data){
            guard !line.isEmpty else{return}
            if let event=try? decoder.decode(HostEvent.self,from:line) {receive(event,dropped)}
            else {dropped.decode+=1}
        }
        ProcessOutput.pump(process,files:[file]){_,bytes in
            let chunk=Data(bytes)
            var start=chunk.startIndex
            for end in chunk.indices where chunk[end]==10 {
                if pending.isEmpty {
                    deliver(chunk[start..<end])
                } else {
                    pending.append(chunk[start..<end])
                    deliver(pending)
                    pending.removeAll(keepingCapacity:false)
                }
                start=chunk.index(after:end)
            }
            if start<chunk.endIndex {pending.append(chunk[start...])}
            if pending.count>limit {
                pending.removeAll()
                dropped.oversized+=1
                if process.isRunning {process.terminate()}
                return false
            }
            return true
        }
        deliver(pending)
        return dropped
    }
}

// Shared by foreground runs and background title jobs. Rotation and append
// are one transaction for all writers in this app process.
enum HostErrorLog {
    private static let lock=NSLock()
    static func append(_ hint:String){
        guard let library=FileManager.default.urls(for:.libraryDirectory,in:.userDomainMask).first else{return}
        append(hint,to:library.appendingPathComponent("Logs/NixiaPublic/agent-host.log"))
    }
    static func append(_ hint:String,to fileURL:URL) {
        lock.lock()
        defer {lock.unlock()}
        let fm=FileManager.default
        try? fm.createDirectory(at:fileURL.deletingLastPathComponent(),withIntermediateDirectories:true)
        let line="[\(ISO8601DateFormatter().string(from:Date()))] \(hint)\n"
        guard let data=line.data(using:.utf8) else{return}
        if let attrs=try? fm.attributesOfItem(atPath:fileURL.path),
           let size=(attrs[.size] as? NSNumber)?.intValue,size>262_144,
           let existing=BoundedFile.tail(fileURL,limit:131_072) {
            do {
                try (existing+data).write(to:fileURL,options:.atomic)
                return
            } catch { /* Fall through to append if rotation failed. */ }
        }
        if fm.fileExists(atPath:fileURL.path),let fh=try? FileHandle(forWritingTo:fileURL) {
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf:data)
            try? fh.close()
        } else {
            try? data.write(to:fileURL,options:.atomic)
        }
    }
}
