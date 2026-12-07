import AppKit
import WebKit

// Renders an SVG to a PNG with a transparent background, using WebKit (supports gradients, filters, clip paths).
// Usage: svg2png <input.svg> <output.png> <pixels | WIDTHxHEIGHT>
// The PNG is written at the screen backing scale (2x on a Retina Mac); resize with `sips -z` if needed.
let args = CommandLine.arguments
let parts = (args.count == 4 ? args[3] : "").split(separator: "x").compactMap { Int($0) }
guard parts.count >= 1 else { print("usage: svg2png in.svg out.png pixels|WxH"); exit(2) }
let pixelsW = parts[0], pixelsH = parts.count > 1 ? parts[1] : parts[0]
let svgURL = URL(fileURLWithPath: args[1])
let outURL = URL(fileURLWithPath: args[2])
let svg = try! String(contentsOf: svgURL, encoding: .utf8)

@MainActor
final class Renderer: NSObject, WKNavigationDelegate {
    let window: NSWindow
    let web: WKWebView
    let size: CGSize

    init(width: Int, height: Int, svg: String) {
        size = CGSize(width: width, height: height)
        let config = WKWebViewConfiguration()
        web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = web
        super.init()
        web.navigationDelegate = self
        let html = """
        <html><body style="margin:0;background:transparent;overflow:hidden">
        <div style="width:\(width)px;height:\(height)px">\(svg.replacingOccurrences(of: #"width="\d+" height="\d+""#, with: "width=\"\(width)\" height=\"\(height)\"", options: .regularExpression))</div>
        </body></html>
        """
        window.orderBack(nil)
        web.loadHTMLString(html, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            let configuration = WKSnapshotConfiguration()
            configuration.rect = NSRect(origin: .zero, size: size)
            configuration.snapshotWidth = NSNumber(value: Double(size.width))
            web.takeSnapshot(with: configuration) { image, error in
                guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else {
                    print("snapshot failed: \(String(describing: error))"); exit(1)
                }
                try? png.write(to: outURL)
                print("wrote \(outURL.lastPathComponent) \(rep.pixelsWide)x\(rep.pixelsHigh)")
                exit(0)
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let renderer = MainActor.assumeIsolated { Renderer(width: pixelsW, height: pixelsH, svg: svg) }
_ = renderer
app.run()
