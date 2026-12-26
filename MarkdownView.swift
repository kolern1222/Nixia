import SwiftUI

enum MarkdownBlock:Equatable {
    case heading(level:Int,text:String)
    case codeBlock(language:String,code:String)
    case divider
    case quote(lines:[String])
    case table(headers:[String],rows:[[String]])
    case listItem(marker:String,indent:Int,text:String)
    case paragraph(text:String)
}

enum MarkdownParser {
    private static func isWhitespace(_ ch:Character)->Bool {
        ch.isWhitespace || ch.isNewline
    }

    private static func isASCIIWord(_ ch:Character)->Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_")
    }

    private static func isDividerLine(_ trimmed:String)->Bool {
        guard trimmed.count>=3 else{return false}
        var marker:Character?
        var count=0
        for ch in trimmed {
            if ch == " " || ch == "\t" {continue}
            if ch == "-" || ch == "*" || ch == "_" {
                if marker == nil {marker=ch}
                else if marker != ch {return false}
                count+=1
            } else {
                return false
            }
        }
        return count>=3
    }

    private static func parseFenceOpen(_ line:String)->(marker:Character,count:Int,lang:String)? {
        let trimmed=line.drop(while:{$0 == " "})
        let leadingSpaces=line.count-trimmed.count
        guard leadingSpaces<=3,let first=trimmed.first,first == "`" || first == "~" else{return nil}
        let count=trimmed.prefix(while:{$0 == first}).count
        guard count>=3 else{return nil}
        let info=trimmed.dropFirst(count).trimmingCharacters(in:.whitespaces)
        if first == "`" && info.contains("`") {return nil}
        return (first,count,info)
    }

    private static func isFenceClose(_ line:String,marker:Character,minCount:Int)->Bool {
        let trimmed=line.drop(while:{$0 == " "})
        guard line.count-trimmed.count<=3,let first=trimmed.first,first == marker else{return false}
        let count=trimmed.prefix(while:{$0 == marker}).count
        guard count>=minCount else{return false}
        return trimmed.dropFirst(count).trimmingCharacters(in:.whitespaces).isEmpty
    }

    private static func parseHeading(_ line:String)->(level:Int,text:String)? {
        let trimmed=line.drop(while:{$0 == " "})
        guard line.count-trimmed.count<=3,trimmed.first == "#" else{return nil}
        let level=trimmed.prefix(while:{$0 == "#"}).count
        guard (1...6).contains(level) else{return nil}
        let after=trimmed.dropFirst(level)
        guard let firstAfter=after.first,firstAfter == " " || firstAfter == "\t" else{return nil}
        var content=after.trimmingCharacters(in:.whitespaces)
        // 若末尾带空格分隔的纯 # 装饰则去掉
        if content.hasSuffix("#") {
            let noTrail=content.reversed().drop(while:{$0 == "#"}).reversed()
            if let last=noTrail.last,last == " " || last == "\t" {
                content=String(noTrail).trimmingCharacters(in:.whitespaces)
            }
        }
        return content.isEmpty ? nil:(level,content)
    }

    private static func parseListItem(_ line:String)->(marker:String,indent:Int,text:String)? {
        let leading=line.prefix(while:{$0 == " " || $0 == "\t"}).count
        let rest=String(line.drop(while:{$0 == " " || $0 == "\t"}))
        let indent=min(4,leading/2)
        if let first=rest.first,["-","*","+","•"].contains(String(first)) {
            let after=rest.dropFirst()
            if let sp=after.first,sp == " " || sp == "\t" {
                let body=after.trimmingCharacters(in:.whitespaces)
                if !body.isEmpty {return ("•",indent,body)}
            }
        }
        let digits=rest.prefix(while:{$0.isASCII && $0.isNumber})
        if !digits.isEmpty && digits.count<=4 {
            let afterDigits=rest.dropFirst(digits.count)
            if let punct=afterDigits.first,punct == "." || punct == ")" {
                let afterPunct=afterDigits.dropFirst()
                if let sp=afterPunct.first,sp == " " || sp == "\t" {
                    let body=afterPunct.trimmingCharacters(in:.whitespaces)
                    if !body.isEmpty {return ("\(digits).",indent,body)}
                }
            }
        }
        return nil
    }

    private static func parseQuoteLine(_ line:String)->String? {
        let trimmed=line.drop(while:{$0 == " "})
        guard line.count-trimmed.count<=3,trimmed.first == ">" else{return nil}
        let after=trimmed.dropFirst()
        if after.first == " " {return String(after.dropFirst())}
        return String(after)
    }

    private static func splitTableRow(_ line:String)->[String] {
        var s=line.trimmingCharacters(in:.whitespaces)
        if s.hasPrefix("|") {s.removeFirst()}
        if s.hasSuffix("|") && !s.hasSuffix("\\|") {s.removeLast()}
        var cells:[String]=[]
        var cur=""
        var escaped=false
        for ch in s {
            if escaped {
                cur.append(ch)
                escaped=false
                continue
            }
            if ch == "\\" {
                escaped=true
                cur.append(ch)
                continue
            }
            if ch == "|" {
                cells.append(cur.trimmingCharacters(in:.whitespaces))
                cur=""
            } else {
                cur.append(ch)
            }
        }
        cells.append(cur.trimmingCharacters(in:.whitespaces))
        return cells
    }

    private static func isTableSeparator(_ line:String)->Bool {
        guard line.contains("|") else{return false}
        let cells=splitTableRow(line)
        guard !cells.isEmpty else{return false}
        return cells.allSatisfy{cell in
            let t=cell.trimmingCharacters(in:.whitespaces)
            guard !t.isEmpty else{return false}
            var inner=t[...]
            if inner.first == ":" {inner=inner.dropFirst()}
            if inner.last == ":" {inner=inner.dropLast()}
            return !inner.isEmpty && inner.allSatisfy{$0 == "-"}
        }
    }

    private static func isBlockStart(_ lines:[String],at i:Int)->Bool {
        let line=lines[i]
        let trimmed=line.trimmingCharacters(in:.whitespaces)
        if trimmed.isEmpty {return true}
        if parseFenceOpen(line) != nil {return true}
        if parseHeading(line) != nil {return true}
        if isDividerLine(trimmed) {return true}
        if parseQuoteLine(line) != nil {return true}
        if parseListItem(line) != nil {return true}
        if line.contains("|"),i+1<lines.count,isTableSeparator(lines[i+1]) {return true}
        return false
    }

    private final class CachedBlocksBox {
        let value:[MarkdownBlock]
        init(_ value:[MarkdownBlock]){self.value=value}
    }
    private static let blockCache:NSCache<NSString,CachedBlocksBox> = {
        let c=NSCache<NSString,CachedBlocksBox>()
        c.countLimit=128
        c.totalCostLimit=2*1024*1024
        return c
    }()

    static func blocks(_ raw:String,useCache:Bool=true)->[MarkdownBlock] {
        let byteCount=raw.utf8.count
        if useCache && byteCount<=65_536 {
            let key=raw as NSString
            if let hit=blockCache.object(forKey:key) {return hit.value}
            let parsed=parseBlocks(raw)
            blockCache.setObject(CachedBlocksBox(parsed),forKey:key,cost:byteCount)
            return parsed
        }
        return parseBlocks(raw)
    }

    // Only freeze boundaries the block parser has actually consumed. A blank
    // line inside a fenced block, for example, is not a paragraph boundary.
    final class Stream {
        private var prefix=""
        private var stable=[MarkdownBlock]()
        func reset(){
            prefix=""
            stable=[]
        }
        func blocks(_ raw:String)->[MarkdownBlock] {
            if !raw.utf8.starts(with:prefix.utf8) {reset()}
            let tail=String(decoding:raw.utf8.dropFirst(prefix.utf8.count),as:UTF8.self)
            if tail.utf8.contains(13) {return stable+parseBlocks(tail)}
            var boundary=(bytes:0,count:0)
            let parsed=parseBlocks(tail){bytes,count in boundary=(bytes,count)}
            let result=stable+parsed
            if boundary.bytes>0 {
                prefix+=String(decoding:tail.utf8.prefix(boundary.bytes),as:UTF8.self)
                stable.append(contentsOf:parsed.prefix(boundary.count))
            }
            return result
        }
    }

    private static func parseBlocks(_ raw:String,checkpoint:((Int,Int)->Void)?=nil)->[MarkdownBlock] {
        let normalized=raw.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
        let lines=normalized.components(separatedBy:"\n")
        var result:[MarkdownBlock]=[]
        var stableLine=0,stableCount=0
        var i=0
        while i<lines.count {
            let line=lines[i]
            let trimmed=line.trimmingCharacters(in:.whitespaces)
            if trimmed.isEmpty {
                i+=1
                if i<lines.count {stableLine=i;stableCount=result.count}
                continue
            }
            if let fence=parseFenceOpen(line) {
                var codeLines:[String]=[]
                i+=1
                while i<lines.count {
                    if isFenceClose(lines[i],marker:fence.marker,minCount:fence.count) {
                        i+=1
                        if i<lines.count {stableLine=i;stableCount=result.count+1}
                        break
                    }
                    codeLines.append(lines[i])
                    i+=1
                }
                result.append(.codeBlock(language:fence.lang,code:codeLines.joined(separator:"\n")))
                continue
            }
            if let h=parseHeading(line) {
                result.append(.heading(level:h.level,text:h.text))
                i+=1
                continue
            }
            if isDividerLine(trimmed) {
                result.append(.divider)
                i+=1
                continue
            }
            if line.contains("|"),i+1<lines.count,isTableSeparator(lines[i+1]) {
                let headers=splitTableRow(line)
                i+=2
                var rows:[[String]]=[]
                while i<lines.count {
                    let rowLine=lines[i]
                    if rowLine.trimmingCharacters(in:.whitespaces).isEmpty || !rowLine.contains("|") {break}
                    rows.append(splitTableRow(rowLine))
                    i+=1
                }
                result.append(.table(headers:headers,rows:rows))
                continue
            }
            if let q=parseQuoteLine(line) {
                var qLines=[q]
                i+=1
                while i<lines.count,let nextQ=parseQuoteLine(lines[i]) {
                    qLines.append(nextQ)
                    i+=1
                }
                result.append(.quote(lines:qLines))
                continue
            }
            if let item=parseListItem(line) {
                result.append(.listItem(marker:item.marker,indent:item.indent,text:item.text))
                i+=1
                continue
            }
            var para=[line]
            i+=1
            while i<lines.count,!isBlockStart(lines,at:i) {
                para.append(lines[i])
                i+=1
            }
            result.append(.paragraph(text:para.joined(separator:"\n")))
        }
        if let checkpoint,stableLine>0 {
            checkpoint(lines.prefix(stableLine).reduce(0){$0+$1.utf8.count+1},stableCount)
        }
        return result
    }

    private final class CachedInlineBox {
        let value:AttributedString
        init(_ value:AttributedString){self.value=value}
    }
    private static let inlineCache:NSCache<NSString,CachedInlineBox> = {
        let c=NSCache<NSString,CachedInlineBox>()
        c.countLimit=500
        c.totalCostLimit=2_000_000
        return c
    }()
    private static func weightTag(_ w:Font.Weight)->String {
        switch w {
        case .ultraLight: return "ul"
        case .thin: return "th"
        case .light: return "lt"
        case .regular: return "rg"
        case .medium: return "md"
        case .semibold: return "sb"
        case .bold: return "bd"
        case .heavy: return "hv"
        case .black: return "bk"
        default: return String(describing:w)
        }
    }

    static func clearInlineCache(){
        inlineCache.removeAllObjects()
        blockCache.removeAllObjects()
    }

    static func inline(
        _ text:String,
        fontSize:CGFloat=13,
        baseWeight:Font.Weight = .regular,
        color:Color=ink,
        workspacePath:String?=nil,
        useCache:Bool=true
    )->AttributedString {
        let byteCount=text.utf8.count
        let relaxed=defaults.bool(forKey:"vmRelaxedMode")
        if useCache && byteCount<=4000 {
            let key="\(fontSize)|\(weightTag(baseWeight))|\(color.description)|\(relaxed ? 1:0)|\(workspacePath ?? "")|\(text)" as NSString
            if let hit=inlineCache.object(forKey:key) {
                return hit.value
            }
            let chars=Array(text)
            let rendered=renderInline(
                chars,
                range:0..<chars.count,
                fontSize:fontSize,
                weight:baseWeight,
                italic:false,
                strike:false,
                color:color,
                workspacePath:workspacePath
            )
            inlineCache.setObject(CachedInlineBox(rendered),forKey:key,cost:max(64,byteCount*2))
            return rendered
        }
        let chars=Array(text)
        return renderInline(
            chars,
            range:0..<chars.count,
            fontSize:fontSize,
            weight:baseWeight,
            italic:false,
            strike:false,
            color:color,
            workspacePath:workspacePath
        )
    }

    private static func findRun(_ chars:[Character],from start:Int,end:Int,marker:Character,count:Int,requireInnerTrim:Bool=true)->Int? {
        guard start<end else{return nil}
        if requireInnerTrim && isWhitespace(chars[start]) {return nil}
        var j=start
        while j+count<=end {
            if chars[j] == "\\" && j+1<end {
                j+=2
                continue
            }
            // 跳过内联代码片段，避免代码里的符号误闭合外层标记
            if chars[j] == "`" && marker != "`" {
                let tickCount=countSame(chars,at:j,end:end,ch:"`")
                if let close=findBacktickClose(chars,from:j+tickCount,end:end,count:tickCount) {
                    j=close+tickCount
                    continue
                }
                j+=tickCount
                continue
            }
            if chars[j] == marker {
                let run=countSame(chars,at:j,end:end,ch:marker)
                if run>=count {
                    let closeIdx = (count == 1 && run > 1) ? -1 : j
                    if closeIdx>=0 && closeIdx>start {
                        if !requireInnerTrim || !isWhitespace(chars[closeIdx-1]) {
                            return closeIdx
                        }
                    }
                    j+=run
                    continue
                }
                j+=run
                continue
            }
            j+=1
        }
        return nil
    }

    private static func countSame(_ chars:[Character],at start:Int,end:Int,ch:Character)->Int {
        var k=start
        while k<end && chars[k] == ch {k+=1}
        return k-start
    }

    private static func findBacktickClose(_ chars:[Character],from start:Int,end:Int,count:Int)->Int? {
        var j=start
        while j+count<=end {
            if chars[j] == "`" {
                let run=countSame(chars,at:j,end:end,ch:"`")
                if run == count {return j}
                j+=run
                continue
            }
            j+=1
        }
        return nil
    }

    private static func parseLink(_ chars:[Character],at i:Int,end:Int,workspacePath:String?)->(labelRange:Range<Int>,url:URL,next:Int)? {
        guard chars[i] == "[" else{return nil}
        var j=i+1
        var depth=0
        while j<end {
            if chars[j] == "\\" && j+1<end {j+=2;continue}
            if chars[j] == "[" {depth+=1}
            else if chars[j] == "]" {
                if depth == 0 {break}
                depth-=1
            }
            j+=1
        }
        guard j+2<end,chars[j] == "]",chars[j+1] == "(" else{return nil}
        var k=j+2
        var pDepth=0
        while k<end {
            if chars[k] == "(" {pDepth+=1}
            else if chars[k] == ")" {
                if pDepth == 0 {break}
                pDepth-=1
            }
            k+=1
        }
        guard k<end,chars[k] == ")" else{return nil}
        let urlStr=String(chars[(j+2)..<k]).trimmingCharacters(in:.whitespaces)
        let lower=urlStr.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("mailto:"),
           let url=URL(string:urlStr) {
            return ((i+1)..<j,url,k+1)
        }
        let relaxed=defaults.bool(forKey:"vmRelaxedMode")
        if lower.hasPrefix("file://"),let url=URL(string:urlStr),
           let resolved=FileLinkResolver.decodeFileURL(url,vmRelaxed:relaxed) {
            return ((i+1)..<j,FileLinkResolver.makeFileURL(resolved),k+1)
        }
        if let resolved=FileLinkResolver.parseTarget(urlStr,workspace:workspacePath,vmRelaxed:relaxed) {
            return ((i+1)..<j,FileLinkResolver.makeFileURL(resolved),k+1)
        }
        return nil
    }

    private static let bareStopChars:Set<Character>=Set(" \t\r\n<>\"'，。！？；：、（）「」『』【】《》")
    private static func parseBareURL(_ chars:[Character],at i:Int,end:Int)->(url:URL,raw:String,next:Int)? {
        guard chars[i] == "h" else{return nil}
        let remaining=end-i
        guard remaining>=10 else{return nil}
        let prefix8=String(chars[i..<min(end,i+8)]).lowercased()
        guard prefix8.hasPrefix("https://") || prefix8.hasPrefix("http://") else{return nil}
        var j=i
        while j<end && !bareStopChars.contains(chars[j]) {j+=1}
        while j>i {
            let tail=chars[j-1]
            if tail == "." || tail == "," || tail == ";" {j-=1;continue}
            if tail == ")" || tail == "]" {
                let open:Character = tail == ")" ? "(" : "["
                let slice=chars[i..<j]
                let openCount=slice.filter{$0 == open}.count
                let closeCount=slice.filter{$0 == tail}.count
                if closeCount>openCount {j-=1;continue}
            }
            break
        }
        let raw=String(chars[i..<j])
        guard raw.count>=10,let url=URL(string:raw) else{return nil}
        return (url,raw,j)
    }

    private static func makeBaseFont(size:CGFloat,weight:Font.Weight,italic:Bool)->Font {
        var font=Font.system(size:size,weight:weight)
        if italic {font=font.italic()}
        return font
    }

    private static func renderInline(
        _ chars:[Character],
        range:Range<Int>,
        fontSize:CGFloat,
        weight:Font.Weight,
        italic:Bool,
        strike:Bool,
        color:Color,
        workspacePath:String?
    )->AttributedString {
        var out=AttributedString()
        var plain=""
        let end=range.upperBound
        let baseFont=makeBaseFont(size:fontSize,weight:weight,italic:italic)

        func flush(){
            guard !plain.isEmpty else{return}
            var seg=AttributedString(plain)
            seg.font=baseFont
            seg.foregroundColor=color
            if strike {seg.strikethroughStyle = .single;seg.swiftUI.strikethroughStyle = .single}
            out.append(seg)
            plain=""
        }

        var i=range.lowerBound
        while i<end {
            let ch=chars[i]

            // 1. 反斜杠转义
            if ch == "\\" && i+1<end {
                let next=chars[i+1]
                if ["\\","`","*","_","~","[","]"].contains(next) {
                    plain.append(next)
                    i+=2
                    continue
                }
            }

            // 2. 行内代码（最高优先级，内部不解析格式符号）
            if ch == "`" {
                let count=countSame(chars,at:i,end:end,ch:"`")
                if let close=findBacktickClose(chars,from:i+count,end:end,count:count) {
                    flush()
                    var codeStr=String(chars[(i+count)..<close])
                    if codeStr.count>=2 && codeStr.hasPrefix(" ") && codeStr.hasSuffix(" ") && !codeStr.trimmingCharacters(in:.whitespaces).isEmpty {
                        codeStr=String(codeStr.dropFirst().dropLast())
                    }
                    var seg=AttributedString(codeStr)
                    seg.font = .system(size:fontSize*0.92,weight:.medium,design:.monospaced)
                    seg.foregroundColor=oatColor(0x9a4326)
                    seg.backgroundColor=oatColor(0xf3e7d8)
                    if strike {seg.strikethroughStyle = .single;seg.swiftUI.strikethroughStyle = .single}
                    if codeStr.count<=220 && !codeStr.contains("\n") && (codeStr.contains(".") || codeStr.contains("/")),
                       let resolved=FileLinkResolver.parseTarget(codeStr,workspace:workspacePath,vmRelaxed:defaults.bool(forKey:"vmRelaxedMode")) {
                        seg.link=FileLinkResolver.makeFileURL(resolved)
                        seg.underlineStyle = .single
                        seg.swiftUI.underlineStyle = .single
                    }
                    out.append(seg)
                    i=close+count
                    continue
                }
            }

            // 3. 链接 [文本](url 或本地文件)
            if ch == "[",let link=parseLink(chars,at:i,end:end,workspacePath:workspacePath) {
                flush()
                var seg=renderInline(chars,range:link.labelRange,fontSize:fontSize,weight:weight,italic:italic,strike:strike,color:rust,workspacePath:workspacePath)
                seg.link=link.url
                seg.underlineStyle = .single
                seg.swiftUI.underlineStyle = .single
                out.append(seg)
                i=link.next
                continue
            }

            // 3.5 裸 HTTP/HTTPS URL 自动识别为可点击链接
            if ch == "h",let bare=parseBareURL(chars,at:i,end:end) {
                flush()
                var seg=AttributedString(bare.raw)
                seg.font=baseFont
                seg.foregroundColor=rust
                seg.link=bare.url
                seg.underlineStyle = .single
                seg.swiftUI.underlineStyle = .single
                if strike {seg.strikethroughStyle = .single;seg.swiftUI.strikethroughStyle = .single}
                out.append(seg)
                i=bare.next
                continue
            }

            // 4. 三星粗斜体 ***文本***
            if ch == "*",countSame(chars,at:i,end:end,ch:"*")>=3,
               let close=findRun(chars,from:i+3,end:end,marker:"*",count:3,requireInnerTrim:true) {
                flush()
                out.append(renderInline(chars,range:(i+3)..<close,fontSize:fontSize,weight:.semibold,italic:true,strike:strike,color:color,workspacePath:workspacePath))
                i=close+3
                continue
            }

            // 5. 双星加粗 **文本**（兼容中文标点紧邻场景）
            if ch == "*",countSame(chars,at:i,end:end,ch:"*")>=2,
               let close=findRun(chars,from:i+2,end:end,marker:"*",count:2,requireInnerTrim:true) {
                flush()
                out.append(renderInline(chars,range:(i+2)..<close,fontSize:fontSize,weight:.bold,italic:italic,strike:strike,color:color,workspacePath:workspacePath))
                i=close+2
                continue
            }

            // 6. 双下划线加粗 __文本__（保护 __init__ 等 ASCII 标识符）
            if ch == "_",countSame(chars,at:i,end:end,ch:"_")>=2 {
                let prevIsWord = i>range.lowerBound && isASCIIWord(chars[i-1])
                if !prevIsWord,let close=findRun(chars,from:i+2,end:end,marker:"_",count:2,requireInnerTrim:true) {
                    let nextIsWord = close+2<end && isASCIIWord(chars[close+2])
                    let inner=chars[(i+2)..<close]
                    let isPlainASCIIIdent = !inner.isEmpty && inner.allSatisfy{isASCIIWord($0)}
                    if !nextIsWord && !isPlainASCIIIdent {
                        flush()
                        out.append(renderInline(chars,range:(i+2)..<close,fontSize:fontSize,weight:.bold,italic:italic,strike:strike,color:color,workspacePath:workspacePath))
                        i=close+2
                        continue
                    }
                }
            }

            // 7. 删除线 ~~文本~~
            if ch == "~",countSame(chars,at:i,end:end,ch:"~")>=2,
               let close=findRun(chars,from:i+2,end:end,marker:"~",count:2,requireInnerTrim:true) {
                flush()
                out.append(renderInline(chars,range:(i+2)..<close,fontSize:fontSize,weight:weight,italic:italic,strike:true,color:color,workspacePath:workspacePath))
                i=close+2
                continue
            }

            // 8. 单星斜体 *文本*（不误伤 2 * 3）
            if ch == "*",countSame(chars,at:i,end:end,ch:"*") == 1,
               let close=findRun(chars,from:i+1,end:end,marker:"*",count:1,requireInnerTrim:true) {
                flush()
                out.append(renderInline(chars,range:(i+1)..<close,fontSize:fontSize,weight:weight,italic:true,strike:strike,color:color,workspacePath:workspacePath))
                i=close+1
                continue
            }

            plain.append(ch)
            i+=1
        }
        flush()
        return out
    }
}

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

                    ForEach(Array(rows.enumerated()),id:\.offset){ri,row in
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
        let items=isStreaming ? stream.blocks(text):MarkdownParser.blocks(text)
        VStack(alignment:.leading,spacing:6){
            ForEach(Array(items.enumerated()),id:\.offset){idx,block in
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
