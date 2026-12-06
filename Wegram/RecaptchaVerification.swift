import Foundation
import RecaptchaEnterprise

@MainActor
enum RecaptchaVerification {
    static func token(action: String, siteKey: String) async throws -> String {
        let client = try await Recaptcha.fetchClient(withSiteKey: siteKey)
        let recaptchaAction = action == "signup" ? RecaptchaAction.signup : RecaptchaAction(customAction: action)
        return try await client.execute(withAction: recaptchaAction, withTimeout: 15000)
    }

    static func message(for error: Error) -> String {
        if let error = error as? RecaptchaError {
            let detail = "安全验证失败：\(error.errorMessage)（\(error.code)）。"
            if error.errorCode == .errorInvalidPackageName {
                return detail + "当前应用标识不在该验证 key 允许的范围内，请检查应用标识与验证 key 配置。"
            }
            return detail
        }
        return "安全验证失败：\(error.localizedDescription)"
    }
}
