import Foundation
import AVFoundation
@main struct CheckM2 {
 static func main() throws {
    let line=try StudioLibrary.read(URL(fileURLWithPath:CommandLine.arguments[1])).active
    let shots=line.shots
    let seq=try SequencePlayer(shots,portrait:true)
    let item=try seq.item(shots)
    print("sequence",seq.composition.duration.seconds,item.videoComposition!.instructions.count)
    let idx=shots.firstIndex{$0.videoChoices.count>1 && $0.frameCount>24}!
    let changed=try Magnetic.camera(shots,at:idx,frame:24,angle:1)
    _=try seq.layout(changed)
    let range=shots[0].piece(0..<35,fresh:true)
    var test=[shots[1],shots[0],shots[2]]
    for lane in [2,3,-2] {test=try Magnetic.attach(test,at:42,source:range,lane:lane)}
    let edit=try CutTimeline.build(test,portrait:true)
    try edit.save(URL(fileURLWithPath:CommandLine.arguments[2]))
    _=try SequencePlayer(test,portrait:true).item(test)
    for m in TrimMode.allCases {
        let result=try Magnetic.trim(shots,at:1,mode:m,by:1)
        let n=result.reduce(0){$0+$1.frameCount}
        precondition(n==(m == .head ? 4699:m == .tail ? 4701:4700))
    }
    print("PASS live angle, connections and trims")
 }
}
