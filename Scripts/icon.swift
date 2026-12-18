import AppKit
let out = URL(fileURLWithPath:CommandLine.arguments[1])
for n in [16,32,128,256,512] {
  for scale in [1,2] {
    let sz = n*scale
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:sz,pixelsHigh:sz,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let ctx=NSGraphicsContext(bitmapImageRep:rep)!
    NSGraphicsContext.current=ctx
    let g=ctx.cgContext
    g.scaleBy(x:CGFloat(sz)/1024,y:CGFloat(sz)/1024)
    let base=NSBezierPath(roundedRect:NSRect(x:86,y:86,width:852,height:852),xRadius:194,yRadius:194)
    let shadow=NSShadow();shadow.shadowColor=NSColor.black.withAlphaComponent(0.32);shadow.shadowBlurRadius=20;shadow.shadowOffset=NSSize(width:0,height:-12)
    g.saveGState();shadow.set();NSColor.black.setFill();base.fill();g.restoreGState()
    NSGradient(starting:NSColor(srgbRed:0.17,green:0.18,blue:0.23,alpha:1),ending:NSColor(srgbRed:0.035,green:0.04,blue:0.07,alpha:1))!.draw(in:base,angle:-90)
    NSColor.white.withAlphaComponent(0.16).setStroke();base.lineWidth=4;base.stroke()
    let center=NSPoint(x:512,y:512)
    for (r,angle,color) in [(284.0,140.0,NSColor(srgbRed:0.31,green:0.65,blue:1,alpha:1)),(183.0,220.0,NSColor(srgbRed:0.27,green:0.85,blue:0.73,alpha:1))]{
      let circle=NSBezierPath(ovalIn:NSRect(x:512-r,y:512-r,width:r*2,height:r*2));circle.lineWidth=72;color.withAlphaComponent(0.16).setStroke();circle.stroke()
      let arc=NSBezierPath();arc.appendArc(withCenter:center,radius:r,startAngle:90,endAngle:angle,clockwise:true);arc.lineWidth=72;arc.lineCapStyle = .round;color.setStroke();arc.stroke()
    }
    NSColor.white.setFill();NSBezierPath(ovalIn:NSRect(x:454,y:454,width:116,height:116)).fill()
    ctx.flushGraphics()
    try rep.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent("icon_\(n)x\(n)"+(scale==2 ? "@2x":"")+".png"))
  }
}
