import Foundation
import AVFoundation

struct PoolClip: Codable,Identifiable {
    var path:String
    var scene:String
    var role:String
    var audible:Bool
    var frames:Int
    var audio:Bool
    var id:String {path}
    var name:String {URL(fileURLWithPath:path).lastPathComponent}
    var shot:StoryboardShot {
        var s=StoryboardShot()
        s.assetPath=path;s.assetKind="video";s.assetName=name;s.duration=Double(frames)/25
        s.role=role.isEmpty ? name:role;s.sourceStart=0;s.source="manual"
        if audio {s.audioPath=path;s.audioOffsetFrames=0}
        return s
    }
    static func inspect(_ path:String)->Self? {
        let a=AVURLAsset(url:URL(fileURLWithPath:path))
        guard let v=a.tracks(withMediaType:.video).first else{return nil}
        let duration=v.timeRange.duration.seconds
        guard duration.isFinite,duration>=0.04 else{return nil}
        let sound = !a.tracks(withMediaType:.audio).isEmpty
        return PoolClip(path:path,scene:"",role:"",audible:sound,frames:Int(floor(duration*25+0.0001)),audio:sound)
    }
}
struct VersionGrade:Codable {
    let total:Double
    let 因果:Int
    let 道具:Int
    let 情绪:Int
    let 节奏:Int
    let 评语:String
    var jointChecks:Int?
    var reviewCount:Int?
}
struct VersionReport:Decodable {let recommended:String?;let scores:[String:VersionGrade]}
struct StudioLine:Codable,Identifiable {
    var grade:VersionGrade?
    var rollbackOf:UUID?
    var reportFolder:String?
    var id=UUID()
    var name:String
    var portrait=true
    var shots=[StoryboardShot]()
}
struct StudioLibrary:Codable {
    var version=1
    var name:String
    var media=[PoolClip]()
    var lines=[StudioLine(name:"时间线 01")]
    var current=0
    var active:StudioLine {lines[current]}
    func check() throws {
        guard version==1, lines.indices.contains(current),Set(lines.map{$0.id}).count==lines.count,
              Set(media.map{$0.path}).count==media.count, media.allSatisfy({$0.frames>0 && $0.frames<=2160000 && $0.path.hasPrefix("/")})
        else {throw CutError("工程格式或素材索引异常")}
        for l in lines where !l.shots.isEmpty {
            _=try CutTimeline.build(l.shots,portrait:l.portrait)
        }
    }
    static func read(_ url:URL)throws->Self {
        let doc=try JSONDecoder().decode(Self.self,from:Data(contentsOf:url))
        try doc.check()
        return doc
    }
    func write(_ url:URL)throws {
        try check()
        let encoder=JSONEncoder();encoder.outputFormatting=[.withoutEscapingSlashes]
        try encoder.encode(self).write(to:url,options:.atomic)
    }
    func filtered(_ text:String,_ scope:Int,_ scene:String)->[PoolClip] {
        let used=Set(active.shots.map{$0.assetPath})
        let parts=text.split(separator:" ").map(String.init)
        return media.filter { m in
            let inUse=used.contains(m.path)
            let match=[true,m.audible,!m.audible,inUse,!inUse][scope]
            let haystack=m.name+" "+m.scene+" "+m.role
            return match && (scene.isEmpty || m.scene.components(separatedBy:" / ").contains(scene)) && parts.allSatisfy{haystack.localizedCaseInsensitiveContains($0)}
        }
    }
}
extension Magnetic {
    // Replace a half-open timeline interval. A zero-width interval inserts.
    static func splice(_ shots:[StoryboardShot],_ range:Range<Int>,with payload:[StoryboardShot])throws ->[StoryboardShot] {
        let total=shots.reduce(0){$0+$1.frameCount}
        guard range.lowerBound>=0,range.upperBound<=total else{throw CutError("编辑范围越界")}
        var before=[StoryboardShot](),after=[StoryboardShot](),t=0
        for s in shots {
            let end=t+s.frameCount
            if end<=range.lowerBound {before.append(s)}
            else if t>=range.upperBound {after.append(s)}
            else {
                guard s.locked != true,!s.detached else {throw CutError("请先解锁或还原 J/L 音频切点")}
                let left=range.lowerBound-t,right=range.upperBound-t
                if left>0 {before.append(s.piece(0..<left,fresh:false))}
                if right<s.frameCount {after.append(s.piece(right..<s.frameCount,fresh:left>0))}
            }
            t=end
        }
        if range.count != payload.reduce(0,{$0+$1.frameCount}) && after.contains(where:{$0.locked==true}) {throw CutError("编辑将移动已锁定片段")}
        let result=before+payload+after
        try validate(result)
        return result
    }
}
