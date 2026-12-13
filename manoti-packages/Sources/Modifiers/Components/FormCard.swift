//
//  FormCard.swift
//  Modifiers
//

import SwiftUI

/// A rounded card that groups form rows, with dividers supplied between rows.
public struct FormCard<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 14))
    }
}

extension View {
    /// The standard inset and minimum height for a row inside a `FormCard`.
    public func formRow() -> some View {
        padding(.horizontal, 14)
            .frame(minHeight: 46)
    }
}
