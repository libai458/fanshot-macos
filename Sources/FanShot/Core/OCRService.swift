import CoreGraphics
import Foundation
import Vision

final class OCRService: Sendable {
    static let shared = OCRService()
    private init() {}

    func recognize(image: CGImage) async -> OCRResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var recognizedLines: [String] = []
                var qrPayloads: [String] = []

                let textRequest = VNRecognizeTextRequest { request, _ in
                    guard let observations = request.results as? [VNRecognizedTextObservation] else { return }
                    for obs in observations {
                        if let top = obs.topCandidates(1).first {
                            recognizedLines.append(top.string)
                        }
                    }
                }
                textRequest.recognitionLevel = .accurate
                textRequest.usesLanguageCorrection = true
                textRequest.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP"]

                let barcodeRequest = VNDetectBarcodesRequest { request, _ in
                    guard let observations = request.results as? [VNBarcodeObservation] else { return }
                    for obs in observations {
                        if let payload = obs.payloadStringValue, !payload.isEmpty {
                            qrPayloads.append(payload)
                        }
                    }
                }

                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
                    try handler.perform([textRequest, barcodeRequest])
                } catch {
                    // Try text alone if barcode request fails on unusual image sizes.
                    try? handler.perform([textRequest])
                }

                let fullText = recognizedLines.joined(separator: "\n")
                let uniqueQR = Array(NSOrderedSet(array: qrPayloads)) as? [String] ?? qrPayloads
                continuation.resume(returning: OCRResult(
                    text: fullText,
                    qrCodes: uniqueQR,
                    lineCount: recognizedLines.count
                ))
            }
        }
    }
}
