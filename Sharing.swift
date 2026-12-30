import AppKit
import ApplicationServices

enum PreviewSize: String, CaseIterable {
    case small = "Small", large = "Large"
    func frame(in visible: CGRect, ratio: CGFloat) -> CGRect {
        let w = min((self == .small ? CGFloat(240) : 480)*(ratio < 1 ? 2.0/3 : 1), max(64,visible.width-32), max(64,(visible.height-32)*ratio))
        return CGRect(x:visible.maxX-16-w,y:visible.minY+16,width:w,height:w/ratio)
    }
}

struct PermissionState {
    let screen: Bool
    let accessibility: Bool
    static var current: Self {
        Self(screen:CGPreflightScreenCaptureAccess(),accessibility:AXIsProcessTrusted())
    }
    var screenText: String { "Screen Recording   ·   " + (screen ? "Allowed" : "Not granted") }
    var typingText: String { "Accessibility   ·   " + (accessibility ? "Allowed" : "Not granted") }
}

extension App {
    func revealMenu() {
        guard !checking && !verifying else { return }
        if minimized { minimize(false); return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.menuOpen else { return }
            if self.guide.topPanel?.isVisible == true && self.frameMenu.window != nil {
                self.dashboard.toggle(anchor:self.frameMenu)
            } else {
                self.showDashboard()
            }
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        revealMenu()
        return false
    }
    func openPrivacyPane(_ tag:Int) {
        guard !verifying && !checking else { return }
        let pane = tag == 110 ? "Privacy_ScreenCapture" : "Privacy_Accessibility"
        if !NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?"+pane)!) {
            error = "Open System Settings → Privacy & Security and select "+(tag == 110 ? "Screen & System Audio Recording." : "Accessibility.")+" Enable MangoFrame."
            updateStatus()
            revealMenu()
        }
    }
    @objc func restartInTest() {
        guard stream == nil, !checking, !verifying else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = ["--reopen-setup"]
        NSWorkspace.shared.openApplication(at:Bundle.main.bundleURL,configuration:config) { next,error in
            DispatchQueue.main.async {
                if let next, next.processIdentifier != getpid() { self.quitAgreed = true; NSApp.terminate(nil) }
                else { self.report(error?.localizedDescription ?? "Reopen MangoFrame from Finder.") }
            }
        }
    }
}
