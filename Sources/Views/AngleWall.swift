import SwiftUI
import AVFoundation

struct AngleScreen:NSViewRepresentable {
    let source:EditSource
    let count:Int
    let vertical:Bool
    let seconds:Double
    let running:Bool
    final class Screen:NSView {
        let av=AVPlayer()
        var identity=""
        var at=0.0
        var run=false
        var seeking=false
        override init(frame:NSRect){
            super.init(frame:frame)
            av.isMuted=true;av.automaticallyWaitsToMinimizeStalling=false
            wantsLayer=true;layer=AVPlayerLayer(player:av)
        }
        required init?(coder:NSCoder){fatalError()}
        func sync(){
            guard av.currentItem != nil,!seeking else{return}
            let delta=abs(av.currentTime().seconds-at)
            if delta>(run ? 0.105:0.019) || !av.currentTime().seconds.isFinite {
                seeking=true
                av.seek(to:CMTime(seconds:at,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero){[weak self] _ in
                    self?.seeking=false
                    if self?.run==true {self?.av.play()}
                }
            }
            if run && av.rate==0 {av.play()} else if !run && av.rate != 0 {av.pause()}
        }
    }
    func makeNSView(context:Context)->Screen {Screen(frame:.zero)}
    func updateNSView(_ view:Screen,context:Context){
        view.at=min(max(0,seconds),Double(count-1)/25);view.run=running
        let id=source.path+"#"+String(source.frame)+"#"+String(count)+String(vertical)
        if view.identity==id {view.sync();return}
        view.identity=id;view.av.replaceCurrentItem(with:nil)
        DispatchQueue.global(qos:.userInitiated).async{
            var shot=StoryboardShot()
            shot.assetPath=source.path;shot.sourceStart=Double(source.frame)/25;shot.duration=Double(count)/25
            guard let engine=try? SequencePlayer([shot],portrait:vertical,angles:false,sound:false),let item=try? engine.item([shot]) else{return}
            DispatchQueue.main.async{
                guard view.identity==id else{return}
                view.av.replaceCurrentItem(with:item);view.sync()
            }
        }
    }
    static func dismantleNSView(_ view:Screen,coordinator:()){view.identity="";view.run=false;view.av.pause();view.av.replaceCurrentItem(with:nil)}
}

extension EditDesk {
    var wall:some View {
        let choices=active.videoChoices
        let cols=choices.count>4 ? 3:2
        return VStack(spacing:4){
            HStack{
                Text("多机位监看").bold()
                Spacer()
                Text("点击切机 · 同期声锁定").foregroundColor(T.sub)
            }.padding(8)
            if choices.isEmpty {Text("本段没有同步角度")}
            ForEach(0..<((choices.count+cols-1)/cols),id:\.self){row in
                HStack(spacing:4){
                    ForEach(0..<cols,id:\.self){col in
                        if choices.indices.contains(row*cols+col){
                            self.angleTile(choices[row*cols+col],row*cols+col)
                        }
                    }
                }
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.black)
    }
    func angleTile(_ o:EditSource,_ i:Int)->some View {
        let selected=(active.layers?.filter{$0.lane==2}.first?.path ?? active.assetPath)==o.path
        return VStack(spacing:0){
            ClockSlice(clock:deck.clock){ AngleScreen(source:o,count:active.frameCount,vertical:studio.current.portrait,seconds:deck.position,running:deck.playing) }
                .frame(maxWidth:.infinity,maxHeight:.infinity).allowsHitTesting(false)
            Text(String(i+1)+"   "+String(o.name.prefix(8))+(selected ? "  ●":"")).font(T.mono).padding(7)
        }.foregroundColor(selected ? Color.yellow:T.text).border(selected ? Color.yellow:T.sub,width:selected ? 2:1)
        .contentShape(Rectangle()).onTapGesture {self.liveAngle(i)}
    }
}
