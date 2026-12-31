import AVFoundation
import Foundation

/// Independent, frame-aligned video and PCM edits. A J/L bridge is one sound unit.
enum SegmentCache {
    private final class Sources {
        private let lock=NSLock()
        private var values=[String:String]()
        func resolve(_ paths:Set<String>){
            let queue=OperationQueue();queue.maxConcurrentOperationCount=5;queue.qualityOfService = .utility
            for path in paths {
                queue.addOperation {
                    if let value=try? ProxyCache.signature(path){
                        self.lock.lock();self.values[path]=value;self.lock.unlock()
                    }
                }
            }
            queue.waitUntilAllOperationsAreFinished()
        }
        func signature(_ path:String)throws->String{
            if let v=values[path]{return v}
            return try ProxyCache.signature(path)
        }
    }
    struct Stats:Codable {
        var picture=[Int](),sound=[Int]()
        var totalPictures=0,totalSounds=0
        var wholeHit=false
    }
    struct Part {
        let file:URL
        let frames:Int
        let range:Range<Int>
    }
    struct Plan {
        let movie:URL
        let video:[Part],audio:[Part]
    }
    struct Picture:Encodable {
        let path:String,first:Int,length:Int,rotation:Int?,layers:[AttachedMedia]
    }
    struct Sound:Encodable {
        let path:String?,sample:Int,length:Int,lead:Int,tail:Int,gain:Double,layers:[AttachedMedia]
    }
    static func plan(_ shots:[StoryboardShot],_ portrait:Bool)throws->Plan{
        guard !shots.isEmpty else{throw CutError("空时间线")}
        try Magnetic.validate(shots)
        let sources=Sources()
        var paths=Set(shots.map{$0.assetPath})
        paths.formUnion(shots.compactMap{$0.audioPath})
        for shot in shots{paths.formUnion((shot.layers ?? []).map{$0.path})}
        sources.resolve(paths)
        let signature=sources.signature
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        func layers(_ s:StoryboardShot,_ video:Bool)throws->[AttachedMedia]{
            try (s.layers ?? []).filter{($0.lane>0)==video}.sorted{$0.lane>$1.lane}.map{l in
                var v=AttachedMedia(path:try signature(l.path),frame:l.frame,lane:l.lane,gain:l.gain)
                if video{v.points=l.points;v.scale=l.scale;v.x=l.x;v.y=l.y}
                return v
            }
        }
        var pictures=[Part](),sounds=[Part](),group=[Sound](),start=0,length=0
        let needsAudio=shots.contains{$0.audioPath != nil || ($0.layers ?? []).contains{$0.lane<0}}
        for (i,s) in shots.enumerated(){
            let pic=Picture(path:try signature(s.assetPath),first:s.firstFrame,length:s.frameCount,rotation:s.rotationDegrees,layers:try layers(s,true))
            let file=ProxyCache.url("v312-"+String(portrait)+(try encoder.encode(pic)).base64EncodedString())
            pictures.append(Part(file:file,frames:s.frameCount,range:i..<i+1))
            if !needsAudio {continue}
            group.append(Sound(path:try s.audioPath.map(signature),sample:s.audioStartSample,length:s.frameCount,lead:s.lead,tail:s.tail,gain:s.productionGain ?? 1,layers:try layers(s,false)))
            length+=s.frameCount
            if s.tail==0{
                let audio=ProxyCache.url("pcm312-"+(try encoder.encode(group)).base64EncodedString()).deletingPathExtension().appendingPathExtension("wav")
                sounds.append(Part(file:audio,frames:length,range:start..<i+1))
                start=i+1;length=0;group=[]
            }
        }
        let hash=(pictures+sounds).map{$0.file.lastPathComponent}.joined(separator:"/")
        return Plan(movie:ProxyCache.url("review312-"+hash),video:pictures,audio:sounds)
    }
    static func track(_ url:URL,_ type:AVMediaType,_ n:Int)->AVAssetTrack?{
        guard FileManager.default.fileExists(atPath:url.path),
              let t=AVURLAsset(url:url).tracks(withMediaType:type).first,
              abs(t.timeRange.duration.seconds-Double(n)/25)<0.00002 else{return nil}
        return t
    }
    static func pcm(_ shots:[StoryboardShot],_ part:Part,_ media:PlaybackMedia,_ check:()throws->Void)throws{
        let count=part.frames*1920
        guard count<1_073_740_000 else{throw CutError("缓存音频段过长")}
        var header=Data()
        func tag(_ text:String){header.append(contentsOf:text.utf8)}
        func put<T:FixedWidthInteger>(_ n:T){var v=n.littleEndian;withUnsafeBytes(of:&v){header.append(contentsOf:$0)}}
        tag("RIFF");put(UInt32(36+count*4));tag("WAVEfmt ");put(UInt32(16));put(UInt16(1));put(UInt16(2))
        put(UInt32(48000));put(UInt32(192000));put(UInt16(4));put(UInt16(16));tag("data");put(UInt32(count*4))
        let tmp=ProxyCache.root.appendingPathComponent(UUID().uuidString+".wav")
        defer{try? FileManager.default.removeItem(at:tmp)}
        try header.write(to:tmp)
        let f=try FileHandle(forWritingTo:tmp)
        try f.truncate(atOffset:UInt64(count*4+44))
        let engine=try SequencePlayer(shots,portrait:true,angles:false,useProxy:false,media:media,audioOnly:true)
        let tracks=engine.composition.tracks(withMediaType:.audio)
        if !tracks.isEmpty {
            let reader=try AVAssetReader(asset:engine.composition)
            let output=AVAssetReaderAudioMixOutput(audioTracks:tracks,audioSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:48000,AVNumberOfChannelsKey:2,AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false])
            output.audioMix=engine.mix(shots)
            reader.add(output)
            guard reader.startReading() else{throw reader.error ?? CutError("缓存音轨读取失败")}
            var written=0
            while let sample=output.copyNextSampleBuffer(){
                try check()
                guard let buffer=CMSampleBufferGetDataBuffer(sample) else{throw CutError("缓存音轨缺少样本")}
                let offset=Int(CMTimeConvertScale(CMSampleBufferGetPresentationTimeStamp(sample),timescale:48000,method:.roundHalfAwayFromZero).value)
                let skip=max(0,-offset),from=max(0,offset)
                let bytes=min(CMBlockBufferGetDataLength(buffer)-skip*4,(count-from)*4)
                if bytes<=0 {continue}
                var data=Data(count:bytes)
                let result=data.withUnsafeMutableBytes{ CMBlockBufferCopyDataBytes(buffer,atOffset:skip*4,dataLength:bytes,destination:$0.baseAddress!) }
                guard result==noErr else{throw CutError("音频采样读取失败")}
                try f.seek(toOffset:UInt64(44+from*4));if #available(macOS 10.15.4,*){try f.write(contentsOf:data)}else{f.write(data)};written+=bytes
            }
            guard reader.status == .completed,written>0 else{throw reader.error ?? CutError("渲染音轨中断")}
        }
        try f.close()
        try FileManager.default.moveItem(at:tmp,to:part.file)
    }
    static func render(_ shots:[StoryboardShot],_ portrait:Bool,_ progress:((Float)->Bool)?,_ report:(Stats)->Void)throws->URL{
        let p=try plan(shots,portrait),fm=FileManager.default
        try fm.createDirectory(at:ProxyCache.root,withIntermediateDirectories:true)
        let n=shots.reduce(0){$0+$1.frameCount}
        var stats=Stats(totalPictures:p.video.count,totalSounds:p.audio.count)
        if progress?(0)==false{throw CutError("已取消缓存")}
        if track(p.movie,.video,n) != nil && (p.audio.isEmpty || track(p.movie,.audio,n) != nil){
            stats.wholeHit=true;report(stats);return p.movie
        }
        if fm.fileExists(atPath:p.movie.path){try fm.removeItem(at:p.movie)}
        let composition=AVMutableComposition(),media=PlaybackMedia()
        var k=0
        let total=Float(p.video.count+p.audio.count)
        func check()throws{if progress?(0.93*Float(k)/total)==false{throw CutError("已取消缓存")}}
        for (type,parts) in [(AVMediaType.video,p.video),(.audio,p.audio)] where !parts.isEmpty {
            guard let dst=composition.addMutableTrack(withMediaType:type,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw CutError("缓存轨创建失败")}
            var cursor=CMTime.zero
            for part in parts{
                try check()
                try autoreleasepool {
                    var asset=AVURLAsset(url:part.file)
                    let expected=Double(part.frames)/25
                    var cached=asset.tracks(withMediaType:type).first
                    if let track=cached,abs(track.timeRange.duration.seconds-expected)>=0.00002{cached=nil}
                    if cached==nil{
                        if fm.fileExists(atPath:part.file.path){try fm.removeItem(at:part.file)}
                        let clips=Array(shots[part.range])
                        if type == .video {
                            let engine=try SequencePlayer(clips,portrait:portrait,angles:false,sound:false,useProxy:false,media:media)
                            try ProxyCache.write(engine.composition,part.file,layout:engine.layout(clips),progress:{v in progress?(0.93*(Float(k)+v)/total) ?? true})
                            stats.picture.append(part.range.lowerBound)
                        }else{
                            try pcm(clips,part,media,check)
                            stats.sound.append(part.range.lowerBound)
                        }
                    }
                    if cached==nil {asset=AVURLAsset(url:part.file);cached=asset.tracks(withMediaType:type).first}
                    guard let t=cached else{throw CutError("无法读取片段缓存")}
                    let dur=CMTime(value:Int64(part.frames),timescale:25)
                    try dst.insertTimeRange(CMTimeRange(start:t.timeRange.start,duration:dur),of:t,at:cursor)
                    withExtendedLifetime(asset){}
                    cursor=cursor+dur
                }
                k+=1
            }
        }
        try check()
        try ProxyCache.write(composition,p.movie,progress:{v in progress?(0.93+v*0.07) ?? true},passthrough:true)
        report(stats)
        return p.movie
    }
}
