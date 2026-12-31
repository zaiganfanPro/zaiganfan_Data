import SwiftUI
struct MixChannel:View {
    let shot:StoryboardShot
    let lane:Int
    let solo:Bool
    let all:Bool
    let update:(Double)->Void
    let listen:()->Void
    @State private var measured:MixLevel?
    @State private var failure=""
    @State private var processing=false
    @State private var dragging:Double?
    var value:Double {lane == -1 ? (shot.productionGain ?? 1):(shot.layers?.first(where:{$0.lane==lane})?.gain ?? 0)}
    func db(_ level:Double)->String {level>0.00001 ? String(format:"%.1f",20*log10(level)):"−∞"}
    func measure(){
        let source=shot
        processing=true
        DispatchQueue.global(qos:.utility).async {
            do {
                let result=try MixLevel.read(source,lane)
                DispatchQueue.main.async{self.measured=result;self.processing=false}
            }catch{DispatchQueue.main.async{self.failure=error.localizedDescription;self.processing=false}}
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:7){
            HStack{
                Text("A"+String(-lane)+(lane == -1 ? " · 同期声":" · 连接音频")).bold()
                Spacer()
                Text(db(dragging ?? value)+" dB").font(T.mono)
            }
            Slider(value:Binding(get:{dragging ?? value},set:{dragging=$0}),in:0...1,onEditingChanged:{editing in
                if !editing,let v=dragging {update(v);dragging=nil}
            })
            HStack{
                Button(solo ? "退出独听":"独听"){listen()}.foregroundColor(solo ? .yellow:T.text)
                Button("静音"){update(0)}
                Button("0 dB"){update(1)}
            }
            HStack{
                Button(processing ? "测量中":"测电平"){measure()}.disabled(processing)
                if let m=measured {
                    Button("均方根 −20 dBFS"){update(m.suggested)}.disabled(all || m.rms<0.0001)
                }
            }
            if let m=measured {
                Text("峰值 "+db(m.peak*value)+"   RMS "+db(m.rms*value)+" dBFS").font(.caption)
                GeometryReader{g in
                    ZStack(alignment:.leading){
                        Color.black
                        Rectangle().fill(m.peak*value>0.89 ? Color.orange:Color.green)
                            .frame(width:g.size.width*CGFloat(min(1,m.peak*value)))
                    }
                }.frame(height:5)
            }
            if !failure.isEmpty {Text(failure).font(.caption)}
        }.padding(8).background(T.panelBG).cornerRadius(5)
    }
}
