import Foundation
import AVFoundation

struct MixLevel {
    let peak:Double
    let rms:Double
    var suggested:Double {min(1,0.89/max(peak,0.00001),0.10/max(rms,0.00001))}
    static func read(_ shot:StoryboardShot,_ lane:Int)throws ->MixLevel {
        let path:String,frame:Int,count:Int
        if lane == -1,let p=shot.audioPath {path=p;frame=shot.audioStartSample;count=shot.audioFrames}
        else if let layer=shot.layers?.first(where:{$0.lane==lane && lane < -1}) {
            path=layer.path;frame=layer.frame*640;count=shot.frameCount
        }else{throw CutError("此处没有音频")}
        let asset=AVURLAsset(url:URL(fileURLWithPath:path))
        guard let src=asset.tracks(withMediaType:.audio).first else{throw CutError("音频不可用")}
        let reader=try AVAssetReader(asset:asset)
        reader.timeRange=CMTimeRange(start:CMTime(value:Int64(frame),timescale:16000),duration:CMTime(value:Int64(count),timescale:25))
        let output=AVAssetReaderTrackOutput(track:src,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMBitDepthKey:32,AVLinearPCMIsFloatKey:true,AVLinearPCMIsNonInterleaved:false])
        guard reader.canAdd(output) else{throw CutError("PCM 格式不支持")}
        reader.add(output)
        guard reader.startReading() else{throw CutError("电平分析启动失败")}
        var peak=0.0,sq=0.0,n=0
        while let buf=output.copyNextSampleBuffer(),let block=CMSampleBufferGetDataBuffer(buf){
            let bytes=CMBlockBufferGetDataLength(block)
            var floats=[Float](repeating:0,count:bytes/4)
            guard bytes%4==0,CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:bytes,destination:&floats)==0 else{throw CutError("PCM 数据不完整")}
            for x in floats {let v=Double(x);peak=max(peak,abs(v));sq+=v*v}
            n+=floats.count
        }
        guard reader.status == .completed,n>0 else{throw CutError("电平测量失败")}
        return MixLevel(peak:peak,rms:sqrt(sq/Double(n)))
    }
}
extension Magnetic {
    static func mix(_ shots:[StoryboardShot],at index:Int,lane:Int,value:Double,all:Bool)throws->[StoryboardShot] {
        guard shots.indices.contains(index),lane<0,(0...1).contains(value) else{throw CutError("混音参数越界")}
        var next=shots
        for i in next.indices where all || i==index {
            if lane == -1 && shots[i].audioPath != nil {
                guard shots[i].locked != true else{throw CutError("锁定片段阻止整轨调整")}
                next[i].productionGain=value
            }else if let j=shots[i].layers?.firstIndex(where:{$0.lane==lane}){
                guard shots[i].locked != true else{throw CutError("连接音轨已锁定")}
                next[i].layers?[j].gain=value
            }
        }
        try validate(next);return next
    }
}
