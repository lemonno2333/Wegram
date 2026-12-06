import SwiftUI
import UIKit

// SwiftUI ports of the light and dark theme tokens in Tencent/weui.
// Light: src/style/base/theme/less-vars/light.less
// Dark:  src/style/base/theme/less-vars/dark.less
// Every color adapts to the interface style; component measurements are shared.
private func weuiColor(light: UIColor, dark: UIColor) -> Color {
    Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? dark : light
    })
}

enum WeUIStyle {
    /// Adaptive color resolving to the light token in light mode and the dark token in dark mode.
    static func dynamic(light: Color, dark: Color) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }

    /// UIKit twin of `dynamic`, for colors consumed by CALayer fills and UIKit views.
    static func uiDynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light }
    }

    /// Subtle fills and hairlines on opaque surfaces: black-tinted in light, white-tinted in dark.
    static func subtleFill(_ opacity: Double) -> Color {
        dynamic(light: .black.opacity(opacity), dark: .white.opacity(opacity))
    }

    // Chat bubble fills (DARK_BRAND_BG_100 / DARK_BG_5 in dark mode), shared by the
    // SwiftUI bubbles in WeColors and the UIKit selection replica in the context menu.
    static let bubbleOutgoing = uiDynamic(light: UIColor(red: 149 / 255, green: 236 / 255, blue: 105 / 255, alpha: 1),
                                          dark: UIColor(red: 40 / 255, green: 181 / 255, blue: 97 / 255, alpha: 1))
    static let bubbleIncoming = uiDynamic(light: .white,
                                          dark: UIColor(red: 44 / 255, green: 44 / 255, blue: 44 / 255, alpha: 1))

    // 已收款转账卡片：微信浅橙色底；深色模式保留暖色层级。
    static let transferReceived = weuiColor(
        light: UIColor(red: 252 / 255, green: 226 / 255, blue: 195 / 255, alpha: 1),
        dark: UIColor(red: 112 / 255, green: 79 / 255, blue: 44 / 255, alpha: 1)
    )

    static let background = weuiColor(
        light: UIColor(red: 237 / 255, green: 237 / 255, blue: 237 / 255, alpha: 1),
        dark: UIColor(red: 17 / 255, green: 17 / 255, blue: 17 / 255, alpha: 1)
    ) // BG_0 / DARK_BG_0
    static let tabBackground = weuiColor(
        light: UIColor(red: 247 / 255, green: 247 / 255, blue: 247 / 255, alpha: 1),
        dark: UIColor(red: 30 / 255, green: 30 / 255, blue: 30 / 255, alpha: 1)
    ) // BG_1 / DARK_BG_1
    static let surface = weuiColor(
        light: .white,
        dark: UIColor(red: 25 / 255, green: 25 / 255, blue: 25 / 255, alpha: 1)
    ) // BG_2 / DARK_BG_2
    static let brand = weuiColor(
        light: UIColor(red: 7 / 255, green: 193 / 255, blue: 96 / 255, alpha: 1),
        dark: UIColor(red: 7 / 255, green: 193 / 255, blue: 96 / 255, alpha: 1)
    ) // BRAND_100 / DARK_BRAND_100
    static let link = weuiColor(
        light: UIColor(red: 87 / 255, green: 107 / 255, blue: 149 / 255, alpha: 1),
        dark: UIColor(red: 125 / 255, green: 144 / 255, blue: 169 / 255, alpha: 1)
    ) // LINK / DARK_LINK_100
    static let warning = weuiColor(
        light: UIColor(red: 250 / 255, green: 81 / 255, blue: 81 / 255, alpha: 1),
        dark: UIColor(red: 250 / 255, green: 81 / 255, blue: 81 / 255, alpha: 1)
    ) // RED_100 / DARK_RED_100
    static let primaryText = weuiColor(light: .black.withAlphaComponent(0.9), dark: .white.withAlphaComponent(0.8)) // FG_0 / DARK_FG_0
    static let secondaryText = weuiColor(light: .black.withAlphaComponent(0.55), dark: .white.withAlphaComponent(0.5)) // FG_1 / DARK_FG_1
    // Attachment icons use an opaque #4C4C4C in light mode, independent of label opacity.
    static let chatMoreIcon = weuiColor(light: UIColor(red: 76 / 255, green: 76 / 255, blue: 76 / 255, alpha: 1), dark: .white.withAlphaComponent(0.5))
    static let chatPromptBackground = weuiColor(
        light: UIColor(red: 255 / 255, green: 236 / 255, blue: 237 / 255, alpha: 1),
        dark: UIColor(red: 52 / 255, green: 30 / 255, blue: 31 / 255, alpha: 1)
    )
    static let tertiaryText = weuiColor(light: .black.withAlphaComponent(0.3), dark: .white.withAlphaComponent(0.3)) // FG_2 / DARK_FG_2
    static let separator = weuiColor(light: .black.withAlphaComponent(0.1), dark: .white.withAlphaComponent(0.15)) // SEPARATOR_0 / DARK_SEPARATOR_1

    // weui tag palette (TAG_TEXT_* / TAG_BACKGROUND_*), used for member tags.
    static let tagTextOrange = weuiColor(light: UIColor(red: 250 / 255, green: 157 / 255, blue: 59 / 255, alpha: 1), dark: UIColor(red: 250 / 255, green: 157 / 255, blue: 59 / 255, alpha: 0.6)) // TAG_TEXT_ORANGE / DARK_TAG_TEXT_ORANGE
    static let tagBackgroundOrange = weuiColor(light: UIColor(red: 250 / 255, green: 157 / 255, blue: 59 / 255, alpha: 0.1), dark: UIColor(red: 250 / 255, green: 157 / 255, blue: 59 / 255, alpha: 0.1)) // TAG_BACKGROUND_ORANGE
    static let tagTextGreen = weuiColor(light: UIColor(red: 6 / 255, green: 174 / 255, blue: 86 / 255, alpha: 1), dark: UIColor(red: 6 / 255, green: 174 / 255, blue: 86 / 255, alpha: 0.6)) // TAG_TEXT_GREEN / DARK_TAG_TEXT_GREEN
    static let tagBackgroundGreen = weuiColor(light: UIColor(red: 6 / 255, green: 174 / 255, blue: 86 / 255, alpha: 0.1), dark: UIColor(red: 6 / 255, green: 174 / 255, blue: 86 / 255, alpha: 0.1)) // TAG_BACKGROUND_GREEN
    static let tagTextBlue = weuiColor(light: UIColor(red: 16 / 255, green: 174 / 255, blue: 255 / 255, alpha: 1), dark: UIColor(red: 16 / 255, green: 174 / 255, blue: 255 / 255, alpha: 0.6)) // TAG_TEXT_BLUE / DARK_TAG_TEXT_BLUE
    static let tagBackgroundBlue = weuiColor(light: UIColor(red: 16 / 255, green: 174 / 255, blue: 255 / 255, alpha: 0.1), dark: UIColor(red: 16 / 255, green: 174 / 255, blue: 255 / 255, alpha: 0.1)) // TAG_BACKGROUND_BLUE
    static let tagTextBlack = weuiColor(light: .black.withAlphaComponent(0.5), dark: .white.withAlphaComponent(0.5)) // TAG_TEXT_BLACK / DARK_TAG_TEXT_BLACK
    static let tagBackgroundBlack = weuiColor(light: .black.withAlphaComponent(0.05), dark: .white.withAlphaComponent(0.05)) // TAG_BACKGROUND_BLACK / DARK_TAG_BACKGROUND_BLACK

    static let searchHeight: CGFloat = 36
    static let searchRadius: CGFloat = 6
    static let searchFont: CGFloat = 17
    static let cellHorizontalInset: CGFloat = 16
    static let cellTitleFont: CGFloat = 17
    static let cellDescriptionFont: CGFloat = 12
}

// weui-access.less embeds a 12 × 24 SVG mask for this accessory.
struct WeUIAccessory: View {
    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 2.454, y: 6.58))
            path.addLine(to: CGPoint(x: 3.514, y: 5.52))
            path.addLine(to: CGPoint(x: 9.294, y: 11.299))
            path.addQuadCurve(to: CGPoint(x: 9.294, y: 12.712), control: CGPoint(x: 9.70, y: 12.005))
            path.addLine(to: CGPoint(x: 3.514, y: 18.491))
            path.addLine(to: CGPoint(x: 2.454, y: 17.43))
            path.addLine(to: CGPoint(x: 7.879, y: 12.005))
            path.closeSubpath()
        }
        .fill(WeUIStyle.tertiaryText)
        .frame(width: 12, height: 24)
        .accessibilityHidden(true)
    }
}

// weui-badge.less: 12px text, .15em/.4em insets and 18px capsule radius.
struct WeUIBadge: View {
    var text: String? = nil

    var body: some View {
        Group {
            if let text {
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4.8)
                    .padding(.vertical, 1.8)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(WeUIStyle.warning, in: Capsule())
            } else {
                Circle()
                    .fill(WeUIStyle.warning)
                    .frame(width: 10, height: 10)
            }
        }
    }
}

// Member tag chip in the WeUI tag palette: 10px text, 4px/1px insets and a 3px radius.
// Administrators and the owner use the colored (orange) tone, ordinary members the
// neutral black tone, mirroring WeChat's colored 群主/管理员 labels.
struct WeUITagLabel: View {
    enum Tone { case orange, green, blue, black }

    let text: String
    var tone: Tone = .black

    private var foreground: Color {
        switch tone {
        case .orange: return WeUIStyle.tagTextOrange
        case .green: return WeUIStyle.tagTextGreen
        case .blue: return WeUIStyle.tagTextBlue
        case .black: return WeUIStyle.tagTextBlack
        }
    }

    private var background: Color {
        switch tone {
        case .orange: return WeUIStyle.tagBackgroundOrange
        case .green: return WeUIStyle.tagBackgroundGreen
        case .blue: return WeUIStyle.tagBackgroundBlue
        case .black: return WeUIStyle.tagBackgroundBlack
        }
    }

    var body: some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(background, in: RoundedRectangle(cornerRadius: 3))
    }
}

// weui-btn_global.less / weui-btn_primary.less: 48px, 17px, 8px radius,
// BRAND background and a 20% black pressed mask. The login action uses block width.
struct WeUIPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? .white : WeUIStyle.tertiaryText)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(isEnabled ? WeUIStyle.brand : WeUIStyle.separator, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.black.opacity(configuration.isPressed ? 0.2 : 0))
                    .allowsHitTesting(false)
            }
    }
}

// weui-cell_access.less overlays FG_3 while a row is pressed.
struct WeUICellButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                WeUIStyle.separator
                    .opacity(configuration.isPressed ? 1 : 0)
                    .allowsHitTesting(false)
            }
    }
}
