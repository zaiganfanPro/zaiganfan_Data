import SwiftUI
import AppKit

enum Pane:String,Codable,CaseIterable,Identifiable {
    case media="素材库",rough="自动粗剪",story="分镜台",watch="文件监控",scope="性能监控"
    case bin="资源库",list="镜头",source="源片",program="节目",inspect="检查",voice="声纹",mix="混音",review="审片",line="时间线"
    var id:String {rawValue}
    static let pages:[Pane]=[.media,.rough,.story,.watch,.scope]
    static let left:[Pane]=[.bin,.list]
    static let right:[Pane]=[.inspect,.voice,.mix,.review]
    var minimum:NSSize {
        if Self.pages.contains(self){return self == .scope ? NSSize(width:850,height:580):NSSize(width:1180,height:650)}
        if self == .line{return NSSize(width:750,height:285)}
        return NSSize(width:self == .program ? 410:310,height:340)
    }
}
final class DockLayout:ObservableObject {
    static let shared=DockLayout()
    @Published var page:Pane?
    @Published var floating=Set<Pane>()
    @Published var hideSource=false {didSet{if let p=focus,hidden.contains(p){focus=nil}}}
    @Published var hideInspector=false {didSet{if let p=focus,hidden.contains(p){focus=nil}}}
    @Published var focus:Pane?
    @Published var root:LayoutNode
    @Published var presets:[String:WorkspacePreset]
    let prefs:UserDefaults
    var windows=[Pane:NSWindow]()
    var frames=[String:CGRect]()
    var dropPoints=[Pane:NSPoint]()
    static let initial:[CGFloat]=[0.195,0.245,0.35,0.21,0.44]
    init(_ defaults:UserDefaults = .standard){
        prefs=defaults
        let a=(defaults.array(forKey:"Studio.dividers") as? [NSNumber] ?? []).map{CGFloat($0.doubleValue)}
        let previous=defaults.data(forKey:"Studio.tree").flatMap{try? JSONDecoder().decode(WorkspacePreset.self,from:$0)}
        root=previous?.valid==true ? previous!.root:.standard(a.count==5 && a.allSatisfy{$0>0 && $0<1} ? a:Self.initial)
        presets=defaults.data(forKey:"Studio.profiles").flatMap{try? JSONDecoder().decode([String:WorkspacePreset].self,from:$0)} ?? [:]
    }
    func save(){prefs.set(try? JSONEncoder().encode(snapshot()),forKey:"Studio.tree")}
    func split(_ p:Pane){
        if page==p {page=nil}
        focus=nil;floating.insert(p)
    }
    func join(_ p:Pane){
        floating.remove(p)
        if !embedded(p){return}
        focus=nil
        if Pane.right.contains(p){hideInspector=false}
        if p == .source {hideSource=false}
        select(p)
    }
    func reset(){
        floating=[];hideSource=false;hideInspector=false;focus=nil;frames=[:]
        root = .standard(Self.initial);save();page=nil
    }
}
struct SplitGrip:NSViewRepresentable {
    let horizontal:Bool
    let move:(CGFloat)->Void
    final class Grip:NSView {
        var horizontal=false,move:((CGFloat)->Void)?
        var last=CGPoint.zero
        override func resetCursorRects(){addCursorRect(bounds,cursor:horizontal ? .resizeUpDown:.resizeLeftRight)}
        override func mouseDown(with event:NSEvent){last=event.locationInWindow}
        override func mouseDragged(with event:NSEvent){
            let p=event.locationInWindow
            move?(horizontal ? p.y-last.y:p.x-last.x);last=p
        }
        override func mouseUp(with event:NSEvent){DockLayout.shared.save()}
        override func draw(_ dirtyRect:NSRect){
            NSColor(white:0.055,alpha:1).setFill();bounds.fill()
            NSColor(white:0.37,alpha:1).setFill()
            let r=horizontal ? NSRect(x:bounds.midX-17,y:3,width:34,height:1):NSRect(x:3,y:bounds.midY-17,width:1,height:34)
            r.fill()
        }
    }
    func makeNSView(context:Context)->Grip{Grip()}
    func updateNSView(_ v:Grip,context:Context){v.horizontal=horizontal;v.move=move}
}

// A detached panel has one owner. Its SwiftUI root continues to receive the live editor bindings.
struct FloatPane:NSViewRepresentable {
    let pane:Pane
    let content:AnyView
    final class Coordinator:NSObject,NSWindowDelegate {
        var window:NSWindow?
        var host:NSHostingView<AnyView>?
        var pane:Pane?
        func windowShouldClose(_ sender:NSWindow)->Bool{
            if let p=pane {DockLayout.shared.join(p)}
            return false
        }
        func dispose(){
            if let p=pane,DockLayout.shared.windows[p]===window {DockLayout.shared.windows.removeValue(forKey:p)}
            window?.delegate=nil;window?.orderOut(nil);window?.contentView=nil;window?.close()
            host=nil;window=nil
        }
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->NSView{
        let c=context.coordinator,m=pane.minimum
        let w=NSWindow(contentRect:NSRect(x:0,y:0,width:m.width+100,height:m.height+130),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        w.title="镜序 · "+pane.rawValue;w.isReleasedWhenClosed=false;w.tabbingMode = .disallowed
        let h=NSHostingView(rootView:content)
        w.contentView=h;w.contentMinSize=m;w.center()
        w.setFrameAutosaveName("Studio.float."+pane.id)
        if let point=DockLayout.shared.dropPoints.removeValue(forKey:pane),
           let screen=NSScreen.screens.first(where:{$0.frame.contains(point)}) {
            let area=screen.visibleFrame
            w.setFrameTopLeftPoint(NSPoint(x:max(area.minX,min(area.maxX-w.frame.width,point.x-70)),y:min(area.maxY,max(point.y+20,area.minY+w.frame.height))))
        }
        DockLayout.shared.windows[pane]=w;DockLayout.shared.applyFrame(pane,w)
        c.window=w;c.host=h;c.pane=pane;w.delegate=c
        DispatchQueue.main.async { [weak c] in c?.window?.makeKeyAndOrderFront(nil) }
        return NSView()
    }
    func updateNSView(_ view:NSView,context:Context){context.coordinator.host?.rootView=content}
    static func dismantleNSView(_ view:NSView,coordinator:Coordinator){coordinator.dispose()}
}
struct DockTarget:NSViewRepresentable {
    let group:UUID
    final class Region:NSView {
        static let all=NSHashTable<Region>.weakObjects()
        var group=UUID()
        override func hitTest(_ point:NSPoint)->NSView?{nil}
        var screenFrame:CGRect{window?.convertToScreen(convert(bounds,to:nil)) ?? .zero}
        func hit(_ pt:CGPoint,_ swap:Bool)->(DockSide,CGRect){
            let r=screenFrame
            if swap{return (.swap,r)}
            let distances:[(CGFloat,DockSide,CGRectEdge)]=[
                ((pt.x-r.minX)/r.width,.west,.minXEdge),((r.maxX-pt.x)/r.width,.east,.maxXEdge),
                ((pt.y-r.minY)/r.height,.south,.minYEdge),((r.maxY-pt.y)/r.height,.north,.maxYEdge)]
            if let (d,s,e)=distances.min(by:{$0.0<$1.0}),d<0.23 {
                return (s,r.divided(atDistance:(s == .west || s == .east ? r.width:r.height)/2,from:e).slice)
            }
            return (.middle,r.insetBy(dx:5,dy:5))
        }
    }
    func makeNSView(context:Context)->Region{let v=Region();Region.all.add(v);return v}
    func updateNSView(_ v:Region,context:Context){v.group=group}
    static func dismantleNSView(_ v:Region,coordinator:()){Region.all.remove(v)}
}
struct DockTab:NSViewRepresentable {
    let pane:Pane
    let pick:()->Void
    final class Handle:NSView {
        var pane:Pane = .bin
        var pick:(()->Void)?
        var start=CGPoint.zero
        var dragging=false
        var hint:NSPanel?
        var target:(UUID,DockSide)?
        override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
        override func mouseDown(with event:NSEvent){
            start=event.locationInWindow;dragging=false
            if event.clickCount==2 && DockLayout.shared.embedded(pane){DockLayout.shared.maximize(pane)}
        }
        override func mouseDragged(with event:NSEvent){
            let pt=event.locationInWindow
            if !dragging && hypot(start.x-pt.x,start.y-pt.y)<7{return}
            dragging=true
            guard let point=window?.convertPoint(toScreen:pt) else{return}
            target=nil
            var r=CGRect(x:point.x-50,y:point.y+10,width:100,height:32),t="拆出浮窗"
            let d=DockLayout.shared
            if d.page==nil,d.focus==nil,
               let v=DockTarget.Region.all.allObjects.first(where:{$0.window != nil && $0.screenFrame.contains(point)}){
                let (side,rect)=v.hit(point,event.modifierFlags.contains(.shift) && !d.floating.contains(pane))
                target=(v.group,side);t=side.rawValue;r=rect
            }
            if hint==nil {
                let h=NSPanel(contentRect:r,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
                h.isReleasedWhenClosed=false;h.ignoresMouseEvents=true;h.level = .floating
                h.isOpaque=false;h.backgroundColor=NSColor.systemBlue.withAlphaComponent(0.29)
                let label=NSTextField(labelWithString:"");label.alignment = .center;label.textColor = .white
                label.font=NSFont.boldSystemFont(ofSize:14);h.contentView?.addSubview(label);hint=h
            }
            hint?.setFrame(r,display:true)
            if let l=hint?.contentView?.subviews.first as? NSTextField{
                l.stringValue=t;l.frame=NSRect(x:0,y:r.height/2-10,width:r.width,height:20)
            }
            hint?.orderFrontRegardless()
        }
        override func mouseUp(with event:NSEvent){
            defer {hint?.orderOut(nil);hint=nil;target=nil;dragging=false}
            if !dragging {if event.clickCount==1{pick?()};return}
            let d=DockLayout.shared
            if let (id,s)=target {d.drop(pane,id,s)}
            else if !d.floating.contains(pane){d.dropPoints[pane]=NSEvent.mouseLocation;d.split(pane)}
        }
    }
    func makeNSView(context:Context)->Handle{Handle()}
    func updateNSView(_ v:Handle,context:Context){
        v.pane=pane;v.pick=pick;v.toolTip="拖到中央合并，拖到边缘分区，Shift 拖动交换组，双击放大"
    }
}
struct PanelHeader:View {
    let tabs:[Pane]
    let current:Pane
    let floating:Bool
    let pick:(Pane)->Void
    @ObservedObject private var dock=DockLayout.shared
    var body:some View {
        HStack(spacing:6){
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:9){
                    ForEach(tabs){p in
                        Text(p.rawValue).font(.system(size:12,weight:.medium))
                            .foregroundColor(p==current ? T.text:T.sub).frame(height:27)
                            .overlay(Rectangle().fill(p==current ? T.accent:Color.clear).frame(height:2),alignment:.bottom)
                            .overlay(DockTab(pane:p){pick(p)})
                    }
                }
            }
            if Pane.pages.contains(current) {
                if dock.embedded(current){
                    Button("返回顶部"){dock.returnPage(current)}.buttonStyle(PlainButtonStyle())
                }else{
                    Button("加入剪辑区"){
                        if let g=dock.root.groups.first(where:{$0.tabs.contains(.bin)}){dock.drop(current,g.id,.middle)}
                    }.buttonStyle(PlainButtonStyle())
                }
            }
            if dock.embedded(current) {
                Button(action:{dock.maximize(current)}){Text(dock.focus==current ? "还原":"⛶").foregroundColor(T.sub)}.buttonStyle(PlainButtonStyle())
            }
            Button(action:{if floating{dock.join(current)}else{dock.split(current)}}){
                Text(floating ? "↙ 停靠":"↗ 拆出").font(.system(size:11)).foregroundColor(T.accent)
            }.buttonStyle(PlainButtonStyle())
        }.padding(.horizontal,8).frame(height:28).background(T.panelBG)
    }
}
