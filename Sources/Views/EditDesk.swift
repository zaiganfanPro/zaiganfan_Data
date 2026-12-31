import SwiftUI
import AVFoundation

func clockCode(_ frame:Int)->String {
    String(format:"%02d:%02d:%02d",frame/1500,(frame/25)%60,frame%25)
}
struct Peaks:View {
    let levels:[UInt8]
    var body:some View {
        GeometryReader { g in
            Path { path in
                let w=g.size.width,h=g.size.height
                for x in stride(from:0,to:Int(w),by:2) where !self.levels.isEmpty {
                    let lo=x*self.levels.count/max(1,Int(w))
                    let hi=min(self.levels.count,max(lo+1,(x+2)*self.levels.count/max(1,Int(w))))
                    let y=max(0.6,pow(CGFloat(self.levels[lo..<hi].max() ?? 0)/255,2.3)*h/2)
                    path.move(to:CGPoint(x:CGFloat(x),y:h/2-y))
                    path.addLine(to:CGPoint(x:CGFloat(x),y:h/2+y))
                }
            }.stroke(Color(red:0.44,green:0.94,blue:0.78),lineWidth:1.45)
        }.background(Color(red:0.045,green:0.28,blue:0.24))
    }
}
struct Strip:View {
    let source:EditSource?
    var body:some View {
        ZStack {
            Color.black
            if let data=source?.thumbnail,let pic=NSImage(data:data) {
                Image(nsImage:pic).resizable().aspectRatio(contentMode:.fill)
            }
        }.clipped()
    }
}
struct EditDesk:View {
    @EnvironmentObject var vm:AppViewModel
    @ObservedObject var deck:TimelinePreview
    @EnvironmentObject var studio:StudioStore
    var pro=false
    @ObservedObject private var dock=DockLayout.shared
    @State private var future=[([StoryboardShot],Int,[StoryboardShot])]()
    @State private var copied:StoryboardShot?
    var busy:Bool {pro ? studio.busy:vm.cutBusy}
    func feedback(_ text:String){if pro {studio.note=text}else{vm.showToast(text)}}
    @State private var fullPlaybackInspector=false
    @State private var selectionIndex=0
    var index:Int {
        get {
            if pro,deck.continuous,let i=deck.following,shots.indices.contains(i) {return i}
            return selectionIndex
        }
        nonmutating set {selectionIndex=newValue}
    }
    @State var zoom=19.0
    @State var railState=RailState()
    @State var snapEnabled=true
    @State private var autoplay=false
    @State private var filter=""
    @State private var panel=0
    @State var takeSheet=false
    @State private var trackTools=false
    @State private var poolText=""
    @State private var poolScope=0
    @State private var poolScene=""
    @State private var film=true
    @State private var wholeLane=false
    func setMix(_ lane:Int,_ value:Double){
        guard !busy else{return}
        do {
            let before=shots
            let next=try Magnetic.mix(before,at:index,lane:lane,value:value,all:wholeLane)
            guard next != before else{return}
            if deck.continuous,deck.remix(next,solo:deck.monitorLane) {
                var doc=studio.doc;doc.lines[doc.current].shots=next
                if studio.install(doc) {history=Array((history+[(before,index,next)]).suffix(32));future=[]}
                else {_=deck.remix(before,solo:deck.monitorLane)}
            }else{commit(next,index,deck.position)}
        }catch{feedback(error.localizedDescription)}
    }
    var mixer:some View {
        VStack(alignment:.leading,spacing:10){
            Toggle("整轨统一增益",isOn:$wholeLane)
            if wholeLane {Text("将覆盖该轨全部片段的增益").foregroundColor(.orange)}
            ForEach(([-1]+(active.layers ?? []).map{$0.lane}.filter{$0 < -1}).sorted(by:>),id:\.self){n in
                if n != -1 || active.audioPath != nil {
                    MixChannel(shot:active,lane:n,solo:deck.monitorLane==n,all:wholeLane,update:{v in setMix(n,v)},listen:{
                        if !deck.remix(shots,solo:deck.monitorLane==n ? nil:n){feedback("请先开启连播")}
                    }).id(active.id.uuidString+String(n)+String(active.audioStartSample)+String(active.audioFrames)+(n == -1 ? active.audioPath ?? "":active.layers?.first(where:{$0.lane==n})?.path ?? ""))
                }
            }
            Text("电平按当前段测量。自动调整只衰减，峰值上限 −1 dBFS。独听仅影响监看。").font(.caption).foregroundColor(T.sub)
        }.disabled(busy)
    }
    var reviewList:some View {
        VStack(alignment:.leading,spacing:8){
            if let i=studio.doc.lines.lastIndex(where:{$0.rollbackOf==studio.current.id}) {
                Button("回到上次返修前"){studio.switchLine(i)}.disabled(busy)
                Text("当前时间线会保留，随时可切回。").font(.caption).foregroundColor(T.sub)
            }
            if let grade=studio.current.grade {
                Text(String(format:"初始评分 %.1f / 100",grade.total)).bold()
                Text("因果 \(grade.因果)  道具 \(grade.道具)  情绪 \(grade.情绪)  节奏 \(grade.节奏)").font(.caption)
                Text(grade.评语).font(.caption)
                if let count=grade.jointChecks,let flags=grade.reviewCount {
                    Text("人脸、声纹与口型联合支持 "+String(count)+" 镜 · 待核 "+String(flags)+" 镜").font(.caption)
                    if let path=studio.current.reportFolder {
                        Button("对白联合复核记录"){NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:path).appendingPathComponent("对白联合复核.json")])}
                    }
                }
            }
            if let path=studio.current.reportFolder {
                Button("查看审片与道具记录"){NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:path).appendingPathComponent("关系道具库.json")])}
            }
            if shots.contains(where:{$0.intensity != nil}) {
                Text("情绪曲线 · 点击定位").font(.caption)
                GeometryReader { geo in
                    HStack(alignment:.bottom,spacing:0) {
                        ForEach(Array(shots.enumerated()),id:\.element.id){ i,s in
                            let width=geo.size.width*CGFloat(s.frameCount)/CGFloat(max(1,total))
                            Rectangle().fill(i==index ? Color.yellow:T.accent)
                                .frame(width:width,height:geo.size.height*CGFloat(min(1,max(0.04,s.intensity ?? 0.04))))
                                .onTapGesture{open(i)}
                        }
                    }.frame(height:geo.size.height,alignment:.bottom)
                }.frame(height:48)
            }
            if let note=active.directorNote {Text(note).foregroundColor(T.accent)}
            Divider()
            Text("对白复核 · 定位原声").bold()
            ForEach(shots.indices.filter{shots[$0].role?.contains("待")==true},id:\.self){i in
                Button("#"+String(i+1)+"  "+(shots[i].role ?? "")){open(i)}.disabled(busy)
            }
            Text("审片标记").bold()
            ForEach(shots.indices.filter{shots[$0].reviewNote != nil},id:\.self){i in
                Button(action:{open(i)}){
                    VStack(alignment:.leading){
                        Text(clockCode(shots.prefix(i).reduce(0){$0+$1.frameCount})).font(T.mono)
                        Text(shots[i].reviewNote ?? "").lineLimit(3)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(6).background(T.panelBG)
                }.buttonStyle(PlainButtonStyle()).foregroundColor(i==index ? .yellow:T.text)
            }
        }
    }
    @State private var compare:EditSource?
    @State private var solo:EditSource?
    @State private var history=[([StoryboardShot],Int,[StoryboardShot])]()
    @State private var dragging:Int?
    @State private var insertion:Int?
    @State var blade=false
    @State private var trimMode=TrimMode.roll
    @ObservedObject private var cache=ProxyCache.shared
    @State private var connection=2
    @State private var videoMax=3
    @State private var audioMax=2
    var usedLanes:[Int] {Array(Set(shots.flatMap{($0.layers ?? []).map{$0.lane}})).sorted(by:>)}
    var lanes:[Int] {Array(Set(usedLanes+Array(2...videoMax)+Array(2...audioMax).map{-$0})).sorted(by:>)}
    func layerEdit(_ layer:AttachedMedia,_ update:(inout AttachedMedia)->Void){
        guard active.locked != true,var list=active.layers,let n=list.firstIndex(of:layer) else{return}
        update(&list[n])
        var next=shots;next[index].layers=list
        if list[n].points != layer.points || list[n].pinned != layer.pinned {
            for i in Magnetic.connected(shots,index,layer) where i != index {
                guard shots[i].locked != true,let j=shots[i].layers?.firstIndex(where:{$0.lane==layer.lane}) else{feedback("组内有锁定片段");return}
                next[i].layers?[j].points=list[n].points
                next[i].layers?[j].pinned=list[n].pinned
            }
        }
        if list[n].lane != layer.lane {
            for i in Magnetic.connected(shots,index,layer) where i != index {
                guard shots[i].locked != true,let j=shots[i].layers?.firstIndex(where:{$0.lane==layer.lane}) else{feedback("组内有锁定片段");return}
                next[i].layers?[j].lane=list[n].lane
            }
        }
        do{
            try Magnetic.validate(next)
            if list[n].lane==layer.lane && layer.lane>0 && list[n].connectionID==layer.connectionID && deck.continuous && !deck.reviewing && !busy {
                let before=shots
                try deck.record(next,index:index)
                var doc=studio.doc;doc.lines[doc.current].shots=next
                guard studio.install(doc) else{try deck.record(before,index:index);return}
                history=Array((history+[(before,index,next)]).suffix(32));future=[]
                if !deck.playing {deck.seek(deck.position)}
            }else{commit(next,index,deck.position)}
        }catch{feedback(error.localizedDescription)}
    }
    func keyPosition(_ l:AttachedMedia)->Int {l.frame+max(0,min(active.frameCount-1,localFrame))}
    func stepPose(_ l:AttachedMedia,_ field:WritableKeyPath<AttachedMedia,Double?>,_ d:Int){
        let f=keyPosition(l)
        var k=l.pose(f)
        let delta=Double(d)/100
        if field == \.scale {k.scale=min(2,max(0.05,k.scale+delta))}
        else if field == \.x {k.x=min(1,max(0,k.x+delta))}
        else{k.y=min(1,max(0,k.y+delta))}
        layerEdit(l){media in
            if media.points != nil {media.mark(k)}
            else{media.x=k.x;media.y=k.y;media.scale=k.scale}
        }
    }
    func layerControl(_ l:AttachedMedia,_ title:String,_ value:Double,_ key:WritableKeyPath<AttachedMedia,Double?>)->some View {
        HStack{
            Text(title+" "+String(Int((value*100).rounded()))+"%").font(T.mono)
            Spacer()
            ForEach([-5,5],id:\.self){d in
                Button(d<0 ? "−":"+"){stepPose(l,key,d)}
            }
        }
    }
    func layerTools(_ l:AttachedMedia)->some View {
        let f=keyPosition(l),pose=l.pose(f)
        let marked=l.points?.contains(where:{$0.frame==f})==true
        return VStack{
            Toggle("固定节目时间",isOn:Binding(get:{l.pinned==true},set:{on in layerEdit(l){$0.pinned=on}}))
            HStack{
                ForEach([true,false],id:\.self){head in
                    Button(head ? "缩入点 1 帧":"缩出点 1 帧"){
                        do{commit(try Magnetic.trimOverlay(shots,index,l.lane,head,1),index)}
                        catch{feedback(error.localizedDescription)}
                    }
                }
            }
            if l.connectionID != nil {
                Button("拆分连接组"){
                    layerEdit(l){$0.connectionID=nil}
                }
            }
            Picker("图层",selection:Binding(get:{l.lane},set:{lane in layerEdit(l){$0.lane=lane}})){
                ForEach(lanes.filter{($0>0)==(l.lane>0)},id:\.self){n in Text((n>0 ? "V":"A")+String(abs(n))).tag(n)}
            }
            if l.lane>0 {
                HStack{
                    Button(marked ? "删关键帧":"加关键帧"){layerEdit(l){$0.mark(pose,remove:marked)}}
                    Text(String(l.points?.count ?? 0)+" 点")
                    Button("清空"){layerEdit(l){$0.points=nil}}.disabled(l.points==nil)
                }
                layerControl(l,"大小",pose.scale,\.scale)
                layerControl(l,"水平",pose.x,\.x)
                layerControl(l,"垂直",pose.y,\.y)
            }else{
                HStack{
                    Text("音量 "+String(Int((l.gain*100).rounded()))+"%")
                    ForEach([-5,5],id:\.self){d in Button(d<0 ? "−":"+"){layerEdit(l){$0.gain=min(1,max(0,l.gain+Double(d)/100))}}}
                }
            }
        }.disabled(active.locked==true)
    }
    @State private var live=false
    var shots:[StoryboardShot] {pro ? studio.current.shots:vm.storyboard}
    var active:StoryboardShot {shots.indices.contains(index) ? shots[index] : StoryboardShot()}
    var start:Int {shots.prefix(index).reduce(0){$0+$1.frameCount}}
    var total:Int {shots.reduce(0){$0+$1.frameCount}}
    var localFrame:Int {min(active.frameCount,max(0,Int((deck.position*25).rounded())))}
    func open(_ i:Int,at t:Double=0,play:Bool=false) {
        guard shots.indices.contains(i) else {return}
        index=i;solo=nil
        let s=shots[i]
        let other=pro ? nil:s.videoChoices.first{$0.path != s.assetPath}
        compare=other
        if pro && autoplay {
            deck.loadSequence(shots,index:i,at:min(max(0,s.duration-0.04),max(0,t)),play:play,portrait:studio.current.portrait)
            return
        }
        deck.load(s,other:other,at:min(max(0,s.duration-0.04),max(0,t)),play:play,sequence:shots,index:i,portrait:pro ? studio.current.portrait:vm.portraitCut)
    }
    func change(_ o:EditSource,picture:Bool) {
        do {
            let s=try active.choosing(o,picture:picture)
            var updated=shots;updated[index]=s
            try Magnetic.validate(updated)
            commit(updated,index,deck.position)
        } catch {feedback(error.localizedDescription)}
    }
    func apply(_ next:[StoryboardShot],_ focus:Int,_ at:Double=0)->Bool {
        if pro {
            var doc=studio.doc
            doc.lines[doc.current].shots=next
            guard studio.install(doc) else{return false}
        } else {vm.storyboard=next;vm.persistStoryboard()}
        if next.isEmpty {index=0;deck.stop();deck.position=0;solo=nil;compare=nil}
        else {open(max(0,min(next.count-1,focus)),at:at)}
        return true
    }
    func commit(_ next:[StoryboardShot],_ focus:Int,_ at:Double=0) {
        guard next != shots,!busy else{return}
        let entry=(shots,index,next)
        if apply(next,focus,at){history=Array((history+[entry]).suffix(32));future=[]}
    }
    func undo() {
        guard !busy,let h=history.last,h.2==shots else {feedback("工程已更改，无法撤销旧操作");return}
        let f=(h.0,index,h.2)
        if apply(h.0,h.1){history.removeLast();future.append(f)}
    }
    func redo(){
        guard !busy,let f=future.last,f.0==shots else{return}
        let h=(f.0,index,f.2)
        if apply(f.2,f.1){future.removeLast();history.append(h)}
    }
    func splice(_ range:Range<Int>,_ shot:StoryboardShot?=nil) {
        do {
            let next=try Magnetic.primary(shots){base in try Magnetic.splice(base,range,with:shot.map{[$0]} ?? [])}
            var t=0
            let focus=next.firstIndex{ s in t+=s.frameCount;return t>range.lowerBound } ?? max(0,next.count-1)
            commit(next,focus)
        } catch {feedback(error.localizedDescription)}
    }
    func attach() {
        guard let asset=studio.source,studio.markOut>studio.markIn else{return}
        let s=asset.shot.piece(studio.markIn..<studio.markOut,fresh:true)
        let pos=start+localFrame
        do {
            let next=try Magnetic.attach(shots,at:pos,source:s,lane:connection)
            commit(next,index+(localFrame>0 ? 1:0))
        }catch{feedback(error.localizedDescription)}
    }
    func trim(_ n:Int) {
        do {commit(try Magnetic.primary(shots){try Magnetic.trim($0,at:index,mode:trimMode,by:n)},index,deck.position)}
        catch {feedback(error.localizedDescription)}
    }
    func liveAngle(_ angle:Int){
        guard !busy,deck.continuous,!deck.reviewing else{feedback("请等待连播预载完成");return}
        let now=deck.player.currentTime().seconds
        guard now.isFinite else{return}
        var local=max(0,Int((now*25).rounded(.down)))
        var i=0
        while i<shots.count && local>=shots[i].frameCount {local-=shots[i].frameCount;i+=1}
        guard shots.indices.contains(i) else{return}
        do {
            let before=shots
            let next=try Magnetic.camera(before,at:i,frame:local,angle:angle)
            guard next != before else{return}
            let j=i+(local>0 ? 1:0)
            try deck.record(next,index:j)
            var doc=studio.doc;doc.lines[doc.current].shots=next
            guard studio.install(doc) else{try deck.record(before,index:i);return}
            history=Array((history+[(before,i,next)]).suffix(32));future=[];index=j
            studio.note="切换至角度 "+String(angle+1)+" · 同期声保持连续"
        }catch{feedback(error.localizedDescription)}
    }
    func place(_ mode:Int){
        guard let asset=studio.source,studio.markOut>studio.markIn else{return}
        let s=asset.shot.piece(studio.markIn..<studio.markOut,fresh:true)
        let pos=mode==0 ? total:min(total,start+localFrame)
        guard !busy,s.frameCount<=90000 else{feedback("请选取不超过一小时的源片区间");return}
        let range=pos..<(mode==2 ? min(total,pos+s.frameCount):pos)
        studio.busy=true;studio.note="读取缩略图和声音波形…"
        deck.player.pause();studio.viewer.player.pause()
        DispatchQueue.global(qos:.userInitiated).async {
            let rich=StudioMedia.prepare(s)
            DispatchQueue.main.async {self.studio.busy=false;self.splice(range,rich)}
        }
    }
    func split(_ i:Int,_ frame:Int) {
        do {commit(try Magnetic.blade(shots,at:i,frame:frame),i+1)}
        catch {feedback(error.localizedDescription)}
    }
    func roll(_ n:Int) {
        do {commit(try Magnetic.roll(shots,before:index,shift:n),index)}
        catch {feedback(error.localizedDescription)}
    }
    func gap(_ x:CGFloat)->Int {
        var edge:CGFloat=0
        for i in shots.indices {
            let width=max(3,CGFloat(shots[i].duration*zoom))
            if x<edge+width/2 {return i}
            edge+=width
        }
        return shots.count
    }
    func deleteSelection(){
        let selected=railState.selection
        guard pro,!selected.isEmpty,let first=shots.firstIndex(where:{selected.contains($0.id)}) else{
            splice(start..<(start+active.frameCount));return
        }
        do{
            let next=try Magnetic.primary(shots){base in
                var result=base,end=total
                for shot in base.reversed(){
                    let start=end-shot.frameCount
                    if selected.contains(shot.id){result=try Magnetic.splice(result,start..<end,with:[])}
                    end=start
                }
                return result
            }
            commit(next,min(first,max(0,next.count-1)))
        }catch{feedback(error.localizedDescription)}
    }
    func moveSelection(_ selected:Set<UUID>,_ gap:Int){
        do {
            let next=try Magnetic.relocate(shots,selected,gap:gap)
            let to=next.firstIndex{selected.contains($0.id)} ?? 0
            if next != shots {commit(next,to)}
        }catch{feedback(error.localizedDescription)}
    }
    func moveConnected(_ i:Int,_ lane:Int,_ delta:Int,_ targetLane:Int){
        do {
            let next=try Magnetic.moveLayer(shots,index:i,lane:lane,delta:delta,destination:targetLane)
            let target=shots.prefix(i).reduce(0){$0+$1.frameCount}+delta
            var frame=0
            let to=next.firstIndex{s in frame+=s.frameCount;return frame>target} ?? 0
            commit(next,to)
        }catch{feedback(error.localizedDescription)}
    }
    func reorder(_ i:Int,_ j:Int) {
        let to=j>i ? j-1:j
        do {commit(try Magnetic.primary(shots){try Magnetic.move($0,from:i,to:to)},to)}
        catch {feedback(error.localizedDescription)}
    }
    func audioLane(_ index:Int)->some View {
        HStack(spacing:0) {
            ForEach(Magnetic.spans(shots,index:index),id:\.0) { piece in
                self.audioPart(piece)
            }
        }
    }
    func audioPart(_ part:(Int,Int,Int,Int))->some View {
        let s=shots[part.0],data=shots[part.0].currentSound
        let values:[UInt8]=(part.2..<(part.2+part.3)).map{ data?.bar($0) ?? 0 }
        return Peaks(levels:values).frame(width:CGFloat(part.3)*CGFloat(zoom)/25,height:43)
            .overlay(Group {if part.2==s.lead {Rectangle().fill(s.lead==0 ? Color.black:Color.yellow).frame(width:2)}},alignment:.leading)
    }
    var transitions:some View {
        VStack(alignment:.leading,spacing:6) {
            Text("镜前声音切点  ·  "+(active.lead==0 ? "同步" : String(format:"%@  %+d 帧",active.lead<0 ? "J":"L",active.lead))).bold()
            HStack {
                Button("J −5"){roll(active.lead-5)}
                Button("−1"){roll(active.lead-1)}
                Button("同步"){roll(0)}
                Button("+1"){roll(active.lead+1)}
                Button("L +5"){roll(active.lead+5)}
            }.controlSize(.small)
            Text("J 提前听到本镜，L 延续上镜原声").font(.caption).foregroundColor(T.sub)
        }.disabled(index==0 || active.locked==true)
    }
    var body:some View {
        VStack(spacing:0) {
            if pro {workSurface} else {
                HStack(spacing:1){browser.frame(width:245);monitor;inspector.frame(width:260)}
                Divider();timeline
            }
        }.onAppear {self.autoplay=pro;self.open(self.index)}.onDisappear {if !pro {self.deck.stop()}}
        .onReceive(deck.cursor.$index) { i in
            if self.pro,!self.deck.playing,let i=i,self.shots.indices.contains(i),self.selectionIndex != i {self.selectionIndex=i}
        }.onReceive(deck.$playing) { running in
            if !running && self.fullPlaybackInspector {self.fullPlaybackInspector=false}
            if !running,self.pro,let i=self.deck.following,self.shots.indices.contains(i),self.selectionIndex != i {self.selectionIndex=i}
        }
        .onReceive(NotificationCenter.default.publisher(for:.AVPlayerItemDidPlayToEndTime)) { note in
            if let item=note.object as? AVPlayerItem,item === self.deck.player.currentItem {
                self.deck.playing=false
                if !self.deck.continuous && self.autoplay && self.solo == nil && self.index+1<self.shots.count {
                    self.open(self.index+1,play:true)
                }
            }
        }
    }
    func strip<V:View>(_ v:V,_ height:CGFloat)->some View {
        GeometryReader { g in
            ScrollView(.horizontal,showsIndicators:false){v.fixedSize(horizontal:true,vertical:false).frame(minWidth:g.size.width,alignment:.leading)}
        }.frame(height:height).background(T.panelBG)
    }
    @ViewBuilder func contents(_ p:Pane)->some View {
        switch p {
        case .media,.rough,.story,.watch,.scope:AnyView(MainView(embeddedPage:p).environmentObject(vm))
        case .bin:PoolView(store:studio,text:$poolText,scope:$poolScope,scene:$poolScene,film:$film)
        case .list:ShotSlice(cursor:deck.cursor){browser}
        case .source:
            if live {ShotSlice(cursor:deck.cursor){wall}} else {SourceViewer(store:studio,player:studio.viewer,place:place)}
        case .program:
            if shots.isEmpty {
                VStack(spacing:12){
                    Text(studio.url==nil ? "开始剪辑":"空时间线").font(.title)
                    if studio.url==nil {
                        HStack {Button("新建工程"){studio.create()};Button("打开资源库"){studio.open()}}
                    }else{Text("选择源片并追加区间，或导入已有剪辑").foregroundColor(T.sub)}
                }
            }else{ShotSlice(cursor:deck.cursor){monitor}}
        case .line:
            VStack(spacing:0){
                HStack(spacing:2){
                    Picker("",selection:$trackTools){
                        Text("剪辑").tag(false);Text("轨道与修剪").tag(true)
                    }.labelsHidden().pickerStyle(SegmentedPickerStyle()).frame(width:162).padding(.leading,8)
                    if trackTools {ShotSlice(cursor:deck.cursor){strip(extraBar,36)}}else{strip(editBar,36)}
                }.background(T.panelBG)
                timeline
            }.disabled(studio.url==nil)
        default:
            ShotSlice(cursor:deck.cursor){
                if p == .inspect && deck.playing && !fullPlaybackInspector && shots.indices.contains(index) {
                    playbackInspector
                } else if shots.indices.contains(index) {inspectBody(Pane.right.firstIndex(of:p) ?? 0)}
                else {Text("选择时间线镜头").foregroundColor(T.sub)}
            }
        }
    }
    func unit(_ p:Pane,_ tabs:[Pane],_ floating:Bool)->some View {
        VStack(spacing:1){
            PanelHeader(tabs:tabs,current:p,floating:floating){q in dock.select(q)}
            GeometryReader { geo in
                let minimum:CGFloat=Pane.pages.contains(p) ? p.minimum.width:p == .line ? 905:p == .program ? 330:p == .source ? 255:210
                let minHeight:CGFloat=Pane.pages.contains(p) ? p.minimum.height:175
                if geo.size.width < minimum || geo.size.height < minHeight {
                    ScrollView([.vertical,.horizontal]){
                        contents(p).frame(width:max(minimum,geo.size.width),height:max(minHeight,geo.size.height))
                    }
                }else{contents(p).frame(width:geo.size.width,height:geo.size.height)}
            }.clipped()
        }.background(T.windowBG).clipped()
    }
    func surface(_ size:CGSize)->some View {
        var tiles=[LayoutNode.Tile](),bars=[LayoutNode.Bar]()
        dock.root.visible(dock.hidden,dock.focus)?.place(CGRect(origin:.zero,size:size),&tiles,&bars)
        return ZStack(alignment:.topLeading){
            Color.black
            ForEach(tiles){tile in
                unit(tile.group.active,tile.group.tabs,false)
                    .background(DockTarget(group:tile.id))
                    .frame(width:tile.rect.width,height:tile.rect.height)
                    .position(x:tile.rect.midX,y:tile.rect.midY)
            }
            ForEach(bars){bar in
                SplitGrip(horizontal:bar.row){delta in
                    let offset=(bar.row ? -delta:delta)/bar.length
                    dock.root=dock.root.resizing(bar.id,offset+bar.correction)
                }.frame(width:bar.rect.width,height:bar.rect.height)
                 .position(x:bar.rect.midX,y:bar.rect.midY)
            }
            if tiles.isEmpty {Button("召回所有面板"){dock.reset()}.position(x:size.width/2,y:size.height/2)}
        }
    }
    var workSurface:some View {
        VStack(spacing:0){
            strip(proBar.disabled(busy || studio.url==nil),38)
            GeometryReader {g in surface(g.size)}
            ForEach(Pane.allCases.filter{!Pane.pages.contains($0) && dock.floating.contains($0)}){p in
                FloatPane(pane:p,content:AnyView(unit(p,[p],true).background(StudioKeys(action:key)).environmentObject(vm).environmentObject(studio))).frame(width:0,height:0)
            }
        }.background(StudioKeys(action:key))
    }
    var proBar:some View {
        HStack(spacing:10){
            Picker("",selection:Binding(get:{studio.doc.current},set:{studio.switchLine($0)})){
                ForEach(studio.doc.lines.indices,id:\.self){i in Text(studio.doc.lines[i].name).tag(i)}
            }.labelsHidden().frame(maxWidth:260)
            Button("＋ 时间线"){studio.named(0)}
            Button("复制"){studio.named(1)}
            Button("改名"){studio.named(2)}
            Spacer()
            Text(cache.status=="审片缓存就绪" && !cache.matches(shots,studio.current.portrait) ? "":cache.status).lineLimit(1).frame(maxWidth:130)
            Button(cache.automatic ? "空闲渲染 ✓":"空闲渲染"){cache.automatic.toggle();cache.schedule(studio)}
            Button("后台代理"){
                let snapshot=shots
                cache.start(snapshot,studio.current.portrait,false){
                    if !deck.playing && deck.continuous && !deck.reviewing && studio.current.shots==snapshot,let i=deck.following {
                        let at=deck.position
                        deck.stop();deck.loadSequence(snapshot,index:i,at:at,play:false,portrait:studio.current.portrait)
                    }
                }
            }.disabled(cache.working || shots.isEmpty)
            if cache.working {Button("取消后台"){cache.cancel()}}
            if deck.reviewing || cache.matches(shots,studio.current.portrait) {
                Button(deck.reviewing ? "返回实时":"使用缓存"){
                    live=false
                    deck.toggleReview(cache.ready ?? URL(fileURLWithPath:"/"),shots:shots,portrait:studio.current.portrait)
                }.disabled(!deck.continuous || deck.monitorLane != nil)
            }else{
                Button("渲染缓存"){cache.start(shots,studio.current.portrait,true){}}.disabled(cache.working || shots.isEmpty)
            }
            Button(studio.current.portrait ? "竖屏 1080 × 1920":"横屏 1920 × 1080"){
                var doc=studio.doc;doc.lines[doc.current].portrait.toggle();if studio.install(doc){open(index,at:deck.position)}
            }.font(T.mono)
            Button(dock.hideSource ? "双监看":"隐藏源片"){dock.hideSource.toggle();if dock.hideSource{studio.viewer.player.pause()}}.disabled(dock.floating.contains(.source) || live)
            Button("检查器"){dock.hideInspector.toggle()}
        }.padding(.horizontal,14).frame(height:38).background(T.panelBG)
    }
    func key(_ input:UInt16,_ mods:NSEvent.ModifierFlags)->Bool {
        let action=TimelineKeys.shared.resolve(input,mods)
        let code=action?.code ?? input
        let flags=NSEvent.ModifierFlags(rawValue:action?.mods ?? mods.rawValue)
        if pro && code==53 && dock.focus != nil {dock.focus=nil;return true}
        guard pro,!busy,studio.url != nil,dock.page==nil || NSApp.keyWindow !== StudioWindow.shared.window else{return false}
        if action==nil && !(live && [18,19,20,21,23,22,26,28,25].contains(Int(code))){return false}
        if flags.isEmpty && code==1 {snapEnabled.toggle();return true}
        if flags == .command && code==6 {undo();return true}
        if flags == [.command,.shift] && code==6 {redo();return true}
        if flags == .command && code==11 && !shots.isEmpty {split(index,localFrame);return true}
        guard flags.isEmpty else{return false}
        if live,let angle=[UInt16(18),19,20,21,23,22,26,28,25].firstIndex(of:code) {liveAngle(angle);return true}
        if let source=studio.source {
            let k=max(0,min(source.frames-1,Int((studio.viewer.position*25).rounded())))
            switch code {
            case 34:studio.markIn=k;if k>=studio.markOut {studio.markOut=source.frames};return true
            case 31:studio.markOut=k+1;if k<studio.markIn {studio.markIn=0};return true
            case 12:attach();return true
            case 14:place(0);return true
            case 13:place(1);return true
            case 2:place(2);return true
            default:break
            }
        }
        guard !shots.isEmpty else{return false}
        switch code {
        case 38,40,37:
            studio.viewer.player.pause()
            deck.shuttle(code==40 ? 0:code==37 ? 1:-1)
        case 0:blade=false
        case 11:blade=true
        case 51:deleteSelection()
        case 49:studio.viewer.player.pause();deck.toggle(active.duration)
        case 123:step(-1)
        case 124:step(1)
        case 126:open(index-1)
        case 125:open(index+1)
        default:return false
        }
        return true
    }
    func step(_ delta:Int) {
        deck.player.pause()
        let k=localFrame+delta
        if k<0 && index>0 {open(index-1,at:shots[index-1].duration-0.04)}
        else if k>=active.frameCount && index+1<shots.count {open(index+1)}
        else {deck.seek(max(0,min(active.duration-0.04,Double(k)/25)))}
    }
    var extraBar:some View {
        HStack(spacing:6) {
            Picker("",selection:$connection) {ForEach(lanes,id:\.self){n in Text((n>0 ? "V":"A")+String(abs(n))).tag(n)}}.labelsHidden().frame(width:110)
            Button("+V"){videoMax=max(videoMax,usedLanes.first ?? 2)+1;connection=videoMax}
            Button("+A"){audioMax=max(audioMax,-(usedLanes.last ?? -2))+1;connection = -audioMax}
            Button("自动空轨"){
                guard let src=studio.source else{return}
                let lane=connection>0 ? 2 : -2
                var v=lane,t=0,used=Set<Int>()
                let lo=start+localFrame,hi=lo+studio.markOut-studio.markIn
                for s in shots{
                    if t<hi && t+s.frameCount>lo{used.formUnion((s.layers ?? []).map{$0.lane})}
                    t+=s.frameCount
                }
                while used.contains(v){v+=lane>0 ? 1 : -1}
                do{
                    let clip=src.shot.piece(studio.markIn..<studio.markOut,fresh:true)
                    let next=try Magnetic.attach(shots,at:lo,source:clip,lane:v)
                    connection=v;commit(next,index+(localFrame>0 ? 1:0))
                }catch{feedback(error.localizedDescription)}
            }.disabled(studio.source==nil || studio.markOut<=studio.markIn || shots.isEmpty)
            Button("连接 Q"){attach()}.disabled(studio.source==nil || shots.isEmpty)
            Divider()
            Picker("",selection:$trimMode) {
                ForEach(TrimMode.allCases,id:\.self){mode in Text(mode.rawValue).tag(mode)}
            }.labelsHidden().frame(width:110)
            ForEach([-5,-1,1,5],id:\.self) {step in Button(String(format:"%+d",step)){trim(step)}.disabled(shots.isEmpty)}
            Divider()
            Button(live ? "结束切机":"机位墙"){studio.viewer.player.pause();live.toggle()}.foregroundColor(live ? Color.yellow:T.text).disabled(!deck.continuous || deck.reviewing)
            if live {
                ForEach(Array(active.videoChoices.enumerated()),id:\.offset){i,o in
                    Button(String(i+1)+" · "+String(o.name.prefix(8))){liveAngle(i)}.foregroundColor(o==active.currentVideo ? .yellow:T.text)
                }
            }
            Spacer()
            Text(deck.reviewing ? "缓存审片 · 25 fps":deck.continuous ? "整轨预载 · 25 fps":"逐镜预览").foregroundColor(T.sub)
        }.padding(.horizontal,14).frame(height:34).background(T.panelBG).disabled(busy)
    }
    var editBar:some View {
        HStack(spacing:8) {
            Button("复制镜头"){copied=active}.disabled(shots.isEmpty)
            Button("粘贴"){if var s=copied{s.id=UUID();s.locked=false;let pos=start+localFrame;splice(pos..<pos,s)}}.disabled(copied==nil || copied?.detached==true)
            Button("波纹删除"){deleteSelection()}.disabled(shots.isEmpty)
            Divider()
            ClockSlice(clock:deck.clock){ Button("裁至入点"){splice(start..<(start+localFrame))}.disabled(shots.isEmpty || localFrame==0) }
            ClockSlice(clock:deck.clock){ Button("裁至出点"){if localFrame+1<active.frameCount {splice((start+localFrame+1)..<(start+active.frameCount))}}.disabled(shots.isEmpty || localFrame>=active.frameCount-1) }
            Spacer()
            Button("−1 帧"){step(-1)}.disabled(shots.isEmpty)
            ClockSlice(clock:deck.clock){ Text(clockCode(start+localFrame)).font(T.mono).foregroundColor(.yellow) }
            Button("＋1 帧"){step(1)}.disabled(shots.isEmpty)
        }.disabled(busy).padding(.horizontal,14).frame(height:36).background(T.panelBG)
    }
    var browser:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("镜头浏览器").bold()
                Spacer()
                Text("\(shots.count) 个镜头").foregroundColor(T.sub)
            }.padding(.top,12)
            TextField("搜索人物、场次、台词",text:$filter)
            ScrollView {
                VStack(spacing:4) {
                    ForEach(shots.indices,id:\.self) { i in
                        if self.filter.isEmpty || ((self.shots[i].role ?? "")+self.shots[i].description+self.shots[i].assetName).localizedCaseInsensitiveContains(self.filter) {
                            self.browserRow(i)
                        }
                    }
                }.padding(.bottom,10)
            }
        }.padding(.horizontal,10).background(T.panelBG)
    }
    func browserRow(_ i:Int)->some View {
        let s=shots[i]
        return Button(action:{self.open(i)}) {
            HStack(spacing:9) {
                Strip(source:s.currentVideo).frame(width:78,height:50).clipped().cornerRadius(4)
                VStack(alignment:.leading,spacing:4) {
                    Text(s.role ?? s.assetName).lineLimit(1).font(.system(size:12,weight:.medium))
                    Text(s.description).lineLimit(1).foregroundColor(T.sub).font(.system(size:11))
                    Text(String(format:"%02d · %.2f s",i+1,s.duration)).font(T.mono).lineLimit(1).foregroundColor(T.accent)
                }
                Spacer(minLength:0)
            }.padding(5).background(RoundedRectangle(cornerRadius:5).fill(i==index ? T.accent.opacity(0.21):Color.black.opacity(0.11)))
        }.buttonStyle(PlainButtonStyle())
    }
    var programName:String {
        if let layer=active.layers?.first(where:{$0.lane==2}) {
            return "V2 · "+String((layer.path as NSString).lastPathComponent.prefix(12))
        }
        return active.currentVideo?.name ?? active.assetName
    }
    var monitor:some View {
        VStack(spacing:0) {
            HStack {
                Text(pro ? "节目":"监看器").bold()
                Toggle("连播",isOn:Binding(get:{autoplay},set:{enabled in autoplay=enabled;live=false;open(index,at:deck.position)})).font(.caption)
                Spacer()
                Text(live ? "同步角度 "+String(active.videoChoices.count):(compare == nil ? "节目输出" : "双机位同步")).foregroundColor(T.accent)
                if let lane=deck.monitorLane {Button("独听 A"+String(-lane)+" ×"){_=deck.remix(shots)}}
                Text("25 fps").font(T.mono)
            }.padding(12).background(T.panelBG)
            HStack {
                Text("当前  "+programName).lineLimit(1).frame(maxWidth:.infinity)
                if let c=compare {Text("对照  "+c.name).frame(maxWidth:.infinity)}
            }.font(T.mono).foregroundColor(T.sub).padding(7)
            ZStack {
                PreviewSurface(player:deck.player)
                if !deck.message.isEmpty {Text(deck.message).padding(8).background(T.panelBG).cornerRadius(6)}
            }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.black)
            ClockSlice(clock:deck.clock){ Slider(value:Binding(get:{min(self.active.duration,self.deck.position)},set:{self.deck.seek($0)}),in:0...max(0.04,active.duration),step:0.04).padding(.horizontal,12) }
            HStack(spacing:5) {
                ClockSlice(clock:deck.clock){ Text(clockCode(start+localFrame)).font(.system(size:16,weight:.medium,design:.monospaced)) }
                Spacer()
                Button("上一镜"){open(index-1)}.disabled(index==0)
                Button(deck.playing ? "暂停":"播放"){if pro {studio.viewer.player.pause()};deck.toggle(active.duration)}.disabled(!deck.message.isEmpty)
                Button("下一镜"){open(index+1)}.disabled(index+1>=shots.count)
                Spacer()
                if !pro {Text(clockCode(total)).font(T.mono).foregroundColor(T.sub)}
            }.padding(.horizontal,12).padding(.vertical,9)
        }.background(Color.black.opacity(0.8))
    }
    var inspector:some View {inspectBody(panel)}
    // Keep a fixed view hierarchy during playback. Editing tools remain opt-in
    // while running and return on pause, including in a floating inspector.
    var playbackInspector:some View {
        let shot=active
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("播放检查").bold().foregroundColor(T.accent)
                Spacer()
                Text(String(index+1)+" / "+String(shots.count)).font(T.mono)
            }
            Text(shot.role ?? "镜头").bold().lineLimit(1)
            Text(shot.description.components(separatedBy:" · 识别").first ?? "")
                .lineLimit(4).frame(height:70,alignment:.topLeading)
            Divider()
            Text("画面").font(.caption).foregroundColor(T.sub)
            Text(programName).font(T.mono).lineLimit(1).truncationMode(.middle)
            Text("声音").font(.caption).foregroundColor(T.sub)
            Text(shot.audioPath.map{($0 as NSString).lastPathComponent} ?? "无主声轨")
                .font(T.mono).lineLimit(1).truncationMode(.middle)
            Text("镜头时长  "+clockCode(shot.frameCount)).font(T.mono)
            Button("显示完整检查器"){fullPlaybackInspector=true}
            Spacer(minLength:0)
        }.padding(12).background(T.panelBG)
    }
    func inspectBody(_ tab:Int)->some View {
        VStack(spacing:8) {
            if !pro {Picker("",selection:$panel) {
                Text("检查").tag(0);Text("声纹").tag(1);if pro {Text("混音").tag(2);Text("审片").tag(3)}
            }.labelsHidden().pickerStyle(SegmentedPickerStyle()).padding(.top,10)}
            ScrollView {
                if tab==2 {mixer} else if tab==3 {reviewList} else if tab==1 {
                    VoiceRoles(file:active.bankFile ?? "").id(active.bankFile).disabled(busy)
                } else {
                    VStack(alignment:.leading,spacing:10) {
                        HStack {
                            Text(active.role ?? "镜头").bold()
                            Spacer()
                            if pro {Button(active.locked == true ? "解锁":"锁定"){var next=shots;next[index].locked=active.locked != true;commit(next,index,deck.position)}}
                            else {Button("编辑"){vm.openStoryboardEdit(active.id)}}
                        }
                        if pro {
                            HStack{
                                Button("表演对比"){deck.player.pause();studio.viewer.player.pause();takeSheet=true}
                                    .disabled((active.takes319 ?? []).count<2)
                                    .sheet(isPresented:$takeSheet){
                                        TakeBoard319(takes:active.takes319 ?? [],title:active.description,onReplace:replacePerformance)
                                    }
                                Button("AI 局部返修"){repair319()}.disabled(busy || active.locked==true || active.videoChoices.count<2)
                            }
                        }
                        Text(active.description.components(separatedBy:" · 识别").first ?? "").font(.system(size:13)).lineLimit(4).fixedSize(horizontal:false,vertical:true)
                        Divider()
                        if pro {
                            ForEach(active.layers ?? [],id:\.lane) { layer in
                                HStack {
                                    Text(layer.title).foregroundColor(.yellow)
                                    Text(String((layer.path as NSString).lastPathComponent.prefix(9))).font(T.mono)
                                    Button("移除") {
                                        var next=shots
                                        next[index].layers?.removeAll{$0.lane==layer.lane}
                                        commit(next,index,deck.position)
                                    }.disabled(active.locked==true)
                                }
                                ClockSlice(clock:deck.clock){ layerTools(layer) }
                            }
                        }
                        transitions
                        Divider()
                        Text("画面  ·  \(active.videoChoices.count) 个来源").foregroundColor(T.accent).bold()
                        ForEach(active.videoChoices,id:\.self) { o in self.pictureRow(o) }
                        Divider()
                        Text("同期声  ·  \(active.soundChoices.count) 条").foregroundColor(Color.green).bold()
                        ForEach(active.soundChoices,id:\.self) { o in self.trackRow(o) }
                        if active.editSources == nil {Text("本镜头没有同步索引，重新整集粗剪可生成。").foregroundColor(T.sub)}
                        if active.locked == true {Text("已锁定，请先解锁。").foregroundColor(T.orange)}
                    }.frame(maxWidth:.infinity,alignment:.leading).disabled(busy)
                }
            }
        }.padding(.horizontal,12).background(T.panelBG)
    }
    func pictureRow(_ o:EditSource)->some View {
        let used=o==active.currentVideo
        return HStack {
            Text(o.name).lineLimit(1).font(T.mono)
            Spacer()
            if used {Text("当前画面").foregroundColor(T.accent)}
            else {
                Button("对照"){autoplay=false;live=false;compare=o;deck.load(active,other:o,listen:solo,at:deck.position,sequence:shots,index:index,portrait:pro ? studio.current.portrait:vm.portraitCut)}
                Button("换镜"){change(o,picture:true)}.disabled(active.locked==true)
            }
        }
    }
    func trackRow(_ o:EditSource)->some View {
        let used=o==active.currentSound
        return VStack(alignment:.leading,spacing:5) {
            HStack {
                Text(o.name).lineLimit(1).font(T.mono)
                Spacer()
                Button(solo==o ? "还原":"试听"){
                    let target=solo==o ? nil:o
                    autoplay=false;live=false;solo=target
                    deck.load(active,other:compare,listen:target,at:deck.position>=active.duration-0.1 ? 0:deck.position,play:true,sequence:shots,index:index,portrait:pro ? studio.current.portrait:vm.portraitCut)
                }
                if used {Text("当前").foregroundColor(.green)}
                else {Button("换轨"){change(o,picture:false)}.disabled(active.locked==true)}
            }
            Peaks(levels:o.levels ?? []).frame(height:29).cornerRadius(3)
        }
    }
    var timeline:some View {
        VStack(spacing:0) {
            HStack {
                if !pro {Text("时间线").bold()}
                Text("\(shots.count) 镜  /  "+clockCode(total)).font(T.mono).foregroundColor(T.sub)
                if !pro {
                    Button("另存工程"){vm.saveProject()}.disabled(busy)
                    Button("FCPXML"){vm.exportXML()}.disabled(busy)
                }
                Button(blade ? "退出刀片":"刀片"){blade.toggle()}.foregroundColor(blade ? .yellow:T.text)
                ClockSlice(clock:deck.clock){ Button("切开"){split(index,localFrame)}.disabled(shots.isEmpty || localFrame==0 || localFrame==active.frameCount || busy) }
                Button("撤销"){undo()}.disabled(history.isEmpty || busy)
                Spacer()
                Button("重做"){redo()}.disabled(future.isEmpty || busy)
                if pro {
                    Button(snapEnabled ? "吸附 ✓":"吸附"){snapEnabled.toggle()}
                    Button("快捷键…"){TimelineKeys.shared.edit()}
                }

                Text("缩放")
                Slider(value:$zoom,in:2...300).frame(width:128)
            }.padding(.horizontal,14).frame(height:38).background(T.panelBG)
            if pro {TimelineRail(editor:self).clipped().frame(maxWidth:.infinity,maxHeight:.infinity)} else if #available(macOS 11,*) {
                ScrollViewReader { proxy in
                    rail.onChange(of:index) { i in
                        proxy.scrollTo(i,anchor:.center)
                    }
                }
            } else {rail}
        }.background(T.windowBG)
    }
    var hasLayers:Bool {shots.contains{!($0.layers ?? []).isEmpty}}
    func band(_ i:Int,_ s:StoryboardShot,_ lane:Int,_ width:CGFloat)->some View {
        let l=s.layers?.first{$0.lane==lane}
        return Text(l.map{ $0.title+" "+($0.path as NSString).lastPathComponent } ?? "").font(.system(size:10)).lineLimit(1)
            .frame(width:width,height:16,alignment:.leading)
            .background(l==nil ? Color.black.opacity(0.15):(lane<0 ? Color.green.opacity(0.45):Color.purple.opacity(0.74)))
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance:5).onEnded{g in
                guard l != nil else{return}
                let delta=Int((Double(g.translation.width)*25/self.zoom).rounded())
                let pos=self.shots.prefix(i).reduce(0){$0+$1.frameCount}+delta
                do {
                    let next=try Magnetic.moveLayer(self.shots,index:i,lane:lane,delta:delta)
                    var t=0
                    let focus=next.firstIndex{c in defer{t+=c.frameCount};return t==pos} ?? i
                    self.commit(next,focus)
                }catch{self.feedback(error.localizedDescription)}
            },including:l==nil ? .none:.all)
    }
    var rail:some View {
            ScrollView([.horizontal,.vertical],showsIndicators:true) {
                HStack(spacing:0) {
                    ForEach(shots.indices,id:\.self) { i in self.block(i).id(i) }
                }.coordinateSpace(name:"magnetic").padding(.horizontal,8)
            }.frame(maxHeight:pro ? .infinity:min(275,164+CGFloat(usedLanes.count)*16))
    }
    func block(_ i:Int)->some View {
        let s=shots[i], w=max(3,CGFloat(s.duration*zoom))
        let time=shots.prefix(i).reduce(0){$0+$1.frameCount}
        let clip=VStack(alignment:.leading,spacing:2) {
            Text(w>67 ? clockCode(time):"│").font(.system(size:10,design:.monospaced)).foregroundColor(T.sub).lineLimit(1).frame(height:20)
            VStack(spacing:0) {
                ForEach(usedLanes.filter{$0>0},id:\.self){n in band(i,s,n,w-2)}
                Strip(source:s.currentVideo).frame(width:w-2,height:55).clipped()
                Text(s.role ?? s.assetName).font(.system(size:10)).lineLimit(1).padding(.horizontal,3).frame(width:w-2,height:19,alignment:.leading).background(Color(red:0.14,green:0.32,blue:0.59))
                audioLane(i).frame(width:w,height:43).clipped()
                ForEach(usedLanes.filter{$0<0},id:\.self){n in band(i,s,n,w-2)}
            }.cornerRadius(4).overlay(RoundedRectangle(cornerRadius:4).stroke(i==index ? Color.yellow:Color.clear,lineWidth:2))
        }.frame(width:w).clipped()
        let decorated=clip.overlay(Group {
            if i==index {Rectangle().fill(Color.red).frame(width:2,height:145+CGFloat(usedLanes.count)*16).offset(x:w*(CGFloat(self.localFrame)/CGFloat(max(1,s.frameCount))-0.5))}
        }).opacity(dragging==i ? 0.5:1)
        .overlay(Group { if insertion==i {Rectangle().fill(Color.yellow).frame(width:3)} },alignment:.leading)
        .overlay(Group { if insertion==i+1 && i==shots.count-1 {Rectangle().fill(Color.yellow).frame(width:3)} },alignment:.trailing)
        return decorated.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("magnetic"))
            .onChanged { value in
                if !self.blade && abs(value.translation.width)>5 {
                    self.dragging=i
                    self.insertion=self.gap(value.location.x)
                }
            }.onEnded { value in
                defer {self.dragging=nil;self.insertion=nil}
                if let j=self.insertion {self.reorder(i,j);return}
                let left=self.shots.prefix(i).reduce(CGFloat(0)){$0+max(3,CGFloat($1.duration*self.zoom))}
                let seconds=max(0,min(s.duration,Double((value.location.x-left)/w)*s.duration))
                if self.blade {self.split(i,Int((seconds*25).rounded()))}
                else if i==self.index {self.deck.seek(seconds)} else {self.open(i,at:seconds)}
            }).disabled(busy)
    }
}
