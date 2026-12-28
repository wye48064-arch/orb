import SwiftUI
import UIKit

// MARK: - 封面图内存缓存（NSCache）

/// 全局封面图缓存：迷你播放器、歌曲列表、专辑/影库海报共用。
/// 相同 URL 再次出现时同步命中缓存，首帧即显示图片，不经过占位图，也不会因视图重绘而闪烁。
final class ImageMemoryCache {
    static let shared = ImageMemoryCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 400
        cache.totalCostLimit = 128 * 1024 * 1024
    }

    func image(for urlString: String) -> UIImage? {
        guard !urlString.isEmpty else { return nil }
        return cache.object(forKey: urlString as NSString)
    }

    func store(_ image: UIImage, for urlString: String) {
        guard !urlString.isEmpty else { return }
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        cache.setObject(image, forKey: urlString as NSString, cost: max(cost, 1))
    }
}

/// 单张远程图的加载器：只在自己持有的 URL 上发布图片，父视图重绘不会重建它，
/// 歌曲未切换时同一 URL 直接复用已加载的 UIImage。
final class RemoteImageLoader: ObservableObject {
    @Published var image: UIImage?
    private var loadedURL: String = ""

    init(url: String) {
        if let cached = ImageMemoryCache.shared.image(for: url) {
            image = cached
            loadedURL = url
        }
    }

    @MainActor
    func load(_ urlString: String) async {
        guard !urlString.isEmpty else {
            loadedURL = ""
            image = nil
            return
        }
        if loadedURL == urlString, image != nil { return }
        if let cached = ImageMemoryCache.shared.image(for: urlString) {
            loadedURL = urlString
            image = cached
            return
        }
        if loadedURL != urlString {
            loadedURL = urlString
            image = nil
        }
        guard let url = URL(string: urlString) else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard !Task.isCancelled,
                  let img = UIImage(data: data),
                  loadedURL == urlString else { return }
            ImageMemoryCache.shared.store(img, for: urlString)
            image = img
        } catch {
            // 失败保持占位图
        }
    }
}

/// 远程图片（带 NSCache 缓存）
struct RemoteImage: View {
    let url: String
    @StateObject private var loader: RemoteImageLoader

    init(url: String) {
        self.url = url
        _loader = StateObject(wrappedValue: RemoteImageLoader(url: url))
    }

    var body: some View {
        Group {
            if let img = loader.image {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                placeholder
            }
        }
        .task(id: url) {
            await loader.load(url)
        }
    }

    private var placeholder: some View {
        ZStack {
            Color(.systemGray5)
            Image(systemName: "photo")
                .font(.system(size: 20))
                .foregroundColor(.secondary.opacity(0.45))
        }
    }
}

/// 给定尺寸的远程海报图（自动裁切圆角）
struct Poster: View {
    let url: String
    var corner: CGFloat = 10

    var body: some View {
        Color.clear
            .overlay(RemoteImage(url: url))
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// 书籍封面：本地封面文件 > 远程封面 > 标题渐变占位
struct CoverView: View {
    @EnvironmentObject var store: AppStore
    let book: Book
    var corner: CGFloat = 10

    var body: some View {
        Color.clear
            .overlay(contentView)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    @ViewBuilder
    private var contentView: some View {
        if let img = store.coverImage(for: book) {
            Image(uiImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else if !book.coverURL.isEmpty, let u = URL(string: book.coverURL) {
            AsyncImage(url: u) { phase in
                if case .success(let img) = phase {
                    img.resizable().aspectRatio(contentMode: .fill)
                } else {
                    fallback
                }
            }
        } else {
            fallback
        }
    }

    private var fallback: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: "b79c74"), Color(hex: "6f5a3e")], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(String(book.title.prefix(1)))
                .font(.system(size: 34, weight: .semibold, design: .serif))
                .foregroundColor(.white.opacity(0.9))
        }
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String = ""
    @Environment(\.orbis) private var pal

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(.headline, design: .serif))
                .foregroundColor(pal.ink)
            Spacer()
            if !trailing.isEmpty {
                Text(trailing).font(.caption).foregroundColor(pal.sub)
            }
        }
    }
}

struct TagChip: View {
    let text: String
    var tint: Color? = nil

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background((tint ?? Color.gray).opacity(0.15))
            .foregroundColor(tint ?? Color.gray)
            .clipShape(Capsule())
    }
}

struct EmptyHint: View {
    let icon: String
    let title: String
    var detail: String = ""
    @Environment(\.orbis) private var pal

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 32))
                .foregroundColor(pal.sub.opacity(0.6))
            Text(title)
                .font(.subheadline)
                .foregroundColor(pal.sub)
            if !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundColor(pal.sub.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
    }
}

struct LoadingRow: View {
    var text: String = "加载中…"

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).font(.footnote).foregroundColor(.secondary)
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
    }
}

/// 卡片容器样式（液态玻璃）
struct CardBackground: ViewModifier {
    @Environment(\.orbis) private var pal
    var corner: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .liquidGlassCard(
                corner: corner,
                fillOpacity: 0.60,
                depth: 0.75
            )
    }
}

extension View {
    func cardStyle(corner: CGFloat = 18) -> some View {
        modifier(CardBackground(corner: corner))
    }
}

/// 半调点阵装饰
struct HalftoneDots: View {
    var color: Color = .white
    var rows: Int = 7
    var cols: Int = 9

    var body: some View {
        Canvas { ctx, size in
            let dx = size.width / CGFloat(max(cols, 1))
            let dy = size.height / CGFloat(max(rows, 1))
            for r in 0..<rows {
                for c in 0..<cols {
                    let fade = Double(c) / Double(max(cols - 1, 1))
                    let radius = max(0.6, dx * 0.16 * (0.35 + fade))
                    let rect = CGRect(x: CGFloat(c) * dx + dx / 2 - radius, y: CGFloat(r) * dy + dy / 2 - radius, width: radius * 2, height: radius * 2)
                    ctx.fill(Path(ellipseIn: rect), with: .color(color.opacity(0.10 + 0.35 * fade)))
                }
            }
        }
    }
}