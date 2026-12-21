import AppKit
import Carbon

enum Action: Int, CaseIterable {
    case blank, left, right, up, down, plus, minus, reset, auto, preview, zoom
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
        ["Blank output","Pan left","Pan right","Pan up","Pan down","Zoom in","Zoom out","Reset wide & hold","Automatic framing","Show preview","Auto-zoom"][rawValue]
    }
    var symbol: String {
        ["B","←","→","↑","↓","=","−","0","A","P","Z"][rawValue]
    }
    var code: Int {
        [kVK_ANSI_B,kVK_LeftArrow,kVK_RightArrow,kVK_UpArrow,kVK_DownArrow,kVK_ANSI_Equal,
         kVK_ANSI_Minus,kVK_ANSI_0,kVK_ANSI_A,kVK_ANSI_P,kVK_ANSI_Z][rawValue]
    }
}

final class Hotkeys {
    var callback: ((Action)->Void)?
    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    var failed = Set<Action>()
    func install() {
        var kind = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(),{ _,event,context in
            guard let context,let event else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                                    nil,MemoryLayout<EventHotKeyID>.size,nil,&key) == noErr,
                  key.signature == 0x4c4c4652,let action = Action(rawValue:Int(key.id)) else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue().callback?(action)
            return noErr
        },1,&kind,Unmanaged.passUnretained(self).toOpaque(),&handler)
        for a in Action.allCases {
            var ref: EventHotKeyRef?
            let key = EventHotKeyID(signature:0x4c4c4652,id:UInt32(a.rawValue))
            if status == noErr, RegisterEventHotKey(UInt32(a.code),UInt32(controlKey | optionKey | cmdKey),key,
                                GetApplicationEventTarget(),0,&ref) == noErr, let ref {
                refs.append(ref)
            } else { failed.insert(a) }
        }
    }
    deinit {
        refs.forEach { UnregisterEventHotKey($0) }
        if let handler { RemoveEventHandler(handler) }
    }
}
