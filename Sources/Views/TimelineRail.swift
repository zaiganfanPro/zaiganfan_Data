import AVFoundation
import AppKit
import Combine
import SwiftUI

final class RailState {
    var heights=UserDefaults.standard.dictionary(forKey:"Studio.heights") as? [String:Double] ?? [:]
    var x:CGFloat=0,y:CGFloat=0
    var selection=Set<UUID>()
    func height(_ lane:Int)->CGFloat{CGFloat(heights[String(lane)] ?? (lane==1 ? 67:lane == -1 ? 39:20))}
}
struct TimelineRail:NSViewRepresentable {
    let editor:EditDesk
    func makeNSView(context:Context)->RailCanvas{RailCanvas()}
    func updateNSView(_ v:RailCanvas,context:Context){v.sync(editor)}
}
final class RailCanvas:NSView {
    override var isFlipped:Bool{true}
    private weak var transport:TimelinePreview?
    private var token:AnyCancellable?
    private func observe(_ deck:TimelinePreview) {
        guard transport !== deck else{return}
        transport=deck
        token=deck.clock.$seconds.dropFirst().sink { [weak self,weak deck] seconds in
            guard let v=self,let deck=deck else{return}
            let i=deck.following ?? v.active
            guard v.shots.indices.contains(i) else{return}
            if i != v.active {
                let prior=v.active;v.active=i
                for k in [prior,i] where v.shots.indices.contains(k) {
                    v.setNeedsDisplay(CGRect(x:v.x(v.edges[k])-2,y:0,width:CGFloat(v.shots[k].frameCount)*v.scale+5,height:v.bounds.height))
                }
            }
            let old=v.playhead
            v.playhead=v.edges[i]+max(0,min(v.shots[i].frameCount,Int((seconds*25).rounded())))
            guard old != v.playhead else{return}
            let px=v.x(v.playhead)
            if !v.dragging && !v.selecting && !v.ruler && v.resize==nil && v.bounds.width>v.head && (px<v.head || px>v.bounds.width-2) {
                v.state.x=CGFloat(v.playhead)*v.scale-(v.bounds.width-v.head)*0.24
                v.clamp();v.needsDisplay=true
            } else {
                for f in [old,v.playhead] {v.setNeedsDisplay(CGRect(x:v.x(f)-2,y:0,width:7,height:v.bounds.height))}
            }
        }
    }
    var state=RailState()
    override init(frame:NSRect) {
        super.init(frame:frame);thumbnails.countLimit=160
        toolTip="Shift 框选 · ⌘ 加选 · 滚轮缩放 · Shift 滚轮平移 · 拖动轨道名下方横线调高度 · ⌥ 临时关闭吸附"
    }
    required init?(coder:NSCoder){fatalError()}
    var shots=[StoryboardShot](),edges=[0],lanes=[Int]()
    var zoom:CGFloat=19
    var playhead=0,active=0
    var blade=false,snapping=true,busy=false
    var zoomAction:((Double)->Void)?,seekAction:((Int,Int)->Void)?,moveAction:((Set<UUID>,Int)->Void)?,layerAction:((Int,Int,Int,Int)->Void)?
    var head:CGFloat{56}
    var scale:CGFloat{zoom/25}
    var originalOffset:CGFloat=0
    var down=CGPoint.zero,here=CGPoint.zero,base=Set<UUID>()
    var resize:Int?,source:Int?,layerLane:Int?,guide:Int?,gap:Int?,delta=0
    var selecting=false,dragging=false,ruler=false
    var thumbnails=NSCache<NSData,NSImage>()
    var rows:[(Int,CGRect)]{
        var y:CGFloat=22-state.y
        return lanes.map{n in let h=state.height(n);defer{y+=h};return (n,CGRect(x:0,y:y,width:bounds.width,height:h))}
    }
    func sync(_ e:EditDesk){
        observe(e.deck)
        state=e.railState
        let updated=e.shots
        let changed=shots != updated
        let oldX=state.x,oldY=state.y,oldZoom=zoom,oldActive=active
        if changed {
            shots=updated;edges=[0]
            for s in shots{edges.append(edges.last!+s.frameCount)}
            state.selection.formIntersection(shots.map{$0.id})
            clear()
        }
        if changed || e.lanes != lanes.filter({abs($0)>1}) {
            let used=e.lanes
            lanes=used.filter{$0>1}+[1,-1]+used.filter{$0 < -1}
        }
        blade=e.blade;busy=e.busy;snapping=e.snapEnabled
        if CGFloat(e.zoom) != zoom {
            let offset=x(playhead)-head
            zoom=CGFloat(e.zoom)
            state.x=CGFloat(playhead)*scale-offset
        }
        active=e.index;let old=playhead
        playhead=e.start+e.localFrame
        if old != playhead && !dragging && !selecting && resize==nil && bounds.width>head {
            let px=x(playhead)
            if px<head || px>bounds.width-2 {state.x=CGFloat(playhead)*scale-(bounds.width-head)*0.24}
        }
        scrub={f in
            guard e.deck.continuous else{return}
            e.deck.scrub(to:f)
        }
        zoomAction={e.zoom=$0}
        seekAction={i,f in
            if e.blade {e.split(i,f)}
            else if e.deck.continuous {
                e.deck.player.pause()
                let t=e.shots.prefix(i).reduce(0){$0+$1.frameCount}+f
                e.deck.player.seek(to:CMTime(value:Int64(t),timescale:25),toleranceBefore:.zero,toleranceAfter:.zero)
            }else if i==e.index {e.deck.seek(Double(f)/25)}
            else{e.open(i,at:Double(f)/25)}
        }
        moveAction={ids,g in e.moveSelection(ids,g)}
        layerAction={i,n,f,d in e.moveConnected(i,n,f,d)}
        clamp()
        if changed || oldZoom != zoom || oldActive != active || oldX != state.x || oldY != state.y {
            needsDisplay=true
        }else if old != playhead{
            for f in [old,playhead] {setNeedsDisplay(CGRect(x:x(f)-2,y:0,width:7,height:bounds.height))}
        }
    }
    func x(_ f:Int)->CGFloat{head+CGFloat(f)*scale-state.x}
    func frameAt(_ px:CGFloat)->Int{Int(((px-head+state.x)/scale).rounded())}
    func clamp(){
        state.x=min(max(0,state.x),max(0,CGFloat(edges.last ?? 0)*scale+head+30-bounds.width))
        state.y=min(max(0,state.y),max(0,lanes.reduce(CGFloat(22)){$0+state.height($1)}-bounds.height))
    }
    override func resetCursorRects(){
        super.resetCursorRects()
        for (_,row) in rows where row.maxY>22 {
            addCursorRect(CGRect(x:0,y:row.maxY-5,width:head,height:10),cursor:.resizeUpDown)
        }
    }
    override func scrollWheel(with e:NSEvent){
        wheel(convert(e.locationInWindow,from:nil),e.scrollingDeltaX,e.scrollingDeltaY,e.modifierFlags,e.hasPreciseScrollingDeltas)
    }
    func wheel(_ p:CGPoint,_ dx:CGFloat,_ dy:CGFloat,_ mods:NSEvent.ModifierFlags,_ fine:Bool){
        let step:CGFloat=fine ? 1:22
        if p.x<head || mods.contains(.control){state.y-=dy*step}
        else if mods.contains(.shift) || abs(dx)>abs(dy) {state.x-=(abs(dx)>abs(dy) ? dx:dy)*step}
        else {
            let anchor=(state.x+p.x-head)/scale
            zoom=min(300,max(2,zoom*exp(max(-1,min(1,dy*(fine ? 0.009:0.15))))))
            state.x=anchor*scale-(p.x-head);zoomAction?(Double(zoom))
        }
        clamp();needsDisplay=true
    }
    // Edges are frame-sorted even after a ripple edit.
    func boundary(_ frame:Int)->Int{
        var lo=0,hi=edges.count
        while lo<hi{
            let mid=(lo+hi)/2
            if edges[mid]<=frame {lo=mid+1}else{hi=mid}
        }
        return max(0,lo-1)
    }
    func nearest(_ frame:Int)->Int{
        let i=boundary(frame)
        if i+1<edges.count && edges[i+1]-frame<frame-edges[i]{return i+1}
        return i
    }
    func hit(_ p:CGPoint)->Int?{
        let f=Int(floor((p.x-head+state.x)/scale)),i=boundary(f)
        return f>=0 && i<shots.count ? i:nil
    }
    private static let heightScale=(0...255).map{pow(CGFloat($0)/255,2.3)*0.46}
    var lastPreview:TimeInterval=0
    var scrub:((Int)->Void)?
    func clear(){resize=nil;source=nil;layerLane=nil;guide=nil;gap=nil;selecting=false;dragging=false;ruler=false;delta=0;needsDisplay=true}
    override func mouseDown(with e:NSEvent){
        clear();guard !busy else{return}
        window?.makeFirstResponder(nil)
        down=convert(e.locationInWindow,from:nil);here=down;originalOffset=state.x
        if down.x<head {
            if let row=rows.first(where:{abs($0.1.maxY-down.y)<6}){resize=row.0}
            return
        }
        if down.y<22 {ruler=true;return}
        let row=rows.first{$0.1.contains(down)}?.0
        let i=hit(down)
        let layer=i.flatMap{shots[$0].layers?.first(where:{$0.lane==row})}
        base=e.modifierFlags.contains(.command) ? state.selection:[]
        if e.modifierFlags.contains(.shift) || i==nil || row==nil || (abs(row ?? 0)>1 && layer==nil) {
            selecting=true;state.selection=base;return
        }
        guard let i=i else{return}
        let id=shots[i].id
        if e.modifierFlags.contains(.command){
            if state.selection.contains(id){state.selection.remove(id)}else{state.selection.insert(id)}
            return
        }
        if !state.selection.contains(id){state.selection=[id]}
        source=i;layerLane=layer?.lane
    }
    var originX:CGFloat {down.x+originalOffset-state.x}
    var box:CGRect {CGRect(x:min(originX,here.x),y:min(down.y,here.y),width:max(1,abs(originX-here.x)),height:max(1,abs(down.y-here.y)))}
    override func mouseDragged(with e:NSEvent){
        guard !busy else{return}
        let prior=here;here=convert(e.locationInWindow,from:nil);needsDisplay=true
        if let n=resize{
            state.heights[String(n)]=Double(max(18,min(260,state.height(n)+here.y-prior.y)));clamp();return
        }
        if here.x>bounds.width-12 {state.x+=12} else if here.x<head+5{state.x-=12}
        clamp()
        if selecting{
            state.selection=base
            for i in boundary(frameAt(box.minX)-1)..<min(shots.count,boundary(frameAt(box.maxX)+1)+1) where x(edges[i+1])>box.minX && x(edges[i])<box.maxX {
                state.selection.insert(shots[i].id)
            }
            return
        }
        if ruler && !blade && edges.last!>0 {
            let now=ProcessInfo.processInfo.systemUptime
            if now-lastPreview>=1.0/30 {
                lastPreview=now;scrub?(max(0,min(edges.last!-1,frameAt(here.x))))
            }
            return
        }
        if ruler || blade || source==nil{return}
        if abs(originX-here.x)<4 && (layerLane==nil || abs(here.y-down.y)<4) {dragging=false;gap=nil;guide=nil;return}
        dragging=true
        let pos=frameAt(here.x)
        if let lane=layerLane,let i=source,let l=shots[i].layers?.first(where:{$0.lane==lane}){
            let run=Magnetic.connected(shots,i,l)
            delta=pos-frameAt(originX)
            let a=edges[run.lowerBound]+delta,b=edges[run.upperBound]+delta
            guide=nil
            if snapping && !e.modifierFlags.contains(.option){
                var distance=CGFloat(9),shift=0
                for point in [edges[nearest(a)],edges[nearest(b)],playhead] {
                    for end in [a,b] where abs(CGFloat(point-end)*scale)<distance{
                        distance=abs(CGFloat(point-end)*scale);shift=point-end;guide=point
                    }
                }
                delta+=shift
            }
        }else{
            gap=nearest(pos)
            guide=snapping && !e.modifierFlags.contains(.option) ? gap.map{edges[$0]}:nil
        }
    }
    override func mouseUp(with e:NSEvent){
        defer{clear()}
        guard !busy else{return}
        if resize != nil {window?.invalidateCursorRects(for:self);UserDefaults.standard.set(state.heights,forKey:"Studio.heights");return}
        if selecting{return}
        if dragging,let i=source {
            if let n=layerLane {
                guard here.y>=22,let dest=rows.first(where:{$0.1.contains(here)})?.0 else{return}
                if delta != 0 || dest != n {layerAction?(i,n,delta,dest)}
            }
            else if let g=gap{moveAction?(state.selection,g)}
        }else if let i=ruler && !shots.isEmpty ? min(shots.count-1,boundary(frameAt(here.x))):source{
            state.selection=[shots[i].id]
            var f=frameAt(here.x)
            let closest=edges[nearest(f)]
            if snapping && ruler && !e.modifierFlags.contains(.option) && abs(CGFloat(f-closest)*scale)<7{f=closest}
            let k=min(shots.count-1,boundary(f))
            seekAction?(k,min(shots[k].frameCount-1,max(0,f-edges[k])))
        }
    }
    func fill(_ r:CGRect,_ c:NSColor){c.setFill();r.fill()}
    func text(_ s:String,_ rect:CGRect,_ color:NSColor = .white){
        guard rect.width>8 else{return}
        let style=NSMutableParagraphStyle();style.lineBreakMode = .byClipping
        (s as NSString).draw(in:rect,withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:10,weight:.medium),.foregroundColor:color,.paragraphStyle:style])
    }
    func wave(_ i:Int,_ r:CGRect,_ dirty:CGRect){
        fill(r,NSColor(red:0.04,green:0.27,blue:0.24,alpha:1))
        let path=NSBezierPath()
        for (k,t,f,count) in Magnetic.spans(shots,index:i){
            guard let audio=shots[k].currentSound else{continue}
            let lo=max(0,frameAt(max(head,dirty.minX-12))-edges[i]-t-1)
            let hi=min(count,frameAt(min(bounds.width,dirty.maxX+12))-edges[i]-t+2)
            if hi<=lo{continue}
            for a in lo..<hi {
                let px=x(edges[i]+t+a)
                if px<head || px>bounds.width{continue}
                let h=max(0.5,Self.heightScale[Int(audio.bar(f+a))]*r.height)
                path.move(to:CGPoint(x:px,y:r.midY-h));path.line(to:CGPoint(x:px,y:r.midY+h))
            }
        }
        NSColor.systemMintCompat.setStroke();path.lineWidth=max(1,scale*0.8);path.stroke()
    }
    override func draw(_ dirtyRect:NSRect){
        clamp()
        bounds.intersection(dirtyRect).clip()
        fill(bounds,NSColor(white:0.095,alpha:1))
        let tracks=rows
        NSGraphicsContext.saveGraphicsState()
        CGRect(x:head,y:22,width:max(0,bounds.width-head),height:max(0,bounds.height-22)).clip()
        let first=boundary(frameAt(dirtyRect.minX-3)-1)
        let last=min(shots.count,boundary(frameAt(dirtyRect.maxX+3)+1)+1)
        for i in first..<last {
            let left=x(edges[i]),w=x(edges[i+1])-left
            if left>min(bounds.width,dirtyRect.maxX+2) || left+w<max(head,dirtyRect.minX-2) {continue}
            let s=shots[i]
            for (lane,row) in tracks {
                let r=CGRect(x:left,y:row.minY,width:max(0.3,w-1),height:row.height-2)
                if lane==1{
                    fill(r,NSColor(red:0.13,green:0.32,blue:0.56,alpha:1))
                    if let data=s.currentVideo?.thumbnail,w>8,r.height>20{
                        let img=thumbnails.object(forKey:data as NSData) ?? NSImage(data:data)
                        if let img=img {
                            thumbnails.setObject(img,forKey:data as NSData)
                            let area=CGRect(x:left,y:r.minY,width:r.width,height:r.height-16)
                            let factor=max(area.width/img.size.width,area.height/img.size.height)
                            let crop=CGRect(x:(img.size.width-area.width/factor)/2,y:(img.size.height-area.height/factor)/2,width:area.width/factor,height:area.height/factor)
                            img.draw(in:area,from:crop,operation:.copy,fraction:1,respectFlipped:true,hints:nil)
                        }
                    }
                    text((s.locked==true ? "◆ ":"")+(s.role ?? s.assetName),CGRect(x:left+3,y:r.maxY-15,width:w-5,height:15))
                }else if lane == -1{wave(i,r,dirtyRect)}
                else if let l=s.layers?.first(where:{$0.lane==lane}){
                    fill(r,lane>0 ? .systemPurple:.systemGreen);text(l.title+" "+(l.path as NSString).lastPathComponent,r.insetBy(dx:2,dy:1))
                }
                if state.selection.contains(s.id) || (state.selection.isEmpty && i==active){
                    NSColor.systemYellow.setStroke();let border=NSBezierPath(rect:r);border.lineWidth=2;border.stroke()
                }
            }
        }
        if selecting{fill(box,NSColor.systemBlue.withAlphaComponent(0.32));NSColor.systemBlue.setStroke();NSBezierPath(rect:box).stroke()}
        if dragging,let i=source{
            for k in shots.indices where layerLane==nil ? state.selection.contains(shots[k].id):k==i {
                let dest=rows.first(where:{$0.1.contains(here)})?.0
                for (n,r) in tracks where layerLane==nil || n==dest {
                    let offset=layerLane==nil ? here.x-originX:CGFloat(delta)*scale
                    fill(CGRect(x:x(edges[k])+offset,y:r.minY,width:CGFloat(shots[k].frameCount)*scale,height:r.height-2),((layerLane ?? n).signum() != n.signum() || (layerLane != nil && abs(n)==1) ? NSColor.systemRed:NSColor.systemBlue).withAlphaComponent(0.38))
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        for (n,row) in tracks where row.maxY>22{
            fill(CGRect(x:0,y:row.minY,width:head-1,height:row.height-1),NSColor(white:0.16,alpha:1))
            text((n>0 ? "V":"A")+String(abs(n)),CGRect(x:9,y:row.midY-8,width:42,height:15),n>0 ? .systemTeal:.systemMintCompat)
            fill(CGRect(x:9,y:row.maxY-3,width:34,height:2),.systemGray)
        }
        fill(CGRect(x:0,y:0,width:bounds.width,height:22),NSColor(white:0.13,alpha:1))
        text(state.selection.isEmpty ? "25fps":"选 "+String(state.selection.count),CGRect(x:6,y:4,width:49,height:15))
        let step=[10,25,50,100,250,500,1000,2000].first{CGFloat($0)*scale>=72} ?? 2000
        for t in stride(from:max(0,frameAt(head)/step*step),through:max(0,frameAt(bounds.width)),by:step) where x(t)>=head{
            text(clockCode(t),CGRect(x:x(t)+2,y:4,width:72,height:15),.lightGray)
        }
        for (f,color) in [(Optional(playhead),NSColor.systemRed),(guide ?? gap.map{edges[$0]},guide==nil ? NSColor.white:.systemYellow)] {
            if let f=f,x(f)>=head,x(f)<=bounds.width+1 {fill(CGRect(x:min(bounds.width-2,x(f)),y:0,width:2,height:bounds.height),color)}
        }
        if let g=guide {
            let badge=CGRect(x:min(x(g)+4,bounds.width-76),y:2,width:74,height:18)
            fill(badge,.black);text(clockCode(g),badge.insetBy(dx:3,dy:1),.systemYellow)
        }
    }
}
private extension NSColor {
    static var systemMintCompat:NSColor{NSColor(red:0.41,green:0.92,blue:0.76,alpha:1)}
}
