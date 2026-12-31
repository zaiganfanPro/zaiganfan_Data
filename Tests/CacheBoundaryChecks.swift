import Foundation
import AVFoundation
@main struct CacheBoundaryChecks {
 static func main() throws {
    let line=try StudioLibrary.read(URL(fileURLWithPath:CommandLine.arguments[1])).active
    let shots=Array(line.shots.prefix(3))
    let p=try SegmentCache.plan(shots,true)
    var visual=shots;visual[1].rotationDegrees=180
    let v=try SegmentCache.plan(visual,true)
    precondition(v.audio.map{$0.file}==p.audio.map{$0.file} && v.video[1].file != p.video[1].file)
    var gain=shots;gain[1].productionGain=0.433
    let g=try SegmentCache.plan(gain,true)
    precondition(g.video.map{$0.file}==p.video.map{$0.file} && g.audio[1].file != p.audio[1].file)
    var labelled=shots;labelled[0].description="标签"
    let l=try SegmentCache.plan(labelled,true)
    precondition(l.movie==p.movie)
    for shift in [-3,3] {
        let test=try Magnetic.roll(shots,before:1,shift:shift)
        let plan=try SegmentCache.plan(test,true)
        precondition(plan.audio.count==2 && plan.audio[0].range==0..<2)
        let u=try SegmentCache.render(test,true,nil){print("roll",shift,$0)}
        let item=AVURLAsset(url:u)
        precondition(abs(item.duration.seconds-10.16)<0.001)
        for t in item.tracks {precondition(abs(t.timeRange.duration.seconds-10.16)<0.001)}
        print(u.path)
    }
    let t=Date()
    let url=try SegmentCache.render(line.shots,true,nil){stats in precondition(stats.wholeHit)}
    print("cache hit",url.lastPathComponent,Date().timeIntervalSince(t))
 }
}
