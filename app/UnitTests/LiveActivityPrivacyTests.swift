import AppIntents
import Foundation

@main struct LiveActivityPrivacyTests {
    static func main() throws {
        // An activity created by an older build can still be displayed after an update.
        let old = Data(#"{"phase":"approval","sessionId":"qa-session","title":"private-title","detail":"private-detail","others":0,"approval":{"eventId":"qa-event","agentId":"qa-session"},"startedAt":0}"#.utf8)
        let state = try JSONDecoder().decode(DshActivityAttributes.ContentState.self, from: old)
        let encoded = try JSONEncoder().encode(state)
        let fields = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        precondition(fields["title"] == nil && fields["detail"] == nil)
        precondition(!String(decoding: encoded, as: UTF8.self).contains("private-"))
        precondition(state.approval?.eventId == "qa-event" && state.url == DshLink.session("qa-session").url)
        guard case .requiresLocalDeviceAuthentication = AnswerApprovalIntent.authenticationPolicy else {
            preconditionFailure("Approval actions must require an unlocked device")
        }
        print("Live Activity: legacy state decodes, private text stays out, session route and approval identity survive")
    }
}
