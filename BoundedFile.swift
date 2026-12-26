import Foundation

enum BoundedFile {
    private static let chunkSize=64*1024

    // A metadata check alone is insufficient if a file grows during a read.
    static func read(_ url:URL,limit:Int)->Data? {
        guard limit>=0,let handle=try? FileHandle(forReadingFrom:url) else{return nil}
        defer {try? handle.close()}
        do {
            var data=Data()
            while data.count<limit {
                let size=min(chunkSize,limit-data.count)
                guard let chunk=try handle.read(upToCount:size),!chunk.isEmpty else{return data}
                data.append(chunk)
            }
            if let extra=try handle.read(upToCount:1),!extra.isEmpty {return nil}
            return data
        }catch{return nil}
    }

    static func tail(_ url:URL,limit:Int)->Data? {
        guard limit>=0,let handle=try? FileHandle(forReadingFrom:url) else{return nil}
        defer {try? handle.close()}
        do {
            let end=try handle.seekToEnd()
            let count=min(end,UInt64(limit))
            try handle.seek(toOffset:end-count)
            var data=Data()
            while data.count<Int(count) {
                let size=min(chunkSize,Int(count)-data.count)
                guard let chunk=try handle.read(upToCount:size),!chunk.isEmpty else{return nil}
                data.append(chunk)
            }
            return data
        }catch{return nil}
    }

    static func identical(_ lhs:URL,_ rhs:URL)->Bool {
        guard let a=try? FileHandle(forReadingFrom:lhs) else{return false}
        defer {try? a.close()}
        guard let b=try? FileHandle(forReadingFrom:rhs) else{return false}
        defer {try? b.close()}
        do {
            while true {
                let x=try a.read(upToCount:chunkSize) ?? Data()
                let y=try b.read(upToCount:chunkSize) ?? Data()
                guard x==y else{return false}
                if x.isEmpty {return true}
            }
        }catch{return false}
    }
}
