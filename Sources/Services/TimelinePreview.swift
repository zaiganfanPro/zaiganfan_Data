import AVFoundation
import SwiftUI
import AVKit

// Only time-dependent controls invalidate on a transport tick.
final class ShotCursor:ObservableObject {
    @Published var index:Int?
}
struct ShotSlice<Content:View>:View {
    @ObservedObject var cursor:ShotCursor
    @ViewBuilder let make:()->Content
    var body:some View {make()}
}
final class TransportClock: ObservableObject {
    @Published var seconds=0.0
}
struct ClockSlice<Content:View>:View {
    @ObservedObject var clock:TransportClock
    let make:()->Content
    var body:some View {make()}
}

final class TimelinePreview:ObservableObject {
    let player=AVPlayer()
    @Published var message=""
    let clock=TransportClock()
    private let isolatedClock:Bool
    var position:Double {
        get {clock.seconds}
        set {
            guard newValue.isFinite,clock.seconds != newValue else{return}
            if !isolatedClock {objectWillChange.send()}
            clock.seconds=newValue
        }
    }
    @Published var playing=false
    private var request=UUID()
    private var tick:Any?
    private var engine:SequencePlayer?
    private var media=PlaybackMedia()
    private var builder:DispatchWorkItem?
    private var scrubRequest:DispatchWorkItem?
    func scrub(to frame:Int){
        scrubRequest?.cancel()
        let token=request
        let work=DispatchWorkItem{[weak self] in
            guard let self=self,self.request==token else{return}
            self.performScrub(frame)
        }
        scrubRequest=work
        DispatchQueue.main.async(execute:work)
    }
    private func performScrub(_ frame:Int){
        guard continuous,let item=player.currentItem,item.status == .readyToPlay else{return}
        player.pause()
        let t=CMTime(value:Int64(frame),timescale:25)
        let margin=CMTime(value:1,timescale:25)
        player.seek(to:t,toleranceBefore:margin,toleranceAfter:margin)
    }
    private var liveItem:AVPlayerItem?
    @Published private(set) var reviewing=false
    func toggleReview(_ file:URL,shots:[StoryboardShot],portrait:Bool){
        guard continuous,sequence==shots,vertical==portrait,let current=player.currentItem,
              let i=following,shots.indices.contains(i), monitorLane==nil else{return}
        if reviewing,let live=liveItem {
            changeItem(live);liveItem=nil;reviewing=false;return
        }
        let token=request
        DispatchQueue.global(qos:.userInitiated).async{
            let valid=(try? ProxyCache.renderURL(shots,portrait))==file
            let asset=AVURLAsset(url:file)
            let duration=Double(shots.reduce(0){$0+$1.frameCount})/25
            let playable=valid && asset.isPlayable && abs(asset.duration.seconds-duration)<0.04
            DispatchQueue.main.async{
                guard self.request==token,self.player.currentItem===current,self.sequence==shots,self.monitorLane==nil else{return}
                guard playable else{ProxyCache.shared.ready=nil;ProxyCache.shared.status="缓存已失效，请重新渲染";return}
                self.liveItem=current;self.reviewing=true
                self.changeItem(AVPlayerItem(asset:asset))
            }
        }
    }
    private func changeItem(_ item:AVPlayerItem){
        let time=player.currentTime(),rate=player.rate
        player.pause();player.replaceCurrentItem(with:item)
        player.seek(to:time,toleranceBefore:.zero,toleranceAfter:.zero)
        if rate != 0 {player.rate=rate}
    }
    func clearMedia(){media=PlaybackMedia()}
    @Published private(set) var monitorLane:Int?
    func remix(_ shots:[StoryboardShot],solo:Int?=nil)->Bool {
        guard !reviewing,let engine=engine,let item=player.currentItem,shots.count==sequence.count,
              zip(shots,sequence).allSatisfy({a,b in
                var copy=a;copy.productionGain=b.productionGain
                if var layers=a.layers,let old=b.layers,layers.count==old.count {
                    for i in layers.indices {layers[i].gain=old[i].gain}
                    copy.layers=layers
                }
                return copy==b
              }) else{return false}
        item.audioMix=engine.mix(shots,solo:solo);sequence=shots;monitorLane=solo;return true
    }
    private var cuts=[Int]()
    private var sequence=[StoryboardShot]()
    private var vertical=true
    let cursor=ShotCursor()
    var following:Int? {
        get {cursor.index}
        set {if cursor.index != newValue {cursor.index=newValue}}
    }
    var continuous:Bool {engine != nil}
    private var origin:Double {following.map{Double(cuts[$0])/25} ?? 0}
    private func cut(at frame:Int)->Int? {
        var lo=0,hi=cuts.count
        while lo<hi {
            let m=(lo+hi)/2
            if cuts[m]<=frame {lo=m+1}else{hi=m}
        }
        return lo>0 ? lo-1:nil
    }
    private func follow(_ shots:[StoryboardShot],index:Int) {
        sequence=shots;var t=0
        cuts=shots.map{s in defer{t+=s.frameCount};return t}
        following=index
    }
    func record(_ shots:[StoryboardShot],index:Int)throws {
        guard !reviewing,let engine=engine,let item=player.currentItem else{throw CutError("请先启动连播")}
        let layout=try engine.layout(shots)
        item.videoComposition=layout
        follow(shots,index:index);position=max(0,player.currentTime().seconds-origin)
    }
    func loadSequence(_ shots:[StoryboardShot],index:Int,at:Double,play:Bool,portrait:Bool) {
        if continuous && shots==sequence && vertical==portrait {
            player.pause();following=index;position=at;seek(at);if play {player.play()};return
        }
        stop();let token=request
        let cache=media
        position=at;message="正在预载主线与同步角度…";vertical=portrait
        let job=DispatchWorkItem{}
        builder=job
        DispatchQueue.global(qos:.userInitiated).asyncAfter(deadline:.now()+0.035) {
            guard !job.isCancelled else{return}
            do {
                let engine=try SequencePlayer(shots,portrait:portrait,media:cache,cancelled:{job.isCancelled})
                guard !job.isCancelled else{return}
                let item=try engine.item(shots)
                DispatchQueue.main.async {
                    guard token==self.request else{return}
                    self.engine=engine;self.follow(shots,index:index)
                    self.player.replaceCurrentItem(with:item);self.message="";self.seek(at)
                    if play {self.player.play()}
                }
            }catch{
                DispatchQueue.main.async {
                    guard token==self.request else{return}
                    self.message=error.localizedDescription+" · 可关闭连播逐镜预览"
                }
            }
        }
    }
    init(isolatedClock:Bool=false) {
        self.isolatedClock=isolatedClock
        tick=player.addPeriodicTimeObserver(forInterval:CMTime(value:1,timescale:25),queue:.main) { [weak self] t in
            guard let self=self, t.seconds.isFinite else {return}
            guard let item=self.player.currentItem,t.isNumeric else{return}
            if item.status == .failed,self.reviewing,let live=self.liveItem{
                self.changeItem(live);self.liveItem=nil;self.reviewing=false
                ProxyCache.shared.status="缓存解码失败，已切回原时间线";ProxyCache.shared.ready=nil
                return
            }
            if self.continuous,let i=self.cut(at:Int((t.seconds*25+0.0001).rounded(.down))),self.following != i {self.following=i}
            let current=max(0,t.seconds-self.origin)
            if abs(current-self.position)>0.00001 {self.position=current}
            if self.playing != (self.player.rate != 0){self.playing=self.player.rate != 0}
            if self.player.currentItem?.status == .failed {self.message="素材解码失败，请检查原片"}
        }
    }
    deinit {if let t=tick {player.removeTimeObserver(t)}}
    func stop() {builder?.cancel();builder=nil;liveItem=nil;reviewing=false;monitorLane=nil;request=UUID();engine=nil;following=nil;sequence=[];cuts=[];player.pause();player.replaceCurrentItem(with:nil);playing=false}
    func seek(_ t:Double) {
        scrubRequest?.cancel();scrubRequest=nil
        player.seek(to:CMTime(seconds:origin+max(0,t),preferredTimescale:16000),toleranceBefore:.zero,toleranceAfter:.zero)
    }
    func shuttle(_ direction:Int){
        guard direction != 0 else{player.pause();playing=false;return}
        guard let item=player.currentItem,item.status == .readyToPlay else{return}
        let rate=player.rate
        let speed:Float=rate*Float(direction)>0 ? min(4,abs(rate)*2):1
        if direction>0 && player.currentTime().seconds>=item.duration.seconds-0.03 {player.seek(to:.zero)}
        if direction<0 && player.currentTime().seconds<0.04 {player.seek(to:item.duration-CMTime(value:1,timescale:25))}
        player.rate=Float(direction)*speed;playing=true
    }
    func toggle(_ duration:Double) {
        if player.rate != 0 {player.pause();playing=false}
        else {
            if continuous {
                if let d=player.currentItem?.duration.seconds,player.currentTime().seconds>=d-0.03 {following=0;seek(0)}
            } else if position>=duration-0.04 {seek(0)}
            player.play();playing=true
        }
    }
    func load(_ shot:StoryboardShot, other:EditSource?,listen:EditSource?=nil,at:Double=0,play:Bool=false,sequence:[StoryboardShot]=[],index:Int=0,portrait:Bool=true) {
        stop()
        let token=request
        position=at
        message="载入同步画面…"
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let item=try Self.make(shot,other:other,listen:listen,sequence:sequence,index:index,portrait:portrait)
                DispatchQueue.main.async {
                    guard self.request==token else {return}
                    self.player.replaceCurrentItem(with:item)
                    self.message=""
                    self.seek(at)
                    if play {self.player.play()}
                }
            } catch {
                DispatchQueue.main.async {if self.request==token { self.message=error.localizedDescription }}
            }
        }
    }
    static func make(_ shot:StoryboardShot,other:EditSource?,listen:EditSource?,sequence:[StoryboardShot]=[],index:Int=0,portrait:Bool=true) throws -> AVPlayerItem {
        let c=AVMutableComposition()
        let dur=CMTime(value:Int64(shot.frameCount),timescale:25)
        func insert(_ path:String,_ type:AVMediaType,_ pos:CMTime) throws -> (AVAssetTrack,AVMutableCompositionTrack) {
            let asset=AVURLAsset(url:URL(fileURLWithPath:path))
            guard let src=asset.tracks(withMediaType:type).first,let dest=c.addMutableTrack(withMediaType:type,preferredTrackID:kCMPersistentTrackID_Invalid) else {throw CutError("无法读取 "+URL(fileURLWithPath:path).lastPathComponent)}
            try dest.insertTimeRange(CMTimeRange(start:pos,duration:dur),of:src,at:.zero)
            return (src,dest)
        }
        var angles=[(shot.assetPath,shot.firstFrame,shot.rotationDegrees)]
        if let o=other {angles.append((o.path,o.frame,nil))}
        let cell=portrait ? CGSize(width:360,height:640):CGSize(width:640,height:360)
        var layers=[AVMutableVideoCompositionLayerInstruction]()
        for (k,a) in angles.enumerated() {
            let (v,d)=try insert(a.0,.video,CMTime(value:Int64(a.1),timescale:25))
            let rect=CGRect(origin:.zero,size:v.naturalSize)
            var x=v.preferredTransform
            let box=rect.applying(x)
            let degrees=a.2 ?? (a.0.contains("竖屏") && box.width>box.height ? 90:0)
            x=x.concatenating(CGAffineTransform(rotationAngle:CGFloat(degrees) * .pi/180))
            let bounds=rect.applying(x)
            let scale=min(cell.width/bounds.width,cell.height/bounds.height)
            let tx=cell.width*(CGFloat(k)+0.5)-scale*bounds.midX
            let ty=cell.height/2-scale*bounds.midY
            let layer=AVMutableVideoCompositionLayerInstruction(assetTrack:d)
            layer.setTransform(x.concatenating(CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:tx,ty:ty)),at:.zero)
            layers.append(layer)
        }
        let inst=AVMutableVideoCompositionInstruction()
        inst.timeRange=CMTimeRange(start:.zero,duration:dur)
        inst.layerInstructions=layers
        let comp=AVMutableVideoComposition()
        comp.instructions=[inst];comp.frameDuration=CMTime(value:1,timescale:25)
        comp.renderSize=CGSize(width:cell.width*CGFloat(angles.count),height:cell.height)
        var mix:AVMutableAudioMix?
        var inputs=[AVAudioMixInputParameters]()
        let cuts=sequence.isEmpty || listen != nil ? [shot]:sequence
        let spans=sequence.isEmpty || listen != nil ? [(0,0,0,shot.frameCount)]:Magnetic.spans(sequence,index:index)
        for (k,t,relative,n) in spans {
            let source=cuts[k]
            guard let p=listen?.path ?? source.audioPath else {continue}
            let asset=AVURLAsset(url:URL(fileURLWithPath:p))
            guard let src=asset.tracks(withMediaType:.audio).first,
                  let d=c.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else {throw CutError("同期声不可用")}
            let pos=CMTime(value:Int64(listen?.sample ?? (source.soundSample+relative*640)),timescale:16000)
            let range=CMTimeRange(start:pos,duration:CMTime(value:Int64(n),timescale:25))
            try d.insertTimeRange(range,of:src,at:CMTime(value:Int64(t),timescale:25))
            let params=AVMutableAudioMixInputParameters(track:d)
            params.setVolume(Float(source.productionGain ?? 1),at:.zero)
            inputs.append(params)
        }
        if !inputs.isEmpty {mix=AVMutableAudioMix();mix?.inputParameters=inputs}
        let item=AVPlayerItem(asset:c)
        item.videoComposition=comp;item.audioMix=mix
        return item
    }
}
// Moving panes only changes the presentation layer. Playback belongs to TimelinePreview.
struct PreviewSurface:NSViewRepresentable {
    let player:AVPlayer
    final class Screen:NSView {
        let video=AVPlayerLayer()
        override init(frame:NSRect){
            super.init(frame:frame)
            wantsLayer=true;video.drawsAsynchronously=true;video.videoGravity = .resizeAspect;layer=video
        }
        required init?(coder:NSCoder){fatalError()}
    }
    func makeNSView(context:Context)->Screen{let v=Screen(frame:.zero);v.video.player=player;return v}
    func updateNSView(_ v:Screen,context:Context){if v.video.player !== player{v.video.player=player}}
    static func dismantleNSView(_ v:Screen,coordinator:()){v.video.player=nil}
}
