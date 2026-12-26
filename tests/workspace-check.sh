#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
suite="nixia-check-$$-$(date +%s)"
trap 'rm -rf "$tmp"; defaults delete "$suite" >/dev/null 2>&1 || true; rm -f "$HOME/Library/Preferences/$suite.plist"' EXIT
cp tests/mock-host.mjs "$tmp/agent-host.mjs"
sed -e "s|let defaults=UserDefaults.standard|let defaults=UserDefaults(suiteName:\"$suite\")!|" -e '/^let pet=Pet()/,$d' -e 's|let resources=Bundle.main.resourceURL!|let resources=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)|' -e 's|resources.appendingPathComponent(script+".mjs").path|URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("agent-host.mjs").path|' main.swift > "$tmp/main.swift"
cat >> "$tmp/main.swift" <<'SWIFT'
let pet=Pet()
var mode=Residency(follows:false)
for hidden:Bool? in [false,true,nil] {assert(mode.action(hostHidden:hidden) == .show)}
mode.follows=true
assert(mode.action(hostHidden:nil) == .show)
assert(mode.action(hostHidden:true) == .hide)
assert(mode.action(hostHidden:false) == .show)
assert(mode.action(hostHidden:nil) == .quit)
mode.follows=false
assert(mode.action(hostHidden:nil) == .show)
print("Independent, follow, hide and quit transitions OK")
let m=pet.m
assert(Notebook().channel == .smart && Notebook(provider:"codex").channel == .codex)
m.channel = .smart
m.draft="设计一张海报"
assert(m.canSend && !m.showRouter)
m.suggestion = .agy
assert(m.showRouter && !m.canSend && m.stageDraft(.agy))
assert(m.channel == .agy && !m.showRouter && m.draft=="设计一张海报")
m.draft="已有草稿"
m.channel = .smart
assert(m.draft=="设计一张海报" && m.suggestion == .agy && !m.stageDraft(.agy))
m.draft="另一项任务"
assert(m.suggestion==nil && m.canSend)
m.suggestion = .deepseek
assert(m.stageDraft(.deepseek) && m.draft=="另一项任务")
m.clearChat()
m.channel = .smart
assert(m.suggestion == .deepseek)
m.clearChat()
assert(!m.showRouter && !m.canSend)
print("Four channels, retained recommendations, duplicate billing guard and draft isolation OK")
let suite="nixia-tests-"+UUID().uuidString
let store=UserDefaults(suiteName:suite)!
var book=Notebook(name:"不发给模型",folder:"/example",provider:"deepseek",breaks:true,minutes:60)
book.save(store)
assert(Notebook.read(store)==book)
Notebook().save(store)
assert(store.data(forKey:Notebook.key)==nil)
store.removePersistentDomain(forName:suite)
m.book=book;m.channel = .deepseek
m.draft="你好";assert(m.canSend)
m.continuous=true
for i in 0...3 {m.answered("q\(i)","reply")}
assert(m.turns.count==3 && m.turns.first?.question=="q1")
let payload=String(data:m.payload("a"),encoding:.utf8)!
assert(!payload.contains(book.name) && !payload.contains(book.folder) && !payload.contains("q0"))
m.channel = .codex
m.draft="独立";assert(!m.canSend)
m.info=["left":20,"at":Date().timeIntervalSince1970*1000]
assert(!m.canSend)
m.info["left"]=21
assert(m.canSend && m.reply.isEmpty && m.payload("c")==Data("c".utf8))
m.channel = .deepseek
m.continuous=false
assert(m.turns.isEmpty && m.draft.isEmpty)
m.clearChat()
assert(!m.expanded)
let input=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("draft.md")
try "draft".write(to:input,atomically:true,encoding:.utf8)
assert(DraftFile.read(input) == .success("draft"))
try String(repeating:"a",count:3001).write(to:input,atomically:true,encoding:.utf8)
assert(DraftFile.read(input) == .failure(.length))
let sheet=Pose.load(URL(fileURLWithPath:"poses.png"))
assert(sheet.count==9 && sheet.allSatisfy{$0 != nil})
import ImageIO
let night=Pose.load(URL(fileURLWithPath:"night.png"))
let cues=Pose.nightCues
assert(night.count==9 && night.allSatisfy{$0 != nil})
assert(Set(cues.map{$0.1})==Set(0...8))
let output=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("night.gif")
let gif=CGImageDestinationCreateWithURL(output as CFURL,"com.compuserve.gif" as CFString,cues.count,nil)!
CGImageDestinationSetProperties(gif,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
for (i,cue) in cues.enumerated() {
    let end=i+1<cues.count ? cues[i+1].0:Pose.nightDuration
    assert(end>cue.0)
    let bitmap=CGContext(data:nil,width:320,height:320,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    bitmap.setFillColor(red:1,green:0.964,blue:0.91,alpha:1)
    bitmap.fill(CGRect(x:0,y:0,width:320,height:320))
    bitmap.interpolationQuality = .high
    bitmap.draw(night[cue.1]!.cgImage(forProposedRect:nil,context:nil,hints:nil)!,in:CGRect(x:10,y:10,width:300,height:300))
    CGImageDestinationAddImage(gif,bitmap.makeImage()!,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:end-cue.0]] as CFDictionary)
}
precondition(CGImageDestinationFinalize(gif))
let preview=CGImageSourceCreateWithURL(output as CFURL,nil)!
assert(CGImageSourceGetCount(preview)==cues.count)
print("18 poses and 16 second story preview verified")
SWIFT
cat tests/relay.swift tests/workspace.swift tests/memory.swift tests/native.swift tests/mentions.swift tests/inbox.swift tests/studio.swift tests/persistence.swift >> "$tmp/main.swift"
echo "defaults.removePersistentDomain(forName:\"$suite\")" >> "$tmp/main.swift"
swift_files=()
for f in *.swift; do
    [ "$f" = "main.swift" ] && continue
    swift_files+=("$f")
done
swiftc -j 1 -disable-batch-mode -Onone "${swift_files[@]}" "$tmp/main.swift" -o "$tmp/check"
NIXIA_WORKTREE_ROOT="$tmp/worktrees" "$tmp/check" "$tmp"
if [ -n "${NIXIA_TEST_GIF:-}" ]; then cp "$tmp/night.gif" "$NIXIA_TEST_GIF"; fi
