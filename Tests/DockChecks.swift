import SwiftUI
import AppKit
import AVFoundation
@main struct DockChecks {
 @MainActor static func main() throws {
    let app=NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.appearance=NSAppearance(named:.darkAqua)
    let workspace=StudioWindow.shared,d=DockLayout.shared
    let store=workspace.store
    let file=URL(fileURLWithPath:CommandLine.arguments[1])
    let library=try StudioLibrary.read(file)
    let host=NSHostingView(rootView:MainView().environmentObject(AppViewModel.shared))
    let w=NSWindow(contentRect:NSRect(x:0,y:0,width:1440,height:850),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
    w.isReleasedWhenClosed=false;w.contentView=host;workspace.window=w
    w.center();w.makeKeyAndOrderFront(nil)
    func wait(_ n:Double=0.35){RunLoop.main.run(until:Date(timeIntervalSinceNow:n))}
    func views<T:NSView>(_ v:NSView,_ type:T.Type)->[T]{
        if let t=v as? T{return [t]}
        return v.subviews.flatMap{views($0,type)}
    }
    func snap(_ name:String,_ window:NSWindow) {
        let process=Process();process.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
        process.arguments=["-x","-o","-l",String(window.windowNumber),CommandLine.arguments[2]+"/"+name+".png"]
        try? process.run();process.waitUntilExit()
    }
    func status(_ label:String){
        let screens=([w]+Array(d.windows.values)).flatMap{views($0.contentView!,PreviewSurface.Screen.self)}
        print(label,store.viewer.player.currentTime().seconds,store.program.player.currentTime().seconds,
              screens.map{($0.video.player === store.viewer.player ? "源片":"节目",$0.video.isReadyForDisplay,$0.frame.size)})
        fflush(stdout)
    }
    d.reset()
    store.doc=library;store.url=file;store.note="第一集 · 工作区播放测试";store.generation=UUID();store.select(library.media[0])
    wait(1)
    for _ in 0..<80 {
        if store.program.player.currentItem?.status == .readyToPlay && store.viewer.player.currentItem?.status == .readyToPlay {break}
        wait(0.4)
    }
    let id=store.current.id
    let source=store.viewer.player,program=store.program.player
    let item=program.currentItem
    source.isMuted=true;program.isMuted=true
    program.seek(to:CMTime(value:2995,timescale:25),toleranceBefore:.zero,toleranceAfter:.zero)
    wait(0.85)
    source.play();program.play();wait(1.45)
    status("dual");snap("dual",w)
    let before=program.currentTime().seconds
    d.split(.program);wait(1.3);status("float")
    if let win=d.windows[.program]{snap("float",win);win.performClose(nil)}
    wait(1.2);status("return");snap("back",w)
    d.split(.source);wait(1);status("sourceFloat");d.join(.source);wait(1)
    let after=program.currentTime().seconds
    d.maximize(.program);wait(0.8);status("maximize");snap("max",w)
    d.maximize(.program);wait(0.7);status("restore")
    program.pause();source.pause()
    print("continuous",before,after,item===program.currentItem,store.current.id==id)
    func group(_ p:Pane)->TabGroup{d.root.groups.first{$0.tabs.contains(p)}!}
    func drag(_ from:Pane,_ to:Pane,_ x:CGFloat,_ y:CGFloat,_ swap:Bool=false){
        let handle=views(host,DockTab.Handle.self).first{$0.pane==from}!
        let dest=DockTarget.Region.all.allObjects.first{$0.group==group(to).id}!
        let a=handle.convert(NSPoint(x:3,y:3),to:nil)
        let r=dest.convert(dest.bounds,to:nil)
        let b=NSPoint(x:r.minX+x*r.width,y:r.minY+y*r.height)
        func mouse(_ type:NSEvent.EventType,_ pt:CGPoint)->NSEvent{
            NSEvent.mouseEvent(with:type,location:pt,modifierFlags:swap ? .shift:[],timestamp:0,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        }
        handle.mouseDown(with:mouse(.leftMouseDown,a))
        handle.mouseDragged(with:mouse(.leftMouseDragged,b))
        handle.mouseUp(with:mouse(.leftMouseUp,b));wait()
        print(from,to,group(from).tabs,d.root.groups.count);fflush(stdout)
    }
    d.storePreset("剪辑")
    drag(.mix,.bin,0.5,0.5);precondition(group(.mix).id==group(.bin).id)
    drag(.review,.program,0.5,0.05);precondition(d.root.groups.count==6)
    let old=d.root.groups.map{$0.id}
    drag(.bin,.inspect,0.5,0.5,true);precondition(old != d.root.groups.map{$0.id})
    d.storePreset("审片");wait();snap("review",w)
    let persisted=DockLayout(d.prefs);persisted.restore("审片");precondition(persisted.root==d.root)
    d.restore("剪辑");wait()
    precondition(d.root.groups.count==5 && d.snapshot().valid)
    let grips=views(host,SplitGrip.Grip.self);precondition(grips.count==4)
    for direction in [true,false] {
        let g=grips.first{$0.horizontal==direction}!
        let prev=d.root
        func mouse(_ type:NSEvent.EventType,_ x:CGFloat)->NSEvent{
            NSEvent.mouseEvent(with:type,location:NSPoint(x:x,y:x),modifierFlags:[],timestamp:0,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        }
        g.mouseDown(with:mouse(.leftMouseDown,0));g.mouseDragged(with:mouse(.leftMouseDragged,15));wait()
        precondition(prev != d.root)
    }
    w.setContentSize(NSSize(width:1180,height:700));wait();snap("small",w)
    d.drop(.watch,group(.bin).id,.middle);wait()
    precondition(d.embedded(.watch) && d.snapshot().valid)
    d.maximize(.watch);wait()
    d.returnPage(.watch);wait()
    precondition(!d.embedded(.watch) && d.page == .watch)
    d.restore("剪辑");wait()
    w.orderOut(nil)
    precondition(after>before && before>0 && item===program.currentItem && store.current.id==id)
    print("dock checks passed");exit(0)
 }
}
