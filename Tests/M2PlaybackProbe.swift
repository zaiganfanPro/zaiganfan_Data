import AVFoundation
import Foundation
@main struct PlaybackTest {
 static func main() throws {
    let shots=try StudioLibrary.read(URL(fileURLWithPath:CommandLine.arguments[1])).active.shots
    let seq=try SequencePlayer(shots,portrait:true)
    let item=try seq.item(shots)
    let player=AVPlayer(playerItem:item)
    player.isMuted=true
    let output=AVPlayerItemVideoOutput(pixelBufferAttributes:nil)
    item.add(output)
    var stalls=0, seen=Set<Int>(), maxGap=0.0, last=0.0
    let observer=NotificationCenter.default.addObserver(forName:.AVPlayerItemPlaybackStalled,object:item,queue:.main){_ in stalls+=1}
    player.seek(to:CMTime(value:3725,timescale:25), toleranceBefore:.zero,toleranceAfter:.zero){_ in player.play()}
    let start=Date()
    while Date().timeIntervalSince(start)<24 {
        RunLoop.main.run(until:Date().addingTimeInterval(0.008))
        let t=player.currentTime()
        if t.seconds>=149 && output.hasNewPixelBuffer(forItemTime:t) {
           var actual=CMTime.invalid
           if output.copyPixelBuffer(forItemTime:t,itemTimeForDisplay:&actual) != nil {
              seen.insert(Int((actual.seconds*25).rounded()))
              if last>0 {maxGap=max(maxGap,Date.timeIntervalSinceReferenceDate-last)}
              last=Date.timeIntervalSinceReferenceDate
           }
        }
        if t.seconds>=157 {break}
    }
    player.pause()
    NotificationCenter.default.removeObserver(observer)
    print("end",player.currentTime().seconds,"stalls",stalls,"frames",seen.count,"max wall gap",maxGap,"absent",Array(Set(3725..<3925).subtracting(seen)).sorted().prefix(15))
 }
}
