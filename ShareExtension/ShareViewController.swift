import UIKit
import UniformTypeIdentifiers
import MobileCoreServices

/// 「发送到 Wegram」分享扩展：把共享的文字、图片或文件写入 App Group，
/// 由主应用在回到前台时读取并呈现转发界面。扩展不直接访问 TDLib。
final class ShareViewController: UIViewController {
    private struct SharedPayload: Codable {
        var kind: String
        var text: String?
        var fileName: String?
    }

    private let appGroupID = Bundle.main.object(forInfoDictionaryKey: "WegramAppGroup") as? String ?? "group.org.example.wegram"
    private let statusLabel = UILabel()
    private let previewTextView = UITextView()
    private var pendingText: String?
    private var pendingFileURL: URL?
    private var pendingFileName: String?
    private var pendingKind: String = "text"

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.95, alpha: 1)
        setupHeader()
        setupPreview()
        extractSharedContent()
    }

    private func setupHeader() {
        let title = UILabel()
        title.text = "发送到 Wegram"
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.textAlignment = .center
        title.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(title)

        let cancel = UIButton(type: .system)
        cancel.setTitle("取消", for: .normal)
        cancel.setTitleColor(.darkGray, for: .normal)
        cancel.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        cancel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cancel)

        let send = UIButton(type: .system)
        send.setTitle("发送", for: .normal)
        send.setTitleColor(UIColor(red: 0.07, green: 0.78, blue: 0.45, alpha: 1), for: .normal)
        send.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        send.addTarget(self, action: #selector(sendTapped), for: .touchUpInside)
        send.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(send)

        statusLabel.text = "正在读取共享内容…"
        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = .secondaryLabel
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            title.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            title.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
            cancel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            cancel.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            send.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            send.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            statusLabel.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 10),
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])
    }

    private func setupPreview() {
        previewTextView.isEditable = false
        previewTextView.font = .systemFont(ofSize: 15)
        previewTextView.backgroundColor = .white
        previewTextView.layer.cornerRadius = 10
        previewTextView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(previewTextView)
        NSLayoutConstraint.activate([
            previewTextView.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 16),
            previewTextView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            previewTextView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            previewTextView.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
        ])
    }

    private func extractSharedContent() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            statusLabel.text = "无法读取共享内容"; return
        }
        let attachments = items.flatMap { $0.attachments ?? [] }
        for provider in attachments {
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
                    DispatchQueue.main.async { self?.handleImageData(data) }
                }
                return
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [weak self] item, _ in
                    DispatchQueue.main.async {
                        let text = item as? String ?? (item as? URL)?.absoluteString ?? ""
                        self?.handleText(text)
                    }
                }
                return
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
                    DispatchQueue.main.async {
                        if let url = item as? URL { self?.handleFileURL(url) }
                    }
                }
                return
            }
        }
        statusLabel.text = "没有可发送的内容"
    }

    private func handleText(_ text: String) {
        pendingText = text; pendingKind = "text"
        previewTextView.text = text
        statusLabel.text = "将把文字发送到 Wegram"
    }

    private func handleImageData(_ data: Data?) {
        guard let data else { statusLabel.text = "图片读取失败"; return }
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else {
            statusLabel.text = "无法访问共享目录"; return
        }
        let name = "shared-\(UUID().uuidString).png"
        let url = container.appendingPathComponent(name)
        do {
            try data.write(to: url)
            pendingFileURL = url; pendingFileName = name; pendingKind = "image"
            previewTextView.text = "[图片] \(name)"
            statusLabel.text = "将把图片发送到 Wegram"
        } catch {
            statusLabel.text = "图片保存失败"
        }
    }

    private func handleFileURL(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else {
            statusLabel.text = "无法访问共享目录"; return
        }
        let name = UUID().uuidString + "-" + url.lastPathComponent
        let target = container.appendingPathComponent(name)
        do {
            try FileManager.default.copyItem(at: url, to: target)
            pendingFileURL = target; pendingFileName = name; pendingKind = "file"
            previewTextView.text = "[文件] \(url.lastPathComponent)"
            statusLabel.text = "将把文件发送到 Wegram"
        } catch {
            statusLabel.text = "文件复制失败"
        }
    }

    @objc private func cancelTapped() {
        extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: 0))
    }

    @objc private func sendTapped() {
        let payload = SharedPayload(kind: pendingKind, text: pendingText,
                                    fileName: pendingFileName)
        guard let defaults = UserDefaults(suiteName: appGroupID) else {
            statusLabel.text = "无法访问共享目录"; return
        }
        if let data = try? JSONEncoder().encode(payload) {
            defaults.set(data, forKey: "wegram-pending-share")
        }
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
