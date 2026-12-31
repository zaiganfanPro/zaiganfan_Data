import SwiftUI
import AppKit
import AVFoundation

struct PoolView:View {
    @ObservedObject var store:StudioStore
    @Binding var text:String
    @Binding var scope:Int
    @Binding var scene:String
    @Binding var film:Bool
    var body:some View {
        let media=store.doc.filtered(text,scope,scene)
        let scenes=Set(store.doc.media.flatMap{$0.scene.components(separatedBy:" / ")}).filter{!$0.isEmpty}.sorted()
        return VStack(spacing:9) {
            HStack {Text("原始素材").bold();Button(film ? "列表":"胶片"){film.toggle()}.controlSize(.small);Spacer();Text("\(media.count) / \(store.doc.media.count)").font(T.mono).foregroundColor(T.accent)}
            TextField("搜索文件、角色、场次",text:$text)
            HStack {
                Picker("",selection:$scope){
                    Text("全部视频").tag(0);Text("有声").tag(1);Text("静音").tag(2);Text("画面已用").tag(3);Text("画面未用").tag(4)
                }.labelsHidden()
                Picker("",selection:$scene){
                    Text("所有场次").tag("")
                    ForEach(scenes,id:\.self){Text($0).tag($0)}
                }.labelsHidden()
            }
            if media.isEmpty {Text("没有匹配的视频").foregroundColor(T.sub);Spacer()}
            ScrollView {
                if #available(macOS 11,*) {LazyVStack(spacing:3){rows(media)}}
                else {VStack(spacing:3){rows(media)}}
            }
        }.padding(12).background(T.panelBG)
    }
    func rows(_ media:[PoolClip])->some View {
        ForEach(media){m in
            if film {
                Filmstrip(media:m){ fraction,click in
                    let t=Double(Int(Double(m.frames-1)*fraction))/25
                    if store.source?.path != m.path {
                        if click {store.select(m,at:t)}
                    }else if !store.viewer.playing {
                        store.viewer.seek(t)
                    }
                }.frame(height:54).cornerRadius(4)
            }
            Button(action:{store.select(m)}) {
                VStack(alignment:.leading,spacing:5){
                    HStack {
                        Text(m.name).lineLimit(1).truncationMode(.middle).font(.system(size:12,weight:.medium))
                        Spacer()
                        Text(m.audible ? "◖":"–").foregroundColor(m.audible ? .green:T.sub)
                    }
                    HStack {
                        Text(m.scene+"  "+m.role).lineLimit(1).foregroundColor(T.sub)
                        Spacer()
                        Text(clockCode(m.frames)).font(T.mono).foregroundColor(T.accent)
                    }
                }.padding(8).background(RoundedRectangle(cornerRadius:5).fill(store.source?.path==m.path ? T.accent.opacity(0.25):Color.black.opacity(0.18)))
            }.buttonStyle(PlainButtonStyle())
        }
    }
}
struct SourceViewer:View {
    @ObservedObject var store:StudioStore
    @ObservedObject var player:TimelinePreview
    let place:(Int)->Void
    var body:some View {
        let n=store.source?.frames ?? 1
        let pos=max(0,min(n-1,Int((player.position*25).rounded())))
        return VStack(spacing:0) {
            HStack {Text("源片").bold();Spacer();Text(clockCode(pos)).font(T.mono).foregroundColor(T.accent)}.padding(12).background(T.panelBG)
            Text(store.source?.name ?? "从资源库选择视频").lineLimit(1).truncationMode(.middle).font(T.mono).foregroundColor(T.sub).padding(7)
            ZStack{
                PreviewSurface(player:player.player)
                if store.source==nil {Text("选择素材预览").foregroundColor(T.sub)}
                else if !player.message.isEmpty {Text(player.message)}
            }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.black)
            Slider(value:Binding(get:{Double(pos)},set:{player.seek($0/25)}),in:0...Double(max(1,n-1)),step:1).padding(.horizontal,12)
            HStack {
                Button("I　入"){store.markIn=pos;if pos>=store.markOut {store.markOut=n}}
                Button(player.playing ? "暂停":"播放"){store.program.player.pause();player.toggle(Double(n)/25)}
                Button("O　出"){store.markOut=pos+1;if pos<store.markIn {store.markIn=0}}
                Text(clockCode(store.markOut-store.markIn)).font(T.mono)
            }.padding(.vertical,5)
            HStack {
                Button("追加"){place(0)}
                Button("插入"){place(1)}
                Button("覆盖"){place(2)}
                Button("全段"){store.markIn=0;store.markOut=n}
            }.padding(.bottom,8)
        }.disabled(store.source==nil || store.busy).background(Color.black.opacity(0.8))
    }
}
struct StudioWorkspace:View {
    @ObservedObject var store:StudioStore
    var body:some View {
        VStack(spacing:1) {
            HStack(spacing:9) {

                Button("新建工程"){store.create()}
                Button("打开"){store.open()}
                Button("最近"){if let u=store.recent {store.load(u)}}.disabled(store.recent==nil)
                Button("另存"){store.create(true)}.disabled(store.url==nil)
                Divider()
                Text(store.doc.name).bold().lineLimit(1).truncationMode(.middle)
                Spacer()
                HStack(spacing:8) {
                    Button("导入素材"){store.pick(false)}
                    Button("导入剪辑"){store.pick(true)}
                    Button("自动精剪"){store.autoCut()}.disabled(store.doc.media.isEmpty)
                    Button("三版精剪"){store.autoCut(versions:true)}.disabled(store.doc.media.isEmpty)
                    Button("整剧队列"){store.chooseSeries()}
                    Divider()
                    Button("存时间线"){store.export(0)}.disabled(store.current.shots.isEmpty)
                    Button("FCPXML"){store.export(1)}.disabled(store.current.shots.isEmpty)
                    Button("导出影片"){store.export(2)}.disabled(store.current.shots.isEmpty)
                }.disabled(store.url==nil)
            }.padding(.horizontal,14).frame(height:38).background(T.panelBG).disabled(store.busy)
            EditDesk(deck:store.program,pro:true).id(store.generation).environmentObject(store)
            HStack {
                Text(store.note).lineLimit(1)
                if store.busy && store.renderer != nil {Button("取消"){store.renderer?.cancel()}}
                Spacer()
                Text(store.url?.path ?? "镜序工作区").lineLimit(1).truncationMode(.middle).foregroundColor(T.sub)
            }.padding(.horizontal,14).frame(height:28).background(T.panelBG)
        }.background(T.windowBG)
    }
}
@MainActor final class StudioWindow:NSObject,NSWindowDelegate {
    static let shared=StudioWindow()
    let store=StudioStore()
    weak var window:NSWindow?
    func show(_ file:URL?=nil) {
        DockLayout.shared.page=nil
        if let file=file {store.load(file)}
        window?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification:Notification){DockLayout.shared.floating=[];store.program.player.pause();store.viewer.player.pause()}
}

// Local responder, scoped to this one window. Field editors and modal panels own typing.
struct StudioKeys:NSViewRepresentable {
    var action:(UInt16,NSEvent.ModifierFlags)->Bool
    final class Hook:NSView {
        var callback:((UInt16,NSEvent.ModifierFlags)->Bool)?
        var monitor:Any?
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            if let m=monitor {NSEvent.removeMonitor(m);monitor=nil}
            guard window != nil else{return}
            monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){[weak self] e in
                guard let self=self,let w=self.window,w.isKeyWindow,w.attachedSheet==nil,
                      !(w.firstResponder is NSTextView),e.window===w else{return e}
                let mods=e.modifierFlags.intersection([.command,.shift,.option,.control])
                return self.callback?(e.keyCode,mods)==true ? nil:e
            }
        }
        deinit{if let m=monitor {NSEvent.removeMonitor(m)}}
    }
    func makeNSView(context:Context)->Hook {let hook=Hook();hook.callback=action;return hook}
    func updateNSView(_ view:Hook,context:Context){view.callback=action}
}
