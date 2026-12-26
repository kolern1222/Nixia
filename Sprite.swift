import AppKit
import QuartzCore

final class Sprite:NSView {
    let portrait=CALayer(),tray=CALayer(),bars=[CALayer(),CALayer()]
    var start=NSPoint.zero,origin=NSPoint.zero
    var dragged=false,over=false
    private var pressStart:TimeInterval?
    var face = -1
    var motion:Bool { !pet.m.reduced && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    override var isFlipped:Bool {false}
    override func accessibilityPerformPress() -> Bool {
        pet.poke(1);return true
    }
    override func accessibilityPerformShowMenu()->Bool {
        pet.menu()
        return true
    }
    func build(){
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("妮夏 · 快聊")
        setAccessibilityHelp("单击快聊，双击工作台，拖动换位置，右键、Control 单击或长按打开菜单")
        wantsLayer=true
        layer?.masksToBounds=false
        layer?.addSublayer(portrait);layer?.addSublayer(tray)
        portrait.contentsGravity = .resizeAspect
        portrait.anchorPoint=CGPoint(x:0.5,y:0.04)
        portrait.shadowColor=NSColor.brown.cgColor
        portrait.shadowOpacity=0.13;portrait.shadowRadius=2;portrait.shadowOffset=CGSize(width:0,height:-2)
        tray.backgroundColor=NSColor(red:1,green:0.98,blue:0.94,alpha:0.97).cgColor
        tray.cornerRadius=7;tray.borderWidth=0.7;tray.borderColor=NSColor.brown.withAlphaComponent(0.25).cgColor
        for b in bars {
            let track=CALayer()
            track.backgroundColor=NSColor.brown.withAlphaComponent(0.19).cgColor
            track.cornerRadius=1.5;tray.addSublayer(track);track.addSublayer(b);b.cornerRadius=1.5
        }
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeAlways,.mouseEnteredAndExited],owner:self))
        breathe()
    }
    override func layout(){
        super.layout()
        CATransaction.begin();CATransaction.setDisableActions(true)
        let width=bounds.width
        portrait.bounds=CGRect(x:0,y:0,width:width-9,height:width-9)
        portrait.position=CGPoint(x:width/2,y:17+(width-9)*0.04)
        tray.frame=CGRect(x:width*0.15,y:3,width:width*0.7,height:15)
        for (i,b) in bars.enumerated(){b.superlayer?.frame=CGRect(x:8,y:9-i*5,width:Int(width*0.7)-16,height:3)}
        paintBars()
        CATransaction.commit()
    }
    func paintBars(){
        tray.isHidden=defaults.bool(forKey:"hideBars")
        for (i,b) in bars.enumerated(){
            let value=pet.m.n(i==0 ? "left":"weekly")
            b.backgroundColor=NSColor(meter(value)).cgColor
            b.frame=CGRect(x:0,y:0,width:(b.superlayer?.bounds.width ?? 0)*max(0,value)/100,height:3)
        }
    }
    func breathe(){
        portrait.removeAnimation(forKey:"breath")
        if face>=0 {animatePose(face)}
        guard motion else{return}
        let a=CABasicAnimation(keyPath:"position.y")
        a.fromValue=0;a.toValue=2.4;a.isAdditive=true;a.duration=1.85;a.autoreverses=true;a.repeatCount = .infinity
        a.timingFunction=CAMediaTimingFunction(name:.easeInEaseOut)
        portrait.add(a,forKey:"breath")
    }
    func setFace(_ idx:Int){
        guard idx != face, let image=pet.picture(idx == Pose.reading ? Pose.asleep:idx) else {return}
        face=idx
        CATransaction.begin();CATransaction.setDisableActions(true)
        animatePose(idx)
        portrait.contents=image.cgImage(forProposedRect:nil,context:nil,hints:nil)
        CATransaction.commit()
    }
    func pop(stars:Bool=false){
        guard motion else{return}
        let a=CAKeyframeAnimation(keyPath:"transform.scale")
        a.values=[1,0.94,1.035,0.986,1];a.keyTimes=[0,0.18,0.51,0.79,1];a.duration=0.44
        portrait.add(a,forKey:"pop")
        guard stars else{return}
        for i in 0..<6 {
            let star=CAShapeLayer()
            let path=CGMutablePath()
            for k in 0..<8 {
                let angle=Double(k)*Double.pi/4
                let r=k%2==0 ? 6.0:1.8
                let v=CGPoint(x:cos(angle)*r,y:sin(angle)*r*1.2)
                if k==0{path.move(to:v)}else{path.addLine(to:v)}
            }
            path.closeSubpath();star.path=path;star.fillColor=NSColor(red:1,green:0.71,blue:0.19,alpha:1).cgColor
            star.strokeColor=NSColor.white.cgColor;star.lineWidth=0.7;star.opacity=0
            let x=bounds.width*(i%2==0 ? 0.14:0.86),y=bounds.height*(0.25+Double(i/2)*0.21)
            star.position=CGPoint(x:x,y:y);layer?.addSublayer(star)
            let rise=CABasicAnimation(keyPath:"position.y");rise.fromValue=y;rise.toValue=y+24
            let spin=CABasicAnimation(keyPath:"transform.rotation");spin.fromValue=0;spin.toValue=1.8
            let alpha=CAKeyframeAnimation(keyPath:"opacity");alpha.values=[0,1,1,0]
            let group=CAAnimationGroup();group.animations=[rise,spin,alpha];group.duration=0.76;group.beginTime=CACurrentMediaTime()+Double(i)*0.06
            star.add(group,forKey:"sparkle")
            DispatchQueue.main.asyncAfter(deadline:.now()+1.3){star.removeFromSuperlayer()}
        }
    }
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func mouseEntered(with event:NSEvent){over=true;pet.update()}
    override func mouseExited(with event:NSEvent){over=false;pet.update()}
    override func mouseDown(with event:NSEvent){
        pressStart=nil
        dragged=false
        if event.modifierFlags.contains(.control){
            pet.menu(event)
            return
        }
        pressStart=event.timestamp
        start=NSEvent.mouseLocation;origin=pet.window.frame.origin
    }
    override func mouseDragged(with event:NSEvent){
        guard pressStart != nil else{return}
        let p=NSEvent.mouseLocation
        if abs(p.x-start.x)+abs(p.y-start.y)>4 {dragged=true}
        if dragged {
            pet.pendingClick?.cancel();setFace(8);pet.hideBoard()
            pet.window.setFrameOrigin(NSPoint(x:origin.x+p.x-start.x,y:origin.y+p.y-start.y))
        }
    }
    override func mouseUp(with event:NSEvent){
        guard let began=pressStart else{return}
        pressStart=nil
        if dragged {dragged=false;pet.place(pet.window.frame.origin);pop();pet.update()}
        else if event.timestamp-began>=0.65 {pet.menu()}
        else {pet.poke(event.clickCount)}
    }
    override func rightMouseDown(with event:NSEvent){
        pressStart=nil
        dragged=false
        pet.menu(event)
    }
}
