import Foundation
@main struct Checks322 {
 static func main()throws{
    let root=URL(fileURLWithPath:CommandLine.arguments[1])
    let ep=try SeriesEpisode.scan(root)
    print(ep.name,ep.paths.count,ep.script.lastPathComponent)
    precondition(ep.paths.count==101)
    let fm=FileManager.default
    let tmp=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at:tmp,withIntermediateDirectories:true)
    defer{try? fm.removeItem(at:tmp)}
    try Data().write(to:tmp.appendingPathComponent("video.mp4"))
    precondition((try? SeriesEpisode.scan(tmp))==nil)
    try Data().write(to:tmp.appendingPathComponent("ep01.txt"))
    let single=try SeriesEpisode.scan(tmp)
    precondition(single.paths.count==1)
    try Data().write(to:tmp.appendingPathComponent("ep02.txt"))
    precondition((try? SeriesEpisode.scan(tmp))==nil)
    print("PASS · missing script, single script, ambiguous script")
 }
}
