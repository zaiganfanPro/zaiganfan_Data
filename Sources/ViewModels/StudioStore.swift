import AppKit
import AVFoundation
import SwiftUI

@MainActor final class StudioStore:ObservableObject {
    @Published var doc=StudioLibrary(name:"未命名工程"){didSet{ProxyCache.shared.schedule(self)}}
    @Published var url:URL?
    @Published var note="新建工程或打开资源库"
    @Published var busy=false
    @Published var generation=UUID()
    @Published var source:PoolClip?
    @Published var markIn=0
    @Published var markOut=0
    let viewer=TimelinePreview()
    let program=TimelinePreview(isolatedClock:true)
    var renderer:CutRenderer?
    var current:StudioLine {doc.active}
    var recent:URL? {UserDefaults.standard.url(forKey:"StudioRecentLibrary")}
    func error(_ e:Error){note=e.localizedDescription;NSSound.beep()}
    @discardableResult func install(_ next:StudioLibrary,_ dest:URL?=nil,reset:Bool=false)->Bool {
        guard let file=dest ?? url else {note="请先新建或打开工程";return false}
        do {
            try next.write(file)
            activate(next,file,reset)
            return true
        }catch{self.error(error);return false}
    }
    func activate(_ next:StudioLibrary,_ file:URL,_ reset:Bool) {
        if reset {
            program.stop();program.clearMedia();viewer.stop();source=nil
            generation=UUID()
        }
        doc=next;url=file;note="已保存"
        UserDefaults.standard.set(file,forKey:"StudioRecentLibrary")
    }
    func load(_ file:URL) {
        guard !busy else{return}
        do {activate(try StudioLibrary.read(file),file,true)}
        catch{self.error(error)}
    }
    func create(_ copy:Bool=false) {
        let panel=NSSavePanel();panel.allowedFileTypes=["jingxulibrary"]
        panel.nameFieldStringValue=(copy ? doc.name+" 副本":"新建工程")+".jingxulibrary"
        guard panel.runModal() == .OK,let file=panel.url else{return}
        var project=copy ? doc:StudioLibrary(name:"")
        project.name=file.deletingPathExtension().lastPathComponent
        install(project,file,reset:true)
    }
    func open() {
        let panel=NSOpenPanel();panel.allowedFileTypes=["jingxulibrary"]
        if panel.runModal() == .OK,let u=panel.url {load(u)}
    }
    func switchLine(_ i:Int) {
        guard i != doc.current,doc.lines.indices.contains(i),!busy else{return}
        var next=doc;next.current=i;install(next,reset:true)
    }
    func addLine(_ line:StudioLine,media:[PoolClip]=[]) {
        var next=doc
        var seen=Set(next.media.map{$0.path})
        next.media+=media.filter{seen.insert($0.path).inserted}
        next.lines.append(line);next.current=next.lines.count-1;install(next,reset:true)
    }
    func named(_ mode:Int) {
        let alert=NSAlert();alert.messageText=["新建时间线","复制时间线","重命名时间线"][mode]
        let field=NSTextField(frame:NSRect(x:0,y:0,width:300,height:28))
        field.stringValue=mode==0 ? "时间线 \(doc.lines.count+1)":current.name+(mode==1 ? " 副本":"")
        alert.accessoryView=field;alert.window.initialFirstResponder=field
        alert.addButton(withTitle:"确定");alert.addButton(withTitle:"取消")
        guard alert.runModal() == .alertFirstButtonReturn else{return}
        let name=field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,!doc.lines.enumerated().contains(where:{ $0.element.name==name && (mode != 2 || $0.offset != doc.current) }) else {note="名称为空或重复";return}
        if mode==2 {var next=doc;next.lines[next.current].name=name;install(next)}
        else {addLine(StudioLine(name:name,portrait:current.portrait,shots:mode==1 ? current.shots:[]))}
    }
    func select(_ asset:PoolClip,at:Double=0) {
        source=asset;markIn=0;markOut=asset.frames
        viewer.load(asset.shot,other:nil,at:at)
    }
    func imported(_ urls:[URL],line:StudioLine?=nil) {
        let existing=Set(doc.media.map{$0.path})
        busy=true;note="正在读取素材…"
        DispatchQueue.global(qos:.userInitiated).async {
            let files=FileImportService.collect(urls:urls).filter{$0.kind == .video && !existing.contains($0.url.path)}
            let added=files.compactMap{PoolClip.inspect($0.url.path)}
            DispatchQueue.main.async {
                self.busy=false
                if let line=line {self.addLine(line,media:added)}
                else {var next=self.doc;next.media+=added
                    if self.install(next) {self.note="新增 \(added.count) 条视频 · 不可读 \(files.count-added.count)";if let first=added.first {self.select(first)}}
                }
            }
        }
    }
    func pick(_ line:Bool) {
        let panel=NSOpenPanel();panel.canChooseDirectories = !line;panel.allowsMultipleSelection = !line
        if line {panel.allowedFileTypes=["jingxu","json"]}
        guard panel.runModal() == .OK,let u=panel.url else{return}
        if !line {imported(panel.urls);return}
        do {
            let value=try CutTimeline.read(u)
            let l=StudioLine(name:u.deletingPathExtension().lastPathComponent,portrait:value.height>value.width,shots:value.clips.map{$0.shot})
            imported(l.shots.map{$0.url},line:l)
        }catch{self.error(error)}
    }
    func export(_ type:Int) {
        let save=NSSavePanel();let folder=NSOpenPanel()
        folder.canChooseDirectories=true;folder.canChooseFiles=false;folder.canCreateDirectories=true
        let panel:NSSavePanel=type==2 ? folder:save
        if type != 2 {let ext=type==0 ? "jingxu":"fcpxml";save.allowedFileTypes=[ext];save.nameFieldStringValue=current.name+"."+ext}
        guard panel.runModal() == .OK,let u=panel.url else{return}
        let line=current,job=CutRenderer();renderer=job;busy=true;note="正在导出…"
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let plan=try CutTimeline.build(line.shots,portrait:line.portrait)
                let dest=type==2 ? u.appendingPathComponent("精剪-"+String(UUID().uuidString.prefix(8))):u
                switch type {case 0:try plan.save(dest)
                case 1:try job.exportFCP(plan,to:dest)
                default:try job.export(plan,to:dest){_ in}}
                DispatchQueue.main.async {self.busy=false;self.renderer=nil;self.note="已导出";NSWorkspace.shared.activateFileViewerSelecting([dest])}
            }catch{DispatchQueue.main.async {self.busy=false;self.renderer=nil;self.error(error)}}
        }
    }
}
extension StudioStore {
    struct Metadata:Decodable {
        struct Record:Decodable {let path:String;let scenes:[String];let visualRole:String?;let audible:Bool}
        let inventory:[Record]
    }
    func autoCut(versions:Bool=false){
        guard let url=url,let model=VLMCaptionService.shared.selectedModelPath else {note="请在模型面板选择已安装的本地视觉模型";return}
        let panel=NSOpenPanel();panel.allowedFileTypes=["txt","pdf"];panel.prompt="选择剧本"
        guard panel.runModal() == .OK,let script=panel.url else{return}
        let id=String(UUID().uuidString.prefix(8))
        let folder=url.deletingLastPathComponent().appendingPathComponent("本地精剪-"+id)
        let assets=doc.media.map{$0.path},portrait=current.portrait
        let task=DramaJob(paths:assets,seconds:0,brief:portrait ? "竖屏":"横屏",script:script.path)
        let job=CutRenderer();renderer=job;busy=true;note="分析整集素材…"
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let plan=try job.directDrama(task,model:model,portrait:portrait){line in DispatchQueue.main.async{self.note=line}}
                guard let evidence=job.dramaEvidence else{throw CutError("未生成分析数据")}
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
                try evidence.write(to:folder.appendingPathComponent("剧情与机位.json"))
                let meta=try JSONDecoder().decode(Metadata.self,from:evidence)
                var extra:StudioLine?
                var reviewed:StudioLine?
                var status="已生成同期声版"
                do {
                    DispatchQueue.main.async{ self.note="生成首剪并由本地模型反看成片…" }
                    try job.export(plan,to:folder.appendingPathComponent("首剪")){_ in}
                    try job.runDrama(["watch",folder.path],model:model){_ in}
                    let data=try Data(contentsOf:folder.appendingPathComponent("成片二审/审片方案.json"))
                    let result=try JSONDecoder().decode(DramaPlan.self,from:data)
                    guard result.shots.count==plan.clips.count else{throw CutError("二审镜头数量异常")}
                    for (s,c) in zip(result.shots,plan.clips) {
                        let old=c.shot
                        var candidate=s
                        candidate.layers=old.layers;candidate.reviewNote=old.reviewNote
                        guard candidate==old else{throw CutError("二审变更原声或主线")}
                        if s.layers != old.layers {
                            guard old.locked != true,(old.layers ?? []).isEmpty,s.layers?.count==1,
                                let l=s.layers?.first,l.lane==2,old.videoChoices.contains(where:{$0.path==l.path && $0.frame==l.frame})
                            else{throw CutError("未验证的备选机位")}
                        }
                    }
                    try Magnetic.validate(result.shots)
                    reviewed=StudioLine(name:"二审原声 · "+id,portrait:portrait,shots:result.shots)
                    status="成片二审完成"
                }catch{status="二审未完成 · "+error.localizedDescription}
                try job.check()
                do {
                    DispatchQueue.main.async {self.note="提取角色声轨…"}
                    try job.runDrama(["separate",folder.path]){_ in}
                    let data=try Data(contentsOf:folder.appendingPathComponent("分离方案.json"))
                    let result=try JSONDecoder().decode(DramaPlan.self,from:data)
                    let root=folder.appendingPathComponent("角色声轨").resolvingSymlinksInPath().path+"/"
                    guard result.frames==plan.target_frames else{throw CutError("变更时间线长度")}
                    for s in result.shots {
                        guard assets.contains(s.assetPath),(s.layers ?? []).allSatisfy({assets.contains($0.path)}) else{throw CutError("画面引用未登记素材")}
                        if let audio=s.audioPath,!assets.contains(audio) {
                            guard let path=s.audioPath,path.hasSuffix(".wav"),URL(fileURLWithPath:path).resolvingSymlinksInPath().path.hasPrefix(root),FileManager.default.fileExists(atPath:path) else{throw CutError("未登记的分离录音")}
                        }
                    }
                    if result.shots != plan.clips.map({$0.shot}) {
                        extra=StudioLine(name:"角色分离 · "+id,portrait:portrait,shots:result.shots)
                        status+=" · 角色分离实验版"
                    }
                }catch{status+=" · 保留同期声 · "+error.localizedDescription}
                try job.check()
                var versionsOut=[StudioLine]()
                if versions,let scriptText=job.scriptForReview {
                    do {
                        try scriptText.write(to:folder.appendingPathComponent("剧本.txt"),atomically:true,encoding:.utf8)
                        DispatchQueue.main.async{self.note="建立场次记忆、关键道具和三版剪辑…"}
                        try job.runDrama(["versions",folder.path],model:model){_ in}
                        for name in ["剧情完整版","情绪强化版","快节奏版"] {
                            try job.check()
                            let data=try Data(contentsOf:folder.appendingPathComponent(name+".json"))
                            let v=try JSONDecoder().decode(DramaPlan.self,from:data)
                            let allowed=Set(assets+plan.clips.compactMap{$0.shot.audioPath})
                            for s in v.shots {
                                guard assets.contains(s.assetPath),s.audioPath.map(allowed.contains) ?? true,
                                      (s.layers ?? []).allSatisfy({assets.contains($0.path)}) else{throw CutError("版本素材超出工程范围")}
                            }
                            try Magnetic.validate(v.shots)
                            let t=try CutTimeline.build(v.shots,portrait:portrait)
                            guard t.target_frames==v.frames else{throw CutError("版本长度不符")}
                            DispatchQueue.main.async{self.note="本地导出 "+name}
                            job.dramaEvidence=nil
                            try job.export(t,to:folder.appendingPathComponent(name)){_ in}
                            var line=StudioLine(name:name+" · "+id,portrait:portrait,shots:v.shots)
                            line.reportFolder=folder.path;versionsOut.append(line)
                        }
                        DispatchQueue.main.async{self.note="反看三版成片并比较因果、道具、情绪和节奏…"}
                        try job.runDrama(["score",folder.path],model:model){_ in}
                        let grades=try JSONDecoder().decode(VersionReport.self,from:Data(contentsOf:folder.appendingPathComponent("模型评分.json")))
                        for i in versionsOut.indices {versionsOut[i].grade=grades.scores[versionsOut[i].name.components(separatedBy:" · ")[0]]}
                        if let winner=grades.recommended,let index=versionsOut.firstIndex(where:{$0.name.hasPrefix(winner+" · ")}) {
                            versionsOut.swapAt(0,index)
                            status="三版已导出 · 推荐 "+winner
                        } else {status="三版已导出 · 在审片面板查看分数"}
                    }catch{status="三版任务 · "+error.localizedDescription}
                }
                try job.check()
                let final=extra,revision=reviewed,message=status,versionsDone=versionsOut
                DispatchQueue.main.async {
                    self.busy=false;self.renderer=nil
                    var next=self.doc
                    for r in meta.inventory {
                        if let i=next.media.firstIndex(where:{$0.path==r.path}) {
                            next.media[i].scene=r.scenes.joined(separator:" / ");next.media[i].role=r.visualRole ?? "";next.media[i].audible=r.audible
                        }
                    }
                    next.lines.append(StudioLine(name:"原声精剪 · "+id,portrait:portrait,shots:plan.clips.map{$0.shot}))
                    if let s=revision {next.lines.append(s)}
                    if let s=final {next.lines.append(s)}
                    next.current=next.lines.count-(final == nil ? 1:2)
                    if !versionsDone.isEmpty {next.current=next.lines.count;next.lines+=versionsDone}
                    if self.install(next,reset:true){self.note=message}
                }
            }catch{DispatchQueue.main.async {self.busy=false;self.renderer=nil;self.error(error)}}
        }
    }
}
