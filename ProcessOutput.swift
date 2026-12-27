import Foundation
import Darwin

struct ProcessOutput {
    private(set) var data=Data()
    private(set) var truncated=false
    private(set) var overflowed=false

    // Read both streams fairly on one worker. A descendant can keep an inherited
    // descriptor open long after the process that we launched has exited.
    static func drain(_ process:Process,streams:[(FileHandle,Int)],stopOnOverflow:Bool=false)->[ProcessOutput] {
        var result=streams.map{_ in ProcessOutput()}
        var descriptors=streams.map{pollfd(fd:$0.0.fileDescriptor,events:Int16(POLLIN),revents:0)}
        defer {for (handle,_) in streams {try? handle.close()}}
        var buffer=[UInt8](repeating:0,count:16384)
        var end:DispatchTime?
        while descriptors.contains(where:{$0.fd >= 0}) {
            if end == nil && !process.isRunning {end=DispatchTime.now()+1.0}
            if let end=end,DispatchTime.now() >= end {break}
            let ready=descriptors.withUnsafeMutableBufferPointer {
                Darwin.poll($0.baseAddress!,nfds_t($0.count),100)
            }
            if ready<0 {
                if errno==EINTR {continue}
                break
            }
            if ready==0 {continue}
            for i in descriptors.indices where descriptors[i].fd >= 0 && descriptors[i].revents != 0 {
                let count=buffer.withUnsafeMutableBytes {
                    Darwin.read(descriptors[i].fd,$0.baseAddress!,$0.count)
                }
                if count<0 && (errno==EINTR || errno==EAGAIN) {continue}
                if count<=0 {
                    if count<0 {result[i].truncated=true}
                    descriptors[i].fd = -1
                    continue
                }
                let kept=min(count,max(0,streams[i].1-result[i].data.count))
                if kept>0 {result[i].data.append(contentsOf:buffer.prefix(kept))}
                if kept<count {
                    result[i].overflowed=true
                    result[i].truncated=true
                    if stopOnOverflow {
                        if process.isRunning {process.terminate()}
                        return result
                    }
                }
            }
        }
        for i in descriptors.indices where descriptors[i].fd >= 0 {result[i].truncated=true}
        return result
    }
}
