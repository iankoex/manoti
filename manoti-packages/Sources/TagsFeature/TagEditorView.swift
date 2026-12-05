//
//  TagEditorView.swift
//  TagsFeature
//

import AppModels
import AppServices
import Modifiers
import SwiftUI

struct TagEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TagService.self) private var tagService

    private let tag: Tag?

    @State private var name: String
    @State private var colorHex: String
    @State private var symbolName: String
    @State private var note: String
    @State private var errorMessage: String?

    init(tag: Tag?) {
        self.tag = tag
        _name = State(initialValue: tag?.name ?? "")
        _colorHex = State(initialValue: tag?.colorHex ?? ManotiPalette.accountColours[0])
        _symbolName = State(initialValue: tag?.symbolName ?? "tag")
        _note = State(initialValue: tag?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Tag") {
                    TextField("Name", text: $name)
                    TextField("Note (optional)", text: $note)
                }

                Section("Appearance") {
                    ManotiAppearancePicker(
                        colorHex: $colorHex,
                        symbolName: $symbolName,
                        colours: ManotiPalette.accountColours,
                        symbols: ManotiPalette.commonSymbols
                    )
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(tag == nil ? "New tag" : "Edit tag")
            .navigationBarTitleDisplayModeInlineCompat()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: dismiss.callAsFunction)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        do {
            if let tag {
                try tagService.updateTag(
                    tag,
                    name: name,
                    colorHex: colorHex,
                    symbolName: symbolName,
                    note: note
                )
            } else {
                try tagService.createTag(
                    name: name,
                    colorHex: colorHex,
                    symbolName: symbolName,
                    note: note
                )
            }

            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

extension View {
    @ViewBuilder
    fileprivate func navigationBarTitleDisplayModeInlineCompat() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
