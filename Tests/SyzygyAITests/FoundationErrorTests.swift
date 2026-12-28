import SyzygyFoundation
import Testing
@testable import SyzygyAI

@Suite("AIError as SyzygyError")
struct FoundationErrorTests {
    @Test(arguments: [
        (AIError.Code.authentication, "unauthenticated", false),
        (.permissionDenied, "forbidden", false),
        (.rateLimited, "server_error", true),
        (.provider, "server_error", true),
        (.network, "network_unavailable", true),
        (.streamInterrupted, "network_unavailable", true),
        (.timeout, "timeout", true),
        (.notFound, "not_found", false),
        (.invalidResponse, "decoding_failed", false),
        (.cancelled, "cancelled", false),
        (.invalidRequest, "invalid_request", false),
        (.contextLengthExceeded, "context_length_exceeded", false)
    ])
    func mapsEveryCode(code: AIError.Code, foundation: String, retryable: Bool) {
        let error = AIError(code, "m")
        let shared: any SyzygyError = error
        #expect(shared.code.rawValue == foundation)
        #expect(shared.message == "m")
        #expect(shared.severity == (code == .cancelled ? .info : .error))
        #expect(shared.isRetryable == retryable)
        #expect(error.code == code)
    }

    @Test func keepsItsCause() {
        struct Cause: Error {}
        let shared: any SyzygyError = AIError(.network, "m", cause: Cause())
        #expect(shared.underlyingError is Cause)
        #expect(shared.errorDescription == "m")
    }

    @Test("toSyzygyError keeps the code and message and carries the AIError")
    func converts() {
        for code in AIError.Code.allCases {
            let error = AIError(code, "m")
            let converted = error.toSyzygyError()
            #expect(converted.code.rawValue == error.foundationCode.rawValue)
            #expect(converted.message == "m")
            #expect(converted.severity == error.severity)
            #expect((converted.underlyingError as? AIError)?.code == code)
        }
    }
}
