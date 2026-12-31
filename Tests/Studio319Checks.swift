import SwiftUI
import AVKit
@main struct Studio319Checks {
 @MainActor static func main() throws {
    let args=CommandLine.arguments,dir=URL(fileURLWithPath:args[2])
    let app=NSApplication.shared;app.setActivationPolicy(.accessory);app.appearance=NSAppearance(named:.darkAqua)
    var lib=try StudioLibrary.read(URL(fileURLWithPath:args[1]))
    let original=lib.active.shots
    let donor=original[0].piece(0..<18,fresh:true)
    var edited=try Magnetic.attach(original,at:14,source:donor,lane:3)
    edited=try Magnetic.attach(edited,at:14,source:donor,lane:-2)
    edited=try Magnetic.moveLayer(edited,index:1,lane:3,delta:4)
    let k=edited.firstIndex{$0.layers?.contains{$0.lane==3}==true}!
    edited=try Magnetic.trimOverlay(edited,k,3,true,1)
    let j=edited.firstIndex{$0.layers?.contains{$0.lane==3}==true}!
    edited=try Magnetic.trimOverlay(edited,j,3,false,1)
    let n=edited.filter{$0.layers?.contains{$0.lane==3}==true}.reduce(0){$0+$1.frameCount}
    precondition(n==16 && edited.reduce(0){$0+$1.frameCount}==4649)
    let moved=try Magnetic.relocate(original,[original[0].id],gap:2)
    precondition(moved[1].id==original[0].id)
    var rough=original
    let input=try JSONDecoder().decode(StoryboardShot.self,from:Data(contentsOf:dir.appendingPathComponent("input.json")))
    let idx=rough.firstIndex{$0.id==input.id}!
    rough[idx]=input
    let scores=try JSONDecoder().decode([AngleScore319].self,from:Data(contentsOf:dir.appendingPathComponent("scores.json")))
    let fixed=try Magnetic.repairAngle(rough,idx,scores)
    precondition(fixed[idx].audioPath==rough[idx].audioPath && fixed[idx].layers==original[idx].layers)
    let dest=dir.appendingPathComponent("编辑测试.jingxulibrary")
    for (name,shots) in [("多轨",edited),("返修前",rough),("返修后",fixed)]{
        lib.lines.append(StudioLine(name:name,shots:shots))
    }
    lib.current=3;try lib.write(dest)
    var check=try StudioLibrary.read(dest);check.current=2;try check.write(dest)
    let saved=try StudioLibrary.read(dest);precondition(saved.active.shots==rough)
    print("V3 A2, move, trim, magnetic reorder, repair, rollback OK",idx+1);fflush(stdout)
    let s=original.first{($0.takes319?.count ?? 0)>2}!
    let host=NSHostingView(rootView:TakeBoard319(takes:s.takes319!,title:s.description))
    let w=NSWindow(contentRect:NSRect(x:0,y:0,width:770,height:630),styleMask:[.titled,.closable],backing:.buffered,defer:false)
    w.isReleasedWhenClosed=false;w.contentView=host;w.center();w.makeKeyAndOrderFront(nil)
    RunLoop.main.run(until:Date(timeIntervalSinceNow:4))
    let cap=Process();cap.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
    cap.arguments=["-x","-o","-l",String(w.windowNumber),dir.appendingPathComponent("takes.png").path]
    try cap.run();cap.waitUntilExit();w.close()
    print("GPU",TakeGPU319.gpu?.name ?? "fallback");fflush(stdout)
    try ProxyCache.makeProxy(original[0].assetPath)
    var shots=original
    func render(_ label:String)throws{
        _=try SegmentCache.render(shots,true,nil){stats in print(label,stats);fflush(stdout)}
    }
    try render("baseline")
    shots[0].productionGain=0.217
    try render("gain")
    shots=try Magnetic.trim(original,at:1,mode:.roll,by:-4)
    try render("roll");try render("repeat")
 }
}
