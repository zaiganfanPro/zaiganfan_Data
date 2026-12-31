import SwiftUI
import AVFoundation
import AppKit

private enum FilmCache {
    static let cache=NSCache<NSString,NSArray>()
    static let queue:OperationQueue = {
        let q=OperationQueue();q.maxConcurrentOperationCount=2;q.qualityOfService = .utility
        cache.countLimit=160
        return q
    }()
    static func frames(_ m:PoolClip)->[CGImage] {
        let url=URL(fileURLWithPath:m.path)
        let stamp=(try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        let key=(m.path+String(stamp)) as NSString
        if let hit=cache.object(forKey:key) as? [CGImage]{return hit}
        let gen=AVAssetImageGenerator(asset:AVURLAsset(url:url))
        gen.appliesPreferredTrackTransform=true;gen.maximumSize=CGSize(width:190,height:190)
        var frames=[CGImage]()
        for i in 0..<6 {
            let t=CMTime(value:Int64((2*i+1)*m.frames/12),timescale:25)
            guard let pic=try? gen.copyCGImage(at:t,actualTime:nil) else{continue}
            if m.name.contains("竖屏") && pic.width>pic.height {
                let image=CIImage(cgImage:pic).oriented(.right)
                if let frame=ctx.createCGImage(image,from:image.extent) {frames.append(frame)}
            }else{frames.append(pic)}
        }
        if !frames.isEmpty {cache.setObject(frames as NSArray,forKey:key)}
        return frames
    }
    static let ctx=CIContext()
}
struct Filmstrip:NSViewRepresentable {
    let media:PoolClip
    var skim:(Double,Bool)->Void
    final class Film:NSView {
        var path="",frames=[CGImage]()
        var callback:((Double,Bool)->Void)?
        var x:CGFloat?
        var tracking:NSTrackingArea?
        var last=Date.distantPast
        override func updateTrackingAreas(){
            super.updateTrackingAreas()
            if let old=tracking {removeTrackingArea(old)}
            let area=NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner:self,userInfo:nil)
            tracking=area;addTrackingArea(area)
        }
        override func draw(_ dirtyRect:NSRect) {
            NSColor.black.setFill();bounds.fill()
            guard let ctx=NSGraphicsContext.current?.cgContext else{return}
            let w=bounds.width/6
            for (i,img) in frames.enumerated() {
                let rect=CGRect(x:CGFloat(i)*w,y:0,width:w-1,height:bounds.height)
                let k=max(w/CGFloat(img.width),bounds.height/CGFloat(img.height))
                let width=CGFloat(img.width)*k,height=CGFloat(img.height)*k
                ctx.saveGState();ctx.clip(to:rect)
                ctx.draw(img,in:CGRect(x:rect.midX-width/2,y:rect.midY-height/2,width:width,height:height));ctx.restoreGState()
            }
            if let x=x {NSColor.systemYellow.setFill();NSRect(x:x,y:0,width:2,height:bounds.height).fill()}
        }
        func scrub(_ event:NSEvent,click:Bool){
            let pos=convert(event.locationInWindow,from:nil).x
            x=pos;needsDisplay=true
            if click || Date().timeIntervalSince(last)>0.075 {
                last=Date();callback?(min(1,max(0,Double(pos/max(1,bounds.width)))),click)
            }
        }
        override func mouseMoved(with event:NSEvent){scrub(event,click:false)}
        override func mouseDown(with event:NSEvent){window?.makeFirstResponder(nil);scrub(event,click:true)}
        override func mouseDragged(with event:NSEvent){scrub(event,click:true)}
        override func mouseExited(with event:NSEvent){x=nil;needsDisplay=true}
    }
    func makeNSView(context:Context)->Film {Film()}
    func updateNSView(_ view:Film,context:Context){
        view.callback=skim
        guard view.path != media.path else{return}
        view.path=media.path;view.frames=[];view.needsDisplay=true
        let clip=media
        FilmCache.queue.addOperation { [weak view] in
            let frames=FilmCache.frames(clip)
            DispatchQueue.main.async { [weak view] in
                if let view=view,view.path==clip.path {view.frames=frames;view.needsDisplay=true}
            }
        }
    }
}
