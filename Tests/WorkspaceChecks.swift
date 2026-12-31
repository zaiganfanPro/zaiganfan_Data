import Foundation
@main struct WorkspaceChecks {
 static func main() throws {
    let file=URL(fileURLWithPath:CommandLine.arguments[1])
    let lib=try StudioLibrary.read(file)
    let tmp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".jingxulibrary")
    defer {try? FileManager.default.removeItem(at:tmp)}
    var empty=StudioLibrary(name:"A")
    try empty.write(tmp)
    let initial=try StudioLibrary.read(tmp)
    precondition(initial.active.shots.isEmpty)
    empty.lines.append(StudioLine(name:"B"));empty.current=1
    try empty.write(tmp)
    let other=try StudioLibrary.read(tmp)
    precondition(other.active.name=="B")
    let a=lib.active.shots
    precondition(lib.media.count==101 && lib.lines.count==2 && a.count==44)
    precondition(lib.filtered("",2,"").count==26)
    precondition(lib.filtered("A006C077 盛沧澜",3,"1-1").count==1)
    let m=lib.media[0].shot.piece(0..<20,fresh:true)
    let enriched=StudioMedia.prepare(m)
    precondition(enriched.currentVideo?.thumbnail != nil && enriched.currentSound?.levels?.count==20)
    let x=try Magnetic.splice([],0..<0,with:[m])
    precondition(x.count==1)
    let short=try Magnetic.splice(a,20..<20,with:[m])
    precondition(short.count==46 && Set(short.map{$0.id}).count==46)
    let over=try Magnetic.splice(a,40..<60,with:[m])
    let plan=try CutTimeline.build(over,portrait:true)
    precondition(plan.target_frames==4700)
    let trimmed=try Magnetic.splice(short,20..<40,with:[])
    let total=trimmed.reduce(0){$0+$1.frameCount}
    precondition(total==4700)
    var locked=a;locked[0].locked=true
    precondition((try? Magnetic.splice(locked,0..<10,with:[]))==nil)
    let blade=try Magnetic.blade(a,at:0,frame:12)
    precondition(blade.count==45)
    try lib.write(tmp)
    let reloaded=try StudioLibrary.read(tmp)
    precondition(reloaded.active.shots==a)
    print("PASS empty, save/reopen, switch, library filters, append, insert, overwrite, ripple, lock, blade, round trip")
 }
}
