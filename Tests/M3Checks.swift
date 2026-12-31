import AVFoundation
import Foundation
@main struct M3Checks {
 static func main() throws {
    let line=try StudioLibrary.read(URL(fileURLWithPath:CommandLine.arguments[1])).active
    let shots=line.shots
    let engine=try SequencePlayer(shots,portrait:true)
    let item=try engine.item(shots)
    let level=try MixLevel.read(shots[5],-1)
    precondition(level.peak>level.rms && level.rms>0)
    print("peak/RMS",level.peak,level.rms)
    let changed=try Magnetic.mix(shots,at:5,lane:-1,value:level.suggested,all:false)
    item.audioMix=engine.mix(changed)
    let v=shots.firstIndex(where:{$0.layers?.isEmpty==false})!
    var resized=changed;resized[v].layers?[0].scale=0.5
    item.videoComposition=try engine.layout(resized)
    let source=shots[0].piece(0..<35,fresh:true)
    let group=try Magnetic.attach(Array(shots.prefix(3)),at:42,source:source,lane:-2)
    let linked=try Magnetic.moveLayer(group,index:1,lane:-2,delta:15)
    var frames=[Int](),offset=0
    for s in linked {
        if s.layers?.first?.lane == -2 {frames+=Array(offset..<offset+s.frameCount)}
        offset+=s.frameCount
    }
    precondition(frames==Array(57..<92))
    let mixed=try Magnetic.mix(linked,at:0,lane:-2,value:0.5,all:true)
    let e=try SequencePlayer(mixed,portrait:true)
    let preview=try e.item(mixed)
    preview.audioMix=e.mix(mixed,solo:-2)
    precondition(preview.audioMix!.inputParameters.count==2)
    try CutTimeline.build(mixed,portrait:true).save(URL(fileURLWithPath:CommandLine.arguments[2]))
    print("PASS",shots.count,item.duration.seconds,frames.count)
 }
}
