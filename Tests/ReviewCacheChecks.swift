import Foundation
import AVFoundation
@main struct ReviewCacheChecks {
 @MainActor static func main() throws {
    let line=try StudioLibrary.read(URL(fileURLWithPath:CommandLine.arguments[1])).active
    let root=URL(fileURLWithPath:CommandLine.arguments[2])
    let cache=ProxyCache.shared
    let t=Date()
    cache.start(line.shots,line.portrait,true){}
    var status=""
    while cache.working{
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.1))
        if cache.status != status{status=cache.status;print(status);fflush(stdout)}
    }
    guard let file=cache.ready else{throw CutError(cache.status)}
    try file.path.write(to:root.appendingPathComponent("cachepath"),atomically:true,encoding:.utf8)
    print("elapsed",Date().timeIntervalSince(t))
    let start=Date()
    var copy=line.shots;copy[0].description+=" note"
    let same=try ProxyCache.render(copy,line.portrait)
    precondition(same==file)
    print("reuse",Date().timeIntervalSince(start))
    copy[0].productionGain=0.12345
    let changed=try ProxyCache.renderURL(copy,line.portrait)
    precondition(changed != file);print("PASS")
 }
}
