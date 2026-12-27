import SwiftUI

extension RelayView {
    // MARK: - 后台队列中栏旁观视图
    var queueObserver:some View {
        VStack(alignment:.leading,spacing:10){
            if let current=desk.active {
                HStack{
                    Label("后台队列直播旁观 · \(current.name)",systemImage:"dot.radiowaves.left.and.right")
                        .font(.system(size:13,weight:.semibold)).foregroundStyle(sage)
                    Spacer()
                    Button("返回我的编辑区"){desk.observingQueue=false}
                        .font(.caption.weight(.medium)).foregroundStyle(rust)
                        .padding(.horizontal,10).padding(.vertical,4).background(oatColor(0xfbe5d3),in:Capsule())
                }.padding(11).background(paper,in:RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(sage.opacity(0.45)))

                VStack(alignment:.leading,spacing:8){
                    HStack{
                        Text(current.draft.runner.label).font(.caption.weight(.semibold)).padding(.horizontal,8).padding(.vertical,2).background(oatColor(0xfbe5d3),in:Capsule()).foregroundStyle(rust)
                        QueueLivePhaseText(live:desk.queueLive,fallback:"",font:.caption,color:quiet)
                        Spacer()
                        if let start=desk.activeQueueStarted {
                            TimelineView(.periodic(from:start,by:1)){ctx in
                                Text("已运行 \(max(0,Int(ctx.date.timeIntervalSince(start)))) 秒").font(.caption.monospacedDigit()).foregroundStyle(quiet)
                            }
                        }
                    }
                    Text("输入：\(current.draft.clean)").font(.system(size:12)).foregroundStyle(quiet).lineLimit(3)
                    Divider()
                    ScrollView {
                        QueueLiveOutputView(
                            live:desk.queueLive,
                            workspacePath:desk.active?.workspacePath ?? desk.effectiveWorkspacePath,
                            onPreviewHTML:{workbench.openHTMLSnippet($0,baseDir:desk.active?.workspacePath ?? desk.effectiveWorkspacePath)}
                        )
                    }
                }.modifier(Paper()).frame(maxHeight:.infinity)
            }
        }.padding(13)
    }
}

struct QueueLivePhaseText:View {
    @ObservedObject var live:QueueLiveBuffer
    let fallback:String
    let font:Font
    let color:Color
    var body:some View {
        let text=live.phase.isEmpty ? fallback : live.phase
        if !text.isEmpty {
            Text(text).font(font).foregroundStyle(color).lineLimit(1)
        }
    }
}

private struct QueueLiveOutputView:View {
    @ObservedObject var live:QueueLiveBuffer
    let workspacePath:String?
    let onPreviewHTML:(String)->Void
    var body:some View {
        if live.output.isEmpty {
            Text("正在等待模型返回首字…")
                .font(.system(size:13)).lineSpacing(4).foregroundStyle(quiet)
                .frame(maxWidth:.infinity,alignment:.leading)
        } else {
            MarkdownTextView(
                live.output,
                fontSize:13,
                lineSpacing:4,
                isStreaming:true,
                workspacePath:workspacePath,
                onPreviewHTML:onPreviewHTML
            )
        }
    }
}

struct LiveStepOutputView:View {
    @ObservedObject var buffer:LiveStepBuffer
    let runnerLabel:String
    let workspacePath:String?
    let onPreviewHTML:(String)->Void
    let onBringCommandOutput:(String)->Void
    var body:some View {
        if !buffer.text.isEmpty {
            MarkdownTextView(
                buffer.text,
                fontSize:13,
                lineSpacing:4,
                isStreaming:true,
                workspacePath:workspacePath,
                onPreviewHTML:onPreviewHTML,
                onBringCommandOutput:onBringCommandOutput
            )
        } else {
            HStack(spacing:6){
                ProgressView().controlSize(.mini)
                Text("正在等待 \(runnerLabel) 流式返回…").font(.system(size:12)).foregroundStyle(quiet)
            }
        }
    }
}

struct LiveStageOutputView:View {
    @ObservedObject var buffer:LiveStepBuffer
    let stageId:String
    let fallbackText:String
    let workspacePath:String?
    let onPreviewHTML:(String)->Void
    let onBringCommandOutput:(String)->Void
    var body:some View {
        let text=buffer.stageOutputs[stageId] ?? fallbackText
        if !text.isEmpty {
            MarkdownTextView(
                text,
                fontSize:12.5,
                lineSpacing:3.5,
                isStreaming:true,
                workspacePath:workspacePath,
                onPreviewHTML:onPreviewHTML,
                onBringCommandOutput:onBringCommandOutput
            )
        } else {
            HStack(spacing:6){
                ProgressView().controlSize(.mini)
                Text("等待该阶段返回流式内容…").font(.system(size:11.5)).foregroundStyle(quiet)
            }
        }
    }
}
