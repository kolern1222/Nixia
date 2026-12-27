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

    // A fourth leading space excludes these block markers. Avoid counting
    // all grapheme clusters twice on each line of a streaming reply.
    private static func blockStart(_ line:String)->Substring? {
        var rest=line[...]
        for _ in 0..<3 {
            guard rest.first==" " else{return rest}
            rest=rest.dropFirst()
        }
        return rest.first==" " ? nil:rest
    }

    private static func parseFenceOpen(_ line:String)->(marker:Character,count:Int,lang:String)? {
        guard let trimmed=blockStart(line),let first=trimmed.first,first == "`" || first == "~" else{return nil}
        let count=trimmed.prefix(while:{$0 == first}).count
        guard count>=3 else{return nil}
        let info=trimmed.dropFirst(count).trimmingCharacters(in:.whitespaces)
        if first == "`" && info.contains("`") {return nil}
        return (first,count,info)
    }

    private static func isFenceClose(_ line:String,marker:Character,minCount:Int)->Bool {
        guard let trimmed=blockStart(line),let first=trimmed.first,first == marker else{return false}
        let count=trimmed.prefix(while:{$0 == marker}).count
        guard count>=minCount else{return false}
        return trimmed.dropFirst(count).trimmingCharacters(in:.whitespaces).isEmpty
    }

    private static func parseHeading(_ line:String)->(level:Int,text:String)? {
        guard let trimmed=blockStart(line),trimmed.first == "#" else{return nil}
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
        guard let trimmed=blockStart(line),trimmed.first == ">" else{return nil}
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
        private var openFence:(marker:Character,count:Int,lang:String)?
        private var header=""
        private var code=""
        private var lastLine=""
        private func clearFence(){
            openFence=nil
            header=""
            code=""
            lastLine=""
        }
        func reset(){
            clearFence()
            prefix=""
            stable=[]
        }
        func blocks(_ raw:String)->[MarkdownBlock] {
            if !raw.utf8.starts(with:prefix.utf8) {reset()}
            let bytes=raw.utf8.dropFirst(prefix.utf8.count)
            if let fence=openFence,bytes.starts(with:header.utf8),
               bytes.dropFirst(header.utf8.count).starts(with:code.utf8) {
                let addition=String(decoding:bytes.dropFirst(header.utf8.count+code.utf8.count),as:UTF8.self)
                if !addition.utf8.contains(13) {
                    let changed=(lastLine+addition).components(separatedBy:"\n")
                    if !changed.contains(where:{isFenceClose($0,marker:fence.marker,minCount:fence.count)}) {
                        lastLine=changed.last ?? ""
                        code+=addition
                        return stable+[.codeBlock(language:fence.lang,code:code)]
                    }
                }
            }
            clearFence()
            let tail=String(decoding:bytes,as:UTF8.self)
            if tail.utf8.contains(13) {return stable+parseBlocks(tail)}
            if let newline=tail.firstIndex(of:"\n"),
               let fence=parseFenceOpen(String(tail[..<newline])) {
                let body=String(tail[tail.index(after:newline)...])
                let lines=body.components(separatedBy:"\n")
                if !lines.contains(where:{isFenceClose($0,marker:fence.marker,minCount:fence.count)}) {
                    openFence=fence
                    header=String(tail[...newline])
                    code=body
                    lastLine=lines.last ?? ""
                    return stable+[.codeBlock(language:fence.lang,code:body)]
                }
            }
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
                if i<lines.count {stableLine=i;stableCount=result.count}
                continue
            }
            if isDividerLine(trimmed) {
                result.append(.divider)
                i+=1
                if i<lines.count {stableLine=i;stableCount=result.count}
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
                if i<lines.count,!line.contains("|") {stableLine=i;stableCount=result.count}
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
        var cacheKey:NSString?
        if useCache && byteCount<=4000 {
            let relaxed=defaults.bool(forKey:"vmRelaxedMode")
            let length=workspacePath?.utf8.count ?? -1
            let key="\(fontSize)|\(weightTag(baseWeight))|\(color.description)|\(relaxed ? 1:0)|\(length)|\(workspacePath ?? "")|\(text)" as NSString
            if let hit=inlineCache.object(forKey:key) {return hit.value}
            cacheKey=key
        }
        let rendered:AttributedString
        // Inline constructs all begin with an ASCII marker. Avoid a Character
        // array and a second copy of the paragraph when there are none.
        if !text.utf8.contains(where: { byte in
            switch byte {
            case 92,96,91,42,95,126,104:return true // backslash, backtick, [, *, _, ~, h
            default:return false
            }
        }) {
            var plain=AttributedString(text)
            plain.font=makeBaseFont(size:fontSize,weight:baseWeight,italic:false)
            plain.foregroundColor=color
            rendered=plain
        } else {
            let chars=Array(text)
            rendered=renderInline(chars,range:0..<chars.count,fontSize:fontSize,weight:baseWeight,
                                  italic:false,strike:false,color:color,workspacePath:workspacePath)
        }
        if let key=cacheKey {
            inlineCache.setObject(CachedInlineBox(rendered),forKey:key,cost:max(64,byteCount*2))
        }
        return rendered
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
                if let close=backtickMatch(chars,from:j+tickCount,end:end,count:tickCount,allowSuffix:false)?.close {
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

    // Unmatched leading ticks remain literal. Each shorter opening suffix
    // would search the same tail, so remember its longest match in one pass.
    private static func backtickMatch(_ chars:[Character],from start:Int,end:Int,count:Int,allowSuffix:Bool)->(close:Int,width:Int)? {
        var best:(close:Int,width:Int)?
        var j=start
        while j<end {
            if chars[j] == "`" {
                let run=countSame(chars,at:j,end:end,ch:"`")
                if run==count {return (j,run)}
                if allowSuffix && run<count && run>(best?.width ?? 0) {best=(j,run)}
                j+=run
            } else {j+=1}
        }
        return best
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
        var j=i,extraRound=0,extraSquare=0
        while j<end && !bareStopChars.contains(chars[j]) {
            switch chars[j] {
            case "(":extraRound-=1
            case ")":extraRound+=1
            case "[":extraSquare-=1
            case "]":extraSquare+=1
            default:break
            }
            j+=1
        }
        while j>i {
            let tail=chars[j-1]
            if tail == "." || tail == "," || tail == ";" {j-=1;continue}
            if tail == ")" && extraRound>0 {extraRound-=1;j-=1;continue}
            if tail == "]" && extraSquare>0 {extraSquare-=1;j-=1;continue}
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
                guard let match=backtickMatch(chars,from:i+count,end:end,count:count,allowSuffix:true) else {
                    plain.append(contentsOf:chars[i..<(i+count)])
                    i+=count
                    continue
                }
                plain.append(contentsOf:chars[i..<(i+count-match.width)])
                let close=match.close
                do {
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
                    i=close+match.width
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
