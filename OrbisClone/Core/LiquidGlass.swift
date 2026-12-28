import SwiftUI

// MARK: - 液态玻璃（Liquid Glass）
// 纯 SwiftUI 实现，兼容 iOS 16+，不引入任何第三方依赖。
// 参考 GitHub 开源实现的视觉拆解（如 LiquidGlassKit / Theseus / FabBar）：
// 1) 系统 Material 实时模糊背后内容；
// 2) 主题色染色 + 斜向镜面反光 + 顶部弯月面聚光；
// 3) 双层描边（外圈镜缘高光 + 内圈亮边）模拟玻璃厚度；
// 4) 柔和投影与主题色环境光晕，让玻璃“浮”在页面之上。

struct LiquidGlassSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.orbis) private var pal
    var shape: S
    var tint: Color? = nil
    var fillOpacity: Double = 0.58
    var depth: CGFloat = 1.0

    func body(content: Content) -> some View {
        let base = tint ?? pal.card
        content
            .background {
                GeometryReader { geo in
                    let w = max(geo.size.width, 1)
                    let h = max(geo.size.height, 1)
                    ZStack {
                        // 1. 实时背景模糊
                        shape.fill(.ultraThinMaterial)
                        // 2. 主题染色层：保留纸感/暗色氛围
                        shape.fill(
                            LinearGradient(
                                stops: [
                                    .init(color: base.opacity(min(0.94, fillOpacity + 0.10)), location: 0.0),
                                    .init(color: base.opacity(fillOpacity * 0.74), location: 0.52),
                                    .init(color: base.opacity(min(0.94, fillOpacity + 0.02)), location: 1.0)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        // 3. 顶部弧面聚光（液态玻璃的弯月面高光）
                        Ellipse()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(pal.isDark ? 0.16 : 0.42),
                                        Color.white.opacity(0.02),
                                        Color.clear
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: w * 1.06, height: h * 0.62)
                            .blur(radius: 10)
                            .offset(x: -w * 0.06, y: -h * 0.34)
                        // 4. 右下角主题色折射反光
                        Ellipse()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        pal.accent.opacity(pal.isDark ? 0.26 : 0.15),
                                        Color.white.opacity(0.06),
                                        Color.clear
                                    ],
                                    startPoint: .bottomTrailing,
                                    endPoint: .topLeading
                                )
                            )
                            .frame(width: w * 0.82, height: h * 0.7)
                            .blur(radius: 16)
                            .offset(x: w * 0.22, y: h * 0.30)
                    }
                    .clipShape(shape)
                }
            }
            .clipShape(shape)
            .overlay {
                // 5. 镜缘描边：外圈亮线 + 内圈高光边
                ZStack {
                    shape.strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(pal.isDark ? 0.52 : 0.92), location: 0.0),
                                .init(color: Color.white.opacity(pal.isDark ? 0.14 : 0.30), location: 0.24),
                                .init(color: Color.white.opacity(0.05), location: 0.58),
                                .init(color: Color.white.opacity(pal.isDark ? 0.30 : 0.62), location: 1.0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.1
                    )
                    shape.inset(by: 1.4).stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(pal.isDark ? 0.10 : 0.35),
                                Color.white.opacity(0.02),
                                pal.accent.opacity(pal.isDark ? 0.18 : 0.08)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.7
                    )
                }
                .allowsHitTesting(false)
            }
            .shadow(
                color: Color.black.opacity((pal.isDark ? 0.42 : 0.12) * Double(depth)),
                radius: 16 * depth,
                x: 0,
                y: 8 * depth
            )
            .shadow(
                color: base.opacity((pal.isDark ? 0.16 : 0.10) * Double(min(depth, 1))),
                radius: 10 * depth,
                x: 0,
                y: 2 * depth
            )
    }
}

extension View {
    /// 任意 InsettableShape（圆角矩形 / 胶囊 / 圆）的液态玻璃表面
    func liquidGlass<S: InsettableShape>(
        _ shape: S,
        tint: Color? = nil,
        fillOpacity: Double = 0.58,
        depth: CGFloat = 1.0
    ) -> some View {
        modifier(LiquidGlassSurface(shape: shape, tint: tint, fillOpacity: fillOpacity, depth: depth))
    }

    func liquidGlassCard(
        corner: CGFloat = 20,
        tint: Color? = nil,
        fillOpacity: Double = 0.58,
        depth: CGFloat = 0.9
    ) -> some View {
        liquidGlass(
            RoundedRectangle(cornerRadius: corner, style: .continuous),
            tint: tint,
            fillOpacity: fillOpacity,
            depth: depth
        )
    }

    func liquidGlassCapsule(
        tint: Color? = nil,
        fillOpacity: Double = 0.52,
        depth: CGFloat = 1.1
    ) -> some View {
        liquidGlass(Capsule(style: .continuous), tint: tint, fillOpacity: fillOpacity, depth: depth)
    }

    func liquidGlassCircle(
        tint: Color? = nil,
        fillOpacity: Double = 0.58,
        depth: CGFloat = 0.8
    ) -> some View {
        liquidGlass(Circle(), tint: tint, fillOpacity: fillOpacity, depth: depth)
    }
}

// MARK: - 环境光背景
// 页面底色 + 柔和的主题色/金色光斑，让半透明玻璃表面有可“折射”的色彩层次。

struct OrbisBackdrop: View {
    let pal: OrbisPalette

    var body: some View {
        GeometryReader { geo in
            ZStack {
                pal.bg
                Circle()
                    .fill(pal.accent.opacity(pal.isDark ? 0.22 : 0.10))
                    .frame(width: geo.size.width * 0.95, height: geo.size.width * 0.95)
                    .blur(radius: 90)
                    .position(x: geo.size.width * 0.10, y: geo.size.height * 0.14)
                Circle()
                    .fill(pal.gold.opacity(pal.isDark ? 0.15 : 0.14))
                    .frame(width: geo.size.width * 0.85, height: geo.size.width * 0.85)
                    .blur(radius: 100)
                    .position(x: geo.size.width * 0.92, y: geo.size.height * 0.52)
                Circle()
                    .fill(pal.accent.opacity(pal.isDark ? 0.12 : 0.07))
                    .frame(width: geo.size.width * 0.9, height: geo.size.width * 0.9)
                    .blur(radius: 110)
                    .position(x: geo.size.width * 0.3, y: geo.size.height * 0.95)
            }
        }
    }
}