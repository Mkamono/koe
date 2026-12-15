import Cocoa

final class MeterView: NSView {
    var level: CGFloat = 0
    var finishing = false
    var badgeBelow = false
    var recent = [CGFloat](repeating:0,count:5)
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let color = NSColor(srgbRed:0.23,green:0.55,blue:0.92,alpha:1)
        let opacity: CGFloat = finishing ? 0.22 : 0.4 + 0.38 * level
        let center = color.withAlphaComponent(opacity)
        let edge = color.withAlphaComponent(0)
        let line = NSRect(x:0,y:badgeBelow ? 24 : 1,width:bounds.width,height:1.5)
        NSGradient(colors:[edge,center,center,center,edge])?.draw(in:line,angle:0)
        let badge = NSRect(x:(bounds.width-90)/2,y:badgeBelow ? 1 : bounds.height-21,width:90,height:20)
        let dark = effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let ink = dark ? NSColor(srgbRed:0.63,green:0.83,blue:1,alpha:1) :
            NSColor(srgbRed:0.10,green:0.34,blue:0.60,alpha:1)
        let bg = dark ? NSColor(srgbRed:0.12,green:0.20,blue:0.30,alpha:0.96) :
            NSColor(srgbRed:0.88,green:0.94,blue:1,alpha:0.96)
        bg.setFill()
        NSBezierPath(roundedRect:badge,xRadius:10,yRadius:10).fill()
        ink.setFill()
        for (i,v) in recent.enumerated() {
            let height:CGFloat = finishing ? 2 : 3 + v*10
            NSBezierPath(roundedRect:NSRect(x:badge.minX+9+CGFloat(i)*3.5,y:badge.midY-height/2,width:2,height:height),xRadius:1,yRadius:1).fill()
        }
        let title = finishing ? "確定中" : "音声入力中"
        let style:[NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:10.5,weight:.medium),.foregroundColor:ink]
        let size = title.size(withAttributes:style)
        title.draw(at:NSPoint(x:badge.minX+55-size.width/2,y:badge.midY-size.height/2),withAttributes:style)
    }
}

final class Indicator {
    let panel = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    let meter = MeterView()
    private var tick:Timer?
    private var counter = 0
    private var pid:pid_t?
    private var element: AXUIElement?
    init() {
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.contentView = meter
    }
    private func frame(_ el:AXUIElement) -> CGRect? {
        var pos:CFTypeRef?, size:CFTypeRef?
        var p = CGPoint.zero, s = CGSize.zero
        guard AXUIElementCopyAttributeValue(el,"AXPosition" as CFString,&pos) == .success,
              AXUIElementCopyAttributeValue(el,"AXSize" as CFString,&size) == .success,
              let pos,let size,AXValueGetValue(pos as! AXValue,.cgPoint,&p),
              AXValueGetValue(size as! AXValue,.cgSize,&s),s.width>4,s.height>4 else { return nil }
        return CGRect(x:p.x,y:(NSScreen.screens.first?.frame.maxY ?? 0)-p.y-s.height,width:s.width,height:s.height)
    }
    private func position() {
        var box:CGRect?
        if let pid,let node = focused(pid),!secure(node) {
            if element == nil { element = node }
            var role:CFTypeRef?
            AXUIElementCopyAttributeValue(node,"AXRole" as CFString,&role)
            if let element,CFEqual(node,element),["AXTextArea","AXTextField","AXComboBox","AXSearchField"].contains(role as? String ?? "") {
                box = frame(node)
            }
        }
        let screen = NSScreen.screens.first(where:{ box?.intersects($0.frame) == true }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {return}
        let field = box?.intersection(visible) ?? CGRect(x:visible.midX-60,y:visible.minY+24,width:120,height:1)
        guard !field.isNull,field.width>0 else {panel.orderOut(nil);return}
        let width = max(94,min(180,field.width))
        meter.badgeBelow = field.maxY + 25 > visible.maxY && field.minY - 27 >= visible.minY
        let left = min(visible.maxX-width,max(field.midX-width/2,visible.minX))
        let base = max(visible.minY,field.minY.rounded() - (meter.badgeBelow ? 27 : 4))
        let top = meter.badgeBelow ? base + 27 : min(visible.maxY,field.maxY.rounded()+24)
        let window = NSRect(x:left.rounded(),y:base,width:width.rounded(),height:max(27,top-base))
        if panel.frame != window { panel.setFrame(window,display:false) }
        if !panel.isVisible {panel.orderFrontRegardless()}
    }
    func start(pid:pid_t?,level:@escaping ()->CGFloat) {
        hide()
        self.pid = pid
        counter = 0
        meter.level = 0
        meter.recent = Array(repeating:0,count:5)
        meter.finishing = false
        position()
        meter.needsDisplay = true
        let timer = Timer(timeInterval:0.066,repeats:true) { [weak self] _ in
            guard let self else {return}
            self.counter += 1
            if self.counter % 5 == 0 { self.position() }
            let next = level()
            self.meter.level += (next-self.meter.level) * (next > self.meter.level ? 0.55 : 0.20)
            self.meter.recent.removeFirst()
            self.meter.recent.append(next)
            self.meter.needsDisplay = true
        }
        tick = timer
        RunLoop.main.add(timer,forMode:.common)
    }
    func finish() {
        tick?.invalidate()
        meter.finishing = true
        position()
        meter.needsDisplay = true
    }
    func hide() {
        tick?.invalidate()
        tick = nil
        element = nil
        panel.orderOut(nil)
    }
}
