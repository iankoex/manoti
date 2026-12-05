//
//  WorkspaceTag.swift
//  AppModels
//

import Foundation
import SwiftData

/// A tag owned by a workspace. Personal tags are never copied into a workspace.
@Model
public final class WorkspaceTag {
    public var id: UUID = UUID()
    public var workspaceID: UUID = UUID()
    public var name: String = ""
    public var colorHex: String = "#2F80ED"
    public var symbolName: String = "tag"
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(
        id: UUID = UUID(),
        workspaceID: UUID,
        name: String,
        colorHex: String = "#2F80ED",
        symbolName: String = "tag",
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.name = name
        self.colorHex = colorHex
        self.symbolName = symbolName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
