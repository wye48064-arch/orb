import SwiftUI

/// 远程图片（AsyncImage 封装）
struct RemoteImage: View {
    let url: String

    var body: some View {
        if let u = URL(string: url), !url.isEmpty {
            AsyncImage(url: u) { phase in
                if case .success(let img) = phase {
                    img.resizable().aspectRatio(contentMode: .fill)
                } else {
                    placeholder
                }
            }
        } else {
            placeholder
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

/// 卡片容器样式
struct CardBackground: ViewModifier {
    @Environment(\.orbis) private var pal
    var corner: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .background(pal.card)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .stroke(pal.line, lineWidth: 0.6)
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