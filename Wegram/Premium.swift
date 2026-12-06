// Telegram Premium, adapted from Telegram-iOS's PremiumController / PremiumIntroScreen.
// Wegram renders the state, feature list and limits with the WeUI cell vocabulary used
// across the app; the actual purchase opens Telegram's web payment page (no StoreKit here).

import SwiftUI

/// One buy/upgrade option for Telegram Premium (TDLib premiumStatePaymentOption).
struct PremiumPaymentOption: Identifiable {
    let currency: String
    let amount: Int64
    let monthCount: Int
    let isCurrent: Bool
    let isUpgrade: Bool
    let paymentLink: [String: Any]

    var id: Int { monthCount }

    var priceText: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency.isEmpty ? "USD" : currency
        let value = Double(amount) / 100
        return formatter.string(from: NSNumber(value: value)) ?? "\(value) \(currency)"
    }

    var periodText: String {
        switch monthCount {
        case 1: return "1 个月"
        case 3: return "3 个月"
        case 6: return "6 个月"
        case 12: return "12 个月"
        default: return "\(monthCount) 个月"
        }
    }
}

/// One Premium feature (TDLib premiumFeature).
struct PremiumFeatureItem: Identifiable, Hashable {
    let tdlibType: String
    var id: String { tdlibType }

    var title: String {
        switch tdlibType {
        case "premiumFeatureIncreasedLimits": return "更高的上限"
        case "premiumFeatureIncreasedUploadFileSize": return "更大文件上传"
        case "premiumFeatureImprovedDownloadSpeed": return "更快下载"
        case "premiumFeatureVoiceRecognition": return "语音转文字"
        case "premiumFeatureDisabledAds": return "无广告"
        case "premiumFeatureUniqueReactions": return "更多表情回应"
        case "premiumFeatureUniqueStickers": return "专属贴纸"
        case "premiumFeatureCustomEmoji": return "自定义表情"
        case "premiumFeatureAdvancedChatManagement": return "高级聊天管理"
        case "premiumFeatureProfileBadge": return "个人资料徽章"
        case "premiumFeatureEmojiStatus": return "表情状态"
        case "premiumFeatureAnimatedProfilePhoto": return "动态头像"
        case "premiumFeatureForumTopicIcon": return "话题自定义图标"
        case "premiumFeatureAppIcons": return "应用图标"
        case "premiumFeatureRealTimeChatTranslation": return "实时翻译"
        case "premiumFeatureUpgradedStories": return "动态增强"
        case "premiumFeatureChatBoost": return "助力频道"
        case "premiumFeatureAccentColor": return "主题颜色"
        case "premiumFeatureBackgroundForBoth": return "双方聊天背景"
        case "premiumFeatureSavedMessagesTags": return "收藏标签"
        case "premiumFeatureMessagePrivacy": return "消息隐私"
        case "premiumFeatureLastSeenTimes": return "最后上线时间"
        case "premiumFeatureBusiness": return "Telegram Business"
        case "premiumFeatureMessageEffects": return "消息特效"
        case "premiumFeatureChecklists": return "清单消息"
        case "premiumFeaturePaidMessages": return "付费消息"
        case "premiumFeatureProtectPrivateChatContent": return "内容保护"
        case "premiumFeatureTextComposition": return "AI 撰写"
        case "premiumFeatureRichMessages": return "富文本消息"
        default: return "Telegram Premium 功能"
        }
    }

    var detail: String {
        switch tdlibType {
        case "premiumFeatureIncreasedLimits": return "可加入更多群组、置顶更多会话、收藏更多贴纸"
        case "premiumFeatureIncreasedUploadFileSize": return "上传最大 4 GB 的文件"
        case "premiumFeatureImprovedDownloadSpeed": return "下载媒体时获得更高速度"
        case "premiumFeatureVoiceRecognition": return "把语音消息转换为文字"
        case "premiumFeatureDisabledAds": return "在公开频道中不显示广告"
        case "premiumFeatureUniqueReactions": return "使用更多表情回应"
        case "premiumFeatureUniqueStickers": return "使用带特效的专属贴纸"
        case "premiumFeatureCustomEmoji": return "在消息和说明中使用自定义表情"
        case "premiumFeatureAdvancedChatManagement": return "调整主列表位置、默认归档与静音"
        case "premiumFeatureProfileBadge": return "在个人资料中显示 Premium 徽章"
        case "premiumFeatureEmojiStatus": return "在名字旁显示表情状态"
        case "premiumFeatureAnimatedProfilePhoto": return "在聊天与资料中播放动态头像"
        case "premiumFeatureForumTopicIcon": return "为论坛话题设置自定义表情图标"
        case "premiumFeatureAppIcons": return "选择更多应用图标"
        case "premiumFeatureRealTimeChatTranslation": return "实时翻译聊天消息"
        case "premiumFeatureUpgradedStories": return "动态的更多高级设置"
        case "premiumFeatureChatBoost": return "为频道助力"
        case "premiumFeatureAccentColor": return "自定义回复与资料的主题色"
        case "premiumFeatureBackgroundForBoth": return "为双方设置同一个聊天背景"
        case "premiumFeatureSavedMessagesTags": return "在收藏中使用标签"
        case "premiumFeatureMessagePrivacy": return "限制陌生人发来的语音与消息"
        case "premiumFeatureLastSeenTimes": return "查看他人的最后上线与已读时间"
        case "premiumFeatureBusiness": return "使用 Telegram Business 功能"
        case "premiumFeatureMessageEffects": return "使用全部消息特效"
        case "premiumFeatureChecklists": return "创建与使用清单消息"
        case "premiumFeaturePaidMessages": return "要求新会话为消息付费"
        case "premiumFeatureProtectPrivateChatContent": return "开启私聊内容保护"
        case "premiumFeatureTextComposition": return "使用 AI 撰写文本"
        case "premiumFeatureRichMessages": return "发送富文本消息"
        default: return ""
        }
    }

    var symbol: String {
        switch tdlibType {
        case "premiumFeatureIncreasedLimits": return "arrow.up.circle"
        case "premiumFeatureIncreasedUploadFileSize": return "arrow.up.doc"
        case "premiumFeatureImprovedDownloadSpeed": return "bolt"
        case "premiumFeatureVoiceRecognition": return "waveform"
        case "premiumFeatureDisabledAds": return "nosign"
        case "premiumFeatureUniqueReactions": return "face.smiling"
        case "premiumFeatureUniqueStickers": return "star"
        case "premiumFeatureCustomEmoji": return "face.dashed"
        case "premiumFeatureAdvancedChatManagement": return "slider.horizontal.3"
        case "premiumFeatureProfileBadge": return "checkmark.seal"
        case "premiumFeatureEmojiStatus": return "face.smiling.inverse"
        case "premiumFeatureAnimatedProfilePhoto": return "person.crop.circle.badge"
        case "premiumFeatureForumTopicIcon": return "bubble.left.and.bubble.right"
        case "premiumFeatureAppIcons": return "app.badge"
        case "premiumFeatureRealTimeChatTranslation": return "character.book.closed"
        case "premiumFeatureUpgradedStories": return "circle.dashed"
        case "premiumFeatureChatBoost": return "arrow.up.heart"
        case "premiumFeatureAccentColor": return "paintpalette"
        case "premiumFeatureBackgroundForBoth": return "photo.on.rectangle"
        case "premiumFeatureSavedMessagesTags": return "tag"
        case "premiumFeatureMessagePrivacy": return "hand.raised"
        case "premiumFeatureLastSeenTimes": return "clock"
        case "premiumFeatureBusiness": return "briefcase"
        case "premiumFeatureMessageEffects": return "sparkles"
        case "premiumFeatureChecklists": return "checklist"
        case "premiumFeaturePaidMessages": return "dollarsign.circle"
        case "premiumFeatureProtectPrivateChatContent": return "lock.doc"
        case "premiumFeatureTextComposition": return "text.badge.plus"
        case "premiumFeatureRichMessages": return "textformat"
        default: return "star"
        }
    }
}

/// One limit that Premium raises (TDLib premiumLimit).
struct PremiumLimitItem: Identifiable, Hashable {
    let tdlibType: String
    let defaultValue: Int
    let premiumValue: Int
    var id: String { tdlibType }

    var title: String {
        switch tdlibType {
        case "premiumLimitTypeSupergroupCount": return "可加入的群组和频道"
        case "premiumLimitTypePinnedChatCount": return "置顶会话"
        case "premiumLimitTypeCreatedPublicChatCount": return "可创建的公开链接"
        case "premiumLimitTypeSavedAnimationCount": return "收藏的 GIF"
        case "premiumLimitTypeFavoriteStickerCount": return "收藏的贴纸"
        case "premiumLimitTypeChatFolderCount": return "聊天文件夹"
        case "premiumLimitTypeChatFolderChosenChatCount": return "文件夹中的会话"
        case "premiumLimitTypePinnedArchivedChatCount": return "归档置顶会话"
        case "premiumLimitTypePinnedSavedMessagesTopicCount": return "收藏置顶话题"
        case "premiumLimitTypeMessageTextLength": return "消息文字长度"
        case "premiumLimitTypeCaptionLength": return "说明文字长度"
        case "premiumLimitTypeBioLength": return "简介长度"
        case "premiumLimitTypeChatFolderInviteLinkCount": return "文件夹邀请链接"
        case "premiumLimitTypeShareableChatFolderCount": return "可分享的文件夹"
        case "premiumLimitTypeActiveStoryCount": return "同时发布的动态"
        case "premiumLimitTypeWeeklyPostedStoryCount": return "每周动态数"
        case "premiumLimitTypeMonthlyPostedStoryCount": return "每月动态数"
        case "premiumLimitTypeStoryCaptionLength": return "动态说明长度"
        case "premiumLimitTypeStorySuggestedReactionAreaCount": return "动态建议回应"
        case "premiumLimitTypeSimilarChatCount": return "相似频道"
        case "premiumLimitTypeOwnedBotCount": return "拥有的机器人"
        case "premiumLimitTypeCustomTextCompositionStyleCount": return "自定义文本样式"
        default: return "更高的上限"
        }
    }
}

/// Telegram Premium page: subscription state, features and raised limits.
struct PremiumView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Telegram Premium")
            ScrollView {
                VStack(spacing: 10) {
                    heroCard
                    if !store.premiumFeatures.isEmpty {
                        WeChatSectionHeader(title: "Premium 功能")
                        VStack(spacing: 0) {
                            ForEach(store.premiumFeatures) { feature in
                                HStack(spacing: 12) {
                                    Image(systemName: feature.symbol)
                                        .font(.system(size: 18))
                                        .foregroundStyle(.white)
                                        .frame(width: 34, height: 34)
                                        .background(WeColors.green, in: RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(feature.title)
                                            .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                        if !feature.detail.isEmpty {
                                            Text(feature.detail)
                                                .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 16).padding(.vertical, 11)
                                if feature.id != store.premiumFeatures.last?.id {
                                    WeChatSeparator(inset: 62)
                                }
                            }
                        }
                        .background(WeUIStyle.surface)
                    }
                    if !store.premiumLimits.isEmpty {
                        WeChatSectionHeader(title: "上限对比")
                        VStack(spacing: 0) {
                            HStack {
                                Text("项目").font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                                Spacer()
                                Text("免费").font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                                    .frame(width: 64, alignment: .trailing)
                                Text("Premium").font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(WeColors.green).frame(width: 84, alignment: .trailing)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            ForEach(store.premiumLimits) { limit in
                                WeChatSeparator(inset: 16)
                                HStack {
                                    Text(limit.title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                                    Spacer(minLength: 8)
                                    Text(Self.format(limit.defaultValue))
                                        .font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                                        .frame(width: 64, alignment: .trailing)
                                    Text(Self.format(limit.premiumValue))
                                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(WeColors.green)
                                        .frame(width: 84, alignment: .trailing)
                                }
                                .padding(.horizontal, 16).padding(.vertical, 10)
                            }
                        }
                        .background(WeUIStyle.surface)
                    }
                    if store.premiumLoading && store.premiumFeatures.isEmpty {
                        ProgressView().padding(.top, 30)
                    }
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadPremium() }
        .refreshable { store.refreshPremium() }
    }

    private var heroCard: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(WeColors.green.opacity(0.14)).frame(width: 74, height: 74)
                Image(systemName: "star.circle.fill")
                    .font(.system(size: 44)).foregroundStyle(WeColors.green)
            }
            Text(store.isPremium ? "已订阅 Telegram Premium" : "升级到 Telegram Premium")
                .font(.system(size: 19, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
            if !store.premiumStateText.isEmpty {
                Text(store.premiumStateText)
                    .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("解锁更多功能与更高的上限，同时支持 Telegram 持续发展。")
                    .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !store.premiumPaymentOptions.isEmpty {
                VStack(spacing: 6) {
                    ForEach(store.premiumPaymentOptions) { option in
                        HStack {
                            Text(option.periodText).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                            if option.isUpgrade {
                                Text("升级").font(.system(size: 11)).foregroundStyle(WeColors.green)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(WeColors.green.opacity(0.12), in: Capsule())
                            }
                            Spacer()
                            Text(option.priceText).font(.system(size: 15, weight: .medium))
                                .foregroundStyle(WeUIStyle.primaryText)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(WeColors.canvas, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            Button {
                store.openPremiumPurchase()
            } label: {
                Text(store.isPremium ? "管理订阅" : "订阅 Telegram Premium")
            }
            .buttonStyle(WeUIPrimaryButtonStyle())
            Text("订阅将通过 Telegram 的网页支付完成；iOS 内购请使用官方客户端。")
                .font(.system(size: 11)).foregroundStyle(WeColors.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(WeUIStyle.surface)
    }

    private static func format(_ value: Int) -> String {
        if value <= 0 { return "—" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
