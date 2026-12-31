import Testing
@testable import LelvoCore

@Suite struct TelegramAccountAdviceTests {
    @Test func suggestsTheMissingStep() {
        #expect(TelegramAccountAdvice.advice(hasPassword: false, hasRecoveryEmail: false) == .addTwoStepPassword)
        #expect(TelegramAccountAdvice.advice(hasPassword: true, hasRecoveryEmail: false) == .addRecoveryEmail)
        #expect(TelegramAccountAdvice.advice(hasPassword: true, hasRecoveryEmail: true) == nil)
    }

    @Test func aClosedSuggestionStaysClosedAndTheOtherStillShows() {
        let closed = TelegramAccountAdvice.closing(.addTwoStepPassword, closed: "")
        #expect(TelegramAccountAdvice.shown(.addTwoStepPassword, closed: closed) == nil)
        #expect(TelegramAccountAdvice.shown(.addRecoveryEmail, closed: closed) == .addRecoveryEmail)
        let both = TelegramAccountAdvice.closing(.addRecoveryEmail, closed: closed)
        #expect(TelegramAccountAdvice.shown(.addRecoveryEmail, closed: both) == nil)
        #expect(TelegramAccountAdvice.shown(.addTwoStepPassword, closed: both) == nil)
        #expect(TelegramAccountAdvice.shown(nil, closed: "") == nil)
    }
}
