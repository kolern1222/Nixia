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

struct ContextItemPayload:Encodable {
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
