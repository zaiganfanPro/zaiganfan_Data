import SwiftUI
import AVFoundation
import Metal

struct ActorTake319: Codable,Hashable {
    let path:String
    let start,end,score,lip:Double
    let risk:Bool
}
struct TakeBoard319:View {
    let takes:[ActorTake319]
    let title:String
    var onReplace:((ActorTake319)->Void)?=nil
    @Environment(\.presentationMode) var presentation
    @State private var players=[AVPlayer]()
    @State private var solo=0
    @State private var message="载入条次…"
    @State private var token=UUID()
    func prepare(){
        let id=UUID();token=id
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let items=try takes.map{ t -> AVPlayerItem in
                    var shot=StoryboardShot()
                    shot.assetPath=t.path;shot.audioPath=t.path;shot.sourceStart=t.start
                    shot.duration=max(0.04,t.end-t.start-0.04)
                    return try TimelinePreview.make(shot,other:nil,listen:nil)
                }
                DispatchQueue.main.async {
                    guard id==token else{return}
                    players=items.map{AVPlayer(playerItem:$0)}
                    for (i,p) in players.enumerated(){p.isMuted=i != solo}
                    message="各条次从识别入点开始，点击独听切换原声"
                }
            }catch{DispatchQueue.main.async{message=error.localizedDescription}}
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack{Text("演员表演对比").font(.headline);Spacer();Button("关闭"){presentation.wrappedValue.dismiss()}}
            Text(title).lineLimit(2)
            HStack(spacing:12){
                ForEach(takes.indices,id:\.self){i in
                    VStack(alignment:.leading){
                        if players.indices.contains(i),TakeGPU319.queue != nil {TakeGPU319(player:players[i]).frame(width:205,height:364)} else if players.indices.contains(i){PreviewSurface(player:players[i]).frame(width:205,height:364)}
                        else{Color.black.frame(width:205,height:364)}
                        Text(String(URL(fileURLWithPath:takes[i].path).lastPathComponent.prefix(13))).font(T.mono)
                        Text(String(format:"表演 %.2f   口型 %.2f",takes[i].score,takes[i].lip))
                        Text(takes[i].risk ? "疑似代念 · 仅供复听":"候选表演").foregroundColor(takes[i].risk ? .orange:T.sub)
                        if onReplace != nil {
                            Button("整句替换画面与同期声"){onReplace?(takes[i])}.disabled(takes[i].risk || players.isEmpty)
                        }
                        Button(solo==i ? "正在独听":"独听此条"){
                            solo=i
                            for (k,p) in players.enumerated(){p.isMuted=k != i}
                        }
                    }.padding(8).background(solo==i ? Color.blue.opacity(0.16):T.panelBG)
                }
            }
            HStack{
                Button("并排重播"){for p in players{p.seek(to:.zero,toleranceBefore:.zero,toleranceAfter:.zero);p.play()}}
                Button("暂停"){players.forEach{$0.pause()}}
                Text(message).font(.caption)
            }
        }.padding(20).onAppear{prepare()}.onDisappear{token=UUID();players.forEach{$0.pause()};players=[]}
    }
}
struct AngleScore319:Decodable {let index:Int;let score,coverage:Double}
extension Magnetic {
    static func trimOverlay(_ shots:[StoryboardShot],_ i:Int,_ lane:Int,_ head:Bool,_ frames:Int)throws->[StoryboardShot] {
        guard shots.indices.contains(i),frames>0,let l=shots[i].layers?.first(where:{$0.lane==lane}) else{throw CutError("请选择连接片段")}
        let group=connected(shots,i,l)
        guard !group.contains(where:{shots[$0].locked==true}),group.reduce(0,{$0+shots[$1].frameCount})>frames else{throw CutError("组内锁定或没有足够余量")}
        var left=frames,out=[StoryboardShot]()
        let order=head ? Array(group):Array(group.reversed())
        for k in order {
            let s=shots[k],n=s.frameCount
            let remove=min(n,left)
            left-=remove
            if remove==0{out.append(s);continue}
            var plain=remove==n ? s:s.piece(head ? 0..<remove:(n-remove)..<n,fresh:!head)
            plain.layers?.removeAll{$0.lane==lane}
            out.append(plain)
            if remove<n{out.append(s.piece(head ? remove..<n:0..<(n-remove),fresh:head))}
        }
        var result=shots
        result.replaceSubrange(group,with:head ? out:Array(out.reversed()))
        try validate(result)
        return result
    }
    static func repairAngle(_ shots:[StoryboardShot],_ i:Int,_ scores:[AngleScore319])throws->[StoryboardShot]{
        guard shots.indices.contains(i),shots[i].locked != true,let sources=shots[i].editSources else{throw CutError("镜头已锁定或没有机位")}
        let current=shots[i].layers?.first(where:{$0.lane==2})?.path ?? shots[i].assetPath
        let valid=scores.filter{sources.indices.contains($0.index) && sources[$0.index].video}
        guard let original=valid.first(where:{sources[$0.index].path==current}),
              let best=valid.max(by:{$0.score<$1.score}),best.coverage>=0.6,best.score>original.score+0.1 else{throw CutError("当前机位更稳妥，未找到明显更好的同步画面")}
        let src=sources[best.index]
        var next=shots
        var layers=next[i].layers ?? []
        if let old=layers.first(where:{$0.lane==2}),old.connectionID != nil || old.points != nil || old.pinned==true {throw CutError("请先解除 V2 连接或关键帧")}
        layers.removeAll{$0.lane==2}
        if src.path != next[i].assetPath {layers.append(AttachedMedia(path:src.path,frame:src.frame,lane:2,gain:1))}
        next[i].layers=layers
        next[i].reviewNote=String(format:"局部返修 · 同期评分 %.2f → %.2f",original.score,best.score)
        try validate(next);return next
    }
}
extension EditDesk {
    func repair319(){
        let snapshot=shots,i=index,identity=studio.current.id
        guard !busy,snapshot.indices.contains(i) else{return}
        let job=CutRenderer()
        studio.busy=true;studio.renderer=job;studio.note="本机复核同期、表情与嘴部动作…"
        deck.player.pause()
        DispatchQueue.global(qos:.userInitiated).async{
            do{
                let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
                defer{try? FileManager.default.removeItem(at:root)}
                try JSONEncoder().encode(snapshot[i]).write(to:root.appendingPathComponent("input.json"))
                try job.runDrama(["repair319",root.path]){_ in}
                let rows=try JSONDecoder().decode([AngleScore319].self,from:Data(contentsOf:root.appendingPathComponent("scores.json")))
                let next=try Magnetic.repairAngle(snapshot,i,rows)
                DispatchQueue.main.async {
                    studio.busy=false;studio.renderer=nil
                    guard studio.current.id==identity,shots==snapshot else{feedback("时间线已改变，保留当前编辑");return}
                    var doc=studio.doc
                    var backup=studio.current;backup.id=UUID();backup.rollbackOf=identity;backup.name="返修前 · "+backup.name
                    doc.lines.append(backup);doc.lines[doc.current].shots=next
                    if studio.install(doc){open(i);studio.note="已局部换机，原版本保存在时间线列表"}
                }
            } catch {
                DispatchQueue.main.async{studio.busy=false;studio.renderer=nil;feedback(error.localizedDescription)}
            }
        }
    }
}

import MetalKit
import CoreImage
// Use one shared command queue for the audition panes. Export never touches the preview buffers.
struct TakeGPU319:NSViewRepresentable {
    let player:AVPlayer
    static let gpu=MTLCreateSystemDefaultDevice()
    static let queue=gpu?.makeCommandQueue()
    static let context=queue.map{CIContext(mtlCommandQueue:$0,options:[.cacheIntermediates:false])}
    final class Renderer:NSObject,MTKViewDelegate {
        let output=AVPlayerItemVideoOutput(pixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String:true])
        weak var item:AVPlayerItem?
        var last:CVPixelBuffer?
        func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize){}
        func draw(in view:MTKView){
            guard let item=item,let queue=queue,let ctx=context else{return}
            let t=item.currentTime()
            if output.hasNewPixelBuffer(forItemTime:t),let buffer=output.copyPixelBuffer(forItemTime:t,itemTimeForDisplay:nil){last=buffer}
            else if last != nil {return}
            guard let buffer=last,let target=view.currentDrawable,let cmd=queue.makeCommandBuffer() else{return}
            let img=CIImage(cvPixelBuffer:buffer)
            let size=view.drawableSize
            let scale=min(size.width/img.extent.width,size.height/img.extent.height)
            let rect=CGRect(origin:.zero,size:size)
            let preview=img.transformed(by:CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:(size.width-img.extent.width*scale)/2,ty:(size.height-img.extent.height*scale)/2))
            let picture=preview.composited(over:CIImage(color:.black).cropped(to:rect))
            ctx.render(picture,to:target.texture,commandBuffer:cmd,bounds:rect,colorSpace:CGColorSpaceCreateDeviceRGB())
            cmd.present(target);cmd.commit()
        }
    }
    func makeCoordinator()->Renderer{Renderer()}
    func makeNSView(context:Context)->MTKView{
        let v=MTKView(frame:.zero,device:Self.gpu)
        v.framebufferOnly=false;v.preferredFramesPerSecond=30;v.delegate=context.coordinator
        return v
    }
    func updateNSView(_ v:MTKView,context:Context){
        let r=context.coordinator
        if r.item !== player.currentItem {
            r.item?.remove(r.output);r.last=nil;r.item=player.currentItem;r.item?.add(r.output)
        }
    }
    static func dismantleNSView(_ v:MTKView,coordinator r:Renderer){
        v.isPaused=true;v.delegate=nil;r.item?.remove(r.output);r.last=nil
    }
}

extension Magnetic {
    static func replaceTurn(_ shots:[StoryboardShot],at i:Int,with take:ActorTake319,pool:[PoolClip])throws->([StoryboardShot],Int) {
        guard shots.indices.contains(i),!take.risk,shots[i].takes319?.contains(take)==true,
              let clip=pool.first(where:{$0.path==take.path && $0.audio && $0.audible}),
              take.start>=0,take.end>take.start,take.end<=Double(clip.frames)/25+0.04 else{throw CutError("没有可用的同期声，或存在代念风险")}
        let first=Int(ceil(take.start*25)),end=min(clip.frames,Int(floor(take.end*25)))
        let scene=shots[i].role?.components(separatedBy:" · ").first
        let text=shots[i].description.components(separatedBy:" · ").first ?? ""
        let matches=shots.indices.filter{shots[$0].role?.components(separatedBy:" · ").first==scene && shots[$0].description.components(separatedBy:" · ").first==text}
        guard !text.isEmpty,let a=matches.first,let b=matches.last,b-a+1==matches.count,end-first>=12,
              matches.allSatisfy({shots[$0].locked != true && !shots[$0].detached && (shots[$0].layers ?? []).allSatisfy{$0.pinned==true || ($0.lane==2 && $0.connectionID==nil && $0.points==nil)}})
        else{throw CutError("请检查整句是否连续、已解锁且没有手动连接层或 J/L 切点")}
        var s=clip.shot
        s.role=shots[i].role;s.description=text;s.sourceStart=Double(first)/25;s.duration=Double(end-first)/25
        s.takes319=shots[i].takes319;s.reviewNote="整句替换 · 原始机内同期声"
        let next=try primary(shots){base in
            var out=base;out.replaceSubrange(a...b,with:[s]);return out
        }
        try validate(next)
        let pos=shots.prefix(a).reduce(0){$0+$1.frameCount}
        var cursor=0
        return (next,next.firstIndex{cursor+=$0.frameCount;return cursor>pos} ?? 0)
    }
}
extension EditDesk {
    func replacePerformance(_ take:ActorTake319){
        guard !busy else{return}
        do{
            var doc=studio.doc
            let (next,i)=try Magnetic.replaceTurn(shots,at:index,with:take,pool:doc.media)
            var backup=studio.current
            backup.id=UUID();backup.rollbackOf=studio.current.id;backup.name="替换前 · "+backup.name
            doc.lines.append(backup);doc.lines[doc.current].shots=next;doc.lines[doc.current].grade=nil
            deck.player.pause()
            if studio.install(doc){takeSheet=false;open(i);studio.note="已替换整句表演与同期声，原版本可回退"}
        }catch{takeSheet=false;feedback(error.localizedDescription)}
    }
}
