import SwiftUI

struct MainView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detailView
                .navigationTitle(model.selection.title)
        }
        .frame(minWidth: 880, minHeight: 600)
    }

    // A hand-rolled sidebar instead of `List(selection:)`: on this SDK the
    // List kept rewriting the selection binding on its own. Explicit buttons
    // are deterministic and look the same.
    private var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(MainSection.allCases) { section in
                        sidebarRow(section)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }
            statusBar
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 280)
        .background(.thinMaterial)
    }

    private func sidebarRow(_ section: MainSection) -> some View {
        let selected = model.selection == section
        return Button {
            model.selection = section
        } label: {
            HStack(spacing: 10) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 14))
                    .frame(width: 20)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(section.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(section.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    @ViewBuilder
    private var detailView: some View {
        switch model.selection {
        case .memory:
            MemoryView()
        case .phrases:
            PhraseView()
        case .llm:
            LLMConfigView()
        case .trial:
            TrialView()
        case .about:
            AboutView()
        }
    }

    private var statusBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            Text(model.status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
