import SwiftUI

// MARK: - 液态玻璃（Liquid Glass）
// iOS 26+：直接使用系统原生 Liquid Glass（SwiftUI glassEffect），
//          获得真正的折射、镜面高光、触摸形变与自适应材质，不做任何自绘覆盖。
// iOS 16–25：无系统 API 时的降级实现 —— 超薄材质 + 极淡染色 + 单层细镜缘 + 轻投影，
//          克制不抢戏，避免“果冻/亚克力”感。
// 全部为纯 SwiftUI，无第三方依赖。

struct LiquidGlassSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.orbis) private var pal
    var shape: S
    /// nil = 系统标准玻璃；非 nil = 着色玻璃（主按钮 / 深色浮层）
    var tint: Color? = nil
    /// 仅降级路径使用：玻璃底色浓度
    var fillOpacity: Double = 0.58
    /// 仅降级路径使用：投影强度（原生路径完全交给系统）
    var depth: CGFloat = 1.0
    /// 可点击控件开启交互响应（原生路径：缩放/弹跳/流光）
    var interactive: Bool = false

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(nativeGlass, in: shape)
        } else {
            content.modifier(
                LegacyLiquidGlassSurface(
                    shape: shape,
                    tint: tint,
                    fillOpacity: fillOpacity,
                    depth: depth
                )
            )
        }
    }

    @available(iOS 26.0, *)
    private var nativeGlass: Glass {
        var glass: Glass = .regular
        if let t = tint {
            glass = glass.tint(t)
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
}

// MARK: - iOS 16–25 降级材质（克制版）

struct LegacyLiquidGlassSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.orbis) private var pal
    var shape: S
    var tint: Color? = nil
    var fillOpacity: Double = 0.58
    var depth: CGFloat = 1.0

    func body(content: Content) -> some View {
        let base = tint ?? pal.card
        let isTinted = tint != nil
        let topAlpha = isTinted ? min(0.95, fillOpacity + 0.12) : (pal.isDark ? 0.34 : 0.30)
        let bottomAlpha = isTinted ? min(0.95, fillOpacity * 0.9) : (pal.isDark ? 0.22 : 0.18)
        let shadowDepth = min(depth, 1.1)
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(
                        LinearGradient(
                            colors: [
                                base.opacity(topAlpha),
                                base.opacity(bottomAlpha)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    // 顶部极淡的弧面反光（只保留一条，不再画大椭圆）
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(pal.isDark ? 0.12 : 0.26),
                                Color.white.opacity(0.02),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(pal.isDark ? 0.32 : 0.58), location: 0.0),
                            .init(color: Color.white.opacity(pal.isDark ? 0.06 : 0.10), location: 0.30),
                            .init(color: Color.white.opacity(0.02), location: 0.70),
                            .init(color: Color.white.opacity(pal.isDark ? 0.12 : 0.20), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
                .allowsHitTesting(false)
            }
            .shadow(
                color: Color.black.opacity((pal.isDark ? 0.26 : 0.07) * Double(shadowDepth)),
                radius: 10 * shadowDepth,
                x: 0,
                y: 4 * shadowDepth
            )
    }
}

extension View {
    /// 任意 InsettableShape（圆角矩形 / 胶囊 / 圆）的液态玻璃表面
    func liquidGlass<S: InsettableShape>(
        _ shape: S,
        tint: Color? = nil,
        fillOpacity: Double = 0.58,
        depth: CGFloat = 1.0,
        interactive: Bool = false
    ) -> some View {
        modifier(
            LiquidGlassSurface(
                shape: shape,
                tint: tint,
                fillOpacity: fillOpacity,
                depth: depth,
                interactive: interactive
            )
        )
    }

    func liquidGlassCard(
        corner: CGFloat = 20,
        tint: Color? = nil,
        fillOpacity: Double = 0.58,
        depth: CGFloat = 0.9,
        interactive: Bool = false
    ) -> some View {
        liquidGlass(
            RoundedRectangle(cornerRadius: corner, style: .continuous),
            tint: tint,
            fillOpacity: fillOpacity,
            depth: depth,
            interactive: interactive
        )
    }

    func liquidGlassCapsule(
        tint: Color? = nil,
        fillOpacity: Double = 0.52,
        depth: CGFloat = 1.1,
        interactive: Bool = false
    ) -> some View {
        liquidGlass(
            Capsule(style: .continuous),
            tint: tint,
            fillOpacity: fillOpacity,
            depth: depth,
            interactive: interactive
        )
    }

    func liquidGlassCircle(
        tint: Color? = nil,
        fillOpacity: Double = 0.58,
        depth: CGFloat = 0.8,
        interactive: Bool = false
    ) -> some View {
        liquidGlass(
            Circle(),
            tint: tint,
            fillOpacity: fillOpacity,
            depth: depth,
            interactive: interactive
        )
    }
}

// MARK: - 环境光背景
// 页面底色 + 柔和的主题色/金色光斑：原生玻璃会实时折射、模糊这些色彩层次。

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