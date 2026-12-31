import AppKit
let folder=URL(fileURLWithPath:CommandLine.arguments[1])
for side in [16,32,128,256,512] {
 for mult in 1...2 {
    let n=side*mult
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
    let t=NSAffineTransform();t.scale(by:CGFloat(n)/1024);t.concat()
    let body=NSBezierPath(roundedRect:NSRect(x:62,y:62,width:900,height:900),xRadius:213,yRadius:213)
    NSGradient(starting:NSColor(srgbRed:0.19,green:0.20,blue:0.25,alpha:1),ending:NSColor(srgbRed:0.035,green:0.04,blue:0.075,alpha:1))!.draw(in:body,angle:-85)
    NSColor.white.withAlphaComponent(0.2).setStroke();body.lineWidth=6;body.stroke()
    let colors=[NSColor(srgbRed:0.37,green:0.91,blue:0.99,alpha:1),NSColor(srgbRed:0.33,green:0.49,blue:1,alpha:1),NSColor(srgbRed:0.75,green:0.43,blue:1,alpha:1)]
    for i in 0..<3 {
        let x=CGFloat(260+i*157), w=CGFloat(440-i*122)
        let p=NSBezierPath();p.move(to:NSPoint(x:x,y:512-w*0.62));p.line(to:NSPoint(x:x+w*0.84,y:512));p.line(to:NSPoint(x:x,y:512+w*0.62))
        p.lineWidth=78;p.lineCapStyle = .round;p.lineJoinStyle = .round
        colors[i].setStroke();p.stroke()
    }
    let name="icon_\(side)x\(side)"+(mult==2 ? "@2x":"")+".png"
    try rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name))
 }
}
