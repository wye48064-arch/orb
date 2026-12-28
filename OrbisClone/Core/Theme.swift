import SwiftUI
import UIKit
import CoreImage

extension Color {
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: h).scanHexInt64(&int)
        let r: UInt64
        let g: UInt64
        let b: UInt64
        switch h.count {
        case 3:
            r = ((int >> 8) & 0xF) * 17
            g = ((int >> 4) & 0xF) * 17
            b = (int & 0xF) * 17
        case 6:
            r = (int >> 16) & 0xFF
            g = (int >> 8) & 0xFF
            b = int & 0xFF
        default:
            r = 0
            g = 0
            b = 0
        }
        self.init(.sRGB, red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0, opacity: 1)
    }
}

struct OrbisPalette {
    let bg: Color
    let card: Color
    let ink: Color
    let sub: Color
    let line: Color
    let accent: Color
    let accentSoft: Color
    let gold: Color
    let isDark: Bool
}

enum OrbisTheme {
    /// 莫奈取色预设（名称, 十六进制）
    static let monetPresets: [(name: String, hex: String)] = [
        ("赭石", "9a7b4f"),
        ("苔绿", "5c7a5e"),
        ("靛青", "3f5f8a"),
        ("绛紫", "7a4a6b"),
        ("朱砂", "a8503c"),
        ("松石", "3f7a7a")
    ]

    static func palette(theme: String, accentHex: String, monet: Bool) -> OrbisPalette {
        let accent = monet ? Color(hex: accentHex) : Color(hex: "9a7b4f")
        if theme == "dark" {
            return OrbisPalette(
                bg: Color(hex: "100f0e"),
                card: Color(hex: "1b1917"),
                ink: Color(hex: "f0e9dd"),
                sub: Color(hex: "a39a8c"),
                line: Color(hex: "2b2824"),
                accent: accent,
                accentSoft: accent.opacity(0.20),
                gold: Color(hex: "c9a86a"),
                isDark: true
            )
        }
        return OrbisPalette(
            bg: Color(hex: "f6f2ea"),
            card: Color(hex: "fffdf8"),
            ink: Color(hex: "2e2a24"),
            sub: Color(hex: "8c8375"),
            line: Color(hex: "e7e0d3"),
            accent: accent,
            accentSoft: accent.opacity(0.13),
            gold: Color(hex: "a9895b"),
            isDark: false
        )
    }
}

extension UIColor {
    var averageColor: UIColor? { return self }

    var hexString: String {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if getRed(&r, green: &g, blue: &b, alpha: &a) {
            return String(format: "%02x%02x%02x", Int(r * 255), Int(g * 255), Int(b * 255))
        }
        return "9a7b4f"
    }
}

extension UIImage {
    func resizedForCover(maxSide: CGFloat = 600) -> UIImage {
        let w = size.width
        let h = size.height
        if w <= 0 || h <= 0 { return self }
        let scale = min(1.0, maxSide / max(w, h))
        if scale >= 1 { return self }
        let ns = CGSize(width: floor(w * scale), height: floor(h * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: ns, format: format).image { _ in
            self.draw(in: CGRect(origin: .zero, size: ns))
        }
    }

    var averageColor: UIColor? {
        guard let ci = CIImage(image: self) else { return nil }
        let extent = CIVector(x: ci.extent.origin.x, y: ci.extent.origin.y, z: ci.extent.size.width, w: ci.extent.size.height)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: extent]),
              let output = filter.outputImage else { return nil }
        var bitmap = [UInt8](repeating: 0, count: 4)
        let ctx = CIContext()
        ctx.render(output, toBitmap: &bitmap, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return UIColor(red: CGFloat(bitmap[0]) / 255.0, green: CGFloat(bitmap[1]) / 255.0, blue: CGFloat(bitmap[2]) / 255.0, alpha: 1)
    }
}

enum Fmt {
    static func duration(_ s: Double) -> String {
        if !s.isFinite || s <= 0 { return "0:00" }
        let t = Int(s.rounded())
        if t >= 3600 {
            return String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
        }
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    static func relativeDate(_ d: Date?) -> String {
        guard let d = d else { return "未读" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        if Calendar.current.isDateInToday(d) {
            f.dateFormat = "今天 HH:mm"
        } else if Calendar.current.isDateInYesterday(d) {
            f.dateFormat = "昨天 HH:mm"
        } else {
            f.dateFormat = "MM-dd"
        }
        return f.string(from: d)
    }

    static func speed(_ v: Double) -> String {
        if abs(v - 0.75) < 0.01 { return "0.75x" }
        if abs(v - 1.25) < 0.01 { return "1.25x" }
        return String(format: "%.1fx", v)
    }

    static func fileSize(_ bytes: Int64) -> String {
        if bytes <= 0 { return "未知大小" }
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: bytes)
    }

    static func shortDuration(_ s: Double) -> String {
        if !s.isFinite || s <= 0 { return "" }
        let t = Int(s)
        if t >= 3600 { return String(format: "%d 小时 %d 分", t / 3600, (t % 3600) / 60) }
        if t >= 60 { return "\(t / 60) 分钟" }
        return "\(t) 秒"
    }
}

enum Haptics {
    static func tap() {
        let g = UIImpactFeedbackGenerator(style: .soft)
        g.prepare()
        g.impactOccurred()
    }

    static func success() {
        let g = UINotificationFeedbackGenerator()
        g.notificationOccurred(.success)
    }
}

struct PaletteKey: EnvironmentKey {
    static let defaultValue: OrbisPalette = OrbisTheme.palette(theme: "paper", accentHex: "9a7b4f", monet: true)
}

extension EnvironmentValues {
    var orbis: OrbisPalette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}