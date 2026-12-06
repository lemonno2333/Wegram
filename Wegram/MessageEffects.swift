import SwiftUI

/// The composer's only effect entry point. Mirrors Telegram's message effects with
/// WeChat sheet styling: a four-column picker, Premium locks and a "no effect" cell.
struct MessageEffectPicker: View {
    @Bindable var store: TelegramStore
    @Binding var selection: MessageEffectItem?
    @Environment(\.dismiss) private var dismiss
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "消息特效")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("仅应用于下一条文字消息")
                        .font(.system(size: 13))
                        .foregroundStyle(WeColors.secondary)
                        .padding(.horizontal, 2)
                    if store.availableMessageEffects.isEmpty {
                        VStack(spacing: 8) {
                            ProgressView()
                            Text("正在加载特效…")
                                .font(.system(size: 14))
                                .foregroundStyle(WeColors.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                    } else {
                        LazyVGrid(columns: columns, spacing: 16) {
                            noneCell
                            ForEach(store.availableMessageEffects) { effect in
                                effectCell(effect)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 28)
            }
        }
        .background(WeUIStyle.background)
        .presentationDetents([.medium, .large])
    }

    private var noneCell: some View {
        Button {
            selection = nil
            dismiss()
        } label: {
            tile(selected: selection == nil) {
                VStack(spacing: 6) {
                    Image(systemName: "slash.circle")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(WeUIStyle.tertiaryText)
                    Text("无特效")
                        .font(.system(size: 11))
                        .foregroundStyle(WeColors.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("无特效")
        .accessibilityAddTraits(selection == nil ? .isSelected : [])
    }

    private func effectCell(_ effect: MessageEffectItem) -> some View {
        let locked = effect.needsPremium && !store.isPremium
        return Button {
            guard !locked else {
                store.showToast("该特效需要 Telegram Premium")
                return
            }
            selection = effect
            dismiss()
        } label: {
            tile(selected: selection?.id == effect.id) {
                MessageEffectIcon(store: store, effect: effect, size: 58)
            }
            .overlay(alignment: .topTrailing) {
                if locked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Color.black.opacity(0.55), in: Circle())
                        .padding(4)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locked ? "\(effect.emoji) 特效，需要 Telegram Premium" : "\(effect.emoji) 特效")
        .accessibilityAddTraits(selection?.id == effect.id ? .isSelected : [])
    }

    private func tile<Content: View>(selected: Bool, @ViewBuilder content: () -> Content) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(WeUIStyle.surface)
            content()
        }
        .frame(height: 64)
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(selected ? WeColors.green : WeUIStyle.subtleFill(0.06), lineWidth: selected ? 2 : 0.5)
        }
    }
}

/// The composer's selected-effect strip, shared by the forum-topic and
/// channel-direct-message composers. The effect applies to the next text message only.
struct MessageEffectSelectionStrip: View {
    let effect: MessageEffectItem
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(WeColors.green)
            Text("消息特效：\(effect.emoji)\(effect.needsPremium ? " · Premium" : "")")
                .font(.system(size: 13))
                .foregroundStyle(WeUIStyle.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(WeUIStyle.tertiaryText)
                    .frame(width: 30, height: 30)
            }
            .accessibilityLabel("取消特效")
        }
        .padding(.leading, 10)
        .background(WeUIStyle.subtleFill(0.05), in: RoundedRectangle(cornerRadius: 4))
    }
}

/// The picker thumbnail or playback fallback for one effect.
struct MessageEffectIcon: View {
    @Bindable var store: TelegramStore
    let effect: MessageEffectItem
    let size: CGFloat

    var body: some View {
        Group {
            if let icon = effect.staticIcon {
                StickerMedia(path: store.inputMediaPaths[icon.id] ?? icon.path,
                             thumbnailPath: icon.thumbnailFileID.flatMap { store.inputMediaPaths[$0] } ?? icon.thumbnailPath,
                             format: icon.format, fallback: effect.emoji,
                             displaySize: size, playback: .still)
                    .onAppear { store.requestInputMedia(icon) }
            } else {
                Text(effect.emoji.isEmpty ? "✨" : effect.emoji)
                    .font(.system(size: size * 0.55))
            }
        }
        .frame(width: size, height: size)
    }
}

/// Plays a newly delivered message's effect above the open chat, then fades out.
/// Static/TGS animations are rendered through the existing sticker pipeline.
struct MessageEffectPlayback: View {
    @Bindable var store: TelegramStore
    let effect: MessageEffectItem
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    private var animationPath: String? {
        guard let animation = effect.animation else { return nil }
        return store.inputMediaPaths[animation.id] ?? animation.path
    }

    var body: some View {
        ZStack {
            if let animation = effect.animation, animationPath != nil {
                StickerMedia(path: animationPath,
                             thumbnailPath: animation.thumbnailFileID.flatMap { store.inputMediaPaths[$0] } ?? animation.thumbnailPath,
                             format: animation.format, fallback: effect.emoji,
                             displaySize: 270, playback: .once)
                    .onAppear { store.requestInputMedia(animation) }
            } else if effect.staticIcon != nil {
                MessageEffectIcon(store: store, effect: effect, size: 210)
            } else {
                Text(effect.emoji.isEmpty ? "✨" : effect.emoji)
                    .font(.system(size: 110))
            }
        }
        .scaleEffect(reduceMotion ? 1 : (visible ? 1 : 0.55))
        .opacity(visible ? 1 : 0)
        .animation(.spring(response: 0.5, dampingFraction: 0.7), value: visible)
        .onAppear { visible = true }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
