import AppPackageExtensions
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Shared colour and SF Symbol controls for editable Manoti entities.
public struct ManotiAppearancePicker: View {
    @Binding private var colorHex: String
    @Binding private var symbolName: String
    @State private var isShowingSymbolPicker = false
    @State private var searchText = ""
    /// The system colour picker needs a stable state to open with; a computed binding
    /// recreated on every render made it start from its own default colour.
    @State private var customColor: Color

    private let colours: [String]
    private let presetSymbols: [String]
    private let symbols: [String]

    public init(
        colorHex: Binding<String>,
        symbolName: Binding<String>,
        colours: [String],
        symbols: [String]
    ) {
        _colorHex = colorHex
        _symbolName = symbolName
        _customColor = State(initialValue: ManotiColor.forHex(colorHex.wrappedValue))
        self.colours = colours
        presetSymbols = Array(symbols.prefix(5))
        self.symbols = Array(Set(symbols + ManotiPalette.commonSymbols + [symbolName.wrappedValue])).sorted()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            colorChoices
            symbolChoice
        }
        .sheet(isPresented: $isShowingSymbolPicker) {
            symbolPicker
        }
    }

    private var colorChoices: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                ForEach(colours, id: \.self) { hex in
                    Button {
                        colorHex = hex
                        customColor = ManotiColor.forHex(hex)
                    } label: {
                        Circle()
                            .fill(ManotiColor.forHex(hex))
                            .frame(width: 30, height: 30)
                            .overlay {
                                if sameColour(colorHex, hex) {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .shadow(color: .black.opacity(0.25), radius: 1)
                                }
                            }
                            .overlay {
                                Circle()
                                    .strokeBorder(
                                        .primary.opacity(sameColour(colorHex, hex) ? 0.7 : 0),
                                        lineWidth: 2
                                    )
                                    .padding(-3)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Colour \(hex)")
                    .accessibilityAddTraits(sameColour(colorHex, hex) ? .isSelected : [])
                }

                ColorPicker(
                    "Custom colour",
                    selection: $customColor,
                    supportsOpacity: false
                )
                .labelsHidden()
                .frame(width: 36, height: 36)
                .contentShape(.rect)
                .overlay {
                    if isCustomColour {
                        Circle()
                            .strokeBorder(.primary.opacity(0.7), lineWidth: 2)
                            .padding(-3)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isCustomColour {
                        Circle()
                            .fill(ManotiColor.forHex(colorHex))
                            .frame(width: 12, height: 12)
                            .overlay(Circle().stroke(.background, lineWidth: 2))
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Choose a custom colour")
                .onChange(of: customColor) { _, newValue in
                    guard let hex = Self.hexString(from: newValue) else { return }
                    if !sameColour(colorHex, hex) {
                        colorHex = hex
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var symbolChoice: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                isShowingSymbolPicker = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: symbolName)
                        .font(.body.weight(.medium))
                        .foregroundStyle(ManotiColor.forHex(colorHex))
                        .frame(width: 36, height: 36)
                        .background(ManotiColor.forHex(colorHex).opacity(0.12), in: .rect(cornerRadius: 10))

                    Text("Symbol")
                        .foregroundStyle(.primary)

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Browse all symbols")

            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(presetSymbols, id: \.self) { symbol in
                        Button {
                            symbolName = symbol
                        } label: {
                            Image(systemName: symbol)
                                .font(.body.weight(.medium))
                                .foregroundStyle(symbolName == symbol ? .white : ManotiColor.forHex(colorHex))
                                .frame(width: 40, height: 40)
                                .background(
                                    symbolName == symbol
                                        ? ManotiColor.forHex(colorHex)
                                        : ManotiColor.forHex(colorHex).opacity(0.10),
                                    in: .rect(cornerRadius: 10)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Self.displayName(for: symbol))
                        .accessibilityAddTraits(symbolName == symbol ? .isSelected : [])
                    }

                    Button {
                        isShowingSymbolPicker = true
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 40, height: 40)
                            .background(.quaternary, in: .rect(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Browse all symbols")
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(.vertical, 4)
    }

    private var symbolPicker: some View {
        NavigationStack {
            VStack(spacing: 0) {
                symbolSearchField

                ScrollView {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6),
                        spacing: 8
                    ) {
                        ForEach(filteredSymbols, id: \.self) { symbol in
                            Button {
                                symbolName = symbol
                                isShowingSymbolPicker = false
                                searchText = ""
                            } label: {
                                Image(systemName: symbol)
                                    .font(.system(size: 20, weight: .regular))
                                    .foregroundStyle(
                                        symbolName == symbol ? Color.white : ManotiColor.forHex(colorHex)
                                    )
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(
                                        symbolName == symbol
                                            ? ManotiColor.forHex(colorHex)
                                            : ManotiColor.forHex(colorHex).opacity(0.10),
                                        in: .rect(cornerRadius: 10)
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 10)
                                            .strokeBorder(
                                                symbolName == symbol
                                                    ? ManotiColor.forHex(colorHex).opacity(0.6)
                                                    : Color.clear,
                                                lineWidth: 1.5
                                            )
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Self.displayName(for: symbol))
                            .accessibilityAddTraits(symbolName == symbol ? .isSelected : [])
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Choose a symbol")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        isShowingSymbolPicker = false
                        searchText = ""
                    }
                }
            }
        }
        .manotiSymbolPickerPresentation()
    }

    private var symbolSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Search symbols", text: $searchText)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary, in: .rect(cornerRadius: 10))
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private var filteredSymbols: [String] {
        guard !searchText.isEmpty else { return symbols }
        return symbols.filter {
            $0.localizedCaseInsensitiveContains(searchText)
                || Self.displayName(for: $0).localizedCaseInsensitiveContains(searchText)
        }
    }

    private var isCustomColour: Bool {
        !colours.contains { sameColour(colorHex, $0) }
    }

    private func sameColour(_ lhs: String, _ rhs: String) -> Bool {
        HexColor.normalised(lhs) == HexColor.normalised(rhs)
    }

    private static func displayName(for symbol: String) -> String {
        symbol.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "-", with: " ")
    }

    private static func hexString(from color: Color) -> String? {
        #if canImport(UIKit)
        let platformColor = UIColor(color)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        guard platformColor.getRed(&red, green: &green, blue: &blue, alpha: nil) else { return nil }
        return String(
            format: "#%02X%02X%02X",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
        #elseif canImport(AppKit)
        guard let components = NSColor(color).usingColorSpace(.deviceRGB) else { return nil }
        return String(
            format: "#%02X%02X%02X",
            Int((components.redComponent * 255).rounded()),
            Int((components.greenComponent * 255).rounded()),
            Int((components.blueComponent * 255).rounded())
        )
        #else
        nil
        #endif
    }
}

extension View {
    @ViewBuilder
    fileprivate func manotiSymbolPickerPresentation() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
            .presentationDetents([.medium, .large])
        #else
        self
        #endif
    }
}
