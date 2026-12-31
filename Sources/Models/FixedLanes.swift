import Foundation

struct LayerKey:Codable,Hashable {
    let frame:Int
    var x:Double
    var y:Double
    var scale:Double
    var valid:Bool {(0...2160000).contains(frame) && (0...1).contains(x) && (0...1).contains(y) && (0.05...2).contains(scale)}
}
extension AttachedMedia {
    var validKeys:Bool {
        guard let list=points else{return true}
        return lane>0 && list.allSatisfy{$0.valid} && zip(list,list.dropFirst()).allSatisfy{$0.frame<$1.frame}
    }
    func pose(_ at:Int)->LayerKey {
        let fallback=LayerKey(frame:at,x:cx,y:cy,scale:size)
        guard let list=points,let first=list.first,let last=list.last else{return fallback}
        guard let i=list.firstIndex(where:{$0.frame>at}) else {return LayerKey(frame:at,x:last.x,y:last.y,scale:last.scale)}
        if i==0 {return LayerKey(frame:at,x:first.x,y:first.y,scale:first.scale)}
        let a=list[i-1],b=list[i],r=Double(at-a.frame)/Double(b.frame-a.frame)
        return LayerKey(frame:at,x:a.x+(b.x-a.x)*r,y:a.y+(b.y-a.y)*r,scale:a.scale+(b.scale-a.scale)*r)
    }
    mutating func mark(_ key:LayerKey,remove:Bool=false){
        var list=(points ?? []).filter{$0.frame != key.frame}
        if !remove {list.append(key)}
        points=list.isEmpty ? nil:list.sorted{$0.frame<$1.frame}
    }
}

extension Magnetic {
    // Hold fixed material at its original programme time during primary edits.
    static func primary(_ shots:[StoryboardShot],edit:([StoryboardShot])throws->[StoryboardShot])throws->[StoryboardShot]{
        var fixed=[(Int,Int,AttachedMedia)](),base=shots,t=0
        for i in shots.indices {
            for l in shots[i].layers ?? [] where l.pinned==true {
                guard shots[i].locked != true else{throw CutError("固定层所在镜头已锁定")}
                fixed.append((t,shots[i].frameCount,l))
            }
            base[i].layers?.removeAll{$0.pinned==true}
            t+=shots[i].frameCount
        }
        var result=try edit(base)
        for (pos,n,layer) in fixed {
            var src=StoryboardShot()
            src.assetPath=layer.path;src.audioPath=layer.path;src.sourceStart=Double(layer.frame)/25;src.duration=Double(n)/25
            result=try attach(result,at:pos,source:src,lane:layer.lane,style:layer)
        }
        try validate(result)
        return result
    }
}
