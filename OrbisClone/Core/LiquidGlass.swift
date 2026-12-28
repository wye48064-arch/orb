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
        // iOS 16–25 降级：超薄材质 + 低饱和暗色/浅色染色 + 单层细边缘，不画高光椭圆、不加重投影。
        // iOS 26 原生路径不走这里（系统 Liquid Glass 自带折射、镜面与自然投影）。
        let base = tint ?? pal.card
        let isTinted = tint != nil
        let fillAlpha: Double = isTinted
            ? min(0.92, fillOpacity)
            : (pal.isDark ? 0.46 : 0.42)
        let shadowDepth = min(depth, 1.0)
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(base.opacity(fillAlpha))
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    Color.white.opacity(pal.isDark ? 0.14 : 0.5),
                    lineWidth: 0.7
                )
                .allowsHitTesting(false)
            }
            .shadow(
                color: Color.black.opacity((pal.isDark ? 0.24 : 0.08) * Double(shadowDepth)),
                radius: 14 * shadowDepth,
                x: 0,
                y: 6 * shadowDepth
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

// MARK: - 环境光背景（磨砂玻璃底）
// 参考 WeBox 的炭黑磨砂质感：极深冷调底色 + 大面积低饱和柔光，
// 不再用明显的彩色圆斑；卡片、搜索框、底栏等使用原生 Liquid Glass 覆盖其上。

struct OrbisBackdrop: View {
    let pal: OrbisPalette

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(
                    colors: pal.isDark
                        ? [Color(hex: "07090e"), Color(hex: "0d1119"), Color(hex: "080a10")]
                        : [Color(hex: "eef2f8"), Color(hex: "e4eaf4"), Color(hex: "f3f5fa")],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Circle()
                    .fill(pal.accent.opacity(pal.isDark ? 0.26 : 0.16))
                    .frame(width: geo.size.width * 1.15, height: geo.size.width * 1.15)
                    .blur(radius: 150)
                    .position(x: geo.size.width * 0.05, y: geo.size.height * 0.06)
                Circle()
                    .fill(Color(hex: "7a5cff").opacity(pal.isDark ? 0.16 : 0.10))
                    .frame(width: geo.size.width * 1.05, height: geo.size.width * 1.05)
                    .blur(radius: 160)
                    .position(x: geo.size.width * 0.98, y: geo.size.height * 0.62)
                Circle()
                    .fill(Color(hex: "20b8ff").opacity(pal.isDark ? 0.12 : 0.08))
                    .frame(width: geo.size.width * 1.0, height: geo.size.width * 1.0)
                    .blur(radius: 170)
                    .position(x: geo.size.width * 0.35, y: geo.size.height * 0.98)
                // 顶部极淡的玻璃反光，让整页像一整块覆在光晕上的磨砂玻璃
                LinearGradient(
                    colors: [
                        Color.white.opacity(pal.isDark ? 0.045 : 0.35),
                        Color.clear,
                        Color.black.opacity(pal.isDark ? 0.18 : 0.03)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
    }
}