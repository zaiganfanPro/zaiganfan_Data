import SwiftUI
import AppKit
import Combine

struct ScopeReading {
    static let executable = "/Applications/SiliconScope.app/Contents/MacOS/sscope-cli"
    let raw: String
    let date = Date()
    var sample: String { raw.components(separatedBy:"\n").last(where:{$0.hasPrefix("#")}) ?? "" }
    func extract(_ pattern:String, from text:String? = nil) -> String {
        let s = text ?? sample
        guard let re = try? NSRegularExpression(pattern:pattern),
              let m = re.firstMatch(in:s,range:NSRange(s.startIndex...,in:s)),
              let r = Range(m.range(at:1),in:s) else { return "—" }
        return String(s[r])
    }
    var metrics:[String] {
        [extract(#"E\s+(\d+%)"#),extract(#"P\s+(\d+%)"#),extract(#"GPU\s+(\d+%)"#),
         extract(#"MEM .*?\((\d+%)\)"#),extract(#"CPU (\d+°C)"#),extract(#"total ([\d.]+ GB/s)"#)]
    }
    static func read() -> ScopeReading {
        let task=Process(), pipe=Pipe()
        task.executableURL=URL(fileURLWithPath:executable)
        task.standardOutput=pipe
        task.standardError=pipe
        do {
            try task.run()
            DispatchQueue.global().asyncAfter(deadline:.now()+18) { if task.isRunning { task.terminate() } }
            let data=pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            return ScopeReading(raw:String(decoding:data,as:UTF8.self))
        } catch { return ScopeReading(raw:"请在应用程序目录安装包含 sscope-cli 的 SiliconScope。") }
    }
}

final class ScopeMonitor: ObservableObject {
    @Published var history:[ScopeReading]=[]
    @Published var busy=false
    func refresh() {
        if busy {return}
        busy=true
        DispatchQueue.global(qos:.utility).async {
            let reading=ScopeReading.read()
            DispatchQueue.main.async {
                self.history=Array((self.history+[reading]).suffix(120))
                self.busy=false
            }
        }
    }
    func export() {
        let panel=NSSavePanel()
        panel.nameFieldStringValue="镜序 Studio-性能.csv"
        guard panel.runModal() == .OK, let url=panel.url else {return}
        let fmt=ISO8601DateFormatter()
        let lines=history.map { ([fmt.string(from:$0.date)]+$0.metrics).joined(separator:",") }
        do {try ("时间,能效核,性能核,GPU,内存,温度,带宽\n"+lines.joined(separator:"\n")).write(to:url,atomically:true,encoding:.utf8)}
        catch {NSAlert(error:error).runModal()}
    }
}

struct ScopePanel: View {
    @ObservedObject var monitor:ScopeMonitor
    @State private var live=true
    let names=["能效核","性能核","GPU","内存","CPU 温度","总带宽"]
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("本机性能").font(.title)
                Text("SiliconScope").foregroundColor(T.sub)
                Spacer()
                Toggle("自动刷新",isOn:$live)
                Button(monitor.busy ? "采样中…" : "刷新") { monitor.refresh() }.disabled(monitor.busy)
                Button("导出 CSV") { monitor.export() }.disabled(monitor.history.isEmpty)
                Button("打开完整应用") { NSWorkspace.shared.open(URL(fileURLWithPath:"/Applications/SiliconScope.app")) }
            }
            if let current=monitor.history.last {
                HStack {
                    ForEach(0..<6,id: \.self) { i in
                        VStack(alignment:.leading,spacing:6) {
                            Text(self.names[i]).foregroundColor(T.sub)
                            Text(current.metrics[i]).font(.system(size:19,weight:.semibold,design:.monospaced))
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(10).background(RoundedRectangle(cornerRadius:8).fill(T.panelBG))
                    }
                }
                HStack {
                    Text("GPU").foregroundColor(T.blue)
                    Text("内存").foregroundColor(T.orange)
                    Spacer()
                    Text("最近 \(monitor.history.count) 次 · 每 10 秒采样 · 缺失项显示 —").foregroundColor(T.sub)
                }
                GeometryReader { geo in
                    ZStack {
                        ForEach([2,3],id: \.self) { i in
                            Path { path in
                                var pen=false
                                for (k,s) in self.monitor.history.enumerated() {
                                    guard let v=Double(s.metrics[i].replacingOccurrences(of:"%",with:"")) else {pen=false;continue}
                                    let p=CGPoint(x:geo.size.width*CGFloat(k)/CGFloat(max(1,self.monitor.history.count-1)),y:geo.size.height*(1-CGFloat(v)/100))
                                    if pen {path.addLine(to:p)} else {path.move(to:p)}
                                    pen=true
                                }
                            }.stroke(i==2 ? T.blue : T.orange,lineWidth:2)
                        }
                    }
                }.frame(height:80).background(T.panelBG)
                Text("模型容量估计 · 功耗与散热 · 进程 · AI 运行时").bold()
                ScrollView { Text(current.raw).font(T.mono).frame(maxWidth:.infinity,alignment:.leading).padding(12) }.background(T.panelBG)
            } else {
                Text("正在采集 3 组本机数据，大约需要 6 秒…").foregroundColor(T.sub)
                Spacer()
            }
        }.padding(20).frame(minWidth:840,minHeight:540)
        .onAppear { self.monitor.refresh() }
        .onReceive(Timer.publish(every:10,on:.main,in:.common).autoconnect()) { _ in
            if self.live { self.monitor.refresh() }
        }
    }
}
