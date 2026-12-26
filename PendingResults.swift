import Foundation

// A sidecar is created only after a failed terminal write. Store just the
// affected steps and the exact disk versions they may replace.
struct PendingResults {
    struct Entry:Codable {
        let jobID:UUID
        let updated:Date
        let previous:RelayStep?
        let result:RelayStep
    }

    let directory:URL
    init(folder:URL){
        directory=folder.appendingPathComponent("PendingResults",isDirectory:true)
    }
    private func url(_ job:UUID,_ step:UUID)->URL {
        directory.appendingPathComponent("\(job.uuidString)-\(step.uuidString).json")
    }

    func save(_ job:Job,ids:Set<UUID>,previous:[RelayStep]) throws {
        let fm=FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        for step in job.steps where ids.contains(step.id) {
            let item=Entry(jobID:job.id,updated:job.updated,previous:previous.first{$0.id==step.id},result:step)
            let file=url(job.id,step.id)
            try JSONEncoder().encode(item).write(to:file,options:.atomic)
            try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        }
    }

    func clear(_ id:UUID,steps:Set<UUID>){
        for step in steps {try? FileManager.default.removeItem(at:url(id,step))}
    }

    func entries(skipped:inout Int) throws ->[Entry] {
        let fm=FileManager.default
        guard fm.fileExists(atPath:directory.path) else{return []}
        let files=try fm.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
        return files.filter{$0.pathExtension=="json"}.compactMap{ file in
            guard let item=try? JSONDecoder().decode(Entry.self,from:Data(contentsOf:file)),
                  url(item.jobID,item.result.id).lastPathComponent==file.lastPathComponent,
                  item.result.status != .running else{skipped+=1;return nil}
            return item
        }
    }
}
