import SwiftUI
import UIKit

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

enum ShareService {
    static func payload(for item: MusicItem) -> [Any] {
        var result: [Any] = ["\(item.title) - \(item.artistName)"]
        if let url = item.url { result.append(url) }
        return result
    }
    static func playlistText(name: String, items: [MusicItem]) -> String {
        ([name, ""] + items.enumerated().map { "\($0.offset + 1). \($0.element.title) - \($0.element.artistName)" }).joined(separator: "\n")
    }
}
