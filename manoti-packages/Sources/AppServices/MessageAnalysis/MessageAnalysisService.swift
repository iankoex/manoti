//
//  MessageAnalysisService.swift
//  AppServices
//

import AppModels
import Foundation
import Observation

/// Orchestrates the read-only Phase 1 analysis. It never writes to SwiftData.
@MainActor
@Observable
public final class MessageAnalysisService {
    private let inboxService: InboxService
    private let analyser: any MessageAnalysing

    public init(inboxService: InboxService, analyser: any MessageAnalysing) {
        self.inboxService = inboxService
        self.analyser = analyser
    }

    public var availability: MessageAnalysisAvailability {
        analyser.availability
    }

    public func activeMessageCount() -> Int {
        ((try? inboxService.unparsed()) ?? []).count
    }

    public func analyse() async throws -> [MessageAnalysisTemplate] {
        let messages = try inboxService.unparsed()
        guard !messages.isEmpty else {
            throw MessageAnalysisError.noMessages
        }

        let inputs = messages.map { message in
            MessageAnalysisInput(
                id: message.id,
                sender: message.sender,
                rawText: message.rawText,
                receivedAt: message.receivedAt
            )
        }
        let groups = MessageAnalysisGrouping.group(inputs)
        guard !groups.isEmpty else {
            throw MessageAnalysisError.noMessages
        }

        do {
            return try await analyser.analyse(groups)
        } catch let error as MessageAnalysisError {
            throw error
        } catch is CancellationError {
            throw MessageAnalysisError.cancelled
        } catch {
            if Task.isCancelled {
                throw MessageAnalysisError.cancelled
            }
            throw MessageAnalysisError.modelFailure(error.localizedDescription)
        }
    }
}
