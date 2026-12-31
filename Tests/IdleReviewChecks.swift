import Foundation
import AVFoundation
@main struct IdleReviewChecks {
    @MainActor static func main() throws {
        let doc=try StudioLibrary.read(URL(fileURLWithPath:CommandLine.arguments[1]))
        let cache=ProxyCache.shared,store=StudioStore()
        let previous=cache.automatic
        defer{cache.automatic=previous}
        func spin(_ t:Double){RunLoop.main.run(until:Date(timeIntervalSinceNow:t))}
        cache.automatic=false;store.doc=doc
        for _ in 0..<160 {spin(0.1);if cache.matches(doc.active.shots,true){break}}
        precondition(cache.matches(doc.active.shots,true))
        print("reopened from disk")
        var small=doc
        small.lines[small.current].shots=Array(doc.active.shots.prefix(3))
        small.lines[small.current].shots[0].productionGain=0.45832
        cache.automatic=true
        store.busy=true;store.doc=small
        spin(3.55)
        precondition(!cache.working && !cache.matches(small.active.shots,true))
        store.busy=false
        for _ in 0..<160 {spin(0.1);if cache.matches(small.active.shots,true){break}}
        precondition(cache.matches(small.active.shots,true))
        print("idle cache ready")
        var other=doc.active.shots
        other[0].productionGain=0.4819
        cache.start(other,true,true){}
        cache.cancel()
        while cache.working{spin(0.1)}
        precondition(!cache.matches(other,true))
        print("cancelled",cache.status)
    }
}
