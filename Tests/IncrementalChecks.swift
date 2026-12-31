import Foundation
@main struct IncrementalChecks {
 static func main() throws{
    let doc=try StudioLibrary.read(URL(fileURLWithPath:CommandLine.arguments[1]))
    let dir=URL(fileURLWithPath:CommandLine.arguments[2])
    var shots=doc.active.shots
    func build(_ label:String)throws{
        let t=Date()
        let u=try SegmentCache.render(shots,true,nil){stats in print(label,stats,Date().timeIntervalSince(t));fflush(stdout)}
        try u.path.write(to:dir.appendingPathComponent(label),atomically:true,encoding:.utf8)
    }
    try build("baseline")
    shots[0].productionGain=0.24
    try build("gain")
    shots=try Magnetic.trim(doc.active.shots,at:1,mode:.roll,by:-5)
    try build("edited")
    var copy=doc;copy.lines[doc.current].shots=shots
    try copy.write(dir.appendingPathComponent("第一集-增量剪辑.jingxulibrary"))
 }
}
