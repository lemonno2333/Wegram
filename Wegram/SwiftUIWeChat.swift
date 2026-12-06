// Contact rows, section headers, separators and menu rows adapted from
// wxxsw/SwiftUI-WeChat, revision 8a0bab6269985615e687c6fb729216966cc46cd2.
// Copyright (c) 2019 Gesen. MIT License; see LICENSE-SwiftUI-WeChat.txt.
// Telegram data, selection controls and sheet navigation are Wegram adaptations.

import SwiftUI
import UIKit

/// Hidden custom headers must not disable UINavigationController's edge pop.
struct InteractivePopGesture: UIViewControllerRepresentable {
    var allowsPop = true

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.allowsPop = allowsPop
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.allowsPop = allowsPop
        controller.install()
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var allowsPop = true
        private weak var installedNavigationController: UINavigationController?
        private weak var previousDelegate: UIGestureRecognizerDelegate?
        private weak var previousContentDelegate: UIGestureRecognizerDelegate?

        override func loadView() { view = UIView(); view.isUserInteractionEnabled = false }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated); install()
            DispatchQueue.main.async { [weak self] in self?.install() }
        }
        override func didMove(toParent parent: UIViewController?) { super.didMove(toParent: parent); install() }

        func install() {
            guard let navigationController, let gesture = navigationController.interactivePopGestureRecognizer else { return }
            if gesture.delegate !== self { previousDelegate = gesture.delegate }
            installedNavigationController = navigationController
            gesture.delegate = self
            gesture.isEnabled = true
            if #available(iOS 26.0, *), let contentGesture = navigationController.interactiveContentPopGestureRecognizer {
                if contentGesture.delegate !== self { previousContentDelegate = contentGesture.delegate }
                contentGesture.delegate = self
                contentGesture.isEnabled = true
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard allowsPop, let navigation = installedNavigationController else { return false }
            guard navigation.viewControllers.count > 1, navigation.transitionCoordinator == nil else { return false }
            if #available(iOS 26.0, *), gestureRecognizer === navigation.interactiveContentPopGestureRecognizer,
               let pan = gestureRecognizer as? UIPanGestureRecognizer {
                let velocity = pan.velocity(in: navigation.view)
                let start = pan.location(in: navigation.view).x - pan.translation(in: navigation.view).x
                return start <= navigation.view.bounds.width * 0.55 && velocity.x > abs(velocity.y) * 1.2
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard #available(iOS 26.0, *), let navigation = installedNavigationController,
                  gestureRecognizer === navigation.interactiveContentPopGestureRecognizer else { return true }
            // Preserve sliders, input selection, carousels and other horizontal
            // controls; plain vertical lists can start a back swipe near center.
            var target = touch.view
            while let view = target, view !== navigation.view {
                if view is UIControl { return false }
                if let text = view as? UITextView, text.isEditable { return false }
                if let scroll = view as? UIScrollView,
                   scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                target = view.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            guard #available(iOS 26.0, *),
                  gestureRecognizer === installedNavigationController?.interactiveContentPopGestureRecognizer,
                  let scroll = otherGestureRecognizer.view as? UIScrollView,
                  otherGestureRecognizer === scroll.panGestureRecognizer else { return false }
            return scroll.contentSize.width <= scroll.bounds.width + 1
        }

        static func restore(_ controller: Controller) {
            guard let navigation = controller.installedNavigationController else { return }
            if let gesture = navigation.interactivePopGestureRecognizer, gesture.delegate === controller {
                gesture.delegate = controller.previousDelegate
            }
            if #available(iOS 26.0, *), let gesture = navigation.interactiveContentPopGestureRecognizer,
               gesture.delegate === controller { gesture.delegate = controller.previousContentDelegate }
        }
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) { Controller.restore(controller) }
}

struct WeChatSeparator: View {
    var inset: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(WeUIStyle.separator)
        }
        .frame(height: 0.5)
        .padding(.leading, inset)
        .accessibilityHidden(true)
    }
}

// Module/Contact/ContactList.swift: SectionHeader.
struct WeChatSectionHeader: View {
    let title: String
    @ScaledMetric(relativeTo: .subheadline) private var titleSize: CGFloat = 14

    var body: some View {
        Text(title)
            .font(.system(size: titleSize, weight: .medium))
            .foregroundStyle(WeUIStyle.secondaryText)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WeUIStyle.background)
            .accessibilityAddTraits(.isHeader)
    }
}

// Module/Contact/ContactRow.swift: 40pt avatar, 12pt gap, 10/16pt insets.
struct WeChatContactRow: View {
    let name: String
    var group = false
    var photoPath: String? = nil
    var assetName: String? = nil
    var selected: Bool? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 12) {
            if let selected {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 23, weight: .light))
                    .foregroundStyle(selected ? WeUIStyle.brand : WeUIStyle.tertiaryText)
                    .frame(width: 28)
                    .accessibilityHidden(true)
            }
            Avatar(name: name, group: group, size: 40, photoPath: photoPath, assetName: assetName)
                .accessibilityHidden(true)
            Text(name)
                .font(.callout)
                .foregroundStyle(WeUIStyle.primaryText)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WeUIStyle.surface)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { WeChatSeparator(inset: selected == nil ? 68 : 108) }
        .accessibilityElement(children: .combine)
        .accessibilityValue(selected.map { $0 ? "已选择" : "未选择" } ?? "")
    }
}

// Module/Me/MeRow.swift: full-width cell with a trailing detail indicator.
struct WeChatMenuRow: View {
    let symbol: String
    let title: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundStyle(WeUIStyle.secondaryText)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(title)
                .font(.callout)
                .foregroundStyle(WeUIStyle.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            WeUIAccessory()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 54)
        .background(WeUIStyle.surface)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 52) }
    }
}

struct WeChatSheetHeader: View {
    let title: String
    var leadingTitle = "取消"
    var cancelEnabled = true
    var actionTitle: String? = nil
    var actionEnabled = true
    var action: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 8) {
            Button(leadingTitle) { dismiss() }
                .foregroundStyle(WeUIStyle.primaryText)
                .frame(minWidth: 60, minHeight: 44)
                .disabled(!cancelEnabled)
            Spacer(minLength: 0)
            Text(title)
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Group {
                if let actionTitle {
                    Button(action: action) {
                        Text(actionTitle)
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(actionEnabled ? .white : WeUIStyle.tertiaryText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .frame(minWidth: 56, minHeight: 32)
                            .background(actionEnabled ? WeUIStyle.brand : WeUIStyle.separator,
                                        in: RoundedRectangle(cornerRadius: 5))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(!actionEnabled)
                } else {
                    Color.clear.frame(width: 60, height: 44)
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minHeight: 56)
        .background(WeUIStyle.background)
        .overlay(alignment: .bottom) { WeChatSeparator() }
        .buttonStyle(.plain)
    }
}

struct WeChatFormField: View {
    let title: String
    let prompt: String
    @Binding var text: String
    var multiline = false
    var identifier = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: multiline ? .top : .center, spacing: 16))
        layout {
            Text(title)
                .frame(width: stacked ? nil : 72, alignment: .leading)
                .padding(.top, multiline && !stacked ? 2 : 0)
            TextField(prompt, text: $text, axis: multiline ? .vertical : .horizontal)
                .lineLimit(multiline ? 3...6 : 1...1)
                .textInputAutocapitalization(identifier ? .never : .sentences)
                .autocorrectionDisabled(identifier)
                .accessibilityLabel(title)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.body)
        .foregroundStyle(WeUIStyle.primaryText)
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .frame(minHeight: 56)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }
}
