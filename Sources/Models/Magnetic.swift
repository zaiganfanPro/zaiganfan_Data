import Foundation
import AVFoundation

extension StoryboardShot {
    var lead:Int { soundIn ?? 0 }
    var tail:Int { soundOut ?? 0 }
    var detached:Bool { lead != 0 || tail != 0 }
    var audioStartSample:Int {soundSample+lead*640}
    var audioFrames:Int {frameCount+tail-lead}
    func piece(_ range:Range<Int>, fresh:Bool) -> Self {
        var copy=self
        copy.layers=layers?.map{var layer=$0;layer.frame+=range.lowerBound;return layer}
        if fresh {copy.id=UUID();copy.reviewNote=nil}
        copy.duration=Double(range.count)/25
        copy.sourceStart=Double(firstFrame+range.lowerBound)/25
        if range.lowerBound>0 {copy.soundIn=nil}
        if range.upperBound<frameCount {copy.soundOut=nil}
        copy.editSources=editSources?.map { o in
            let i=range.lowerBound
            var piece=EditSource(path:o.path,frame:o.frame+i,sample:o.sample+i*640,video:o.video,track:o.track,thumbnail:o.thumbnail,levels:o.levels.map{Array($0.dropFirst(i).prefix(range.count))})
            if let levels=o.levels {
                piece.preRoll=Array(((o.preRoll ?? [])+levels.prefix(i)).suffix(100))
                piece.postRoll=Array((Array(levels.dropFirst(range.upperBound))+(o.postRoll ?? [])).prefix(100))
            }
            return piece
        }
        copy.source="manual"
        return copy
    }
}
enum Magnetic {
    static func validate(_ shots:[StoryboardShot]) throws {
        var prior=0
        for s in shots {
            let layers=s.layers ?? []
            guard Set(layers.map{$0.lane}).count==layers.count,layers.allSatisfy({ $0.validKeys && ($0.lane >= 2 || $0.lane <= -2) && $0.lane != Int.min && (0.05...2).contains($0.size) && (0...1).contains($0.cx) && (0...1).contains($0.cy) && $0.frame>=0 && $0.frame<=2160000 && $0.path.hasPrefix("/") && (0...1).contains($0.gain)}) else {throw CutError("连接轨参数无效")}
            guard (0...1).contains(s.productionGain ?? 1),abs(s.lead)<=90000,abs(s.tail)<=90000,s.lead==prior,
                  s.lead<s.frameCount,s.tail > -s.frameCount,s.audioFrames>0,
                  !s.detached || (s.audioPath != nil && s.audioStartSample>=0),
                  (0..<640).contains(s.audioRemainder16k ?? 0) else {throw CutError("音轨切点越界，请先重置相邻的 J/L 切点")}
            prior=s.tail
        }
        guard prior==0 else {throw CutError("末尾音画不齐")}
    }
    static func blade(_ shots:[StoryboardShot],at i:Int,frame:Int) throws -> [StoryboardShot] {
        guard shots.indices.contains(i),shots[i].locked != true,frame>0,frame<shots[i].frameCount else {throw CutError("请在未锁定镜头内部切割")}
        var result=shots
        let s=shots[i]
        result.replaceSubrange(i...i,with:[s.piece(0..<frame,fresh:false),s.piece(frame..<s.frameCount,fresh:true)])
        try validate(result)
        return result
    }
    static func move(_ shots:[StoryboardShot],from i:Int,to j:Int) throws -> [StoryboardShot] {
        guard shots.indices.contains(i),shots.indices.contains(j) else {throw CutError("目标位置无效")}
        if i==j {return shots}
        let range=min(i,j)...max(i,j)
        guard !shots[range].contains(where:{$0.locked==true}) else {throw CutError("移动会影响锁定镜头")}
        guard !shots[i].detached, (i<j ? shots[j].tail : shots[j].lead)==0 else {throw CutError("请先重置移动位置的 J/L 切点")}
        var result=shots
        result.insert(result.remove(at:i),at:j)
        try validate(result)
        return result
    }
    static func roll(_ shots:[StoryboardShot],before i:Int,shift:Int) throws -> [StoryboardShot] {
        guard i>0,shots.indices.contains(i),abs(shift)<=90000 else {throw CutError("请选择第二镜起的切点")}
        var result=shots
        for k in [i-1,i] {
            guard shots[k].locked != true,shots[k].audioPath != nil else {throw CutError("两侧都需要未锁定的原声")}
        }
        result[i-1].soundOut=shift==0 ? nil:shift
        result[i].soundIn=shift==0 ? nil:shift
        try validate(result)
        if shift != 0 {
            let s=result[i-1]
            let asset=AVURLAsset(url:URL(fileURLWithPath:s.audioPath!))
            guard let track=asset.tracks(withMediaType:.audio).first,
                  track.timeRange.end.seconds+0.0001 >= Double(s.audioStartSample+s.audioFrames*640)/16000 else {throw CutError("上一镜原声余量不足")}
        }
        return result
    }
    // Sound intersections for the viewer and the waveform. A cut may span both neighbours.
    static func spans(_ shots:[StoryboardShot],index:Int) -> [(Int,Int,Int,Int)] {
        let n=shots[index].frameCount
        var parts=[(Int,Int,Int,Int)]()
        var origin=0
        for i in stride(from:index,through:0,by:-1) {
            if i<index {origin-=shots[i].frameCount}
            if origin+shots[i].frameCount+shots[i].tail<=0 {break}
            if let p=span(shots[i],i,origin,n) {parts.insert(p,at:0)}
        }
        origin=n
        for i in (index+1)..<shots.count {
            if origin+shots[i].lead>=n {break}
            if let p=span(shots[i],i,origin,n) {parts.append(p)}
            origin+=shots[i].frameCount
        }
        return parts
    }
    static func span(_ s:StoryboardShot,_ i:Int,_ origin:Int,_ n:Int)->(Int,Int,Int,Int)? {
        let a=max(0,origin+s.lead),b=min(n,origin+s.frameCount+s.tail)
        return b>a ? (i,a,a-origin,b-a):nil
    }
}
