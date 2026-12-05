//
//  WorkspaceJSONCoding.swift
//  AppModels
//

import Foundation

/// Workspace records store cross-record references as scalar UUIDs and JSON strings, never
/// SwiftData relationships. This keeps a workspace out of the personal object graph and
/// gives the future CloudKit transport a simple, record-shaped payload.
nonisolated enum WorkspaceJSONCoding {
    static func encodeUUIDs(_ ids: [UUID]) -> String {
        let sorted = Array(Set(ids)).sorted { $0.uuidString < $1.uuidString }
        guard let data = try? JSONEncoder().encode(sorted.map(\.uuidString)),
            let string = String(data: data, encoding: .utf8)
        else {
            return "[]"
        }

        return string
    }

    static func decodeUUIDs(_ json: String) -> [UUID] {
        guard !json.isEmpty,
            let data = json.data(using: .utf8),
            let strings = try? JSONDecoder().decode([String].self, from: data)
        else {
            return []
        }

        return strings.compactMap(UUID.init(uuidString:))
    }
}
