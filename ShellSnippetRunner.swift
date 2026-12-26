import SwiftUI

enum ShellSnippetRunner {
    static func terminateTree(_ proc:Process){
        let pid=proc.processIdentifier
        guard pid>0 else{
            if proc.isRunning {proc.terminate()}
            return
        }
        func signalChildren(_ signal:String){
            let children=Process()
            children.executableURL=URL(fileURLWithPath:"/usr/bin/pkill")
            children.arguments=[signal,"-P",String(pid)]
            children.standardOutput=FileHandle.nullDevice
            children.standardError=FileHandle.nullDevice
            do{try children.run();children.waitUntilExit()}catch{return}
        }
        let queue=DispatchQueue.global(qos:.utility)
        queue.async{
            guard proc.isRunning else{return}
            signalChildren("-TERM")
            if proc.isRunning {proc.terminate()}
        }
        queue.asyncAfter(deadline:.now()+0.6){
            guard proc.isRunning else{return}
            signalChildren("-KILL")
            if proc.isRunning {kill(pid,SIGKILL)}
        }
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
            let streams=ProcessOutput.drain(proc,streams:[
                (outPipe.fileHandleForReading,maxStreamBytes),
                (errPipe.fileHandleForReading,maxStreamBytes)
            ])
            let outRes=streams[0],errRes=streams[1]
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
