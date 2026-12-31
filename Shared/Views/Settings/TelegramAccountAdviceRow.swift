import SwiftUI
import LelvoCore

/// One suggestion about the Telegram account, with where to do it. It can be closed for good.
struct TelegramAccountAdviceRow: View {
    let advice: TelegramAccountAdvice
    @AppStorage(Prefs.Key.accountAdviceClosed) private var closed = ""

    var body: some View {
        if TelegramAccountAdvice.shown(advice, closed: closed) != nil {
            VStack(alignment: .leading, spacing: 6) {
                Label(text, systemImage: "lock.shield")
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                Text("In Telegram: Settings → Privacy and Security → Two-Step Verification.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Don't show again") { closed = TelegramAccountAdvice.closing(advice, closed: closed) }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
            }
            .padding(.vertical, 4)
        }
    }

    private var text: String {
        switch advice {
        case .addTwoStepPassword:
            return "Your Telegram account has no two-step password. Anyone who gets a login code can open the account and delete your library."
        case .addRecoveryEmail:
            return "Your two-step password has no recovery email. If you forget it, Telegram can only reset the account, and your library goes with it."
        }
    }
}
