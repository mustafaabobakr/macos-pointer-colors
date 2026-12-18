import SwiftUI

/// The popover shown from the menu-bar icon.
struct MenuContentView: View {
    @Bindable var model: AppModel
    @State private var isAddingCustom = false
    @State private var editingPair: PointerPair?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.needsFullDiskAccess { PermissionBanner(model: model) }
            if model.menuShowsCurrentPair {
                MenuCard {
                    MenuHeaderSection(pair: model.selectedPair, pointerScale: model.scale, textScale: scale,
                                      statusMessage: model.status.message, onCopyHex: model.copyHex(outline:))
                }
                .featureSpot("current-pair")
            }
            MenuCard("POINTER SIZE") {
                MenuSizeSection(model: model, scale: scale)
            }
            .featureSpot("pointer-size")
            MenuCard("PREVIEW") {
                VisibilityPreviews(pair: model.selectedPair, pointerScale: model.scale)
                // The header shows it when it's on.
                if !model.menuShowsCurrentPair { ContrastWarning(pair: model.selectedPair) }
            }
            .featureSpot("previews")
            MenuCard("PAIRS") { addCustomButton } content: {
                MenuPairGridSection(sections: model.library.visibleSections, selectedID: model.selectedID, scale: scale,
                                    onChoose: model.choose,
                                    onEdit: { isAddingCustom = false; editingPair = $0 },
                                    onDelete: model.removeCustom)
            }
            .featureSpot("menu-pairs")
            if isAddingCustom {
                CustomPairEditor(title: String(localized: "New custom pair"), initial: nil) { name, outline, fill in
                    model.addCustom(name: name, outline: outline, fill: fill)
                    model.applySelected()
                    isAddingCustom = false
                } onCancel: {
                    isAddingCustom = false
                }
            }
            if let editingPair {
                CustomPairEditor(title: String(localized: "Edit pair"), initial: editingPair) { name, outline, fill in
                    var updated = editingPair
                    updated.name = name.isEmpty ? editingPair.name : name
                    updated.outline = outline
                    updated.fill = fill
                    model.updateCustom(updated)
                    if model.selectedID == updated.id { model.applySelected() }
                    self.editingPair = nil
                } onCancel: {
                    self.editingPair = nil
                }
                .id(editingPair.id)
            }
            MenuCard("DISPLAYS AND APPS") {
                DisplayColorsSection(automation: model.automation, pairs: model.library.visible)
                    .featureSpot("display-colors")
                AppColorsIndicator(automation: model.automation) { PreferencesWindow.shared.show(model: model) }
            }
            .disabled(model.needsFullDiskAccess)
            MenuCard("HIGHLIGHT") {
                MenuHighlightSection(highlight: model.highlight, pair: model.selectedPair,
                                     pointerScale: model.scale, imageHeight: 64 * scale)
            }
            .featureSpot("menu-highlight")
            Divider()
            MenuFooterSection(model: model, scale: scale)
        }
        .padding(14)
        // Never shorter than the content needs: the menu window can come up a line short, and
        // SwiftUI then squeezed the footer rows into each other.
        .fixedSize(horizontal: false, vertical: true)
        .menuBackground(model.menuBackgroundStyle)
        .frame(width: 380 * scale)
        .appTextScale(scale)
        .preferredColorScheme(model.colorScheme)
        .onAppear {
            model.refreshFromSystem()
            model.menuOpened()
            model.reconnectMouseOnMenuOpen()
        }
        .onDisappear { model.menuClosed() }
    }

    private var scale: CGFloat { model.textScale }

    /// In the card's heading, outside the scroll area, so it's always reachable.
    private var addCustomButton: some View {
        Button { isAddingCustom = true } label: {
            Label("Add custom", systemImage: "plus.circle.fill").appFont(.caption, weight: .semibold)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .help("Add a custom pair")
        .accessibilityLabel("Add a custom pair")
    }
}

private struct MenuSizeSection: View {
    @Bindable var model: AppModel
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if model.automation.perDisplaySizes {
                    DisplaySizeList(automation: model.automation, scale: scale)
                } else {
                    sizeControls
                }
                PerDisplayToggle(automation: model.automation)
            }
            .disabled(model.needsFullDiskAccess)
            if model.needsFullDiskAccess {
                Text("Pointer size needs Full Disk Access.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var sizeControls: some View {
        HStack(spacing: 10) {
            StepSlider(value: $model.editableScale,
                       range: SystemPointer.minimumScale...SystemPointer.maximumScale, nudge: 0.01,
                       icons: .pointerSize, title: Text("Pointer size"))
                .featureSpot("clip-size-slider")
            Text(String(format: "%.2f×", model.scale))
                .appFont(.caption, monospacedDigits: true)
                .lineLimit(1)
                .frame(width: 48 * scale, alignment: .trailing)
            Button { model.resetScale() } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .buttonStyle(.borderless)
            .disabled(model.isDefaultScale)
            .help("Reset pointer size to default")
            .accessibilityLabel("Reset pointer size to default")
        }
    }
}

private struct MenuPairGridSection: View {
    let sections: [PairSection]
    let selectedID: String?
    let scale: CGFloat
    let onChoose: (PointerPair) -> Void
    let onEdit: (PointerPair) -> Void
    let onDelete: (PointerPair) -> Void

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 5)
    /// Three rows of tiles; more pairs scroll inside, so custom pairs never stretch the menu.
    private var height: CGFloat { (3 * 62 + 2 * 6) * scale }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(section.title).appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                        LazyVGrid(columns: Self.columns, spacing: 6) {
                            ForEach(section.pairs) { pair in
                                PairTile(pair: pair, isSelected: pair.id == selectedID, scale: scale) { onChoose(pair) }
                                    .featureSpot("clip-pair-\(pair.id)")
                                    .contextMenu { if pair.isCustom { customPairMenu(pair) } }
                                    .overlay(alignment: .top) { if pair.isCustom { customPairButtons(pair) } }
                            }
                        }
                    }
                }
            }
            .padding(.trailing, 2)
        }
        .frame(height: height)
        .scrollIndicators(.automatic)
    }

    /// Small edit and delete buttons on a custom tile's top corners.
    private func customPairButtons(_ pair: PointerPair) -> some View {
        HStack {
            Button { onEdit(pair) } label: {
                Image(systemName: "pencil.circle.fill")
            }
            .help("Edit \(pair.name)")
            .accessibilityLabel("Edit \(pair.name)")
            Spacer()
            Button { onDelete(pair) } label: {
                Image(systemName: "trash.circle.fill").foregroundStyle(.white, .red)
            }
            .help("Delete \(pair.name)")
            .accessibilityLabel("Delete \(pair.name)")
        }
        .buttonStyle(.plain)
        .appFont(.callout)
        .padding(2)
    }

    @ViewBuilder private func customPairMenu(_ pair: PointerPair) -> some View {
        Button("Edit…") { onEdit(pair) }
        Button("Delete", role: .destructive) { onDelete(pair) }
    }
}

private struct MenuHighlightSection: View {
    let highlight: PointerHighlight
    let pair: PointerPair
    let pointerScale: Double
    let imageHeight: CGFloat

    var body: some View {
        HighlightPreviewCards(highlight: highlight,
                              style: HighlightStyle(settings: highlight, pair: pair, pointerScale: pointerScale),
                              pair: pair, imageHeight: imageHeight)
    }
}

private struct MenuFooterSection: View {
    let model: AppModel
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            MenuRow(title: String(localized: "Preferences…"), shortcut: "⌘,") {
                PreferencesWindow.shared.show(model: model)
            }
            .keyboardShortcut(",")
            MenuRow(title: model.updateActionTitle, subtitle: model.menuUpdateLine, shortcut: nil) {
                model.performUpdateAction()
            }
            .disabled(model.isCheckingForUpdates || model.isInstallingUpdate)
            if let update = model.availableUpdateNotes {
                ReleaseNotesView(version: update.version, notes: update.notes, height: 110 * scale)
                    .padding(.horizontal, 6).padding(.bottom, 4)
            }
            MenuRow(title: String(localized: "Reconnect mouse"), subtitle: model.mouseReconnect.state.message, shortcut: nil) {
                model.reconnectMouse()
            }
            .disabled(model.mouseReconnect.state.isBusy)
            MenuRow(title: String(localized: "Browse pairs on the website"), shortcut: nil) {
                NSWorkspace.shared.open(URL(string: "https://macos-pointer-colors.pages.dev")!)
            }
            MenuRow(title: String(localized: "Quit"), shortcut: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}

private struct PermissionBanner: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Full Disk Access needed", systemImage: "lock")
                .appFont(.callout, weight: .semibold)
            Text("macOS protects the pointer color and size settings. Turn on Pointer Colors in Full Disk Access, then quit and reopen the app. Copying hex codes works without it.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Full Disk Access settings") { model.openFullDiskAccessSettings() }
                .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.orange.opacity(0.15)))
    }
}

private struct HexButton: View {
    let label: String
    let color: RGBA
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3).fill(color.color).frame(width: 10, height: 10)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.3)))
                Text("\(label) \(color.hex)").appFont(.caption, monospacedDigits: true)
            }
        }
        .controlSize(.small)
        .help("Copy \(color.hex)")
        .accessibilityLabel("Copy \(label.lowercased()) hex \(color.hex)")
    }
}

private struct PairTile: View {
    let pair: PointerPair
    let isSelected: Bool
    let scale: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                PointerGlyph(pair: pair).frame(height: 23 * scale)
                Text(pair.name)
                    .appFont(.tile)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 58 * scale)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 10).fill(isSelected ? Color.accentColor.opacity(0.18) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isSelected ? Color.accentColor : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pair.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A menu item. The subtitle sits inside the same button, so the whole item is clickable.
private struct MenuRow: View {
    let title: String
    var subtitle: String? = nil
    let shortcut: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let subtitle {
                        // One line, so the row keeps its height; the full text shows on hover.
                        Text(subtitle).appFont(.caption2).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.tail).help(subtitle)
                    }
                }
                Spacer()
                if let shortcut { Text(shortcut).foregroundStyle(.secondary) }
            }
            .frame(minHeight: 26)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Per-display sizes live in the menu so it's clear which display each slider changes.
private struct PerDisplayToggle: View {
    @Bindable var automation: Automation

    var body: some View {
        Toggle("Separate size for each display", isOn: $automation.perDisplaySizes)
            .toggleStyle(.switch).controlSize(.mini)
            .appFont(.caption)
    }
}

/// One slider per connected display; the one under the pointer is marked "current".
private struct DisplaySizeList: View {
    let automation: Automation
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(automation.displays) { display in
                DisplaySizeRow(automation: automation, display: display,
                               isCurrent: display.id == automation.lastDisplayID, scale: scale)
            }
        }
    }
}

private struct DisplaySizeRow: View {
    @Bindable var automation: Automation
    let display: DisplayInfo
    let isCurrent: Bool
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display")
                    .frame(width: 20 * scale, alignment: .center)
                    .accessibilityHidden(true)
                Text(display.name).appFont(.caption).lineLimit(1)
                if isCurrent {
                    Text("(current)").appFont(.caption, weight: .semibold).foregroundStyle(Color.accentColor)
                }
            }
            HStack(spacing: 8) {
                StepSlider(value: $automation[sizeFor: display],
                           range: SystemPointer.minimumScale...SystemPointer.maximumScale, nudge: 0.01,
                           icons: .pointerSize, title: Text("Pointer size on \(display.name)"))
                Text(String(format: "%.2f×", automation.size(for: display)))
                    .appFont(.caption, monospacedDigits: true)
                    .lineLimit(1)
                    .frame(width: 48 * scale, alignment: .trailing)
                Button { automation.setSize(SystemPointer.minimumScale, for: display) } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .disabled(automation.size(for: display) == SystemPointer.minimumScale)
                .help("Reset pointer size to default")
                .accessibilityLabel("Reset pointer size to default")
            }
        }
    }
}

/// Narrow-input header subview so unrelated popover state doesn't re-evaluate it.
private struct MenuHeaderSection: View {
    let pair: PointerPair
    let pointerScale: Double
    let textScale: CGFloat
    let statusMessage: String
    let onCopyHex: (Bool) -> Void

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.96))
                PointerGlyph(pair: pair, lineWidth: 1.8)
                    .frame(height: (16 + 12 * pointerScale) * textScale)
            }
            .frame(width: 104 * textScale, height: 104 * textScale)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(pair.name).appFont(.title3, weight: .bold)
                    if BuildInfo.current.isLocal { LocalBuildTag() }
                }
                HStack(spacing: 6) {
                    HexButton(label: String(localized: "Outline"), color: pair.outline) { onCopyHex(true) }
                    HexButton(label: String(localized: "Fill"), color: pair.fill) { onCopyHex(false) }
                }
                Text(statusMessage)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ContrastWarning(pair: pair)
            }
        }
    }
}

/// Marks a build made on this Mac rather than downloaded from GitHub.
private struct LocalBuildTag: View {
    var body: some View {
        Text("LOCAL")
            .appFont(.caption2, weight: .bold)
            .foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(.orange))
            .help(BuildInfo.current.localLabel ?? "")
    }
}
