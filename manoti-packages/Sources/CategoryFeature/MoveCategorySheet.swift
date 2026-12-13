//
//  MoveCategorySheet.swift
//  CategoryFeature
//

import AppModels
import AppServices
import Modifiers
import SwiftUI

/// Sheet that moves one category into another group.
///
/// The editor's group picker performs the same operation with the full form; this sheet is the
/// quick path from the categories list.
public struct MoveCategorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(CategoryService.self) private var categoryService

    private let category: SpendingCategory
    private let groups: [CategoryGroup]

    @State private var errorMessage: String?

    public init(category: SpendingCategory, groups: [CategoryGroup]) {
        self.category = category
        self.groups = groups
    }

    public var body: some View {
        NavigationStack {
            List {
                if availableGroups.isEmpty {
                    Section {
                        Text("Add another group first.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        ForEach(availableGroups) { group in
                            Button {
                                move(to: group)
                            } label: {
                                HStack(spacing: ManotiSpacing.medium) {
                                    Label {
                                        Text(group.name)
                                    } icon: {
                                        Image(systemName: group.symbolName)
                                            .foregroundStyle(ManotiColor.forHex(group.colorHex))
                                    }

                                    Spacer(minLength: 0)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Move \(category.name)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: dismiss.callAsFunction)
                }
            }
            .alert(
                "Could not move category",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var availableGroups: [CategoryGroup] {
        groups
            .filter { !$0.isArchived && $0.id != category.group?.id }
            .sorted { lhs, rhs in
                if lhs.sortIndex != rhs.sortIndex {
                    return lhs.sortIndex < rhs.sortIndex
                }

                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    private func move(to group: CategoryGroup) {
        do {
            try categoryService.moveCategory(category, to: group)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
