import AVFoundation
import CryptoKit
import SwiftUI
import AVKit

final class ProxyCache:ObservableObject {
    static let shared=ProxyCache()
    @Published var status=""
    @Published var working=false
    @Published var ready:URL?
    private(set) var prepared=[StoryboardShot]()
    private(set) var orientation=true
    private var task:DispatchWorkItem?
    private var assemblies=[URL]()
    // Only retire temporary assemblies created by this session. Never remove source or segment files.
    private func rememberAssembly(_ url:URL){
        assemblies.removeAll{$0==url};assemblies.append(url)
        if assemblies.count>5 {
            let old=assemblies.removeFirst()
            queue.async{try? FileManager.default.removeItem(at:old)}
        }
    }
    @Published var automatic=(UserDefaults.standard.object(forKey:"Studio.autoReview") as? Bool) ?? true{
        didSet{UserDefaults.standard.set(automatic,forKey:"Studio.autoReview")}
    }
    private var pending:DispatchWorkItem?
    private var revision=UUID()
    private var autoTask=false
    func cancel(){
        pending?.cancel();pending=nil;revision=UUID()
        if working {task?.cancel();status="正在取消…"}
    }
    @MainActor func schedule(_ store:StudioStore){
        pending?.cancel()
        revision=UUID()
        let stamp=revision
        let line=store.current
        if autoTask && working && (line.shots != building || line.portrait != buildingPortrait || !automatic) {task?.cancel()}
        guard !line.shots.isEmpty else{return}
        if matches(line.shots,line.portrait){return}
        let operation=DispatchWorkItem{[weak self,weak store] in
            guard let self=self,let store=store,self.revision==stamp else{return}
            if self.working || store.busy || store.program.player.rate != 0 || store.viewer.player.rate != 0 {
                self.schedule(store);return
            }
            if self.automatic {
                let free=(try? FileManager.default.attributesOfFileSystem(forPath:NSHomeDirectory())[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
                guard free>2_000_000_000 else{self.status="空间不足，自动缓存已暂停";return}
                self.start(line.shots,line.portrait,true){}
                self.autoTask=true
            }else{
                self.queue.async {
                    guard let url=try? Self.renderURL(line.shots,line.portrait),FileManager.default.fileExists(atPath:url.path) else{return}
                    DispatchQueue.main.async{
                        guard self.revision==stamp,!self.working else{return}
                        self.start(line.shots,line.portrait,true){}
                    }
                }
            }
        }
        pending=operation
        DispatchQueue.main.asyncAfter(deadline:.now()+3,execute:operation)
    }
    private var building=[StoryboardShot]()
    private var buildingPortrait=true
    func matches(_ shots:[StoryboardShot],_ portrait:Bool)->Bool{
        ready != nil && orientation==portrait && prepared==shots
    }
    private let queue=DispatchQueue(label:"studio.proxy",qos:.utility)
    static let root=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("RenamePro/M25")
    static func signature(_ path:String)throws->String {
        let a=try FileManager.default.attributesOfItem(atPath:path)
        return path+"#"+String((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)+"#"+String(describing:a[.size])
    }
    static func url(_ key:String)->URL {
        root.appendingPathComponent(SHA256.hash(data:Data(key.utf8)).map{String(format:"%02x",$0)}.joined()+".mov")
    }
    static func proxy(_ path:String)throws->URL {url("proxy2"+(try signature(path)))}
    static func video(_ path:String)->String {
        guard let f=try? proxy(path),FileManager.default.fileExists(atPath:f.path) else{return path}
        return f.path
    }
    static func renderURL(_ shots:[StoryboardShot],_ portrait:Bool)throws->URL {
        try SegmentCache.plan(shots,portrait).movie
    }
    static func write(_ asset:AVAsset,_ target:URL,layout:AVVideoComposition?=nil,mix:AVAudioMix?=nil,progress:((Float)->Bool)?=nil,passthrough:Bool=false)throws {
        let fm=FileManager.default
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        if fm.fileExists(atPath:target.path){return}
        let tmp=root.appendingPathComponent(UUID().uuidString+".mov")
        defer{try? fm.removeItem(at:tmp)}
        guard let export=AVAssetExportSession(asset:asset,presetName:passthrough ? AVAssetExportPresetPassthrough:AVAssetExportPresetHighestQuality) else{throw CutError("无法创建缓存")}
        export.outputURL=tmp;export.outputFileType = .mov;export.videoComposition=layout;export.audioMix=mix
        let done=DispatchSemaphore(value:0)
        export.exportAsynchronously{done.signal()}
        while done.wait(timeout:.now()+0.3) == .timedOut {
            if progress?(export.progress)==false {export.cancelExport();done.wait();throw CutError("已取消缓存")}
        }
        guard export.status == .completed,let track=AVURLAsset(url:tmp).tracks(withMediaType:.video).first,abs(track.timeRange.duration.seconds-asset.duration.seconds)<0.045 else{throw export.error ?? CutError("缓存时长不符")}
        if !asset.tracks(withMediaType:.audio).isEmpty {
            guard let audio=AVURLAsset(url:tmp).tracks(withMediaType:.audio).first,
                  abs(audio.timeRange.duration.seconds-asset.duration.seconds)<0.04 else {throw CutError("缓存音轨不完整")}
        }
        try fm.moveItem(at:tmp,to:target)
    }
    static func makeProxy(_ path:String,progress:((Float)->Bool)?=nil)throws {
        let target=try proxy(path)
        if FileManager.default.fileExists(atPath:target.path){return}
        let asset=AVURLAsset(url:URL(fileURLWithPath:path))
        guard let src=asset.tracks(withMediaType:.video).first else{throw CutError("无视频")}
        let c=AVMutableComposition()
        guard let dst=c.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw CutError("无法添加代理")}
        try dst.insertTimeRange(src.timeRange,of:src,at:.zero)
        let r=CGRect(origin:.zero,size:src.naturalSize).applying(src.preferredTransform)
        let f=min(1,640/max(r.width,r.height))
        let v=AVMutableVideoComposition()
        v.renderSize=CGSize(width:round(r.width*f/2)*2,height:round(r.height*f/2)*2)
        v.frameDuration=CMTime(value:1,timescale:25)
        let i=AVMutableVideoCompositionInstruction()
        i.timeRange=CMTimeRange(start:.zero,duration:c.duration)
        let l=AVMutableVideoCompositionLayerInstruction(assetTrack:dst)
        l.setTransform(src.preferredTransform.concatenating(CGAffineTransform(a:f,b:0,c:0,d:f,tx:-r.minX*f,ty:-r.minY*f)),at:.zero)
        i.layerInstructions=[l];v.instructions=[i]
        try write(c,target,layout:v,progress:progress)
    }
    static func render(_ shots:[StoryboardShot],_ portrait:Bool,progress:((Float)->Bool)?=nil)throws->URL {
        try SegmentCache.render(shots,portrait,progress){_ in}
    }
    func start(_ shots:[StoryboardShot],_ portrait:Bool,_ renderOnly:Bool,done:@escaping()->Void){
        guard !working,!shots.isEmpty else{return}
        pending?.cancel();pending=nil;revision=UUID()
        autoTask=false;building=shots;buildingPortrait=portrait
        working=true;status=renderOnly ? "后台渲染…":"后台代理…"
        let token=DispatchWorkItem{}
        task=token
        queue.async{
            var last = -1
            let tick:(Float)->Bool={value in
                let percent=Int(value*100)
                if renderOnly && last != percent {
                    last=percent
                    DispatchQueue.main.async{if !token.isCancelled {self.status="渲染 "+String(percent)+"%"}}
                }
                return !token.isCancelled
            }
            do {
                if renderOnly {
                    var summary="审片缓存就绪",created=false
                    let url=try SegmentCache.render(shots,portrait,tick){stats in
                        created = !stats.wholeHit
                        summary=stats.wholeHit ? "缓存命中":"更新画面 "+String(stats.picture.count)+" · 声音 "+String(stats.sound.count)
                    }
                    let info=summary,remember=created
                    guard !token.isCancelled else{throw CutError("已取消缓存")}
                    DispatchQueue.main.async{
                        if token.isCancelled {self.status="已取消缓存";self.working=false;self.task=nil;self.building=[];return}
                        if remember{self.rememberAssembly(url)}
                        self.ready=url;self.prepared=shots;self.orientation=portrait
                        self.status=info;self.working=false;self.task=nil;self.building=[];done()
                    }
                }else{
                    var paths=Set<String>()
                    for s in shots {
                        paths.insert(s.assetPath)
                        for o in s.videoChoices {paths.insert(o.path)}
                        for l in s.layers ?? [] where l.lane>0 {paths.insert(l.path)}
                    }
                    let count=paths.count
                    var failures=0
                    let ordered=shots.flatMap{[$0.assetPath]+($0.layers ?? []).filter{$0.lane>0}.map{$0.path}}+paths.sorted()
                    let priority=ordered.filter{paths.remove($0) != nil}
                    for (idx,p) in priority.enumerated(){
                        if token.isCancelled {throw CutError("已取消代理")}
                        do{try Self.makeProxy(p,progress:tick)}catch{failures+=1}
                        guard !token.isCancelled else{throw CutError("已取消代理")}
                        DispatchQueue.main.async{self.status="代理 "+String(idx+1)+"/"+String(count)}
                    }
                    let msg="代理 "+String(count-failures)+"/"+String(count)
                    DispatchQueue.main.async{self.working=false;self.task=nil;self.building=[];self.status=msg;done()}
                }
            }catch{DispatchQueue.main.async{self.status=error.localizedDescription;self.working=false;self.task=nil;self.building=[]}}
        }
    }
}
