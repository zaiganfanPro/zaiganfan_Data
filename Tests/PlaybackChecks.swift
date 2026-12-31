import SwiftUI
import AppKit
import AVFoundation
@main struct PlaybackChecks {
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
    func log(_ s:String){print(s);fflush(stdout)}
    let root=URL(fileURLWithPath:CommandLine.arguments[2]).standardizedFileURL
    let copy=root.appendingPathComponent("第一集-整集实播.jingxulibrary")
    let original=try Data(contentsOf:file)
    try original.write(to:copy)
    d.reset();store.doc=library;store.url=copy;store.generation=UUID();store.note="第一集 · 增量缓存实播"
    let deck=store.program,player=deck.player
    let shots=store.current.shots,frames=shots.reduce(0){$0+$1.frameCount}
    log("start \(Date()) \(store.current.name) \(shots.count) \(frames)")
    player.volume=0.25
    wait(0.5)
    for _ in 0..<600 {if player.currentItem?.status == .readyToPlay && deck.continuous {break};wait(0.1)}
    if let idx=CommandLine.arguments.firstIndex(of:"--hd"){
        let movie=URL(fileURLWithPath:CommandLine.arguments[idx+1])
        let asset=AVURLAsset(url:movie)
        precondition(asset.tracks(withMediaType:.video).first?.naturalSize==CGSize(width:1080,height:1920))
        precondition(abs(asset.duration.seconds-Double(frames)/25)<0.05)
        store.note="第一集 · 1080 × 1920 原声成片实播"
        player.replaceCurrentItem(with:AVPlayerItem(asset:asset))
        for _ in 0..<200 {if player.currentItem?.status == .readyToPlay{break};wait(0.1)}
        precondition((player.currentItem?.asset as? AVURLAsset)?.url.standardizedFileURL==movie.standardizedFileURL)
        log("HD "+movie.path)
        wait()
    }else if CommandLine.arguments.contains("--cached"){
        let cache=ProxyCache.shared
        cache.start(shots,store.current.portrait,true){}
        while cache.working{wait(0.1)}
        guard let url=cache.ready else{throw CutError(cache.status)}
        log("cache "+url.path)
        deck.toggleReview(url,shots:shots,portrait:store.current.portrait)
        for _ in 0..<200 {if player.currentItem?.status == .readyToPlay{break};wait(0.1)}
        precondition(deck.reviewing)
        wait()
    }
    guard let item=player.currentItem,item.status == .readyToPlay else{throw CutError("预载失败 "+deck.message)}
    let probe=AVPlayerItemVideoOutput(pixelBufferAttributes:nil)
    probe.suppressesPlayerRendering=false;item.add(probe)
    let worker=DispatchQueue(label:"video.probe",qos:.userInteractive)
    let timer=DispatchSource.makeTimerSource(queue:worker)
    var heartbeat=0.0,gaps=[String]()
    var stamps=[(Int,Double,Double)](),last = -1
    let begin=CACurrentMediaTime()
    timer.schedule(deadline:.now(),repeating:.milliseconds(4),leeway:.milliseconds(1))
    timer.setEventHandler{
        let host=CACurrentMediaTime(),t=probe.itemTime(forHostTime:host)
        if heartbeat>0 && host-heartbeat>0.025 {gaps.append("\(host-begin),\(host-heartbeat)")};heartbeat=host
        guard t.isNumeric,probe.hasNewPixelBuffer(forItemTime:t) else{return}
        var displayed=CMTime.invalid
        guard probe.copyPixelBuffer(forItemTime:t,itemTimeForDisplay:&displayed) != nil,displayed.isNumeric else{return}
        let frame=Int((displayed.seconds*25).rounded())
        if frame != last {stamps.append((frame,host-begin,t.seconds));last=frame}
    }
    timer.resume()
    var ended=false,stalled=0
    let center=NotificationCenter.default
    let a=center.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:item,queue:.main){_ in ended=true}
    let b=center.addObserver(forName:.AVPlayerItemPlaybackStalled,object:item,queue:.main){_ in stalled+=1}
    wait(0.35)
    let first=CACurrentMediaTime()
    player.play()
    let rail=views(host,RailCanvas.self).first
    var loops=[Double](),railDelta=[Int]()
    var cuts=Set<Int>(),next=0.0,previous=first,maxLoop=0.0,waits=0,screenMiss=0
    while !ended && CACurrentMediaTime()-first<Double(frames)/25+45 {
        wait(0.011)
        let now=CACurrentMediaTime(),pos=player.currentTime().seconds
        if now-previous>0.06 {log("UI \(now-begin) \(now-previous)")}
        loops.append((now-previous)*1000)
        if let rail=rail {railDelta.append(abs(rail.playhead-Int((pos*25).rounded())))}
        maxLoop=max(maxLoop,now-previous);previous=now
        if let i=deck.following{cuts.insert(i)}
        if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {waits+=1}
        if pos>=next{
            let screen=views(host,PreviewSurface.Screen.self).first{$0.video.player===player}
            if screen?.video.isReadyForDisplay != true {screenMiss+=1}
            let n=worker.sync{stamps.count}
            log(String(format:"t %.3f wall %.3f shots %d samples %d stalls %d ready %d",pos,now-first,cuts.count,n,stalled,screen?.video.isReadyForDisplay==true ? 1:0))
            next+=10
        }
        if item.status == .failed{log("failed "+String(describing:item.error));break}
    }
    let elapsed=CACurrentMediaTime()-first
    timer.cancel();worker.sync{} 
    try gaps.joined(separator:"\n").write(to:root.appendingPathComponent("probe.csv"),atomically:true,encoding:.utf8)
    loops.sort();railDelta.sort()
    if !railDelta.isEmpty {
        log("UI ms p95 \(loops[loops.count*95/100]) p99 \(loops[loops.count*99/100]) >60 \(loops.filter{$0>60}.count) railFrames p99 \(railDelta[railDelta.count*99/100]) max \(railDelta.last!)")
    }
    let dropped=item.accessLog()?.events.last?.numberOfDroppedVideoFrames ?? -1
    let missing=Set(0..<frames).subtracting(stamps.map{$0.0}).sorted()
    log("END \(ended) elapsed \(elapsed) pts \(player.currentTime().seconds) frames \(stamps.count) missing \(missing.count) \(missing.prefix(20)) shots \(cuts.count) stalls \(stalled) waits \(waits) maxLoop \(maxLoop) accessDropped \(dropped) screenMiss \(screenMiss)")
    try stamps.map{"\($0.0),\($0.1),\($0.2)"}.joined(separator:"\n").write(to:root.appendingPathComponent("stamps.csv"),atomically:true,encoding:.utf8)
    center.removeObserver(a);center.removeObserver(b)
    if deck.reviewing,let url=(player.currentItem?.asset as? AVURLAsset)?.url{
        player.seek(to:CMTime(value:3025,timescale:25),toleranceBefore:.zero,toleranceAfter:.zero)
        wait(0.6);let prior=player.currentTime().seconds
        deck.toggleReview(url,shots:shots,portrait:store.current.portrait)
        for _ in 0..<100 {if player.currentItem?.status == .readyToPlay{break};wait(0.05)}
        wait(0.55)
        log("return "+String(prior)+" to "+String(player.currentTime().seconds))
        precondition(!deck.reviewing && abs(prior-player.currentTime().seconds)<0.041)
    }
    w.orderOut(nil)
    let unchanged=try Data(contentsOf:file)
    precondition(ended && original==unchanged && (CommandLine.arguments.contains("--cached") || item===player.currentItem))
    exit(0)
 }
}
