import SwiftUI

/// 后台隐私遮罩 + PIN 锁屏
struct PrivacyVeil: View {
    let locked: Bool
    let onUnlock: () -> Void

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
            if locked {
                LockPadView(onUnlock: onUnlock)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 34))
                        .foregroundColor(.secondary)
                    Text("Orbis 已保护")
                        .font(.headline)
                }
            }
        }
    }
}

struct LockPadView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    let onUnlock: () -> Void

    @State private var input = ""
    @State private var errorText = ""

    private let keys: [[String]] = [
        ["1", "2", "3"],
        ["4", "5", "6"],
        ["7", "8", "9"],
        ["取消", "0", "删除"]
    ]

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "lock.fill")
                .font(.system(size: 30))
                .foregroundColor(pal.accent)
            Text("输入 PIN 解锁")
                .font(.headline)
                .foregroundColor(pal.ink)
            HStack(spacing: 16) {
                ForEach(0..<4, id: \.self) { i in
                    Circle()
                        .fill(i < input.count ? pal.accent : Color.clear)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().stroke(pal.sub.opacity(0.5), lineWidth: 1))
                }
            }
            .frame(height: 20)
            if !errorText.isEmpty {
                Text(errorText)
                    .font(.caption)
                    .foregroundColor(.red)
            }
            Spacer()
            VStack(spacing: 14) {
                ForEach(0..<4, id: \.self) { row in
                    HStack(spacing: 18) {
                        ForEach(keys[row], id: \.self) { key in
                            Button(action: { tap(key) }) {
                                Text(key)
                                    .font(.system(size: key.count > 1 ? 15 : 24, weight: .medium))
                                    .frame(width: 74, height: 58)
                                    .background(key == "取消" ? Color.clear : pal.card)
                                    .foregroundColor(pal.ink)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Spacer(minLength: 24)
        }
        .padding(.horizontal, 24)
        .onAppear { input = "" }
        .onChange(of: input) { v in
            if v.count >= 4 {
                if v == store.state.pin {
                    input = ""
                    errorText = ""
                    onUnlock()
                } else {
                    errorText = "PIN 不正确"
                    input = ""
                }
            }
        }
    }

    private func tap(_ key: String) {
        if key == "删除" {
            if !input.isEmpty { input.removeLast() }
            errorText = ""
        } else if key == "取消" {
            input = ""
            errorText = ""
        } else if input.count < 4 {
            input += key
        }
    }
}