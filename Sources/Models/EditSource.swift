import Foundation
struct EditSource: Codable,Hashable {
    var path:String
    let frame:Int
    let sample:Int
    let video:Bool
    let track:Bool
    let thumbnail:Data?
    let levels:[UInt8]?
    var preRoll:[UInt8]?
    var postRoll:[UInt8]?
    func bar(_ frame:Int)->UInt8 {
        guard let data=levels else {return 0}
        if frame<0,let pre=preRoll,frame >= -pre.count {return pre[pre.count+frame]}
        if frame>=data.count,let post=postRoll,frame-data.count<post.count {return post[frame-data.count]}
        return data.indices.contains(frame) ? data[frame]:0
    }
    var name:String { String(((path as NSString).lastPathComponent as NSString).deletingPathExtension.prefix(12)) }
}
extension StoryboardShot {
    var firstFrame:Int {Int(((sourceStart ?? 0)*25).rounded())}
    var frameCount:Int {Int((duration*25).rounded())}
    var soundSample:Int {(firstFrame+(audioOffsetFrames ?? 0))*640+(audioRemainder16k ?? 0)}
    var videoChoices:[EditSource] {(editSources ?? []).filter{$0.video}}
    var soundChoices:[EditSource] {(editSources ?? []).filter{$0.track}}
    var currentSound:EditSource? {soundChoices.first{$0.path==audioPath && $0.sample==soundSample}}
    var currentVideo:EditSource? {videoChoices.first{$0.path==assetPath && $0.frame==firstFrame}}
    func choosing(_ option:EditSource, picture:Bool) throws -> Self {
        guard locked != true, (editSources ?? []).contains(option), picture ? option.video : option.track,
              option.path.hasPrefix("/"), FileManager.default.isReadableFile(atPath:option.path),
              option.frame>=0,option.sample>=0 else {throw CutError("镜头已锁定或候选素材不可用")}
        var next=self
        let pos=picture ? soundSample : option.sample
        if picture {
            next.assetPath=option.path
            next.assetName=(option.path as NSString).lastPathComponent
            next.sourceStart=Double(option.frame)/25
            next.rotationDegrees=nil
        }
        if audioPath != nil || !picture {
            next.audioPath=picture ? audioPath : option.path
            next.audioOffsetFrames=pos/640-next.firstFrame
            next.audioRemainder16k=pos%640
        }
        next.source="manual"
        return next
    }
}
