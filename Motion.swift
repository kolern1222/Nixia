import AppKit
import ImageIO
import QuartzCore

// 姿势编号 0–15 为原始表情，其后 9 帧为新增动作图集。
enum Pose {
    static let typing=16, thinking=19, cheer=20, low=21, wave=22, yawn=23, sleep=24
    static let reading=25, asleep=33
    // 夜读动画时间轴：相对起始秒数与 night.png 帧索引的映射。
    static let nightCues:[(Double,Int)] = [
        (0,0),(1.9,1),(2.22,2),(3.6,0),(5.1,1),(5.45,2),
        (6.5,3),(7.6,4),(8.85,5),(9.7,3),(10.4,5),(11.05,6),
        (11.85,7),(13.05,8),(14.3,7),(15.1,8)
    ]
    static let nightDuration=16.0
    // 解码单帧到独立低分辨率位图，避免 CGImage.cropping 永久拽住整张 1254×1254 原图。
    static func decodeTight(_ url:URL,maxPixels:Int=280) -> NSImage? {
        autoreleasepool {
            guard let src=CGImageSourceCreateWithURL(url as CFURL,nil) else{return nil}
            let opts:[CFString:Any]=[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceShouldCacheImmediately:false,
                kCGImageSourceShouldCache:false,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:maxPixels
            ]
            guard let cg=CGImageSourceCreateThumbnailAtIndex(src,0,opts as CFDictionary) else{return nil}
            return NSImage(cgImage:cg,size:NSSize(width:cg.width,height:cg.height))
        }
    }
    static func load(_ url:URL) -> [NSImage?] {
        autoreleasepool {
            let opts:[CFString:Any]=[kCGImageSourceShouldCache:false,kCGImageSourceShouldCacheImmediately:false]
            guard let src=CGImageSourceCreateWithURL(url as CFURL,nil),
                  let sheet=CGImageSourceCreateImageAtIndex(src,0,opts as CFDictionary) else{return []}
            let w=sheet.width/3,h=sheet.height/3
            let target=min(240,max(w-4,1))
            let space=CGColorSpaceCreateDeviceRGB()
            let bitmapInfo=CGImageAlphaInfo.premultipliedLast.rawValue
            return (0..<9).map { i in
                let box=CGRect(x:i%3*w+2,y:i/3*h+2,width:w-4,height:h-4)
                guard let crop=sheet.cropping(to:box),
                      let ctx=CGContext(data:nil,width:target,height:target,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:bitmapInfo) else{return nil}
                ctx.interpolationQuality = .high
                ctx.draw(crop,in:CGRect(x:0,y:0,width:target,height:target))
                guard let flat=ctx.makeImage() else{return nil}
                return NSImage(cgImage:flat,size:NSSize(width:target,height:target))
            }
        }
    }
}

extension Sprite {
    func animatePose(_ idx:Int) {
        for key in ["type","hop","nod","story"] {portrait.removeAnimation(forKey:key)}
        guard motion else{return}
        if idx == Pose.reading {
            let animation=CAKeyframeAnimation(keyPath:"contents")
            let frames=Pose.nightCues.compactMap { cue in
                pet.picture(Pose.reading+cue.1)?.cgImage(forProposedRect:nil,context:nil,hints:nil)
            }
            guard frames.count==Pose.nightCues.count else{return}
            animation.values=frames
            animation.keyTimes=Pose.nightCues.map{NSNumber(value:$0.0/Pose.nightDuration)}
            animation.calculationMode = .discrete
            animation.duration=Pose.nightDuration
            portrait.add(animation,forKey:"story")
        } else if idx == Pose.typing {
            let seq=[16,17,16,17,16,18,16,17,16,17,16,17,16]
            let animation=CAKeyframeAnimation(keyPath:"contents")
            animation.values=seq.compactMap{ pet.picture($0)?.cgImage(forProposedRect:nil,context:nil,hints:nil) }
            animation.keyTimes=[0,0.056,0.12,0.18,0.25,0.42,0.46,0.53,0.59,0.65,0.71,0.78,0.84]
            animation.calculationMode = .discrete
            animation.duration=4.3;animation.repeatCount = .infinity
            portrait.add(animation,forKey:"type")
        } else if idx == Pose.cheer {
            let hop=CAKeyframeAnimation(keyPath:"position.y")
            hop.values=[0,-2,7,9,7,0,3,0];hop.keyTimes=[0,0.09,0.24,0.36,0.46,0.68,0.8,1]
            hop.isAdditive=true;hop.duration=0.63
            portrait.add(hop,forKey:"hop")
        } else if idx == Pose.thinking || idx == Pose.wave {
            let tilt=CAKeyframeAnimation(keyPath:"transform.rotation")
            tilt.values=[0,0.055,-0.03,0];tilt.duration=idx==Pose.wave ? 0.75:2.8
            tilt.calculationMode = .cubic
            portrait.add(tilt,forKey:"nod")
        }
    }
}
