//
//  SlateService.swift
//  The Vault
//
//  Runs scene/take detection over a set of clips and streams results to the
//  delegate (LibraryStore), the same shape as AnalysisService:
//
//   • detect(items:)          — free on-device pass, serial on a utility queue.
//   • readWithClaude(items:)  — opt-in, credit-metered fallback for clips the
//                               on-device pass couldn't settle; bounded
//                               concurrency like AIEnrichmentService.
//

import Foundation

protocol SlateServiceDelegate: AnyObject {
    func slates(_ service: SlateService, didDetect itemID: UUID, result: SlateInfo)
    func slates(_ service: SlateService, didReadWithAI itemID: UUID, result: AISlateResult, model: String)
    func slates(_ service: SlateService, didProgress fraction: Double, status: String)
    func slates(_ service: SlateService, didFail message: String)
    func slatesDidFinish(_ service: SlateService)
}

final class SlateService {
    weak var delegate: SlateServiceDelegate?

    private let queue = DispatchQueue(label: "com.thevault.slates", qos: .utility)
    private var cancelled = false
    private let reader = ClaudeSlateReader()
    private let maxConcurrent = 4

    /// On-device detection. The caller passes only clips that need it.
    func detect(items: [MediaItem]) {
        guard !items.isEmpty else { delegate?.slatesDidFinish(self); return }
        cancelled = false
        queue.async { [weak self] in
            guard let self else { return }
            let total = items.count
            for (index, item) in items.enumerated() {
                if self.cancelled { break }
                if let result = SlateDetector.detect(item) {
                    self.delegate?.slates(self, didDetect: item.id, result: result)
                }
                self.delegate?.slates(self, didProgress: Double(index + 1) / Double(total),
                                      status: "Reading slates — \(index + 1)/\(total)")
            }
            self.delegate?.slatesDidFinish(self)
        }
    }

    /// Claude fallback for unclear / no-slate clips. Spends credits.
    func readWithClaude(items: [MediaItem], apiKey: String) {
        guard !items.isEmpty else { delegate?.slatesDidFinish(self); return }
        cancelled = false
        Task.detached(priority: .userInitiated) { [weak self] in
            await self?.runClaude(items: items, apiKey: apiKey)
        }
    }

    func cancelAll() { cancelled = true }

    private func runClaude(items: [MediaItem], apiKey: String) async {
        let total = items.count
        var completed = 0
        var index = 0
        var authFailed = false
        var otherFailures = 0
        let reader = self.reader

        while index < items.count, !authFailed, !cancelled {
            let chunk = Array(items[index..<min(index + maxConcurrent, items.count)])
            index += chunk.count

            let results = await withTaskGroup(
                of: (UUID, Result<AISlateResult, AITaggerError>).self
            ) { group -> [(UUID, Result<AISlateResult, AITaggerError>)] in
                for item in chunk {
                    group.addTask {
                        // Include the tail when the head showed nothing.
                        let includeTail = item.slate.map { !$0.slateSeen && $0.visualReading == nil } ?? true
                        do {
                            let r = try await reader.read(item: item, transcript: item.slate?.transcript,
                                                          includeTail: includeTail, apiKey: apiKey)
                            return (item.id, .success(r))
                        } catch let e as AITaggerError {
                            return (item.id, .failure(e))
                        } catch {
                            return (item.id, .failure(.badResponse))
                        }
                    }
                }
                var acc: [(UUID, Result<AISlateResult, AITaggerError>)] = []
                for await r in group { acc.append(r) }
                return acc
            }

            for (id, result) in results {
                switch result {
                case .success(let r):
                    delegate?.slates(self, didReadWithAI: id, result: r, model: reader.modelName)
                case .failure(.invalidKey):
                    authFailed = true
                case .failure:
                    otherFailures += 1
                }
                completed += 1
                delegate?.slates(self, didProgress: Double(completed) / Double(total),
                                 status: "Reading slates with AI — \(completed)/\(total)")
            }
        }

        if authFailed {
            delegate?.slates(self, didFail: AITaggerError.invalidKey.message)
        } else if otherFailures > 0 {
            delegate?.slates(self, didFail: "Claude couldn't read \(otherFailures) clip(s); they're unchanged.")
        }
        delegate?.slatesDidFinish(self)
    }
}
