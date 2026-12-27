import SwiftUI

private struct MarkdownCodeBlockView:View {
    let language:String
    let code:String
    let fontSize:CGFloat
    let isLast:Bool
    var workspacePath:String?=nil
    var onPreviewHTML:((String)->Void)?=nil
    var onBringCommandOutput:((String)->Void)?=nil
    @State private var copied=false
    @State private var running=false
    @State private var cmdProc:Process?
    @State private var cmdOutput:String?
    @State private var runToken=UUID()
    @State private var cmdExitCode:Int32?
    @State private var cmdExpanded=true

    private var canPreviewWeb:Bool {
        let lang=language.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return ["html","htm","svg"].contains(lang) && onPreviewHTML != nil
    }

    private var canRunShell:Bool {
        let lang=language.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return ["bash","sh","zsh","shell"].contains(lang) && !isLast && onBringCommandOutput != nil
    }

    private func runShell(){
        guard !running else{return}
        let cwd=workspacePath.flatMap{FileManager.default.fileExists(atPath:$0) ? $0:nil} ?? NSHomeDirectory()
        let token=UUID()
        runToken=token
        running=true
        cmdOutput=nil
        cmdExitCode=nil
        cmdExpanded=true
        ShellSnippetRunner.run(code:code,cwd:cwd,onStart:{proc in
            guard self.runToken==token else{
                if proc.isRunning {ShellSnippetRunner.terminateTree(proc)}
                return
            }
            self.cmdProc=proc
        }){codeNum,output in
            guard self.runToken==token else{return}
            self.cmdProc=nil
            self.running=false
            self.cmdExitCode=codeNum
            self.cmdOutput=output
        }
    }

    private func stopShell(){
        runToken=UUID()
        if let p=cmdProc,p.isRunning {ShellSnippetRunner.terminateTree(p)}
        cmdProc=nil
        running=false
    }

    var body:some View {
        VStack(alignment:.leading,spacing:5){
            HStack(spacing:8){
                Text(language.isEmpty ? "代码":language)
                    .font(.system(size:10,weight:.medium,design:.monospaced)).foregroundStyle(quiet)
                Spacer()
                if canPreviewWeb {
                    Button{onPreviewHTML?(code)}label:{
                        Label("浏览器预览",systemImage:"globe")
                            .font(.system(size:10,weight:.medium)).foregroundStyle(rust)
                    }.buttonStyle(.plain)
                }
                if canRunShell {
                    if running {
                        Button{stopShell()}label:{
                            Label("停止",systemImage:"stop.fill")
                                .font(.system(size:10,weight:.medium)).foregroundStyle(rust)
                        }.buttonStyle(.plain)
                    } else {
                        Button{runShell()}label:{
                            Label("运行",systemImage:"play.fill")
                                .font(.system(size:10,weight:.medium)).foregroundStyle(sage)
                        }.buttonStyle(.plain)
                        .help("在当前工程目录运行此命令")
                    }
                }
                Button{
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code,forType:.string)
                    copied=true
                    DispatchQueue.main.asyncAfter(deadline:.now()+1.5){copied=false}
                }label:{
                    Label(copied ? "已复制":"复制",systemImage:copied ? "checkmark":"doc.on.doc")
                        .font(.system(size:10,weight:.medium)).foregroundStyle(copied ? sage:quiet)
                }.buttonStyle(.plain)
            }
            ScrollView(.horizontal,showsIndicators:false){
                Text(code + (isLast ? " ▍" : ""))
                    .font(.system(size:max(11,fontSize-1.2),design:.monospaced))
                    .foregroundStyle(ink)
                    .textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }
            if running || cmdOutput != nil {
                Divider().overlay(oatColor(0xe6d3be))
                VStack(alignment:.leading,spacing:4){
                    HStack(spacing:6){
                        if running {
                            ProgressView().controlSize(.mini).scaleEffect(0.65).frame(width:10,height:10)
                            Text("正在执行…").font(.system(size:10,weight:.medium)).foregroundStyle(rust)
                        } else if let ec=cmdExitCode {
                            Text("exit \(ec)")
                                .font(.system(size:9.5,weight:.semibold,design:.monospaced))
                                .foregroundStyle(ec == 0 ? sage:rust)
                                .padding(.horizontal,5).padding(.vertical,1)
                                .background((ec == 0 ? sage:rust).opacity(0.14),in:Capsule())
                        }
                        Spacer()
                        if let out=cmdOutput,let bring=onBringCommandOutput,!running {
                            Button{
                                let snippet="执行命令：\n```bash\n\(code)\n```\n输出（exit \(cmdExitCode ?? 0)）：\n```\n\(out.prefix(2000))\n```"
                                bring(snippet)
                            }label:{
                                Text("带入追问").font(.system(size:10,weight:.medium)).foregroundStyle(rust)
                            }.buttonStyle(.plain)
                        }
                        if cmdOutput != nil {
                            Button{cmdExpanded.toggle()}label:{
                                Image(systemName:cmdExpanded ? "chevron.up":"chevron.down")
                                    .font(.system(size:9)).foregroundStyle(quiet)
                            }.buttonStyle(.plain)
                        }
                    }
                    if cmdExpanded,let out=cmdOutput {
                        ScrollView(.horizontal,showsIndicators:false){
                            Text(out)
                                .font(.system(size:max(10.5,fontSize-1.8),design:.monospaced))
                                .foregroundStyle(ink.opacity(0.9))
                                .textSelection(.enabled)
                                .frame(maxWidth:.infinity,alignment:.leading)
                        }
                        .padding(6)
                        .background(oatColor(0xfffefd),in:RoundedRectangle(cornerRadius:6))
                    }
                }
            }
        }
        .padding(9)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(oatColor(0xf6ede2),in:RoundedRectangle(cornerRadius:8))
        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(oatColor(0xe6d3be),lineWidth:0.8))
        .onDisappear{stopShell()}
    }
}

private struct MarkdownTableView:View {
    let headers:[String]
    let rows:[[String]]
    let fontSize:CGFloat
    let isLast:Bool
    var workspacePath:String?=nil

    private static let linkRegex=try! NSRegularExpression(pattern:"\\[([^\\]]+)\\]\\([^\\)]+\\)")

    private static func stripMarkdown(_ raw:String)->String {
        var s=raw.replacingOccurrences(of:"\\|",with:"|")
        let range=NSRange(s.startIndex..<s.endIndex,in:s)
        s=linkRegex.stringByReplacingMatches(in:s,options:[],range:range,withTemplate:"$1")
        for token in ["**","__","~~","`"] {
            s=s.replacingOccurrences(of:token,with:"")
        }
        return s.trimmingCharacters(in:.whitespacesAndNewlines)
    }

    private func attributed(_ raw:String,size:CGFloat,weight:Font.Weight = .regular,cursor:Bool=false)->AttributedString {
        var attr=MarkdownParser.inline(raw,fontSize:size,baseWeight:weight,color:ink,workspacePath:workspacePath,useCache:!cursor)
        if cursor {
            var cur=AttributedString(" ▍")
            cur.font = .system(size:size,weight:.regular)
            cur.foregroundColor=rust
            attr.append(cur)
        }
        return attr
    }

    private func columnWidths(colCount:Int,cellFontSize:CGFloat)->[CGFloat] {
        let minW:CGFloat=68
        let maxW:CGFloat=260
        let pad:CGFloat=22
        let font=NSFont.systemFont(ofSize:cellFontSize,weight:.semibold)
        let attrs:[NSAttributedString.Key:Any]=[.font:font]
        return (0..<colCount).map{ci in
            var best:CGFloat=0
            if ci<headers.count {
                let text=Self.stripMarkdown(headers[ci])
                best=max(best,ceil((text as NSString).size(withAttributes:attrs).width)+pad)
            }
            for row in rows where ci<row.count {
                let text=Self.stripMarkdown(row[ci])
                best=max(best,ceil((text as NSString).size(withAttributes:attrs).width)+pad)
            }
            return min(maxW,max(minW,best))
        }
    }

    var body:some View {
        let colCount=max(headers.count,rows.map(\.count).max() ?? 0)
        if colCount == 0 {
            EmptyView()
        } else {
            let cellFontSize=max(11,fontSize-0.8)
            let colWidths=columnWidths(colCount:colCount,cellFontSize:cellFontSize)
            let totalW=colWidths.reduce(0,+)
            ScrollView(.horizontal,showsIndicators:false){
                VStack(alignment:.leading,spacing:0){
                    HStack(alignment:.top,spacing:0){
                        ForEach(0..<colCount,id:\.self){ci in
                            let val = ci<headers.count ? headers[ci] : ""
                            Text(attributed(val,size:cellFontSize,weight:.semibold))
                                .fixedSize(horizontal:false,vertical:true)
                                .padding(.horizontal,8).padding(.vertical,6)
                                .frame(width:colWidths[ci],alignment:.leading)
                        }
                    }
                    .background(oatColor(0xf6ebdd))

                    ForEach(rows.indices,id:\.self){ri in
                        let row=rows[ri]
                        Rectangle().fill(oatColor(0xe6d3be)).frame(height:0.5)
                        HStack(alignment:.top,spacing:0){
                            ForEach(0..<colCount,id:\.self){ci in
                                let val = ci<row.count ? row[ci] : ""
                                let showCursor = isLast && ri == rows.count-1 && ci == colCount-1
                                Text(attributed(val,size:cellFontSize,cursor:showCursor))
                                    .fixedSize(horizontal:false,vertical:true)
                                    .padding(.horizontal,8).padding(.vertical,5)
                                    .frame(width:colWidths[ci],alignment:.leading)
                            }
                        }
                        .background(ri%2 == 1 ? oatColor(0xfdf8f2) : Color.clear)
                    }
                }
                .frame(width:totalW,alignment:.leading)
                .overlay {
                    Canvas { ctx,size in
                        var x:CGFloat=0
                        for ci in 0..<max(0,colCount-1) {
                            x+=colWidths[ci]
                            let rect=CGRect(x:x-0.25,y:0,width:0.5,height:size.height)
                            ctx.fill(Path(rect),with:.color(oatColor(0xe6d3be)))
                        }
                    }
                    .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(oatColor(0xe6d3be),lineWidth:0.8))
            }
            .fixedSize(horizontal:false,vertical:true)
        }
    }
}

struct MarkdownTextView:View {
    @State private var stream=MarkdownParser.Stream()
    let text:String
    private var preparedBlocks:[MarkdownBlock]?=nil
    var fontSize:CGFloat=13
    var lineSpacing:CGFloat=4
    var isStreaming:Bool=false
    var workspacePath:String?=nil
    var onPreviewHTML:((String)->Void)?=nil
    var onBringCommandOutput:((String)->Void)?=nil

    init(_ text:String,fontSize:CGFloat=13,lineSpacing:CGFloat=4,isStreaming:Bool=false,workspacePath:String?=nil,onPreviewHTML:((String)->Void)?=nil,onBringCommandOutput:((String)->Void)?=nil){
        self.text=text
        self.fontSize=fontSize
        self.lineSpacing=lineSpacing
        self.isStreaming=isStreaming
        self.workspacePath=workspacePath
        self.onPreviewHTML=onPreviewHTML
        self.onBringCommandOutput=onBringCommandOutput
    }

    init(blocks:[MarkdownBlock],fontSize:CGFloat,lineSpacing:CGFloat,workspacePath:String?,onPreviewHTML:((String)->Void)?){
        self.init("",fontSize:fontSize,lineSpacing:lineSpacing,workspacePath:workspacePath,onPreviewHTML:onPreviewHTML)
        self.preparedBlocks=blocks
    }

    private var activeWorkspacePath:String? {
        isStreaming ? nil : workspacePath
    }

    private func attributed(_ raw:String,size:CGFloat,weight:Font.Weight = .regular,color:Color=ink,cursor:Bool=false)->AttributedString {
        var attr=MarkdownParser.inline(raw,fontSize:size,baseWeight:weight,color:color,workspacePath:activeWorkspacePath,useCache:!cursor)
        if cursor {
            var cur=AttributedString(" ▍")
            cur.font = .system(size:size,weight:.regular)
            cur.foregroundColor=rust
            attr.append(cur)
        }
        return attr
    }

    private func headingScale(_ level:Int)->CGFloat {
        switch level {
        case 1:return fontSize+4.5
        case 2:return fontSize+2.5
        case 3:return fontSize+1.0
        default:return fontSize+0.5
        }
    }

    var body:some View {
        let items=preparedBlocks ?? (isStreaming ? stream.blocks(text):MarkdownParser.blocks(text))
        VStack(alignment:.leading,spacing:6){
            ForEach(items.indices,id:\.self){idx in
                let block=items[idx]
                let isLast = isStreaming && idx == items.count - 1
                switch block {
                case .heading(let level,let content):
                    Text(attributed(content,size:headingScale(level),weight:.bold,color:ink,cursor:isLast))
                        .lineSpacing(max(2,lineSpacing-1))
                        .padding(.top,idx == 0 ? 0 : 4)
                        .frame(maxWidth:.infinity,alignment:.leading)

                case .codeBlock(let lang,let code):
                    MarkdownCodeBlockView(language:lang,code:code,fontSize:fontSize,isLast:isLast,workspacePath:workspacePath,onPreviewHTML:onPreviewHTML,onBringCommandOutput:onBringCommandOutput)

                case .divider:
                    Divider().overlay(oatColor(0xe6d3be)).padding(.vertical,2)

                case .quote(let lines):
                    Text(attributed(lines.joined(separator:"\n"),size:fontSize-0.3,color:ink.opacity(0.88),cursor:isLast))
                        .lineSpacing(lineSpacing)
                        .padding(.vertical,5).padding(.leading,12).padding(.trailing,8)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .fixedSize(horizontal:false,vertical:true)
                        .background(oatColor(0xfbf3e9),in:RoundedRectangle(cornerRadius:7))
                        .overlay(alignment:.leading){
                            RoundedRectangle(cornerRadius:1.5).fill(rust.opacity(0.55)).frame(width:3).padding(.vertical,3)
                        }

                case .table(let headers,let rows):
                    MarkdownTableView(headers:headers,rows:rows,fontSize:fontSize,isLast:isLast,workspacePath:activeWorkspacePath)

                case .listItem(let marker,let indent,let content):
                    HStack(alignment:.firstTextBaseline,spacing:6){
                        Text(marker)
                            .font(.system(size:fontSize,weight:marker == "•" ? .bold : .medium).monospacedDigit())
                            .foregroundStyle(rust)
                            .frame(minWidth:marker == "•" ? 10 : 18,alignment:.trailing)
                        Text(attributed(content,size:fontSize,cursor:isLast))
                            .lineSpacing(lineSpacing)
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }
                    .padding(.leading,CGFloat(indent)*14)

                case .paragraph(let content):
                    Text(attributed(content,size:fontSize,cursor:isLast))
                        .lineSpacing(lineSpacing)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            }
            if items.isEmpty && isStreaming {
                Text("▍").font(.system(size:fontSize)).foregroundStyle(rust)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth:.infinity,alignment:.leading)
        .onChange(of:isStreaming){_,running in if !running {stream.reset()}}
    }
}
