import AppKit
import SwiftUI

enum DockSide:String {case middle="合并标签",west="左侧",east="右侧",north="上方",south="下方",swap="交换组"}
struct TabGroup:Codable,Equatable,Identifiable {
    var id=UUID()
    var tabs:[Pane]
    var active:Pane
    init(_ a:[Pane]){tabs=a;active=a[0]}
}
indirect enum LayoutNode:Codable,Equatable {
    case leaf(TabGroup)
    case fork(UUID,Bool,CGFloat,LayoutNode,LayoutNode)
    static func pair(_ row:Bool,_ ratio:CGFloat,_ a:Self,_ b:Self)->Self{.fork(UUID(),row,ratio,a,b)}
    static func standard(_ w:[CGFloat])->Self{
        let a=Self.pair(false,w[0]/(w[0]+w[1]),.leaf(TabGroup(Pane.left)),.leaf(TabGroup([.source])))
        let b=Self.pair(false,w[2]/(w[2]+w[3]),.leaf(TabGroup([.program])),.leaf(TabGroup(Pane.right)))
        return .pair(true,1-w[4],.pair(false,w[0]+w[1],a,b),.leaf(TabGroup([.line])))
    }
    var groups:[TabGroup] {
        switch self {case .leaf(let g):return [g];case let .fork(_,_,_,a,b):return a.groups+b.groups}
    }
    func change(_ f:(TabGroup)->Self?)->Self? {
        switch self{
        case .leaf(let g):return f(g)
        case let .fork(id,row,r,a,b):
            let x=a.change(f),y=b.change(f)
            if let x=x,let y=y{return .fork(id,row,r,x,y)}
            return x ?? y
        }
    }
    func resizing(_ key:UUID,_ delta:CGFloat)->Self{
        guard case let .fork(id,row,r,a,b)=self else{return self}
        if id==key{return .fork(id,row,min(0.93,max(0.07,r+delta)),a,b)}
        return .fork(id,row,r,a.resizing(key,delta),b.resizing(key,delta))
    }
    func visible(_ hidden:Set<Pane>,_ focus:Pane?)->Self? {
        change {g in
            var v=g
            v.tabs.removeAll{hidden.contains($0) || (focus != nil && focus != $0)}
            guard let first=v.tabs.first else{return nil}
            if !v.tabs.contains(v.active){v.active=first}
            return .leaf(v)
        }
    }
    var minSize:CGSize {
        switch self {
        case .leaf(let g):
            let w:CGFloat = g.active == .program ? 330:g.active == .source ? 255:g.active == .line ? 420:207
            return CGSize(width:w,height:g.active == .line ? 194:216)
        case let .fork(_,row,_,a,b):
            let x=a.minSize,y=b.minSize
            return row ? CGSize(width:max(x.width,y.width),height:x.height+7+y.height):CGSize(width:x.width+7+y.width,height:max(x.height,y.height))
        }
    }
    struct Tile:Identifiable {let id:UUID;let rect:CGRect;let group:TabGroup}
    struct Bar:Identifiable {let id:UUID;let rect:CGRect;let row:Bool;let length:CGFloat;let correction:CGFloat}
    func place(_ rect:CGRect,_ tiles:inout [Tile],_ bars:inout [Bar]){
        switch self{
        case .leaf(let g):tiles.append(Tile(id:g.id,rect:rect,group:g))
        case let .fork(id,row,r,a,b):
            let dim: (CGSize)->CGFloat = {row ? $0.height:$0.width}
            let length=max(1,dim(rect.size)-7)
            let m=dim(a.minSize),n=dim(b.minSize)
            let scale=min(1,length/(m+n))
            let x=min(length-scale*n,max(m*scale,length*r))
            let axis:CGRectEdge=row ? .minYEdge:.minXEdge
            let (first,tail)=rect.divided(atDistance:x,from:axis)
            let (grip,last)=tail.divided(atDistance:7,from:axis)
            bars.append(Bar(id:id,rect:grip,row:row,length:length,correction:x/length-r))
            a.place(first,&tiles,&bars);b.place(last,&tiles,&bars)
        }
    }
}
struct WorkspacePreset:Codable {
    var root:LayoutNode
    var floating:Set<Pane>
    var sourceHidden:Bool
    var inspectorHidden:Bool
    var frames:[String:CGRect]
    var valid:Bool {
        let groups=root.groups,tabs=groups.flatMap{$0.tabs}
        return Set(tabs).isSuperset(of:Set(Pane.allCases).subtracting(Pane.pages)) && Set(tabs).count==tabs.count &&
            Set(groups.map{$0.id}).count==groups.count && groups.allSatisfy{$0.tabs.contains($0.active)}
    }
}
extension DockLayout {
    var hidden:Set<Pane>{
        floating.union(hideSource ? [Pane.source]:[]).union(hideInspector ? Pane.right:[])
    }
    func select(_ p:Pane){
        if let next=root.change({g in
            var v=g
            if g.tabs.contains(p){v.active=p}
            return .leaf(v)
        }) {root=next}
    }
    func maximize(_ p:Pane){
        if floating.contains(p){windows[p]?.zoom(nil);return}
        select(p);focus=focus==p ? nil:p
    }
    func embedded(_ p:Pane)->Bool{root.groups.contains{$0.tabs.contains(p)}}
    func returnPage(_ p:Pane){
        guard Pane.pages.contains(p) else{return}
        floating.remove(p);focus=nil
        root=root.change{g in
            var v=g;v.tabs.removeAll{$0==p}
            guard let first=v.tabs.first else{return nil}
            if v.active==p{v.active=first}
            return .leaf(v)
        } ?? root
        page=p;save()
    }
    func drop(_ p:Pane,_ dest:UUID,_ side:DockSide){
        if Pane.pages.contains(p) && !embedded(p) {
            guard root.groups.contains(where:{$0.id==dest}) else{return}
            root = .pair(false,0.5,root,.leaf(TabGroup([p])))
            page=nil
        }
        guard let src=root.groups.first(where:{$0.tabs.contains(p)}),
              let target=root.groups.first(where:{$0.id==dest}) else{return}
        if side == .swap {
            if src.id==dest{return}
            root=root.change{.leaf($0.id==src.id ? target:$0.id==dest ? src:$0)} ?? root
        }else if src.id==dest && (src.tabs.count==1 || side == .middle){
            select(p)
        }else{
            let stripped=root.change{g in
                var v=g;v.tabs.removeAll{$0==p}
                guard let first=v.tabs.first else{return nil}
                if v.active==p{v.active=first}
                return .leaf(v)
            }
            guard let next=stripped?.change({g in
                guard g.id==dest else{return .leaf(g)}
                if side == .middle {
                    var v=g;v.tabs.append(p);v.active=p;return .leaf(v)
                }
                let fresh=LayoutNode.leaf(TabGroup([p]))
                let row=(side == .north || side == .south)
                return side == .west || side == .north ? .pair(row,0.5,fresh,.leaf(g)):.pair(row,0.5,.leaf(g),fresh)
            }) else{return}
            root=next
        }
        focus=nil;floating.remove(p);save()
    }
    func snapshot()->WorkspacePreset {
        WorkspacePreset(root:root,floating:floating,sourceHidden:hideSource,inspectorHidden:hideInspector,frames:windows.mapValues{$0.frame}.reduce(into:[:]){$0[$1.key.id]=$1.value})
    }
    func storePreset(_ name:String){
        var copy=presets;copy[name]=snapshot()
        if let data=try? JSONEncoder().encode(copy){prefs.set(data,forKey:"Studio.profiles");presets=copy}
    }
    func restore(_ name:String){
        guard let preset=presets[name],preset.valid else{return}
        focus=nil;page=nil;root=preset.root;hideSource=preset.sourceHidden;hideInspector=preset.inspectorHidden
        frames=preset.frames
        floating=preset.floating
        for (p,w) in windows where floating.contains(p){applyFrame(p,w)}
        save()
    }
    func applyFrame(_ p:Pane,_ w:NSWindow){
        if let rect=frames.removeValue(forKey:p.id),let screen=NSScreen.screens.first(where:{$0.visibleFrame.intersects(rect)}) {
            w.setFrame(w.constrainFrameRect(rect,to:screen),display:true)
        }
    }
    func manage(){
        let alert=NSAlert();alert.messageText="工作区布局"
        let names=presets.keys.sorted()
        let list=NSPopUpButton(frame:NSRect(x:0,y:40,width:290,height:26))
        list.addItems(withTitles:names)
        let name=NSTextField(frame:NSRect(x:0,y:0,width:290,height:26))
        name.placeholderString="新布局名称"
        let box=NSView(frame:NSRect(x:0,y:0,width:290,height:70))
        box.addSubview(list);box.addSubview(name);alert.accessoryView=box
        alert.informativeText="从列表选择已保存的布局，或输入名称保存当前布局。"
        for t in ["载入","保存当前","删除","取消"]{alert.addButton(withTitle:t)}
        alert.buttons[0].isEnabled = !names.isEmpty;alert.buttons[2].isEnabled = !names.isEmpty
        let action=alert.runModal().rawValue-1000
        let value=name.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        if action==1 {
            if value.isEmpty {let a=NSAlert();a.messageText="请输入布局名称";a.runModal();return}
            if presets[value] != nil && !confirm("覆盖「"+value+"」？"){return}
            storePreset(value)
        }else if let selected=list.titleOfSelectedItem{
            if action==0{restore(selected)}
            if action==2 && confirm("删除「"+selected+"」？"){
                presets.removeValue(forKey:selected)
                prefs.set(try? JSONEncoder().encode(presets),forKey:"Studio.profiles")
            }
        }
    }
    private func confirm(_ title:String)->Bool{
        let a=NSAlert();a.messageText=title;a.addButton(withTitle:"确定");a.addButton(withTitle:"取消")
        return a.runModal() == .alertFirstButtonReturn
    }
}
