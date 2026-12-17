import SwiftUI

@MainActor final class MiniPlayerPanel: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var panel: NSPanel?
    private let visibleFrame: @MainActor (NSWindow) -> NSRect?

    init(visibleFrame:@escaping @MainActor (NSWindow) -> NSRect? = { ($0.screen ?? NSScreen.main)?.visibleFrame }) {
        self.visibleFrame = visibleFrame
        super.init()
        NotificationCenter.default.addObserver(self,selector:#selector(screensChanged(_:)),
            name:NSApplication.didChangeScreenParametersNotification,object:nil)
    }

    @objc private func screensChanged(_ notification:Notification) {
        if let panel { fit(panel) }
    }

    private func fit(_ window:NSWindow) {
        guard let bounds = visibleFrame(window) else { return }
        let frame = window.frame
        let x = max(bounds.minX,min(frame.minX,bounds.maxX - frame.width))
        let y = min(bounds.maxY - frame.height,max(frame.minY,bounds.minY))
        if frame.minX != x || frame.minY != y { window.setFrameOrigin(NSPoint(x:x,y:y)) }
    }

    func windowDidResize(_ notification:Notification) {
        // SwiftUI keeps the top edge fixed when the transport appears.
        if let window = notification.object as? NSPanel { fit(window) }
    }

    func toggle(r:Radio, catalogue:Catalogue, showMainWindow:@escaping () -> Void) {
        if let panel {
            panel.close()
            return
        }
        let player = RelayMenu(r:r,catalogue:catalogue,mini:self,showMainWindow:showMainWindow)
        let view = NSHostingView(rootView:player)
        let window = NSPanel(contentRect:NSRect(origin:.zero,size:view.fittingSize),
                             styleMask:[.titled,.closable,.nonactivatingPanel],
                             backing:.buffered,defer:false)
        window.title = "Relay"
        window.appearance = NSAppearance(named:.darkAqua)
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.delegate = self
        window.center()
        panel = window
#if !RELAY_TESTS
        window.setFrameAutosaveName("RelayMiniPlayer")
        fit(window)
        window.orderFrontRegardless()
#endif
    }

    func windowWillClose(_ notification:Notification) {
        panel = nil
    }
}

@MainActor final class MiniArtwork: ObservableObject {
    @Published private(set) var cover: (url:URL, image:NSImage, color:Color)?

    func load(_ url:URL?) async {
        guard let url else { cover = nil; return }
        if cover?.url == url { return }
        guard let (data,_) = try? await URLSession.shared.data(from:url),
              !Task.isCancelled, let image = NSImage(data:data),
              let bitmap = image.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return }
        cover = (url,image,Self.tint(bitmap))
    }

    static func tint(_ image:CGImage) -> Color {
        var pixel = [UInt8](repeating:0,count:4)
        return pixel.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,
                                           bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),
                                           bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return orange }
            context.interpolationQuality = .high
            context.draw(image,in:CGRect(x:0,y:0,width:1,height:1))
            return Color(red:Double(bytes[0])/255,green:Double(bytes[1])/255,blue:Double(bytes[2])/255)
        }
    }
}
