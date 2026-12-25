import Foundation

public enum WindowsGraphics: String, Codable, CaseIterable, Identifiable {
    case compatibility, virtio
    public var id: String { rawValue }
    public var title: String {
        self == .compatibility ? "Compatibility framebuffer" : "VirtIO GPU (experimental)"
    }
}

public enum DisplayResolution: String, Codable, CaseIterable, Identifiable {
    case hd = "1280x720"
    case fullHD = "1920x1080"
    case qhd = "2560x1440"
    case wide = "2560x1600"

    public var id: String { rawValue }
    public var title: String { rawValue.replacingOccurrences(of: "x", with: " × ") }
    public var width: Int {
        switch self {
        case .hd: return 1280
        case .fullHD: return 1920
        case .qhd, .wide: return 2560
        }
    }
    public var height: Int {
        switch self {
        case .hd: return 720
        case .fullHD: return 1080
        case .qhd: return 1440
        case .wide: return 1600
        }
    }
}

/// Host window scale is not the guest display resolution. The optional
/// VirtIO device is separate from compatibility mode and is only supported
/// by the experimental Windows ARM profile.
public struct QEMUDisplaySettings: Codable, Equatable {
    public var zoomToFit: Bool
    public var startFullscreen: Bool
    public var windowsGraphics: WindowsGraphics
    public var resolution: DisplayResolution

    public init(zoomToFit: Bool = true, startFullscreen: Bool = false,
                windowsGraphics: WindowsGraphics = .compatibility,
                resolution: DisplayResolution = .fullHD) {
        self.zoomToFit = zoomToFit
        self.startFullscreen = startFullscreen
        self.windowsGraphics = windowsGraphics
        self.resolution = resolution
    }

    // The prior Cocoa frontend defaults zoom and fullscreen to off.
    // Only send fullscreen=on when requested.
    public var cocoaArgument: String {
        "cocoa,zoom-to-fit=\(zoomToFit ? "on" : "off")" +
            (startFullscreen ? ",full-screen=on" : "")
    }

    public var windowsDevice: String {
        switch windowsGraphics {
        case .compatibility: return "ramfb"
        case .virtio:
            return "virtio-gpu-pci,edid=on,xres=\(resolution.width),yres=\(resolution.height)"
        }
    }
}
