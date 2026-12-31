import AVFoundation
import Foundation

// Reuse opened media within a project. Recheck each path once per edit, including proxies.
final class PlaybackMedia {
    private let assets=NSCache<NSString,AVURLAsset>()
    init(){assets.countLimit=120}
    func fetch(_ path:String)->AVURLAsset {
        let key=((try? ProxyCache.signature(path)) ?? path) as NSString
        if let a=assets.object(forKey:key){return a}
        let a=AVURLAsset(url:URL(fileURLWithPath:path))
        _=a.tracks
        assets.setObject(a,forKey:key)
        return a
    }
}
/// One edit list, one player clock. Angle tracks are prepared before a live cut.
final class SequencePlayer {
    let composition=AVMutableComposition()
    let size:CGSize
    let useProxy:Bool
    private var assets=[String:AVURLAsset]()
    private var proxyPaths=[String:String]()
    private var tracks=[Int:AVMutableCompositionTrack]()
    private var volume=[Int:AVMutableAudioMixInputParameters]()
    private struct Segment {
        var start:Int,end:Int
        var views:[String:AVMutableVideoCompositionLayerInstruction]
        var overlays:[Int:AVMutableVideoCompositionLayerInstruction]
        var materials=[Int:AVAssetTrack]()
    }
    private var recent=[Int:AVAssetTrack]()
    private var segments=[Segment]()
    private func time(_ n:Int)->CMTime {CMTime(value:Int64(n),timescale:25)}
    init(_ shots:[StoryboardShot],portrait:Bool,full:Bool=false,angles:Bool=true,sound:Bool=true,useProxy:Bool=true,media:PlaybackMedia?=nil,audioOnly:Bool=false,cancelled:@escaping ()->Bool={false})throws {
        self.useProxy=useProxy && !full
        size=portrait ? (full ? CGSize(width:1080,height:1920):CGSize(width:360,height:640)):(full ? CGSize(width:1920,height:1080):CGSize(width:640,height:360))
        if let media=media {
            var paths=Set<String>()
            for s in shots {
                if !audioOnly {paths.insert(s.assetPath)}
                if angles {paths.formUnion(s.videoChoices.map{$0.path})}
                if sound,let p=s.audioPath{paths.insert(p)}
                for l in s.layers ?? [] where l.lane>0 ? !audioOnly:sound {paths.insert(l.path)}
            }
            let queue=OperationQueue();queue.maxConcurrentOperationCount=6;queue.qualityOfService = .userInitiated
            let lock=NSLock()
            for p in paths {
                queue.addOperation {
                    if cancelled(){return}
                    let proxy=self.useProxy ? ProxyCache.video(p):p
                    let a=media.fetch(p),v=proxy==p ? a:media.fetch(proxy)
                    lock.lock()
                    self.assets[p]=a;self.assets[proxy]=v;self.proxyPaths[p]=proxy
                    lock.unlock()
                }
            }
            queue.waitUntilAllOperationsAreFinished()
        }
        var t=0
        for shot in shots {
            if cancelled(){throw CutError("预载已被新编辑取代")}
            let n=shot.frameCount
            var segment=Segment(start:t,end:t+n,views:[:],overlays:[:])
            if !audioOnly {segment.views[shot.assetPath]=try video(shot.assetPath,shot.firstFrame,t,n,1,shot.rotationDegrees)}
            if angles {
                for (i,o) in shot.videoChoices.enumerated() where o.path != shot.assetPath {
                    segment.views[o.path]=try? video(o.path,o.frame,t,n,Int.max-i,nil)
                }
            }
            if sound,let p=shot.audioPath {
                try audio(p,shot.audioStartSample,t+shot.lead,shot.audioFrames,-1,shot.productionGain ?? 1)
            }
            for layer in (shot.layers ?? []).sorted(by:{$0.lane>$1.lane}) {
                if audioOnly && layer.lane>0 {continue}
                if layer.lane>0 {segment.overlays[layer.lane]=try video(layer.path,layer.frame,t,n,layer.lane,nil,layer);segment.materials[layer.lane]=recent[layer.lane]}
                else if sound {try audio(layer.path,layer.frame*640,t,n,layer.lane,layer.gain)}
            }
            segments.append(segment)
            t+=n
        }
    }
    private func add(_ path:String,_ start:CMTime,_ t:Int,_ n:Int,_ lane:Int)throws -> (AVAssetTrack,AVMutableCompositionTrack) {
        let kind:AVMediaType=lane>0 ? .video:.audio
        let asset=assets[path] ?? AVURLAsset(url:URL(fileURLWithPath:path))
        assets[path]=asset
        guard let src=asset.tracks(withMediaType:kind).first,let dst=tracks[lane] ?? composition.addMutableTrack(withMediaType:kind,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw CutError("轨道不可用 "+URL(fileURLWithPath:path).lastPathComponent)}
        tracks[lane]=dst
        let from=lane>0 ? start+src.timeRange.start:start
        guard from>=src.timeRange.start,from+time(n)<=src.timeRange.end else{throw CutError("片段余量不足 "+URL(fileURLWithPath:path).lastPathComponent)}
        try dst.insertTimeRange(CMTimeRange(start:from,duration:time(n)),of:src,at:time(t))
        return (src,dst)
    }
    private func audio(_ p:String,_ pos:Int,_ t:Int,_ n:Int,_ lane:Int,_ gain:Double)throws {
        let (_,dst)=try add(p,CMTime(value:Int64(pos),timescale:16000),t,n,lane)
        let param=volume[lane] ?? AVMutableAudioMixInputParameters(track:dst)
        // Keep each segment flat. Point events can interpolate towards the next clip.
        param.setVolumeRamp(fromStartVolume:Float(gain),toEndVolume:Float(gain),timeRange:CMTimeRange(start:time(t),duration:time(n)))
        volume[lane]=param
    }
    private func video(_ p:String,_ start:Int,_ t:Int,_ n:Int,_ lane:Int,_ degrees:Int?,_ connected:AttachedMedia?=nil)throws->AVMutableVideoCompositionLayerInstruction {
        let path=proxyPaths[p] ?? (useProxy ? ProxyCache.video(p):p)
        let pair:(AVAssetTrack,AVMutableCompositionTrack)
        do {pair=try add(path,time(start),t,n,lane)}
        catch {guard path != p else{throw error};pair=try add(p,time(start),t,n,lane)}
        let (src,dst)=pair
        if connected != nil {recent[lane]=src}
        return transform(src,dst,t,degrees,connected,p)
    }
    private func transform(_ src:AVAssetTrack,_ dst:AVMutableCompositionTrack,_ t:Int,_ degrees:Int?,_ connected:AttachedMedia?,_ p:String,_ length:Int=0)->AVMutableVideoCompositionLayerInstruction {
        let rect=CGRect(origin:.zero,size:src.naturalSize)
        let box=rect.applying(src.preferredTransform)
        let turn=degrees ?? (p.contains("竖屏") && box.width>box.height ? 90:0)
        let x=src.preferredTransform.concatenating(CGAffineTransform(rotationAngle:CGFloat(turn) * .pi / 180))
        let bounds=rect.applying(x)
        let layer=AVMutableVideoCompositionLayerInstruction(assetTrack:dst)
        func affine(_ frame:Int)->CGAffineTransform {
            let pose=connected?.pose(frame)
            let scale=min(size.width/bounds.width,size.height/bounds.height)*CGFloat(pose?.scale ?? 1)
            let tx=size.width*CGFloat(pose?.x ?? 0.5)-scale*bounds.midX
            let ty=size.height*CGFloat(pose?.y ?? 0.5)-scale*bounds.midY
            return x.concatenating(CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:tx,ty:ty))
        }
        let start=connected?.frame ?? 0
        if let keys=connected?.points,!keys.isEmpty,length>0 {
            let times=[start]+keys.map{$0.frame}.filter{$0>start && $0<start+length}+[start+length]
            for (a,b) in zip(times,times.dropFirst()){
                layer.setTransformRamp(fromStart:affine(a),toEnd:affine(b),timeRange:CMTimeRange(start:time(t+a-start),duration:time(b-a)))
            }
        }else{layer.setTransform(affine(start),at:time(t))}
        return layer
    }
    func layout(_ shots:[StoryboardShot])throws ->AVMutableVideoComposition {
        var instructions=[AVMutableVideoCompositionInstruction]()
        var t=0
        for s in shots {
            guard let seg=segments.first(where:{$0.start<=t && $0.end>=t+s.frameCount}),let base=seg.views[s.assetPath] else{throw CutError("该角度尚未预载")}
            let item=AVMutableVideoCompositionInstruction()
            item.timeRange=CMTimeRange(start:time(t),duration:time(s.frameCount))
            var overlays=[AVMutableVideoCompositionLayerInstruction]()
            for layer in (s.layers ?? []).sorted(by:{$0.lane>$1.lane}) where layer.lane>0 {
                guard let src=seg.materials[layer.lane],let dst=tracks[layer.lane] else{throw CutError("图层还未预载")}
                overlays.append(transform(src,dst,t,nil,layer,layer.path,s.frameCount))
            }
            item.layerInstructions=overlays+[base]
            instructions.append(item);t+=s.frameCount
        }
        let video=AVMutableVideoComposition()
        video.frameDuration=time(1);video.renderSize=size;video.instructions=instructions
        return video
    }
    func mix(_ shots:[StoryboardShot],solo:Int?=nil)->AVAudioMix {
        var inputs=[Int:AVMutableAudioMixInputParameters]()
        func gain(_ lane:Int,_ t:Int,_ frames:Int,_ value:Double){
            guard let track=tracks[lane] else{return}
            let item=inputs[lane] ?? AVMutableAudioMixInputParameters(track:track)
            let level=Float(solo==nil || solo==lane ? value:0)
            item.setVolumeRamp(fromStartVolume:level,toEndVolume:level,timeRange:CMTimeRange(start:time(t),duration:time(frames)))
            inputs[lane]=item
        }
        var t=0
        for shot in shots {
            if shot.audioPath != nil {gain(-1,t+shot.lead,shot.audioFrames,shot.productionGain ?? 1)}
            for layer in shot.layers ?? [] where layer.lane<0 {gain(layer.lane,t,shot.frameCount,layer.gain)}
            t+=shot.frameCount
        }
        let result=AVMutableAudioMix();result.inputParameters=Array(inputs.values);return result
    }
    func item(_ shots:[StoryboardShot])throws->AVPlayerItem {
        let item=AVPlayerItem(asset:composition)
        item.videoComposition=try layout(shots)
        let mix=AVMutableAudioMix()
        mix.inputParameters=Array(volume.values);item.audioMix=mix
        return item
    }
}
