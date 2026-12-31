import SwiftUI
import AppKit
import AVFoundation
@main struct RailChecks {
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
    func log(_ s:String){print(s);fflush(stdout)}
    let folder=URL(fileURLWithPath:CommandLine.arguments[2]).standardizedFileURL
    let copy=folder.appendingPathComponent("第一集-联动剪辑测试.jingxulibrary")
    let original=try Data(contentsOf:file)
    let testDefaults=UserDefaults(suiteName:"StudioRail."+UUID().uuidString)!
    let custom=TimelineKeys(testDefaults)
    custom.map["正放"]=KeyChord(15,.shift,"R");custom.save()
    let savedKeys=TimelineKeys(testDefaults)
    precondition(savedKeys.resolve(15,.shift)?.code==37 && savedKeys.resolve(37,[])==nil)
    var sample=Array(library.active.shots.prefix(6))
    sample[1].soundOut=2;sample[2].soundIn=2
    let pair=Set(sample[1...2].map{$0.id})
    let grouped=try Magnetic.relocate(sample,pair,gap:6)
    precondition(grouped.suffix(2).map{$0.id}==sample[1...2].map{$0.id})
    precondition((try? Magnetic.relocate(sample,[sample[1].id],gap:6))==nil)
    sample[3].locked=true
    precondition((try? Magnetic.relocate(sample,pair,gap:6))==nil)
    log("J/L, lock and key checks passed")
    try original.write(to:copy)
    d.reset();store.doc=library;store.url=copy;store.generation=UUID();store.note="EP01 · 时间线联动测试";store.select(library.media[0])
    let player=store.program.player;player.isMuted=true
    func ready(){
        let t=Date()
        for _ in 0..<450 {wait(0.08);if player.currentItem?.status == .readyToPlay && store.program.continuous{break}}
        log("ready \(Date().timeIntervalSince(t)) \(store.program.message)")
    }
    ready()
    let v=views(host,RailCanvas.self)[0]
    func mouse(_ type:NSEvent.EventType,_ p:CGPoint,_ mods:NSEvent.ModifierFlags=[]){
        let e=NSEvent.mouseEvent(with:type,location:v.convert(p,to:nil),modifierFlags:mods,timestamp:0,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        if type == .leftMouseDown {v.mouseDown(with:e)}else if type == .leftMouseDragged{v.mouseDragged(with:e)}else{v.mouseUp(with:e)}
    }
    func key(_ code:UInt16,_ m:NSEvent.ModifierFlags=[]){
        let hook=views(host,StudioKeys.Hook.self)[0]
        let result=hook.callback!(code,m);log("key \(code) \(result)")
    }
    let start=library.active.shots
    v.state.heights=[:];v.needsDisplay=true;wait()
    let y=v.rows.first{$0.0==1}!.1.midY
    let handle=CGPoint(x:20,y:v.rows.first{$0.0==1}!.1.maxY-1)
    mouse(.leftMouseDown,handle);mouse(.leftMouseDragged,CGPoint(x:20,y:handle.y+11));mouse(.leftMouseUp,handle)
    let anchor=CGPoint(x:260,y:y)
    let f=v.frameAt(anchor.x)
    v.wheel(anchor,0,3,[],false);wait()
    log("zoom \(v.zoom), anchor \(f) -> \(v.frameAt(anchor.x))")
    precondition(v.frameAt(anchor.x)==f)
    v.state.x=0
    let a=CGPoint(x:v.x(4),y:y-10),b=CGPoint(x:v.x(v.edges[2]-3),y:y+15)
    mouse(.leftMouseDown,a,.shift);mouse(.leftMouseDragged,b,.shift);wait(0.1);snap("select",w);mouse(.leftMouseUp,b)
    precondition(v.state.selection.count==2)
    log("selected \(v.state.selection.count)")
    let end=CGPoint(x:v.x(v.edges[3]),y:y)
    mouse(.leftMouseDown,a)
    var drawMS=[Double]()
    for step in 1...120 {
        let t=CACurrentMediaTime(), f=CGFloat(step)/120
        mouse(.leftMouseDragged,CGPoint(x:a.x+(end.x-a.x)*f,y:a.y+(end.y-a.y)*f))
        v.displayIfNeeded()
        let dt=CACurrentMediaTime()-t
        drawMS.append(dt*1000)
        wait(max(0.0001,1.0/120-dt))
    }
    drawMS.sort()
    log("drag 120 events ms p50 \(drawMS[59]) p95 \(drawMS[113]) max \(drawMS.last!) over16 \(drawMS.filter{$0>1000.0/60}.count)")
    wait(0.2);snap("move",w)
    log("snap \(String(describing:v.guide))")
    let t=Date();mouse(.leftMouseUp,end);log("move ms \(Date().timeIntervalSince(t)*1000)")
    ready()
    let moved=store.current.shots
    log("moved \(moved.prefix(4).map{$0.frameCount})")
    let expected=[start[2],start[0],start[1]]+Array(start.dropFirst(3))
    precondition(moved==expected)
    func verify()throws{
        let asset=player.currentItem!.asset
        let video=asset.tracks(withMediaType:.video)[0],audio=asset.tracks(withMediaType:.audio)[0]
        var frame=0,maxAudio=0.0,maxVideo=0.0
        func error(_ track:AVAssetTrack,_ at:Int,_ src:Double)->Double{
            let atTime=CMTime(value:Int64(at),timescale:25)
            guard let seg=track.segment(forTrackTime:atTime),!seg.isEmpty else{return 1000}
            let s=seg.timeMapping
            return abs((s.source.start.seconds+(atTime-s.target.start).seconds)-src)
        }
        for s in moved{
            maxVideo=max(maxVideo,error(video,frame,Double(s.firstFrame)/25))
            if s.audioPath != nil {maxAudio=max(maxAudio,error(audio,frame+s.lead,Double(s.audioStartSample)/16000))}
            frame+=s.frameCount
        }
        precondition(maxAudio<1.0/16000 && maxVideo<0.001)
        log("sync \(frame) \(asset.duration.seconds) video \(maxVideo) audio \(maxAudio) tracks \(video.trackID) \(audio.trackID)")
    }
    try verify()
    let item=player.currentItem!
    log("reverse supported \(item.canPlayReverse) fast \(item.canPlayFastReverse)")
    func pos()->Double{player.currentTime().seconds}
    player.seek(to:CMTime(value:112,timescale:25));wait(0.5)
    key(37);wait(0.5)
    var stamps=[Double](),costs=[Double]()
    let began=Date()
    while Date().timeIntervalSince(began)<3.6{
        let last=Date();wait(0.02);costs.append(Date().timeIntervalSince(last));stamps.append(pos())
    }
    log("forward \(stamps.first!) -> \(pos()) max gap \(costs.max()!) samples \(costs.count) access \(item.accessLog()?.events.last?.numberOfDroppedVideoFrames ?? -1)")
    snap("play",w);key(40);wait(0.3);let stopped=pos();wait(0.35);log("hold \(stopped) -> \(pos())")
    precondition(abs(stopped-pos())<0.04);key(38);wait(1.3);precondition(pos()<stopped-0.2);log("reverse \(pos()) rate \(player.rate)");key(40)
    key(37);wait(0.35);key(37);wait(0.45);log("double L rate "+String(player.rate));key(40)
    key(6,.command);wait(0.2);log("undo \(store.current.shots==start)")
    key(6,[.command,.shift]);wait(0.2);log("redo \(store.current.shots==moved)")
    let saved=try StudioLibrary.read(copy)
    try JSONEncoder().encode(saved.active.shots).write(to:folder.appendingPathComponent("shots.json"))
    let block=try JSONEncoder().encode(Array(saved.active.shots.prefix(3)))
    try block.write(to:folder.appendingPathComponent("sample.json"))
    let unchanged=try Data(contentsOf:file)
    precondition(saved.active.shots==expected && original==unchanged)
    w.orderOut(nil);log("done");exit(0)
 }
}
