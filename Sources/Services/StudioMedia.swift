import AppKit
import AVFoundation

enum StudioMedia {
    static func prepare(_ shot:StoryboardShot)->StoryboardShot {
        var out=shot
        let asset=AVURLAsset(url:shot.url)
        let gen=AVAssetImageGenerator(asset:asset)
        gen.appliesPreferredTrackTransform=true
        gen.maximumSize=CGSize(width:300,height:300)
        let t=CMTime(value:Int64(shot.firstFrame+shot.frameCount/2),timescale:25)
        var thumbnail:Data?
        if let image=try? gen.copyCGImage(at:t,actualTime:nil) {
            var pic=CIImage(cgImage:image)
            if shot.assetName.contains("竖屏") && image.width>image.height {pic=pic.oriented(.right)}
            let rep=NSBitmapImageRep(ciImage:pic)
            thumbnail=rep.representation(using:.jpeg,properties:[.compressionFactor:0.78])
        }
        let levels=readAudio(asset,shot)
        out.editSources=[EditSource(path:shot.assetPath,frame:shot.firstFrame,sample:shot.soundSample,video:true,track:shot.audioPath != nil,thumbnail:thumbnail,levels:levels)]
        return out
    }
    static func readAudio(_ asset:AVAsset,_ shot:StoryboardShot)->[UInt8]? {
        guard let track=asset.tracks(withMediaType:.audio).first,let reader=try? AVAssetReader(asset:asset) else{return nil}
        let output=AVAssetReaderTrackOutput(track:track,outputSettings:[
            AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:16000,AVNumberOfChannelsKey:1,
            AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false])
        guard reader.canAdd(output) else{return nil}
        reader.add(output)
        reader.timeRange=CMTimeRange(start:CMTime(value:Int64(shot.firstFrame),timescale:25),duration:CMTime(value:Int64(shot.frameCount),timescale:25))
        guard reader.startReading() else{return nil}
        var result=[UInt8](repeating:0,count:shot.frameCount)
        while let sample=output.copyNextSampleBuffer() {
            guard let buffer=CMSampleBufferGetDataBuffer(sample) else{continue}
            let n=CMBlockBufferGetDataLength(buffer)
            var bytes=[Int16](repeating:0,count:n/2)
            guard n>0,n%2==0,bytes.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(buffer,atOffset:0,dataLength:n,destination:$0.baseAddress!) })==noErr else{continue}
            let pts=CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard pts.isFinite else{continue}
            let offset=Int((pts*16000).rounded())-shot.firstFrame*640
            for j in stride(from:0,to:bytes.count,by:8) {
                let frame=(offset+j)/640
                if result.indices.contains(frame) {
                    let level=Int(sqrt(Double(abs(Int(bytes[j])))/32768)*255)
                    result[frame]=max(result[frame],UInt8(min(255,level)))
                }
            }
        }
        return reader.status == .completed ? result:nil
    }
}
