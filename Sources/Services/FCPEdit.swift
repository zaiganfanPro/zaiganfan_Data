import AppKit

extension CutRenderer {
    func exportFCP(_ plan:CutTimeline,to output:URL) throws {
        let tmp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".json")
        defer {try? FileManager.default.removeItem(at:tmp)}
        try plan.save(tmp)
        try runDrama(["fcpxml",tmp.path,output.path]) {_ in}
    }
}
extension AppViewModel {
    func exportXML() {
        let panel=NSSavePanel()
        panel.nameFieldStringValue="镜序剪辑.fcpxml"
        panel.allowedFileTypes=["fcpxml"]
        guard panel.runModal() == .OK,let url=panel.url else {return}
        let renderer=CutRenderer()
        activeRenderer=renderer;cutBusy=true;cutMessage="正在整理 FCPXML 原片与声音…"
        let shots=storyboard,portrait=portraitCut
        cutTask=Task {
            defer {self.cutBusy=false; self.cutTask=nil;self.activeRenderer=nil}
            do {
                let plan=try CutTimeline.build(shots,portrait:portrait)
                try await Task.detached {try renderer.exportFCP(plan,to:url)}.value
                self.cutMessage="已导出 "+url.lastPathComponent
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {self.cutFailure(error)}
        }
    }
}
