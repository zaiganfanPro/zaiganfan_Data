import Foundation
import AVFoundation
@main struct M31Checks {
 static func main() throws {
    let shots=try StudioLibrary.read(URL(fileURLWithPath:CommandLine.arguments[1])).active.shots
    let src=shots[5].piece(0..<70,fresh:true)
    var base=try Magnetic.attach(Array(shots.prefix(3)),at:30,source:src,lane:3)
    var group=Set<UUID>()
    for i in base.indices where base[i].layers?.first?.lane==3 {
        var l=base[i].layers![0]
        group.insert(l.connectionID!)
        l.mark(LayerKey(frame:src.firstFrame,x:0.22,y:0.2,scale:0.3))
        l.mark(LayerKey(frame:src.firstFrame+68,x:0.78,y:0.8,scale:0.6))
        precondition(abs(l.pose(src.firstFrame+34).x-0.5)<0.001)
        l.pinned=true
        base[i].layers=[l]
    }
    precondition(group.count==1)
    func check(_ timeline:[StoryboardShot])throws{
        var frames=[Int](),t=0
        for s in timeline {
            if let l=s.layers?.first {
                frames+=Array(t..<t+s.frameCount)
                precondition(l.frame==src.firstFrame+t-30)
            }
            t+=s.frameCount
        }
        precondition(frames==Array(30..<100))
        _=try SequencePlayer(timeline,portrait:true).item(timeline)
    }
    try check(base)
    try check(Magnetic.primary(base){try Magnetic.move($0,from:0,to:2)})
    try check(Magnetic.primary(base){try Magnetic.splice($0,0..<25,with:[])})
    let doc=try CutTimeline.build(base,portrait:true)
    try doc.save(URL(fileURLWithPath:CommandLine.arguments[2]))
    print("PASS 70 frames, pin, reorder, ripple, interpolated motion")
 }
}
