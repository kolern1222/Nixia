import AppKit
func hue(_ rgb:Int)->NSColor {
    NSColor(srgbRed:CGFloat(rgb>>16)/255,green:CGFloat(rgb>>8&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
}
func draw(_ n:Int,_ name:String) throws {
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let ctx=NSGraphicsContext(bitmapImageRep:rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current=ctx
    let g=ctx.cgContext
    let k=CGFloat(n)/1024
    g.scaleBy(x:k,y:k)
    let tile=NSBezierPath(roundedRect:NSRect(x:85,y:85,width:854,height:854),xRadius:194,yRadius:194)
    g.saveGState()
    g.setShadow(offset:CGSize(width:0,height:-13*k),blur:26*k,color:hue(0x502a22).withAlphaComponent(0.32).cgColor)
    hue(0xffe5ba).setFill();tile.fill()
    g.restoreGState()
    tile.addClip()
    NSGradient(colors:[hue(0xfff4d9),hue(0xffc58d)])!.draw(in:tile,angle:-90)
    for (r,c) in [(CGFloat(150),0xffdfaa),(118,0xffca81),(89,0xff9946)]{
        hue(c).setFill();NSBezierPath(ovalIn:NSRect(x:728-r,y:747-r,width:2*r,height:2*r)).fill()
    }
    func hill(_ y:CGFloat,_ a:CGFloat,_ b:CGFloat,_ end:CGFloat,_ c:Int){
        let p=NSBezierPath();p.move(to:.init(x:0,y:y))
        p.curve(to:.init(x:1024,y:end),controlPoint1:.init(x:370,y:a),controlPoint2:.init(x:630,y:b))
        p.line(to:.init(x:1024,y:0));p.line(to:.zero);p.close();hue(c).setFill();p.fill()
    }
    hill(355,570,98,457,0xf7b07c)
    hill(153,168,493,315,0xe38a5f)
    hill(250,321,60,208,0xbf5940)
    let p=NSBezierPath()
    p.move(to:.init(x:317,y:315));p.line(to:.init(x:317,y:718))
    p.line(to:.init(x:704,y:315));p.line(to:.init(x:704,y:550))
    p.lineWidth=108;p.lineCapStyle = .round;p.lineJoinStyle = .round
    hue(0x673329).setStroke();p.stroke()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Nixia.iconset/"+name+".png"))
}
try FileManager.default.createDirectory(atPath:"Nixia.iconset",withIntermediateDirectories:true)
for s in [16,32,128,256,512]{
    try draw(s,"icon_\(s)x\(s)")
    try draw(s*2,"icon_\(s)x\(s)@2x")
}
