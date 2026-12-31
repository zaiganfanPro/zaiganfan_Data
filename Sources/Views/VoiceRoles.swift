import SwiftUI
import AVFoundation

struct VoiceRoles:View {
    struct Row:Identifiable {
        let id:String
        let role:String
        let path:String
        let start:Double
        let end:Double
        let keys:[String]
    }
    let file:String
    @State private var rows=[Row]()
    @State private var overrides=[String:String]()
    @State private var player=AVPlayer()
    @State private var error=""
    var url:URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/RenamePro/VoiceBanks").appendingPathComponent((file as NSString).lastPathComponent)
    }
    var prefs:URL {url.deletingPathExtension().appendingPathExtension("roles.json")}
    func load() {
        do {
            guard !file.isEmpty,let data=try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any],
                  let roles=data["roles"] as? [String:[[String:Any]]] else { throw CutError("当前工程没有可用声纹库") }
            if FileManager.default.fileExists(atPath:prefs.path) {overrides=try JSONDecoder().decode([String:String].self,from:Data(contentsOf:prefs))}
            rows=roles.keys.sorted().flatMap { name in
                (roles[name] ?? []).compactMap { r -> Row? in
                    guard let keys=r["keys"] as? [String],let key=keys.first else {return nil}
                    return Row(id:key,role:name,path:r["path"] as? String ?? "",start:r["start"] as? Double ?? 0,end:r["end"] as? Double ?? 0,keys:keys)
                }
            }
        } catch {self.error=error.localizedDescription}
    }
    func set(_ r:Row,_ name:String?) {
        var values=overrides
        for key in r.keys {values[key]=name}
        do {
            try JSONEncoder().encode(values).write(to:prefs,options:.atomic)
            overrides=values
        } catch {self.error=error.localizedDescription}
    }
    func listen(_ r:Row) {
        guard FileManager.default.isReadableFile(atPath:r.path) else {error="原片未连接";return}
        let item=AVPlayerItem(url:URL(fileURLWithPath:r.path))
        item.forwardPlaybackEndTime=CMTime(seconds:r.end,preferredTimescale:16000)
        player.replaceCurrentItem(with:item)
        player.seek(to:CMTime(seconds:r.start,preferredTimescale:16000),toleranceBefore:.zero,toleranceAfter:.zero)
        player.play()
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {Text("声纹参照").bold();Spacer();Button("停止"){player.pause()}}
            Text("试听后可更正角色或停用。自动保存，下次整集粗剪生效。").font(.caption).foregroundColor(T.sub)
            if !error.isEmpty {Text(error).foregroundColor(T.orange)}
            ForEach(rows) { r in
                VStack(alignment:.leading,spacing:6) {
                    HStack {
                        Text(r.role)
                        Text(String((r.path as NSString).lastPathComponent.prefix(9))).font(T.mono)
                        Spacer()
                        Button("试听"){self.listen(r)}.disabled(r.end<=r.start)
                    }
                    Picker("归属",selection:Binding(get:{self.overrides[r.id] ?? "-"},set:{self.set(r,$0=="-" ? nil : $0)})) {
                        Text("自动").tag("-")
                        Text("停用").tag("")
                        ForEach(Array(Set(self.rows.map(\.role))).sorted(),id:\.self) {Text($0).tag($0)}
                    }
                    Divider()
                }
            }
        }.onAppear(perform:load).onDisappear {self.player.pause()}
    }
}
