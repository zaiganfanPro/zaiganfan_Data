import AVFoundation
import AppKit
let dir = URL(fileURLWithPath:CommandLine.arguments[1])
let json = try JSONSerialization.jsonObject(with: Data(contentsOf:dir.appendingPathComponent("timeline.json"))) as! [String:Any]
let clips = json["clips"] as! [[String:Any]]
let gen = AVAssetImageGenerator(asset: AVURLAsset(url: dir.appendingPathComponent("roughcut.mp4")))
gen.requestedTimeToleranceBefore = .zero
gen.requestedTimeToleranceAfter = .zero
let sheet = NSImage(size:NSSize(width:clips.count*115, height:612))
sheet.lockFocus()
for (i,c) in clips.enumerated() {
    let a=c["timeline_in"] as! Int, b=c["timeline_out"] as! Int
    for (j,f) in [a,(a+b)/2,b-1].enumerated() {
        let cg = try gen.copyCGImage(at:CMTime(value:Int64(f),timescale:25),actualTime:nil)
        NSImage(cgImage:cg,size:.zero).draw(in:NSRect(x:i*115,y:(2-j)*204,width:115,height:204))
    }
}
sheet.unlockFocus()
try NSBitmapImageRep(data:sheet.tiffRepresentation!)!.representation(using:.jpeg,properties:[:])!.write(to:dir.appendingPathComponent("抽帧.jpg"))
