import Foundation
@main struct Studio320Checks {
 static func main() throws {
    let lib=try StudioLibrary.read(URL(fileURLWithPath:CommandLine.arguments[1]))
    precondition(lib.lines.count==3 && lib.media.count==101)
    var counts=0
    for line in lib.lines{
        let shots=line.shots
        for (i,s) in shots.enumerated(){
            for take in s.takes319 ?? [] {
                guard let (out,j)=try? Magnetic.replaceTurn(shots,at:i,with:take,pool:lib.media) else{continue}
                precondition(!take.risk && out[j].audioPath==take.path && out[j].assetPath==take.path)
                var locked=shots;locked[i].locked=true
                precondition((try? Magnetic.replaceTurn(locked,at:i,with:take,pool:lib.media))==nil)
                counts+=1
            }
        }
    }
    precondition(counts>0)
    let original=lib.active.shots
    var edit=try Magnetic.attach(original,at:4,source:original[0].piece(0..<20,fresh:true),lane:3)
    edit=try Magnetic.moveLayer(edit,index:1,lane:3,delta:4,destination:4)
    let i=edit.firstIndex{$0.layers?.first?.lane==4}!
    precondition(edit[i].layers?.first?.size==0.34)
    precondition((try? Magnetic.moveLayer(edit,index:i,lane:4,delta:0,destination:-2))==nil)
    edit=try Magnetic.moveLayer(edit,index:i,lane:4,delta:0,destination:2)
    precondition(edit[i].layers?.first?.size==0.34 && edit[i].layers?.first?.lane==2)
    print("OK · replacement cases",counts,"locked rejected, cross-track and transform OK")
 }
}
