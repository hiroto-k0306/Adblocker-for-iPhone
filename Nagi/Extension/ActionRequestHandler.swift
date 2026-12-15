import Foundation

final class ActionRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        do {
            let url = try RuleStore.live().blockerURL()
            guard let provider = NSItemProvider(contentsOf: url) else { throw CocoaError(.fileReadCorruptFile) }
            let item = NSExtensionItem()
            item.attachments = [provider]
            context.completeRequest(returningItems: [item], completionHandler: nil)
        } catch {
            context.cancelRequest(withError: error)
        }
    }
}
