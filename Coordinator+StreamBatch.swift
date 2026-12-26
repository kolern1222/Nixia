import Foundation

extension Coordinator {
    final class StreamBatch {
        // Called only on the reader queue. Timers retain the previous batch.
        static func rotate(_ active:inout StreamBatch)->StreamBatch {
            let previous=active
            active=StreamBatch()
            return previous
        }

        private let lock=NSLock()
        private var phase:String?
        private var textDelta=""
        private var stageDeltas:[(String,String)]=[]
        private var fileReads:[String]=[]
        private var toolEvents:[ToolTrace]=[]
        private var flushScheduled=false

        func append(phase p:String?,textDelta td:String?,stageId:String?,stageDelta:String?,fileRead:String?,toolEvent:ToolTrace?)->Bool {
            lock.lock()
            defer{lock.unlock()}
            if let p {phase=p}
            if let td,!td.isEmpty {textDelta+=td}
            if let sid=stageId,let sd=stageDelta,!sd.isEmpty {
                if stageDeltas.last?.0==sid {
                    stageDeltas[stageDeltas.count-1].1+=sd
                } else {
                    stageDeltas.append((sid,sd))
                }
            }
            if let fr=fileRead,!fr.isEmpty,fileReads.last != fr {fileReads.append(fr)}
            if let te=toolEvent {
                // Each event is already a merged snapshot. Preserve ordering across IDs.
                if toolEvents.last?.id==te.id {toolEvents[toolEvents.count-1]=te}
                else {toolEvents.append(te)}
            }
            if !flushScheduled {
                flushScheduled=true
                return true
            }
            return false
        }

        func drain()->(phase:String?,textDelta:String,stageDeltas:[(String,String)],fileReads:[String],toolEvents:[ToolTrace])? {
            lock.lock()
            defer{lock.unlock()}
            flushScheduled=false
            if phase==nil && textDelta.isEmpty && stageDeltas.isEmpty && fileReads.isEmpty && toolEvents.isEmpty {return nil}
            let snap=(phase,textDelta,stageDeltas,fileReads,toolEvents)
            phase=nil;textDelta="";stageDeltas=[];fileReads=[];toolEvents=[]
            return snap
        }
    }
}
