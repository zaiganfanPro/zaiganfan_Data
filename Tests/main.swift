import Foundation

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try fm.createDirectory(at:root, withIntermediateDirectories:true)
defer { try? fm.removeItem(at:root) }
let original = root.appendingPathComponent("原片.mp4")
let subtitle = root.appendingPathComponent("原片.srt")
try Data().write(to:original)
try Data().write(to:subtitle)
var asset = AssetItem(id:UUID(),url:original,kind:.video,fileSize:0)
asset.status = .analyzed
asset.analysis = AnalysisResult(subject:"红衣",scene:"雪夜",modelIdentifier:"vlm")
var t = NamingTemplate(name:"试剪", tokens:[.project,.organization,.status,.custom,.subject,.title])
t.project = "短剧"
t.organization = "摄影组"
t.statusLabel = "待剪"
t.customLabel = "A"
t.organizeMode = .byProject
asset.suggestedName = TemplateEngine.render(item:asset,template:t,sequence:1)
precondition(asset.suggestedName == "短剧_摄影组_待剪_A_红衣-雪夜")
let out = root.appendingPathComponent("输出")
let p = RenameService.shared.makePlan(items:[asset],template:t,output:out)
precondition(p.count == 1 && p[0].relatedFiles.map { $0.resolvingSymlinksInPath().path } == [subtitle.resolvingSymlinksInPath().path])
precondition(p[0].destination.path == out.path + "/短剧/" + asset.suggestedName! + ".mp4")
t.renameRelated = false
let next = RenameService.shared.makePlan(items:[asset,asset],template:t,output:out)
precondition(next[0].relatedFiles.isEmpty && next[1].conflict == .duplicateInBatch)
precondition(fm.fileExists(atPath:original.path))
print("PASS · 命名去重、项目归档、指定目录、模板字段、字幕开关、批内冲突、原片保留")
