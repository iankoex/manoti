//
//  MessageAnalysing.swift
//  AppServices
//

import Foundation

/// The seam between the review flow and the on-device model.
///
/// Tests and previews use a fake analyser. Production uses `FoundationModelMessageAnalyser`.
@MainActor
public protocol MessageAnalysing {
    var availability: MessageAnalysisAvailability { get }
    func analyse(_ groups: [MessageAnalysisGroup]) async throws -> [MessageAnalysisTemplate]
}
