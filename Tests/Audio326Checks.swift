import Foundation
import AVFoundation

@main struct Audio326Checks {
    static func main() throws {
        let file=URL(fileURLWithPath:CommandLine.arguments[1])
        let library=try StudioLibrary.read(file)
        for line in library.lines {
            var shots=line.shots
            var switched=0
            for (i,shot) in line.shots.enumerated() {
                guard let alt=shot.soundChoices.first(where:{$0.name.hasPrefix("联合同期")}) else {continue}
                let updated=try shot.choosing(alt,picture:false)
                precondition(updated.soundSample==shot.soundSample && updated.audioPath==alt.path)
                let media=AVURLAsset(url:URL(fileURLWithPath:alt.path))
                precondition(!media.tracks(withMediaType:.audio).isEmpty)
                precondition(media.duration.seconds >= Double(alt.sample)/16000 + shot.duration - 0.001)
                guard let prior=shot.currentSound else {throw CutError("缺少原声候选")}
                let back=try updated.choosing(prior,picture:false)
                precondition(back.soundSample==shot.soundSample && back.audioPath==shot.audioPath)
                shots[i]=updated; switched+=1
            }
            precondition(switched>0)
            try Magnetic.validate(shots)
            let cut=try CutTimeline.build(shots,portrait:true)
            precondition(cut.target_frames==line.shots.reduce(0){$0+$1.frameCount})
            print(line.name, "PASS",switched,cut.target_frames)
        }
    }
}
