import Foundation
import AVFoundation

struct AttachedMedia:Codable,Hashable {
    let path:String
    var frame:Int
    var lane:Int
    var gain:Double
    var connectionID:UUID?
    var points:[LayerKey]?
    var pinned:Bool?
    var scale:Double?
    var x:Double?
    var y:Double?
    var size:Double {scale ?? (lane>2 ? 0.34:1)}
    var cx:Double {x ?? (lane>2 ? 0.78:0.5)}
    var cy:Double {y ?? (lane>2 ? 0.22:0.5)}
    var title:String {lane>0 ? "V"+String(lane):"A"+String(-lane)}
}
enum TrimMode:String,CaseIterable {
    case head="波纹入点",tail="波纹出点",roll="滚动",slip="滑移",slide="滑动"
}

extension Magnetic {
    // Split at connection boundaries so moving a primary piece carries its attached media.
    static func attach(_ shots:[StoryboardShot],at pos:Int,source:StoryboardShot,lane:Int,style:AttachedMedia?=nil)throws->[StoryboardShot] {
        let group=style?.connectionID ?? UUID()
        let end=pos+source.frameCount
        guard pos>=0,end<=shots.reduce(0,{$0+$1.frameCount}),lane > 0 || source.audioPath != nil else{throw CutError("源区间超出主线或缺少声音，请缩短 I/O")}
        var t=0,result=[StoryboardShot]()
        for s in shots {
            let a=max(0,pos-t),b=min(s.frameCount,end-t)
            defer{t+=s.frameCount}
            if b<=a {result.append(s);continue}
            guard s.locked != true,!(s.layers ?? []).contains(where:{$0.lane==lane}) else{throw CutError("连接轨已有片段或主线已锁定")}
            if a>0 {result.append(s.piece(0..<a,fresh:false))}
            var part=s.piece(a..<b,fresh:a>0)
            var layers=part.layers ?? []
            var media=style ?? AttachedMedia(path:source.assetPath,frame:source.firstFrame,lane:lane,gain:lane < 0 ? 0.3:1)
            media.connectionID=group
            media.frame+=t+a-pos
            layers.append(media)
            part.layers=layers;result.append(part)
            if b<s.frameCount {result.append(s.piece(b..<s.frameCount,fresh:true))}
        }
        try validate(result);return result
    }
    static func connected(_ shots:[StoryboardShot],_ i:Int,_ layer:AttachedMedia)->Range<Int>{
        guard let id=layer.connectionID else{return i..<(i+1)}
        func match(_ n:Int)->Bool {
            shots.indices.contains(n) && shots[n].layers?.contains(where:{$0.connectionID==id && $0.lane==layer.lane})==true
        }
        var lo=i,hi=i+1
        while match(lo-1){lo-=1}
        while match(hi){hi+=1}
        return lo..<hi
    }
    static func moveLayer(_ shots:[StoryboardShot],index:Int,lane:Int,delta:Int,destination:Int?=nil)throws->[StoryboardShot] {
        guard shots.indices.contains(index),shots[index].locked != true,let layer=shots[index].layers?.first(where:{$0.lane==lane}) else{throw CutError("连接片段不可移动")}
        var next=shots
        let group=connected(shots,index,layer)
        let pos=shots.prefix(group.lowerBound).reduce(0){$0+$1.frameCount}+delta
        let target=destination ?? lane
        guard (target>1 && lane>1) || (target < -1 && lane < -1) else{throw CutError("请松开在同类型的连接轨上")}
        var parts=[(AttachedMedia,Int)]()
        for i in group {
            guard shots[i].locked != true,let m=shots[i].layers?.first(where:{$0.lane==lane}) else{throw CutError("连接组已锁定")}
            parts.append((m,shots[i].frameCount))
            next[i].layers?.removeAll{$0.lane==lane}
        }
        var cursor=pos
        for (m,count) in parts {
            var s=StoryboardShot()
            s.assetPath=m.path;s.audioPath=m.path
            s.sourceStart=Double(m.frame)/25;s.duration=Double(count)/25
            var moved=m
            if target != lane && lane>0 {moved.scale=m.size;moved.x=m.cx;moved.y=m.cy}
            moved.lane=target
            next=try attach(next,at:cursor,source:s,lane:target,style:moved)
            cursor+=count
        }
        return next
    }
    static func trim(_ shots:[StoryboardShot],at index:Int,mode:TrimMode,by n:Int)throws->[StoryboardShot] {
        var result=shots
        func adjust(_ i:Int,_ left:Int,_ right:Int)throws {
            guard shots.indices.contains(i) else{throw CutError("该修剪需要相邻镜头")}
            let s=shots[i],count=s.frameCount+right-left
            guard count>0,s.locked != true,!s.detached,(s.layers ?? []).isEmpty else{throw CutError("请检查长度、锁定、连接轨与 J/L 切点")}
            if left>=0 && right<=0 {result[i]=s.piece(left..<(s.frameCount+right),fresh:false);return}
            let first=s.firstFrame+left
            func available(_ path:String,_ type:AVMediaType,_ sample:Int)->Bool {
                guard sample>=0,let t=AVURLAsset(url:URL(fileURLWithPath:path)).tracks(withMediaType:type).first else{return false}
                return t.timeRange.duration.seconds+0.00001>=Double(sample+count*640)/16000
            }
            guard available(s.assetPath,.video,first*640),s.audioPath.map({available($0,.audio,s.soundSample+left*640)}) ?? true else{throw CutError("源片画面或原声余量不足")}
            var copy=s
            copy.sourceStart=Double(first)/25;copy.duration=Double(count)/25;copy.source="manual"
            copy.editSources=s.editSources?.compactMap {o in
                let f=o.frame+left,p=o.sample+left*640
                let video=o.video && available(o.path,.video,f*640)
                let audio=o.track && available(o.path,.audio,p)
                guard video || audio else{return nil}
                var v=EditSource(path:o.path,frame:f,sample:p,video:video,track:audio,thumbnail:o.thumbnail,levels:audio ? (left..<(left+count)).map{o.bar($0)}:nil)
                v.preRoll=((left-100)..<left).map{o.bar($0)}
                v.postRoll=((left+count)..<(left+count+100)).map{o.bar($0)}
                return v
            }
            result[i]=copy
        }
        if (mode == .head || mode == .tail) && shots.dropFirst(index+1).contains(where:{$0.locked==true}) {throw CutError("波纹操作会移动锁定镜头")}
        switch mode {
        case .head:try adjust(index,n,0)
        case .tail:try adjust(index,0,n)
        case .roll:try adjust(index-1,0,n);try adjust(index,n,0)
        case .slip:try adjust(index,n,n)
        case .slide:
            guard shots.indices.contains(index),shots[index].locked != true,!shots[index].detached else{throw CutError("当前镜头无法滑动")}
            try adjust(index-1,0,n);try adjust(index+1,n,0)
        }
        try validate(result);return result
    }
    static func camera(_ shots:[StoryboardShot],at i:Int,frame:Int,angle:Int)throws->[StoryboardShot] {
        guard shots.indices.contains(i),shots[i].videoChoices.indices.contains(angle),frame>=0,frame<shots[i].frameCount else{throw CutError("此处无对应同步角度")}
        let cover=shots[i].layers?.first(where:{$0.lane==2})
        if let cover=cover {
            guard shots[i].videoChoices.contains(where:{$0.path==cover.path && $0.frame==cover.frame}) else{throw CutError("请先移除 V2 覆盖")}
            if cover.path==shots[i].videoChoices[angle].path {return shots}
        }else if shots[i].videoChoices[angle]==shots[i].currentVideo {return shots}
        var next=frame==0 ? shots:try blade(shots,at:i,frame:frame)
        let j=i+(frame==0 ? 0:1)
        next[j].layers?.removeAll{$0.lane==2}
        next[j]=try next[j].choosing(next[j].videoChoices[angle],picture:true)
        try validate(next);return next
    }
}
