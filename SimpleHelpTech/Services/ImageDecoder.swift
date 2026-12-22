import Foundation
import UIKit

enum ImageDecoder {
    static func image(from dataURL: String) -> UIImage? {
        let trimmed = dataURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let base64: String
        if let comma = trimmed.firstIndex(of: ",") {
            base64 = String(trimmed[trimmed.index(after: comma)...])
        } else {
            base64 = trimmed
        }

        guard let data = Data(base64Encoded: base64, options: [.ignoreUnknownCharacters]) else {
            return nil
        }
        return UIImage(data: data)
    }
}
