import Foundation
import AVFoundation
@main struct M32Checks {
 static func main() throws {
    let doc=try StudioLibrary.read(URL(fileURLWithPath:CommandLine.arguments[1]))
    precondition(doc.lines.count==3)
    for line in doc.lines {
        precondition(line.grade != nil && line.shots.allSatisfy{$0.intensity != nil})
        let engine=try SequencePlayer(line.shots,portrait:true)
        let item=try engine.item(line.shots)
        print(line.name,item.asset.duration.seconds)
    }
 }
}
