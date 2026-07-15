import AppKit
import ArgumentParser
import CoreGraphics
import Foundation

struct Capture: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Capture an on-screen application window as PNG"
    )

    @Option(name: .long, help: "Process ID of the target application")
    var pid: pid_t?

    @Option(name: .long, help: "Application name (e.g. \"Finder\")")
    var name: String?

    @Option(name: .long, help: "PNG destination path")
    var output: String?

    func run() throws {
        let targetPid: pid_t
        if let pid {
            targetPid = pid
        } else if let name {
            targetPid = try AppAgentHelper.findPid(for: name)
        } else {
            throw ValidationError("Specify either --pid or --name")
        }

        guard CGPreflightScreenCaptureAccess() else {
            throw CaptureError.screenRecordingDenied
        }
        guard let window = WindowCapture.frontmostWindow(for: targetPid) else {
            throw CaptureError.windowNotFound(targetPid)
        }
        guard let image = CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            window.id,
            [.boundsIgnoreFraming, .bestResolution]
        ) else {
            throw CaptureError.imageCaptureFailed(window.id)
        }
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CaptureError.pngEncodingFailed
        }

        let destination = URL(fileURLWithPath: output ?? "/tmp/appagent-capture-\(targetPid).png")
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: destination, options: .atomic)

        let response: [String: Any] = [
            "pid": targetPid,
            "windowId": window.id,
            "screenshotPath": destination.path,
            "width": image.width,
            "height": image.height,
        ]
        let data = try JSONSerialization.data(withJSONObject: response, options: [.prettyPrinted, .sortedKeys])
        print(String(data: data, encoding: .utf8)!)
    }
}

private enum CaptureError: Error, CustomStringConvertible {
    case screenRecordingDenied
    case windowNotFound(pid_t)
    case imageCaptureFailed(CGWindowID)
    case pngEncodingFailed

    var description: String {
        switch self {
        case .screenRecordingDenied:
            return "Screen Recording permission denied. Grant the app or terminal that launches AppAgent in System Settings > Privacy & Security > Screen Recording."
        case .windowNotFound(let pid):
            return "No on-screen application window found for PID \(pid)."
        case .imageCaptureFailed(let id):
            return "Could not capture window \(id)."
        case .pngEncodingFailed:
            return "Could not encode the captured window as PNG."
        }
    }
}

private enum WindowCapture {
    struct Window {
        let id: CGWindowID
        let area: CGFloat
    }

    static func frontmostWindow(for pid: pid_t) -> Window? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let infos = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        return infos.compactMap { info -> Window? in
            guard let ownerPid = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPid == pid,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] else {
                return nil
            }
            let width = bounds["Width"] ?? 0
            let height = bounds["Height"] ?? 0
            guard width > 0, height > 0 else { return nil }
            return Window(id: id, area: width * height)
        }.max { $0.area < $1.area }
    }
}
