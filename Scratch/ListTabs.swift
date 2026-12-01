import ScratchData
import SwiftUI

struct ListTabs<CountPill: View>: View {
    private static var tabWidth: CGFloat { 14 }
    private var hoverAnimation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.12) }

    let note: NoteTasks
    let palette: NotePalette
    let isFocused: Bool
    let showsTabs: Bool
    let countPill: CountPill
    let toggleCollapse: () -> Void
    let focusFooter: () -> Void
    let reportTitleFrame: (CGRect) -> Void

    @State private var hoveredIndex: Int?
    @Environment(TaskDrag.self) private var drag
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var previewIndex: Int? {
        guard isFocused, showsTabs else { return nil }
        if let targetListID = drag.targetListID {
            return note.lists.firstIndex { $0.id == targetListID }
        }
        return hoveredIndex
    }

    var body: some View {
        HStack(spacing: 10) {
            title
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.coordinateSpace)) }
                    action: { reportTitleFrame($0) }
                .frame(maxWidth: .infinity, alignment: .leading)
            ZStack(alignment: .trailing) {
                dots
                    .opacity(showsTabs ? 1 : 0)
                    .allowsHitTesting(isFocused && showsTabs)
                    .accessibilityHidden(!isFocused || !showsTabs)
                countPill
                    .opacity(showsTabs ? 0 : 1)
                    .accessibilityHidden(showsTabs)
                    .allowsHitTesting(false)
            }
            .fixedSize()
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { hoveredIndex = nil }
        }
    }

    private var dots: some View {
        HStack(spacing: 0) {
            ForEach(note.lists.indices, id: \.self) { index in
                tab(at: index)
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            guard isFocused, showsTabs else { return }
            switch phase {
            case .active(let location):
                let index = Int(floor(location.x / Self.tabWidth))
                if note.lists.indices.contains(index), hoveredIndex != index {
                    hoveredIndex = index
                }
            case .ended:
                hoveredIndex = nil
            }
        }
    }

    @ViewBuilder private var title: some View {
        if isFocused, note.isRenaming {
            let list = note.list
            let key = DraftKey(.listTitle, list.id)
            let text = Binding(get: { note.draft(for: key) ?? list.name }, set: {
                if note.list.id == list.id, note.isRenaming { note.saveDraft($0, for: key) }
            })
            TaskTextField(placeholder: "List name", text: text, palette: palette,
                          autofocus: true, singleLine: true, onEscape: {
                if note.list.id == list.id { note.leaveEditMode() }
            }, onTab: {
                if note.list.id == list.id, note.finishRenaming() { focusFooter() }
            }) {
                if note.list.id == list.id { note.finishRenaming() }
            }
            .id(list.id)
        } else if isFocused {
            let preview = previewIndex
            let isPreview = preview != nil && preview != note.activeIndex
            Button {
                note.beginRenaming()
            } label: {
                Text(preview.map { note.lists[$0].name } ?? note.list.name)
                    .contentTransition(.identity)
                    .opacity(isPreview ? 0.55 : 1)
                    .animation(hoverAnimation, value: isPreview)
            }
            .buttonStyle(.plain)
            .highPriorityGesture(
                TapGesture(count: 2).onEnded { toggleCollapse() }
                    .exclusively(before: TapGesture().onEnded { note.beginRenaming() })
            )
            .accessibilityLabel("Rename \(note.list.name)")
        } else {
            Text(note.list.name)
        }
    }

    private func tab(at index: Int) -> some View {
        let selected = note.activeIndex == index
        let hovered = isFocused && hoveredIndex == index
        let targeted = drag.targetListID == note.lists[index].id
        return Button {
            note.selectList(at: index)
        } label: {
            Circle()
                .fill(palette.accent)
                .opacity(targeted || selected ? 1 : hovered ? 0.85 : 0.3)
                .frame(width: 6, height: 6)
                .scaleEffect(targeted ? 1.9 : hovered ? 1.35 : 1)
                .animation(hoverAnimation, value: hovered)
                .animation(hoverAnimation, value: targeted)
                .frame(width: Self.tabWidth, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(note.lists[index].name), list \(index + 1)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.coordinateSpace)) } action: {
            drag.tabFrames[note.lists[index].id] = $0
        }
    }
}
