import Foundation
import CryptoKit
import AppKit

struct SeriesEpisode {
    var name:String
    var script:URL
    var paths:[String]
    func fingerprint(_ previous:String?,_ model:String)throws -> String {
        var rows=[["326",model,previous ?? ""]]
        for path in [script.path]+paths.sorted()+[previous].compactMap({$0}) {
            let attrs=try FileManager.default.attributesOfItem(atPath:path)
            guard let date=attrs[.modificationDate] as? Date,let size=attrs[.size] as? NSNumber else{throw CutError("文件属性不完整 "+path)}
            rows.append([path,size.stringValue,String(date.timeIntervalSince1970)])
        }
        return Data(SHA256.hash(data:try JSONEncoder().encode(rows))).base64EncodedString()
    }
    static func scan(_ folder:URL) throws -> SeriesEpisode {
        let fm=FileManager.default
        guard let items=fm.enumerator(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey],options:[.skipsHiddenFiles,.skipsPackageDescendants]) else{throw CutError("无法读取分集目录")}
        var scripts=[URL](),paths=[String]()
        for case let url as URL in items {
            let attr=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard attr.isRegularFile==true,attr.isSymbolicLink != true else{continue}
            switch url.pathExtension.lowercased(){
            case "pdf","txt":scripts.append(url)
            case "mp4","mov","mxf","m4v":paths.append(url.path)
            default:break
            }
        }
        guard scripts.count==1,!paths.isEmpty else{throw CutError("每集需一份 PDF 或 TXT 剧本及视频素材")}
        return SeriesEpisode(name:folder.lastPathComponent,script:scripts[0],paths:paths.sorted())
    }
}
struct SeriesJournal:Codable {
    var episodes=[String]()
    var failures=[String]()
    var selected=[String:String]()
    var previous:String?
    var inputs=[String]()
    var results=[String:String]()
    var fingerprints:[String:String]?
    func checkpoint(_ root:URL)throws{
        var summaries=[[String:Any]]()
        for (i,input) in inputs.enumerated(){
            let title=String(i+1)+"-"+URL(fileURLWithPath:input).lastPathComponent
            var row:[String:Any]=["分集":title,"状态":"待处理或需重试"]
            if episodes.contains(title),let folder=validResult(root,title){
                row["状态"]="已输出"
                if let raw=try? Data(contentsOf:folder.appendingPathComponent("分集待复核.json")),let details=try? JSONSerialization.jsonObject(with:raw){
                    row["复核"]=details
                }else{row["状态"]="缺少复核报告"}
            }
            summaries.append(row)
        }
        try JSONSerialization.data(withJSONObject:summaries,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("整剧复核清单.json"),options:.atomic)
        try JSONEncoder().encode(self).write(to:root.appendingPathComponent("整剧进度.json"),options:.atomic)
    }
    func validResult(_ root:URL,_ title:String)->URL?{
        guard let folder=results[title],folder==URL(fileURLWithPath:folder).lastPathComponent,
              folder.hasPrefix(title+"-"),let name=selected[title],["剧情完整版","情绪强化版","快节奏版"].contains(name) else{return nil}
        let url=root.appendingPathComponent(folder)
        let files=["人物记忆.json","分集工程.jingxulibrary","模型评分.json","剧情完整版/roughcut.mp4","情绪强化版/roughcut.mp4","快节奏版/roughcut.mp4"]
        guard files.allSatisfy({((try? url.appendingPathComponent($0).resourceValues(forKeys:[.fileSizeKey]))?.fileSize ?? 0)>0}) else{return nil}
        return url
    }
}
enum SeriesQueue {
    static func render(_ episode:SeriesEpisode,_ root:URL,_ previous:String?,_ model:String,_ job:CutRenderer,_ log:(String)->Void)throws -> (URL,String,String) {
        let fm=FileManager.default
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        let task=DramaJob(paths:episode.paths,seconds:0,brief:"按剧本精剪，保留演员同期声",script:episode.script.path,seriesMode:true,seriesLedger:previous)
        let plan=try job.directDrama(task,model:model,portrait:true,status:log)
        guard let evidence=job.dramaEvidence,let script=job.scriptForReview,
              let data=try JSONSerialization.jsonObject(with:evidence) as? [String:Any],let memory=data["castLedger"] else{throw CutError("未生成本集人物档案")}
        let metadata=try JSONDecoder().decode(StudioStore.Metadata.self,from:evidence)
        try evidence.write(to:root.appendingPathComponent("剧情与机位.json"))
        try script.write(to:root.appendingPathComponent("剧本.txt"),atomically:true,encoding:.utf8)
        let media=try metadata.inventory.map{v -> PoolClip in
            guard var asset=PoolClip.inspect(v.path) else{throw CutError("源片不可读 "+v.path)}
            asset.audible=v.audible;asset.scene=v.scenes.joined(separator:" / ");asset.role=v.visualRole ?? "";return asset
        }
        try job.export(plan,to:root.appendingPathComponent("首剪")){_ in}
        for cmd in ["watch","versions"]{try job.check();try job.runDrama([cmd,root.path],model:model,status:log)}
        var doc=StudioLibrary(name:episode.name,media:media,lines:[])
        let allowed=Set(episode.paths),sound=allowed.union(plan.clips.compactMap{$0.shot.audioPath})
        for name in ["剧情完整版","情绪强化版","快节奏版"] {
            try job.check();log(name)
            let v=try JSONDecoder().decode(DramaPlan.self,from:Data(contentsOf:root.appendingPathComponent(name+".json")))
            guard v.shots.allSatisfy({allowed.contains($0.assetPath) && ($0.layers ?? []).allSatisfy{allowed.contains($0.path)} && ($0.audioPath.map(sound.contains) ?? true)}) else{throw CutError("存在跨集素材引用")}
            try Magnetic.validate(v.shots)
            let cut=try CutTimeline.build(v.shots,portrait:true)
            guard cut.target_frames==v.frames else{throw CutError("时间线帧数不符")}
            try job.export(cut,to:root.appendingPathComponent(name)){_ in}
            doc.lines.append(StudioLine(reportFolder:root.path,name:name,portrait:true,shots:v.shots))
        }
        try job.runDrama(["score",root.path],model:model,status:log)
        let grades=try JSONDecoder().decode(VersionReport.self,from:Data(contentsOf:root.appendingPathComponent("模型评分.json")))
        guard let best=grades.recommended,let index=doc.lines.firstIndex(where:{$0.name==best}) else{throw CutError("本集无推荐版")}
        for i in doc.lines.indices{doc.lines[i].grade=grades.scores[doc.lines[i].name]}
        doc.current=index
        let project=root.appendingPathComponent("分集工程.jingxulibrary")
        let ledger=root.appendingPathComponent("人物记忆.json")
        try doc.write(project)
        try JSONSerialization.data(withJSONObject:memory).write(to:ledger,options:.atomic)
        return (project,ledger.path,best)
    }
}

extension StudioStore {
    func chooseSeries(){
        guard !busy,let base=url?.deletingLastPathComponent(),let model=VLMCaptionService.shared.selectedModelPath else{note="请先打开工程并选择本地视觉模型";return}
        let prefs=UserDefaults.standard
        if let root=prefs.url(forKey:"Studio.seriesLast"),let raw=try? Data(contentsOf:root.appendingPathComponent("整剧进度.json")),let saved=try? JSONDecoder().decode(SeriesJournal.self,from:raw),!saved.inputs.isEmpty {
            let alert=NSAlert()
            alert.messageText="整剧队列"
            alert.informativeText=root.lastPathComponent+" · 已完成 "+String(saved.episodes.count)+" / "+String(saved.inputs.count)+" 集。继续会复核剧本、视频和上集记忆，变更后另存新版。"
            alert.addButton(withTitle:"继续上次队列");alert.addButton(withTitle:"新建队列");alert.addButton(withTitle:"取消")
            let answer=alert.runModal()
            if answer == .alertFirstButtonReturn {startSeries(root,saved,model);return}
            if answer != .alertSecondButtonReturn{return}
        }
        let panel=NSOpenPanel();panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.allowsMultipleSelection=true
        panel.message="选择同一部剧的分集文件夹，每集一份 PDF 或 TXT 剧本。按目录名自然排序，每集导出三个竖屏版本。"
        guard panel.runModal() == .OK else{return}
        let folders=panel.urls.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
        let root=base.appendingPathComponent("整剧-"+UUID().uuidString.prefix(8))
        var initial=SeriesJournal();initial.inputs=folders.map{$0.path}
        do{
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
            try initial.checkpoint(root)
            prefs.set(root,forKey:"Studio.seriesLast")
            startSeries(root,initial,model)
        }catch{self.error(error)}
    }
    func startSeries(_ root:URL,_ saved:SeriesJournal,_ model:String){
        let folders=saved.inputs.map{URL(fileURLWithPath:$0)}
        let job=CutRenderer();renderer=job;busy=true;note="准备整剧队列…"
        DispatchQueue.global(qos:.userInitiated).async{
            var journal=saved
            journal.previous=nil;journal.failures=[]
            do {
                for (i,folder) in folders.enumerated(){
                    try job.check()
                    let title=String(i+1)+"-"+folder.lastPathComponent
                    let version=title+"-"+String(UUID().uuidString.prefix(8))
                    do{
                        let ep=try SeriesEpisode.scan(folder)
                        let key=try ep.fingerprint(journal.previous,model)
                        if journal.fingerprints?[title]==key,let valid=journal.validResult(root,title){
                            journal.previous=valid.appendingPathComponent("人物记忆.json").path
                            if !journal.episodes.contains(title){journal.episodes.append(title)}
                            continue
                        }
                        let (_,memory,best)=try SeriesQueue.render(ep,root.appendingPathComponent(version),journal.previous,model,job){text in
                            DispatchQueue.main.async{self.note=title+" / "+String(folders.count)+" · "+text}
                        }
                        let updated=try SeriesEpisode.scan(folder).fingerprint(journal.previous,model)
                        guard key==updated else{throw CutError("渲染期间素材发生变化，请继续队列重试")}
                        if journal.fingerprints==nil{journal.fingerprints=[:]}
                        journal.fingerprints?[title]=key
                        journal.episodes.removeAll{$0==title}
                        journal.previous=memory;journal.episodes.append(title);journal.selected[title]=best;journal.results[title]=version
                    }catch{journal.episodes.removeAll{$0==title};journal.failures.append(title+" · "+error.localizedDescription)}
                    try journal.checkpoint(root)
                    try job.check()
                }
                try journal.checkpoint(root)
                let result="完成 "+String(journal.episodes.count)+" 集，失败 "+String(journal.failures.count)+" 集"
                DispatchQueue.main.async{self.note=result;self.busy=false;self.renderer=nil;NSWorkspace.shared.open(root)}
            } catch { DispatchQueue.main.async{self.busy=false;self.renderer=nil;self.error(error)} }
        }
    }
}
