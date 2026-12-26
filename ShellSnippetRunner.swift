import SwiftUI

enum ShellSnippetRunner {
    static func terminateTree(_ proc:Process){
        let pid=proc.processIdentifier
        if pid > 0 {
            DispatchQueue.global(qos:.utility).async{
                let killKids=Process()
                killKids.executableURL=URL(fileURLWithPath:"/usr/bin/pkill")
                killKids.arguments=["-TERM","-P",String(pid)]
                killKids.standardOutput=FileHandle.nullDevice
                killKids.standardError=FileHandle.nullDevice
                try? killKids.run()
                killKids.waitUntilExit()
                if proc.isRunning {proc.terminate()}
            }
        } else if proc.isRunning {
            proc.terminate()
        }
        if pid > 0 {
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+0.6){
                if proc.isRunning {
                    let hardKids=Process()
                    hardKids.executableURL=URL(fileURLWithPath:"/usr/bin/pkill")
                    hardKids.arguments=["-KILL","-P",String(pid)]
                    hardKids.standardOutput=FileHandle.nullDevice
                    hardKids.standardError=FileHandle.nullDevice
                    try? hardKids.run()
                    hardKids.waitUntilExit()
                    kill(pid,SIGKILL)
                }
            }
        }
    }

    static func drainPipe(_ handle:FileHandle,cap:Int)->(data:Data,truncated:Bool){
        var collected=Data()
        collected.reserveCapacity(min(cap,4096))
        var truncated=false
        while true {
            let chunk=handle.availableData
            if chunk.isEmpty {break}
            if collected.count < cap {
                let remain=cap-collected.count
                if chunk.count <= remain {
                    collected.append(chunk)
                } else {
                    collected.append(chunk.prefix(remain))
                    truncated=true
                }
            } else {
                truncated=true
            }
        }
        return (collected,truncated)
    }

    static func run(code:String,cwd:String,timeout:TimeInterval=60,maxStreamBytes:Int=24_000,onStart:((Process)->Void)?=nil,completion:@escaping (Int32,String)->Void){
        let proc=Process()
        proc.executableURL=URL(fileURLWithPath:"/bin/zsh")
        proc.arguments=["-lc",code]
        proc.currentDirectoryURL=URL(fileURLWithPath:cwd)
        var env=ProcessInfo.processInfo.environment
        let extra="/opt/homebrew/bin:/usr/local/bin"
        let current=env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"]=current.contains("/opt/homebrew/bin") ? current : (extra+":"+current)
        env["LANG"]="en_US.UTF-8"
        proc.environment=env
        let outPipe=Pipe()
        let errPipe=Pipe()
        proc.standardOutput=outPipe
        proc.standardError=errPipe
        do{try proc.run()}catch{
            completion(1,"无法启动 shell：\(error.localizedDescription)")
            return
        }
        onStart?(proc)
        DispatchQueue.global(qos:.userInitiated).async{
            let deadline=DispatchWorkItem{if proc.isRunning {terminateTree(proc)}}
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+timeout,execute:deadline)
            let group=DispatchGroup()
            var outRes:(data:Data,truncated:Bool)=(Data(),false)
            var errRes:(data:Data,truncated:Bool)=(Data(),false)
            group.enter()
            DispatchQueue.global(qos:.userInitiated).async{
                outRes=drainPipe(outPipe.fileHandleForReading,cap:maxStreamBytes)
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos:.userInitiated).async{
                errRes=drainPipe(errPipe.fileHandleForReading,cap:maxStreamBytes)
                group.leave()
            }
            group.wait()
            proc.waitUntilExit()
            deadline.cancel()
            let stdout=String(decoding:outRes.data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
            let stderr=String(decoding:errRes.data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
            var combined=""
            if !stdout.isEmpty {combined+=stdout}
            if !stderr.isEmpty {
                if !combined.isEmpty {combined+="\n"}
                combined+="[stderr]\n"+stderr
            }
            var wasTruncated=outRes.truncated || errRes.truncated
            if combined.count>16000 {
                combined=String(combined.prefix(16000))
                wasTruncated=true
            }
            if wasTruncated {combined+="\n…（输出已截断）"}
            let codeNum=proc.terminationStatus
            let finalText=combined.isEmpty ? "（无输出）" : combined
            DispatchQueue.main.async{
                completion(codeNum,finalText)
            }
        }
    }
}
