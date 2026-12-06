import SwiftUI
import ContactsUI

struct ContactImportDraft: Identifiable, Equatable {
    let id = UUID()
    var firstName: String
    var lastName: String = ""
    var phoneNumber: String

    var name: String { [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ") }

    /// Do not guess the country of a local number or silently strip extension digits.
    var internationalPhone: String? {
        let allowed = CharacterSet(charactersIn: "+0123456789 ()-.\u{00a0}")
        guard phoneNumber.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        var compact = phoneNumber.filter { $0 == "+" || ($0.isASCII && $0.isNumber) }
        if compact.hasPrefix("00") { compact = "+" + compact.dropFirst(2) }
        guard compact.hasPrefix("+"), compact.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }),
              (5...15).contains(compact.count - 1), compact.dropFirst().first != "0" else { return nil }
        return compact
    }
}

struct ContactImportResult {
    let submittedCount: Int
    let userIDs: [Int64]
    var matchedCount: Int { Set(userIDs.filter { $0 != 0 }).count }
}

/// One add-contact destination, shared by the home menu and Contacts' single header entry.
struct AddContactSheet: View {
    @Bindable var store: TelegramStore
    @State private var mode = 0
    @State private var username = ""
    @State private var firstName = ""
    @State private var lastName = ""
    @State private var phoneNumber = ""
    @State private var isWorking = false
    @State private var error: String?
    @State private var foundContact: ContactItem?
    @State private var showPhonePicker = false
    @State private var showReview = false
    @State private var pickedContacts: [ContactImportDraft] = []

    private var phoneDraft: ContactImportDraft {
        ContactImportDraft(firstName: firstName, lastName: lastName, phoneNumber: phoneNumber)
    }

    var body: some View {
        Group {
            if let contact = foundContact {
                NavigationStack { ContactProfileView(store: store, contact: contact) }
            } else {
                VStack(spacing: 0) {
                    WeChatSheetHeader(title: "添加联系人", cancelEnabled: !isWorking,
                                      actionTitle: isWorking ? "处理中…" : (mode == 0 ? "查找" : "添加"),
                                      actionEnabled: !isWorking && (mode == 0 ? !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      : phoneDraft.internationalPhone != nil && !firstName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)) { submit() }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Picker("添加方式", selection: $mode) {
                                Text("用户名").tag(0)
                                Text("手机号").tag(1)
                            }
                            .pickerStyle(.segmented).padding(16)
                            if mode == 0 {
                                WeChatFormField(title: "用户名", prompt: "Telegram 公开用户名", text: $username, identifier: true)
                                    .submitLabel(.search).onSubmit(submit)
                                Text("查找到用户后，可在资料页添加到联系人。")
                                    .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                            } else {
                                WeChatFormField(title: "名字", prompt: "输入名字", text: $firstName)
                                WeChatFormField(title: "姓氏", prompt: "可选", text: $lastName)
                                WeChatFormField(title: "手机号", prompt: "包含国家/地区代码，如 +886…", text: $phoneNumber, identifier: true)
                                    .keyboardType(.phonePad)
                                Text("确认添加时，会将此姓名和手机号提交给 Telegram。请填写包含 + 和国家/地区代码的完整号码。")
                                    .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                            }
                            WeChatSectionHeader(title: "手机联系人")
                            Button { pickedContacts = []; showPhonePicker = true } label: {
                                WeChatMenuRow(symbol: "person.crop.rectangle", title: "从手机通讯录选择")
                            }
                            .buttonStyle(WeUICellButtonStyle())
                            Text("仅使用你选择并确认导入的联系人，不自动同步通讯录。")
                                .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                            if let error { GroupSettingsError(text: error) }
                        }
                    }
                    .disabled(isWorking)
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        }
        .background(WeUIStyle.background)
        .interactiveDismissDisabled(isWorking)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: mode) { _, _ in error = nil }
        .sheet(isPresented: $showPhonePicker, onDismiss: {
            if !pickedContacts.isEmpty { showReview = true }
        }) {
            PhoneContactPicker { contacts in
                pickedContacts = contacts
                showPhonePicker = false
            }
        }
        .sheet(isPresented: $showReview) { ContactImportReview(store: store, contacts: pickedContacts) }
    }

    private func submit() {
        guard !isWorking else { return }
        error = nil
        if mode == 0 {
            guard !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            isWorking = true
            store.lookupContact(username: username) { contact, message in
                isWorking = false
                foundContact = contact
                error = message
            }
        } else {
            guard phoneDraft.internationalPhone != nil, !firstName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            isWorking = true
            store.importPhoneContacts([phoneDraft]) { result, message in
                isWorking = false
                if let userID = result?.userIDs.first, userID != 0 {
                    foundContact = ContactItem(id: userID, name: phoneDraft.name)
                } else {
                    error = message ?? "未找到该号码对应的 Telegram 用户。可能尚未注册，或对方的隐私设置不允许通过手机号查找。"
                }
            }
        }
    }
}

struct ContactImportReview: View {
    @Bindable var store: TelegramStore
    @State var contacts: [ContactImportDraft]
    @State private var isImporting = false
    @State private var result: ContactImportResult?
    @State private var error: String?
    @FocusState private var focusedContact: UUID?

    private var uniquePhoneCount: Int { Set(contacts.compactMap(\.internationalPhone)).count }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: result == nil ? "确认导入" : "导入结果",
                              leadingTitle: result == nil ? "取消" : "完成",
                              cancelEnabled: !isImporting,
                              actionTitle: result == nil ? (isImporting ? "导入中…" : "导入(\(uniquePhoneCount))") : nil,
                              actionEnabled: !isImporting && !contacts.isEmpty && contacts.allSatisfy { $0.internationalPhone != nil }) {
                guard !isImporting else { return }
                isImporting = true
                error = nil
                store.importPhoneContacts(contacts) { imported, message in
                    isImporting = false
                    result = imported
                    error = message
                }
            }
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let result {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 56)).foregroundStyle(WeUIStyle.brand)
                            .frame(maxWidth: .infinity).padding(.top, 32).accessibilityHidden(true)
                        Text("已匹配 \(result.matchedCount) 位 Telegram 联系人")
                            .font(.system(size: 19, weight: .semibold))
                            .frame(maxWidth: .infinity).padding(16)
                        Text("已提交 \(result.submittedCount) 个号码。未匹配的号码可能尚未注册，或对方限制了手机号查找。")
                            .font(.subheadline).foregroundStyle(WeUIStyle.secondaryText).padding(.horizontal, 16)
                    } else {
                        Text("确认后，仅将以下姓名和电话号码提交给 Telegram。你可以修改号码或移除联系人；同一号码会自动合并。")
                            .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                        ForEach($contacts) { $contact in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(contact.name).font(.body).foregroundStyle(WeUIStyle.primaryText)
                                    TextField("包含国家/地区代码的手机号", text: $contact.phoneNumber, axis: .vertical)
                                        .lineLimit(1...3)
                                        .focused($focusedContact, equals: contact.id)
                                        .id(contact.id)
                                        .keyboardType(.phonePad).textContentType(.telephoneNumber)
                                        .font(.subheadline).foregroundStyle(WeUIStyle.secondaryText)
                                        .accessibilityLabel("\(contact.name)的手机号")
                                    if contact.internationalPhone == nil {
                                        Text("请补充 + 和国家/地区代码，或移除此号码")
                                            .font(.caption).foregroundStyle(WeUIStyle.warning)
                                    }
                                }
                                Spacer(minLength: 0)
                                Button { contacts.removeAll { $0.id == contact.id } } label: {
                                    Image(systemName: "minus.circle.fill").foregroundStyle(WeUIStyle.warning)
                                        .font(.system(size: 20))
                                        .frame(width: 44, height: 44)
                                }
                                .accessibilityLabel("移除\(contact.name)的\(contact.phoneNumber)")
                            }
                            .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 12)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        if contacts.isEmpty { EmptyState(text: "没有待导入的联系人") }
                    }
                    if let error { GroupSettingsError(text: error) }
                }
            }
            .disabled(isImporting)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: focusedContact) { _, id in
                if let id { proxy.scrollTo(id, anchor: .center) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                if let id = focusedContact { proxy.scrollTo(id, anchor: .bottom) }
            }
            }
        }
        .background(WeUIStyle.background)
        .interactiveDismissDisabled(isImporting)
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// The system picker grants access to the explicitly selected contacts only.
/// No CNContactStore enumeration, contact-store observer, or background syncing is used.
private struct PhoneContactPicker: UIViewControllerRepresentable {
    let completion: ([ContactImportDraft]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }
    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController()
        picker.delegate = context.coordinator
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        return picker
    }
    func updateUIViewController(_ controller: CNContactPickerViewController, context: Context) {}

    final class Coordinator: NSObject, CNContactPickerDelegate {
        let completion: ([ContactImportDraft]) -> Void
        init(completion: @escaping ([ContactImportDraft]) -> Void) { self.completion = completion }
        func contactPickerDidCancel(_ picker: CNContactPickerViewController) { completion([]) }
        func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
            completion(contacts.flatMap { contact in
                contact.phoneNumbers.map { number in
                    ContactImportDraft(firstName: contact.givenName.isEmpty ?
                        (contact.familyName.isEmpty ? (contact.organizationName.isEmpty ? number.value.stringValue : contact.organizationName) : contact.familyName)
                        : contact.givenName,
                        lastName: contact.givenName.isEmpty ? "" : contact.familyName,
                        phoneNumber: number.value.stringValue)
                }
            })
        }
    }
}
