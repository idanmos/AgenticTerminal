import Foundation

/// Token counts for one or more model responses, split by the four billing categories. Cache reads
/// dominate for coding agents, so they're tracked separately rather than lumped into "input".
struct TokenUsage: Equatable, Sendable {
    var input = 0
    var output = 0
    var cacheCreation = 0
    var cacheRead = 0

    static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            input: lhs.input + rhs.input,
            output: lhs.output + rhs.output,
            cacheCreation: lhs.cacheCreation + rhs.cacheCreation,
            cacheRead: lhs.cacheRead + rhs.cacheRead
        )
    }

    var total: Int { input + output + cacheCreation + cacheRead }
}

/// Per-million-token prices (USD) for a model's four billing categories.
struct ModelPricing: Sendable {
    let inputPerMTok: Double
    let outputPerMTok: Double
    let cacheWritePerMTok: Double
    let cacheReadPerMTok: Double
}

/// The result of summing a session's transcript: total spend + the token breakdown + message count.
struct CostSummary: Equatable, Sendable {
    var usage = TokenUsage()
    var costUSD = 0.0
    var messageCount = 0

    static let zero = CostSummary()
}

/// Local cost computation - no network. Mirrors how ccusage prices Claude Code's transcript JSONL:
/// each assistant line carries `message.model` + `message.usage`, and cost = tokens x the model's
/// per-category price. The price table is a static default and is meant to be updatable config.
enum CostCalculator {
    /// Matched by substring against the model name (e.g. "claude-opus-4-8" -> opus). Prices are the
    /// published per-MTok rates (input / output, cache-write ~1.25x input, cache-read ~0.1x input)
    /// and should be refreshed when Anthropic changes pricing.
    static let pricingTable: [(match: String, pricing: ModelPricing)] = [
        ("opus", ModelPricing(inputPerMTok: 5, outputPerMTok: 25, cacheWritePerMTok: 6.25, cacheReadPerMTok: 0.5)),
        ("sonnet", ModelPricing(inputPerMTok: 3, outputPerMTok: 15, cacheWritePerMTok: 3.75, cacheReadPerMTok: 0.3)),
        ("haiku", ModelPricing(inputPerMTok: 0.8, outputPerMTok: 4, cacheWritePerMTok: 1.0, cacheReadPerMTok: 0.08)),
    ]

    /// Fallback for an unrecognized model so the meter still moves (Sonnet-tier).
    static let defaultPricing = ModelPricing(inputPerMTok: 3, outputPerMTok: 15, cacheWritePerMTok: 3.75, cacheReadPerMTok: 0.3)

    static func pricing(for model: String) -> ModelPricing {
        let lowered = model.lowercased()
        return pricingTable.first { lowered.contains($0.match) }?.pricing ?? defaultPricing
    }

    static func cost(_ usage: TokenUsage, model: String) -> Double {
        let p = pricing(for: model)
        return Double(usage.input) / 1_000_000 * p.inputPerMTok
            + Double(usage.output) / 1_000_000 * p.outputPerMTok
            + Double(usage.cacheCreation) / 1_000_000 * p.cacheWritePerMTok
            + Double(usage.cacheRead) / 1_000_000 * p.cacheReadPerMTok
    }

    /// Parses a Claude Code transcript (newline-delimited JSON) and sums usage + cost, de-duplicating
    /// by message id so a replayed/duplicated line isn't double-counted. Lenient: malformed lines and
    /// lines without usage are skipped.
    static func summarize(transcript data: Data) -> CostSummary {
        guard let text = String(data: data, encoding: .utf8) else { return .zero }
        let decoder = JSONDecoder()
        var summary = CostSummary()
        var seenMessageIDs = Set<String>()

        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let lineData = line.data(using: .utf8),
                  let parsed = try? decoder.decode(TranscriptLine.self, from: lineData),
                  let message = parsed.message,
                  let usageBlock = message.usage else { continue }

            if let id = message.id {
                guard seenMessageIDs.insert(id).inserted else { continue } // already counted
            }

            let usage = TokenUsage(
                input: usageBlock.inputTokens ?? 0,
                output: usageBlock.outputTokens ?? 0,
                cacheCreation: usageBlock.cacheCreationInputTokens ?? 0,
                cacheRead: usageBlock.cacheReadInputTokens ?? 0
            )
            guard usage.total > 0 else { continue }

            summary.usage = summary.usage + usage
            summary.costUSD += cost(usage, model: message.model ?? "")
            summary.messageCount += 1
        }

        return summary
    }

    // MARK: - Lenient transcript decoding

    private struct TranscriptLine: Decodable {
        let message: MessageBlock?

        struct MessageBlock: Decodable {
            let id: String?
            let model: String?
            let usage: UsageBlock?
        }

        struct UsageBlock: Decodable {
            let inputTokens: Int?
            let outputTokens: Int?
            let cacheCreationInputTokens: Int?
            let cacheReadInputTokens: Int?

            enum CodingKeys: String, CodingKey {
                case inputTokens = "input_tokens"
                case outputTokens = "output_tokens"
                case cacheCreationInputTokens = "cache_creation_input_tokens"
                case cacheReadInputTokens = "cache_read_input_tokens"
            }
        }
    }
}
