import AppKit

extension Magnetic {
    static func relocate(_ shots:[StoryboardShot],_ ids:Set<UUID>,gap:Int)throws->[StoryboardShot]{
        let chosen=shots.indices.filter{ids.contains(shots[$0].id)}
        guard chosen.count==ids.count,!chosen.isEmpty,(0...shots.count).contains(gap) else{throw CutError("选择或目标已变化，请重新选择")}
        var order=shots.indices.filter{!ids.contains(shots[$0].id)}
        order.insert(contentsOf:chosen,at:gap-chosen.filter{$0<gap}.count)
        if order==Array(shots.indices){return shots}
        var t=0
        let starts=shots.map{s in defer{t+=s.frameCount};return t}
        t=0
        for (k,i) in order.enumerated(){
            if shots[i].locked==true && (starts[i] != t || ids.contains(shots[i].id)){throw CutError("移动会改变锁定镜头的位置")}
            if shots[i].lead != 0 && (k==0 || order[k-1] != i-1){throw CutError("请把 J/L 切点两侧镜头一起移动")}
            t+=shots[i].frameCount
        }
        return try primary(shots){base in order.map{base[$0]}}
    }
}

struct KeyChord:Codable,Equatable {
    let code:UInt16,mods:UInt
    let name:String
    init(_ k:UInt16,_ m:NSEvent.ModifierFlags,_ label:String){
        code=k;mods=m.intersection([.command,.control,.option,.shift]).rawValue
        name=(m.contains(.control) ? "⌃":"")+(m.contains(.option) ? "⌥":"")+(m.contains(.shift) ? "⇧":"")+(m.contains(.command) ? "⌘":"")+label
    }
    static func ==(a:Self,b:Self)->Bool{a.code==b.code && a.mods==b.mods}
}
final class TimelineKeys {
    static let shared=TimelineKeys()
    static let defaults:[(String,KeyChord)]=[
        ("倒放",KeyChord(38,[],"J")),("暂停",KeyChord(40,[],"K")),("正放",KeyChord(37,[],"L")),
        ("播放或暂停",KeyChord(49,[],"空格")),("上一帧",KeyChord(123,[],"←")),("下一帧",KeyChord(124,[],"→")),
        ("上一镜",KeyChord(126,[],"↑")),("下一镜",KeyChord(125,[],"↓")),("选择工具",KeyChord(0,[],"A")),
        ("刀片",KeyChord(11,[],"B")),("切开",KeyChord(11,.command,"B")),("波纹删除",KeyChord(51,[],"⌫")),
        ("吸附",KeyChord(1,[],"S")),("撤销",KeyChord(6,.command,"Z")),("重做",KeyChord(6,[.command,.shift],"Z")),
        ("源片入点",KeyChord(34,[],"I")),("源片出点",KeyChord(31,[],"O")),("连接",KeyChord(12,[],"Q")),
        ("追加",KeyChord(14,[],"E")),("插入",KeyChord(13,[],"W")),("覆盖",KeyChord(2,[],"D"))]
    let prefs:UserDefaults
    var map:[String:KeyChord]
    init(_ prefs:UserDefaults = .standard){
        self.prefs=prefs
        map=Dictionary(uniqueKeysWithValues:Self.defaults)
        if let data=prefs.data(forKey:"Studio.shortcuts"),let saved=try? JSONDecoder().decode([String:KeyChord].self,from:data){
            map.merge(saved){_,v in v}
        }
    }
    func resolve(_ k:UInt16,_ m:NSEvent.ModifierFlags)->KeyChord?{
        let input=KeyChord(k,m,"")
        return Self.defaults.first{map[$0.0]==input}?.1
    }
    func save(){prefs.set(try? JSONEncoder().encode(map),forKey:"Studio.shortcuts")}
    func edit(){
        let alert=NSAlert();alert.messageText="时间线快捷键"
        alert.informativeText="选择操作后按下新组合键。可连续设置多项，按 Esc 取消。"
        let list=NSPopUpButton(frame:NSRect(x:0,y:40,width:320,height:26))
        let note=NSTextField(labelWithString:"等待按键…");note.frame=NSRect(x:0,y:0,width:320,height:28)
        let box=NSView(frame:NSRect(x:0,y:0,width:320,height:72))
        box.addSubview(list);box.addSubview(note);alert.accessoryView=box
        var working=map
        func refresh(_ i:Int){
            list.removeAllItems()
            list.addItems(withTitles:Self.defaults.map{$0.0+"     "+(working[$0.0]?.name ?? "")})
            list.selectItem(at:i)
        }
        refresh(0)
        for title in ["保存","恢复默认","取消"]{alert.addButton(withTitle:title)}
        let hook=NSEvent.addLocalMonitorForEvents(matching:.keyDown){e in
            guard e.window===alert.window else{return e}
            if e.keyCode==53 {NSApp.stopModal(withCode:.alertThirdButtonReturn);return nil}
            if e.keyCode==36{return e}
            let i=list.indexOfSelectedItem
            guard i>=0 else{return e}
            let key=Self.defaults[i].0
            let label=[49:"空格",51:"⌫",123:"←",124:"→",125:"↓",126:"↑"][Int(e.keyCode)] ?? (e.charactersIgnoringModifiers ?? "").uppercased()
            let chord=KeyChord(e.keyCode,e.modifierFlags,label)
            if label.isEmpty || (chord.mods==0 && [18,19,20,21,23,22,26,28,25].contains(Int(chord.code))) || (chord.mods==NSEvent.ModifierFlags.command.rawValue && [12,13,4,46,0,8,9,7].contains(Int(chord.code))) {
                note.stringValue="系统或机位保留键，请换一个按键";return nil
            }
            if let conflict=working.first(where:{$0.value==chord && $0.key != key}){
                note.stringValue=chord.name+" 已用于 "+conflict.key;return nil
            }
            working[key]=chord;note.stringValue=key+"  "+chord.name;refresh(i);return nil
        }
        let result=alert.runModal()
        if let hook=hook{NSEvent.removeMonitor(hook)}
        if result == .alertFirstButtonReturn {map=working;save()}
        if result == .alertSecondButtonReturn {map=Dictionary(uniqueKeysWithValues:Self.defaults);save()}
    }
}
