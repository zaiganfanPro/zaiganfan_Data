import Foundation
@main struct Checks326 {
 static func main()throws{
    let root=URL(fileURLWithPath:CommandLine.arguments[1])
    let ep=try SeriesEpisode.scan(root)
    precondition(ep.paths.count==101)
    print(ep.name,ep.paths.count,ep.script.lastPathComponent)
    let fm=FileManager.default
    let tmp=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? fm.removeItem(at:tmp)}
    let folder=tmp.appendingPathComponent("1-EP01-001")
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    let key=try ep.fingerprint(nil,"local")
    let again=try ep.fingerprint(nil,"local")
    precondition(key==again)
    let file=tmp.appendingPathComponent("scene.txt")
    try Data([1]).write(to:file)
    let fixture=SeriesEpisode(name:"ep",script:file,paths:[])
    let old=try fixture.fingerprint(nil,"local")
    try Data([1,2]).write(to:file)
    let new=try fixture.fingerprint(nil,"local")
    let linked=try fixture.fingerprint(file.path,"local")
    precondition(old != new && linked != new)
    print("PASS · source and memory changes")
    var job=SeriesJournal()
    job.inputs=[tmp.appendingPathComponent("EP01").path];job.episodes=["1-EP01"];job.selected["1-EP01"]="剧情完整版";job.results["1-EP01"]=folder.lastPathComponent
    try job.checkpoint(tmp)
    let saved=try JSONDecoder().decode(SeriesJournal.self,from:Data(contentsOf:tmp.appendingPathComponent("整剧进度.json")))
    precondition(saved.inputs==job.inputs && saved.validResult(tmp,"1-EP01")==nil)
    for f in ["人物记忆.json","分集工程.jingxulibrary","模型评分.json","剧情完整版/roughcut.mp4","情绪强化版/roughcut.mp4","快节奏版/roughcut.mp4"]{
        let dest=folder.appendingPathComponent(f)
        try fm.createDirectory(at:dest.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data([1]).write(to:dest)
    }
    precondition(saved.validResult(tmp,"1-EP01") != nil)
    try Data("{\"missing\":[]}".utf8).write(to:folder.appendingPathComponent("分集待复核.json"))
    try saved.checkpoint(tmp)
    let recap=try String(contentsOf:tmp.appendingPathComponent("整剧复核清单.json"))
    precondition(recap.contains("已输出") && recap.contains("missing"))
    print("PASS · series review index")
    try Data().write(to:folder.appendingPathComponent("快节奏版/roughcut.mp4"))
    precondition(saved.validResult(tmp,"1-EP01")==nil)
    print("PASS · queue roundtrip, missing output, full file set, empty output")
 }
}
