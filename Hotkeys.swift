import AppKit
import Carbon

enum Action: Int, CaseIterable {
    case blank, left, right, up, down, plus, minus, reset, auto, preview, zoom, laser
    var step: Step? {
        switch self {
        case .left: return .left
        case .right: return .right
        case .up: return .up
        case .down: return .down
        case .minus: return .minus
        case .plus: return .plus
        default: return nil
        }
    }
    var label: String {
        ["Blank output","Pan left","Pan right","Pan up","Pan down","Zoom in","Zoom out","Reset wide & hold","Automatic framing","Show preview","Auto-zoom","Laser pen"][rawValue]
    }
    var symbol: String {
        ["B","←","→","↑","↓","=","−","0","A","P","Z","L"][rawValue]
    }
    var code: Int {
        [kVK_ANSI_B,kVK_LeftArrow,kVK_RightArrow,kVK_UpArrow,kVK_DownArrow,kVK_ANSI_Equal,
         kVK_ANSI_Minus,kVK_ANSI_0,kVK_ANSI_A,kVK_ANSI_P,kVK_ANSI_Z,kVK_ANSI_L][rawValue]
    }
}

final class Hotkeys {
    var callback: ((Action)->Void)?
    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    var failed = Set<Action>()
    // Esc belongs to MangoFrame only while the laser pen is on.
    var escape: (()->Void)?
    private var escapeRef: EventHotKeyRef?
    private static let escapeID: UInt32 = 99
    func grabEscape(_ on:Bool) {
        if let old = escapeRef { UnregisterEventHotKey(old); escapeRef = nil }
        guard on, handler != nil else { return }
        let key = EventHotKeyID(signature:0x4c4c4652,id:Self.escapeID)
        RegisterEventHotKey(UInt32(kVK_Escape),0,key,GetApplicationEventTarget(),0,&escapeRef)
    }
    /// Pen, laser, mouse: the letters alone, while MangoFrame has them; with ⌃⌥ also in the middle of typing.
    enum Tool: Int, CaseIterable {
        case pen, laser, mouse
        var code: Int { [kVK_ANSI_P,kVK_ANSI_L,kVK_ANSI_M][rawValue] }
        var letter: String { ["P","L","M"][rawValue] }
        var label: String { ["Pen","Laser","Mouse"][rawValue] }
    }
    var tool: ((Tool)->Void)?
    private(set) var toolsFailed = Set<Tool>()
    private var letterRefs = [EventHotKeyRef]()
    private(set) var letters = Set<Tool>()
    var lettersOn: Bool { !letters.isEmpty }
    private static let toolID: UInt32 = 100, letterID: UInt32 = 110
    private func register(_ t:Tool,_ id:UInt32,_ modifiers:Int) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let key = EventHotKeyID(signature:0x4c4c4652,id:id+UInt32(t.rawValue))
        return RegisterEventHotKey(UInt32(t.code),UInt32(modifiers),key,GetApplicationEventTarget(),0,&ref) == noErr ? ref : nil
    }
    func grabLetters(_ want:Set<Tool>) {
        guard want != letters, handler != nil || want.isEmpty else { return }
        letterRefs.forEach { UnregisterEventHotKey($0) }
        letterRefs = want.compactMap { register($0,Self.letterID,0) }
        letters = want
    }
    /// With Option: P pauses a recording or goes on with it; the arrows move the frame, plus and minus change its size.
    var pause: (()->Void)?, nav: ((Action,Int)->Void)?
    private static let pauseID: UInt32 = 120, navID: UInt32 = 130
    static let navKeys: [(code:Int,extra:Int,action:Action)] = [(kVK_LeftArrow,0,.left),(kVK_RightArrow,0,.right),(kVK_UpArrow,0,.up),(kVK_DownArrow,0,.down),
        (kVK_ANSI_Equal,0,.plus),(kVK_ANSI_Equal,shiftKey,.plus),(kVK_ANSI_Minus,0,.minus),(kVK_ANSI_KeypadPlus,0,.plus),(kVK_ANSI_KeypadMinus,0,.minus)]
    private var pauseRef: EventHotKeyRef?, navRefs = [EventHotKeyRef]()
    var pauseOn: Bool { pauseRef != nil }
    var navOn: Bool { !navRefs.isEmpty }
    private func withOption(_ code:Int,_ extra:Int,_ id:UInt32) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        return RegisterEventHotKey(UInt32(code),UInt32(optionKey | extra),EventHotKeyID(signature:0x4c4c4652,id:id),GetApplicationEventTarget(),0,&ref) == noErr ? ref : nil
    }
    func grabPause(_ on:Bool) {
        guard on != pauseOn, handler != nil || !on else { return }
        if let r = pauseRef { UnregisterEventHotKey(r); pauseRef = nil } else { pauseRef = withOption(kVK_ANSI_P,0,Self.pauseID) }
    }
    /// Option and V: a picture from the clipboard onto the chalkboard, while there is one.
    var paste: (()->Void)?
    private static let pasteID: UInt32 = 121
    private var pasteRef: EventHotKeyRef?
    var pasteOn: Bool { pasteRef != nil }
    func grabPaste(_ on:Bool) {
        guard on != pasteOn, handler != nil || !on else { return }
        if let r = pasteRef { UnregisterEventHotKey(r); pasteRef = nil } else { pasteRef = withOption(kVK_ANSI_V,0,Self.pasteID) }
    }
    func grabNav(_ on:Bool) {
        guard on != navOn, handler != nil || !on else { return }
        navRefs.forEach { UnregisterEventHotKey($0) }; navRefs = []
        if on { navRefs = Self.navKeys.enumerated().compactMap { withOption($1.code,$1.extra,Self.navID+UInt32($0)) } }
    }
    /// Page up and page down, which a clicker for presentations sends too, turn the pages of a PDF.
    var page: ((Int)->Void)?
    private static let pageID: UInt32 = 150
    private var pageRefs = [EventHotKeyRef]()
    var pagesOn: Bool { !pageRefs.isEmpty }
    func grabPages(_ on:Bool) {
        guard on != pagesOn, handler != nil || !on else { return }
        pageRefs.forEach { UnregisterEventHotKey($0) }; pageRefs = []
        guard on else { return }
        pageRefs = [kVK_PageUp,kVK_PageDown].enumerated().compactMap { n,code in
            var ref: EventHotKeyRef?
            return RegisterEventHotKey(UInt32(code),0,EventHotKeyID(signature:0x4c4c4652,id:Self.pageID+UInt32(n)),GetApplicationEventTarget(),0,&ref) == noErr ? ref : nil
        }
    }
    static func down(_ code:Int) -> Bool { CGEventSource.keyState(.combinedSessionState,key:CGKeyCode(code)) }
    /// Whether one of these keys is down right now.
    var optionKeyDown: Bool { (pauseOn && Self.down(kVK_ANSI_P)) || (navOn && Self.navKeys.contains { Self.down($0.code) }) }
    func install(except skip:Set<Action> = []) {
        var kind = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(),{ _,event,context in
            guard let context,let event else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                                    nil,MemoryLayout<EventHotKeyID>.size,nil,&key) == noErr,
                  key.signature == 0x4c4c4652 else { return OSStatus(eventNotHandledErr) }
            if key.id == Hotkeys.escapeID { Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue().escape?(); return noErr }
            let me = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
            if key.id == Hotkeys.pauseID { me.pause?(); return noErr }
            if key.id == Hotkeys.pasteID { me.paste?(); return noErr }
            if key.id >= Hotkeys.pageID { me.page?(key.id == Hotkeys.pageID ? -1 : 1); return noErr }
            if key.id >= Hotkeys.navID, Hotkeys.navKeys.indices.contains(Int(key.id-Hotkeys.navID)) {
                let k = Hotkeys.navKeys[Int(key.id-Hotkeys.navID)]
                me.nav?(k.action,k.code); return noErr
            }
            if key.id >= Hotkeys.toolID, let t = Tool(rawValue:Int(key.id%10)) { Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue().tool?(t); return noErr }
            guard let action = Action(rawValue:Int(key.id)) else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue().callback?(action)
            return noErr
        },1,&kind,Unmanaged.passUnretained(self).toOpaque(),&handler)
        for a in Action.allCases where !skip.contains(a) {
            var ref: EventHotKeyRef?
            let key = EventHotKeyID(signature:0x4c4c4652,id:UInt32(a.rawValue))
            if status == noErr, RegisterEventHotKey(UInt32(a.code),UInt32(controlKey | optionKey | cmdKey),key,
                                GetApplicationEventTarget(),0,&ref) == noErr, let ref {
                refs.append(ref)
            } else { failed.insert(a) }
        }
        for t in Tool.allCases {
            if status == noErr, let ref = register(t,Self.toolID,controlKey | optionKey) { refs.append(ref) } else { toolsFailed.insert(t) }
        }
    }
    deinit {
        refs.forEach { UnregisterEventHotKey($0) }
        grabEscape(false); grabLetters([]); grabPause(false); grabPaste(false); grabNav(false); grabPages(false)
        if let handler { RemoveEventHandler(handler) }
    }
}
