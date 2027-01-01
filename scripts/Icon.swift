import AppKit
let path="MenuMinimal.iconset"
try FileManager.default.createDirectory(atPath:path,withIntermediateDirectories:true)
for n in [16,32,128,256,512] {
 for factor in [1,2] {
    let edge=n*factor
    let image=NSImage(size:NSSize(width:edge,height:edge))
    image.lockFocus()
    let transform=NSAffineTransform()
    transform.scale(by:CGFloat(edge)/1024)
    transform.concat()
    let square=NSBezierPath(roundedRect:NSRect(x:100,y:100,width:824,height:824),xRadius:192,yRadius:192)
    NSGraphicsContext.saveGraphicsState()
    let shadow=NSShadow();shadow.shadowOffset=NSSize(width:0,height:-12);shadow.shadowBlurRadius=24;shadow.shadowColor=NSColor.black.withAlphaComponent(0.24);shadow.set()
    NSColor.systemBlue.setFill();square.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors:[NSColor(srgbRed:0.08,green:0.25,blue:0.85,alpha:1),NSColor(srgbRed:0.05,green:0.51,blue:0.99,alpha:1),NSColor(srgbRed:0.31,green:0.83,blue:1,alpha:1)])!.draw(in:square,angle:73)
    NSColor.white.withAlphaComponent(0.35).setStroke();square.lineWidth=7;square.stroke()
    for (x,y,w,h,alpha) in [(240,549,544,156,1.0),(328,319,456,156,0.68)] {
        let rect=NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:78,yRadius:78)
        NSGraphicsContext.saveGraphicsState()
        let shadow=NSShadow();shadow.shadowOffset=NSSize(width:0,height:-12);shadow.shadowBlurRadius=18;shadow.shadowColor=NSColor.black.withAlphaComponent(0.17);shadow.set()
        NSColor.white.withAlphaComponent(alpha).setFill();rect.fill()
        NSGraphicsContext.restoreGraphicsState()
        if y>500 {
           NSColor(srgbRed:0.05,green:0.45,blue:0.95,alpha:1).setFill()
           for cx in [424,512,600]{NSBezierPath(ovalIn:NSRect(x:cx-26,y:601,width:52,height:52)).fill()}
        }
    }
    image.unlockFocus()
    let data=NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!
    try data.write(to:URL(fileURLWithPath:"\(path)/icon_\(n)x\(n)\(factor==2 ? "@2x":"").png"))
 }
}
