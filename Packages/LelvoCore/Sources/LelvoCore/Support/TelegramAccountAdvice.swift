import Foundation

/// What to suggest about the Telegram account a library lives in. The library goes when the account goes, so the two
/// ways to lose an account that its owner can close in a minute are worth one quiet row in Settings.
public enum TelegramAccountAdvice: String, Sendable, Equatable {
    /// A login code alone opens the account.
    case addTwoStepPassword
    /// Forgetting the password leaves only an account reset, which deletes everything in it.
    case addRecoveryEmail

    public static func advice(hasPassword: Bool, hasRecoveryEmail: Bool) -> TelegramAccountAdvice? {
        if !hasPassword { return .addTwoStepPassword }
        return hasRecoveryEmail ? nil : .addRecoveryEmail
    }

    /// Closing one suggestion doesn't hide the other: they are different risks.
    public static func shown(_ advice: TelegramAccountAdvice?, closed: String) -> TelegramAccountAdvice? {
        guard let advice, !closed.split(separator: ",").contains(Substring(advice.rawValue)) else { return nil }
        return advice
    }

    public static func closing(_ advice: TelegramAccountAdvice, closed: String) -> String {
        closed.isEmpty ? advice.rawValue : closed + "," + advice.rawValue
    }
}
