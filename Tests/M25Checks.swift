import AVFoundation
import Foundation
@main struct CheckM25 {
 static func main() throws {
    let line=try StudioLibrary.read(URL(fileURLWithPath:CommandLine.arguments[1])).active
    let shots=line.shots
    let idx=shots.firstIndex{$0.videoChoices.count>1}!
    for v in shots[idx].videoChoices {try ProxyCache.makeProxy(v.path); print(ProxyCache.video(v.path))}
    var test=Array(shots.prefix(3))
    let range=shots[0].piece(0..<35,fresh:true)
    for lane in [2,3,4,-2,-3] {test=try Magnetic.attach(test,at:42,source:range,lane:lane)}
    for i in test.indices where test[i].layers != nil {
        test[i].layers?[2].x=0.2;test[i].layers?[2].y=0.72;test[i].layers?[2].scale=0.27
        test[i].layers?[4].gain=0.09
    }
    try Magnetic.validate(test)
    try CutTimeline.build(test,portrait:true).save(URL(fileURLWithPath:CommandLine.arguments[2]))
    let cached=try ProxyCache.render(test,true)
    print(cached)
    let again=try ProxyCache.render(test,true)
    precondition(again==cached)
    test[1].layers?[2].x=0.5
    let changed=try ProxyCache.renderURL(test,true)
    precondition(changed != cached)
    let moved=try Magnetic.moveLayer(test,index:1,lane:4,delta:-12)
    let item=moved.first(where:{$0.layers?.contains(where:{$0.lane==4})==true})
    precondition(item?.layers?.first(where:{$0.lane==4})?.cx==0.5)
    precondition(moved.reduce(0){$0+$1.frameCount}==test.reduce(0){$0+$1.frameCount})
    if let k=shots.firstIndex(where:{$0.layers?.first?.lane==2}),let angle=shots[k].videoChoices.firstIndex(where:{$0.path==shots[k].assetPath}){
        let changed=try Magnetic.camera(shots,at:k,frame:12,angle:angle)
        precondition(changed[k+1].layers?.isEmpty==true)
        _=try SequencePlayer(shots,portrait:true).layout(changed)
    }
    print("PASS")
 }
}
