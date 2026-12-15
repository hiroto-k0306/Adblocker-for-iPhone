import Foundation
import SafariServices

final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        var enabled = false
        if let item = context.inputItems.first as? NSExtensionItem,
           let message = item.userInfo?[SFExtensionMessageKey] as? [String: Any],
           message["kind"] as? String == "nagi-video",
           let host = message["host"] as? String, host.utf8.count < 40 {
            enabled = RuleStore.live().videoAllowed(host: host)
        }
        let reply = NSExtensionItem()
        reply.userInfo = [SFExtensionMessageKey: ["enabled": enabled]]
        context.completeRequest(returningItems: [reply], completionHandler: nil)
    }
}
