import ScratchData
import SwiftUI

@MainActor
final class NotePresentation: ObservableObject {
    static let toolbarRowHeight: CGFloat = 28
    static let toolbarTopPadding: CGFloat = 7
    static let toolbarHeight = toolbarRowHeight + toolbarTopPadding
    static let toolbarRestHeight: CGFloat = 8
    static let headerHeight: CGFloat = 34
    static let collapsedBarHeight: CGFloat = 42
    static let collapsedInset: CGFloat = 4
    static let collapsedHeight = collapsedBarHeight + 2 * collapsedInset
    static let collapsedHeaderOffset = (collapsedHeight - headerHeight) / 2
    static let footerHeight: CGFloat = 48
    static let contentPadding: CGFloat = 16

    struct WindowLayout: Equatable {
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        var isCompact = false
    }

    @Published var windowLayout = WindowLayout()
    @Published var showsEdges = false
    @Published var showsTasks = true
    @Published var isCollapsed = false
    @Published var showsChecklistOptions = false

    @Published var isFocused = false
    @Published var isPinned: Bool
    @Published private(set) var footerFocusRequest = 0

    let taskDrag = TaskDrag()
    var titleFrame = CGRect.null
    var toolbarDragFrame = CGRect.null

    init(isPinned: Bool) {
        self.isPinned = isPinned
    }

    func requestFooterFocus() {
        footerFocusRequest += 1
    }
}

struct NoteView: View {
    @ObservedObject var presentation: NotePresentation
    let note: NoteTasks
    let togglePin: () -> Void
    let close: () -> Void
    let toggleCollapse: () -> Void
    let resizeFooter: (CGFloat) -> Void

    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("noteAppearance") private var appearanceOverride: NoteAppearance?
    @State private var themeListID: Int64?

    var body: some View {
        let appearance = appearanceOverride ?? .system
        let colorScheme = appearance.colorScheme ?? systemColorScheme
        let isDark = colorScheme == .dark
        NoteContent(presentation: presentation, note: note, togglePin: togglePin, close: close,
                    toggleCollapse: toggleCollapse, resizeFooter: resizeFooter, isDark: isDark,
                    toggleAppearance: {
                        themeListID = note.list.id
                        appearanceOverride = appearance.overrideAfterToggle(systemColorScheme: systemColorScheme)
                    },
                    themeListID: themeListID, darkness: isDark ? 1 : 0)
            .transaction(value: colorScheme) { transaction in
                guard !reduceMotion, themeListID == note.list.id else { return }
                transaction.animation = NoteAppearance.ease(duration: 0.25)
                transaction[PaletteTransitionKey.self] = true
            }
            .onChange(of: note.list.id) { _, _ in themeListID = nil }
    }
}

private struct PaletteTransitionKey: TransactionKey {
    static let defaultValue = false
}

private struct NoteContent: View, Animatable {
    @ObservedObject var presentation: NotePresentation
    let note: NoteTasks
    let togglePin: () -> Void
    let close: () -> Void
    let toggleCollapse: () -> Void
    let resizeFooter: (CGFloat) -> Void
    let isDark: Bool
    let toggleAppearance: () -> Void
    let themeListID: Int64?
    nonisolated var darkness: Double

    nonisolated var animatableData: Double {
        get { darkness }
        set { darkness = newValue }
    }

    private var drag: TaskDrag { presentation.taskDrag }

    private let borderWidth: CGFloat = 1
    private let separatorHeight: CGFloat = 0.5
    // Keep the drawn corners inside AppKit's larger corner clip.
    private let panelInset: CGFloat = 2

    private var palette: NotePalette {
        let progress = themeListID == note.list.id ? darkness : (isDark ? 1 : 0)
        return NotePalette.forList(at: note.activeIndex, darkness: progress)
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = presentation.windowLayout
            let topSpace = layout.isCompact ? 0 : layout.top + NotePresentation.toolbarRestHeight
            let collapsedTop = layout.isCompact ? 0 : topSpace - NotePresentation.collapsedHeaderOffset
            let hiddenTop = presentation.showsEdges ? 0 : presentation.showsTasks ? layout.top : collapsedTop
            let hiddenBottom = presentation.showsTasks
                ? (presentation.showsEdges ? 0 : layout.bottom)
                : max(0, geometry.size.height - collapsedTop - NotePresentation.collapsedHeight)
            let inset = presentation.showsTasks ? panelInset : NotePresentation.collapsedInset
            let outline = NoteOutline(top: hiddenTop, bottom: hiddenBottom, padding: inset)
            let taskHeight = max(0, geometry.size.height - topSpace - NotePresentation.headerHeight + 1 - layout.bottom)

            // Animate the edge strips separately so the checklist keeps a stable clip
            // during a focus reveal.
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    toolbarSlot(height: topSpace)
                        .clipShape(NoteEdgeClip(top: hiddenTop + inset))
                    header
#if SCRATCH_APPKIT_TESTS
                        .onGeometryChange(for: CGRect.self) {
                            $0.frame(in: .named(TaskDrag.coordinateSpace))
                        } action: { EdgeWindowGeometry.header = $0 }
#endif
                }
                .background {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2, perform: toggleCollapse)
                        .allowsHitTesting(!presentation.isCollapsed)
                }
                taskList
                    .transaction { transaction in
                        if transaction[NoteRevealTransitionKey.self] { transaction.animation = nil }
                    }
                    .frame(height: layout.isCompact ? 0 : nil, alignment: .top)
                    .clipShape(NoteEdgeClip(bottom: presentation.showsTasks ? 0 : taskHeight,
                                            minimumBottom: presentation.showsEdges ? 0 : inset))
                    .padding(.top, layout.isCompact ? 0 : -1)
                footerSlot(height: layout.bottom)
                    .clipShape(NoteEdgeClip(bottom: hiddenBottom + inset))
            }
            .background { outline.fill(palette.paper) }
            .overlay {
                outline
                    .strokeBorder(palette.accent.opacity(0.22), lineWidth: borderWidth)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            FloatingTaskPreview(drag: drag, note: note, palette: palette)
        }
        .overlayPreferenceValue(ChecklistOptionsAnchor.self) { anchor in
            if let anchor, controlsInteractive, presentation.showsChecklistOptions {
                ChecklistOptionsOverlay(anchor: anchor, note: note, palette: palette) {
                    presentation.showsChecklistOptions = false
                }
            }
        }
        .transaction { transaction in
            // The palette already contains this frame's colors. Draw them directly.
            if transaction[PaletteTransitionKey.self] { transaction.animation = nil }
        }
        // Measure from the full window origin so AppKit clicks line up with SwiftUI frames.
        .coordinateSpace(name: TaskDrag.coordinateSpace)
        .ignoresSafeArea(.container, edges: .top)
        .environment(drag)
        .onChange(of: note.list.id) { _, _ in
            drag.cancel()
            presentation.showsChecklistOptions = false
        }
        .onChange(of: controlsInteractive) { _, interactive in
            if !interactive { presentation.showsChecklistOptions = false }
        }
        .onChange(of: note.taskIDs) { _, ids in drag.removeStaleFrames(keeping: Set(ids)) }
        .onChange(of: presentation.isFocused) { _, focused in
            if !focused { drag.cancel() }
        }
    }

    private var taskList: some View {
        let editingGroupID = presentation.isFocused ? note.editingGroupID : nil
        return NoteScrollView(accent: palette.accent, isCompact: presentation.windowLayout.isCompact) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(note.visibleGroups) { group in
                    TaskGroupView(group: group, note: note, palette: palette,
                                  isFocused: presentation.isFocused, showsComposer: editingGroupID == group.id)
                }
            }
            .padding(.horizontal, NotePresentation.contentPadding)
            // Offset the first row's padding to keep its resting gap at 13 points.
            .padding(.top, -0.5)
            // Keep the gap after the final row inside the scrollable content.
            .padding(.bottom, 12.5 + (presentation.showsEdges ? 0 : panelInset))
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                TaskDropPlaceholder(drag: drag, note: note, palette: palette)
            }
            .coordinateSpace(name: TaskDrag.layoutSpace)
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .named(TaskDrag.coordinateSpace)).origin } action: {
                drag.setLayoutOrigin($0, note: note)
            }
            .padding(.bottom, -(drag.lift?.collapsedHeight ?? 0))
        }
        .id(note.list.id)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.coordinateSpace)) } action: {
            drag.viewport = $0
        }
        .padding(.top, 8 + separatorHeight)
        .overlay(alignment: .top) {
            separator
                .padding(.horizontal, NotePresentation.contentPadding)
                .opacity(presentation.showsTasks ? 1 : 0)
                .allowsHitTesting(false)
        }
        .allowsHitTesting(!presentation.isCollapsed)
        .accessibilityHidden(presentation.isCollapsed)
    }

    private var separator: some View {
        NoteSeparator(accent: palette.accent)
    }

    private func toolbarSlot(height: CGFloat) -> some View {
        Color.clear
            .frame(height: height)
            .overlay(alignment: .bottom) {
                NoteToolbar(note: note, palette: palette, isDark: isDark,
                            isPinned: presentation.isPinned,
                            showsChecklistOptions: presentation.showsChecklistOptions,
                            toggleAppearance: toggleAppearance,
                            toggleChecklistOptions: { presentation.showsChecklistOptions.toggle() },
                            toggleCollapse: toggleCollapse, togglePin: togglePin, close: close,
                            reportDragFrame: { presentation.toolbarDragFrame = $0 })
                    .frame(height: NotePresentation.toolbarRowHeight)
                    .padding(.top, NotePresentation.toolbarTopPadding)
                    .opacity(presentation.showsEdges ? 1 : 0)
                    .allowsHitTesting(controlsInteractive)
                    .accessibilityHidden(!controlsInteractive)
            }
    }

    private func footerSlot(height: CGFloat) -> some View {
        Color.clear
            .frame(height: height)
            .overlay(alignment: .top) {
                NoteTaskFooter(note: note, palette: palette, isInteractive: controlsInteractive,
                               bottomInset: panelInset + borderWidth, separatorHeight: separatorHeight,
                               focusRequest: presentation.footerFocusRequest,
                               focusInput: presentation.requestFooterFocus)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resizeFooter($0) }
                    .overlay(alignment: .top) {
                        separator.padding(.horizontal, NotePresentation.contentPadding)
                    }
                    .frame(height: height, alignment: .top)
                    .opacity(presentation.showsEdges ? 1 : 0)
                    .allowsHitTesting(controlsInteractive)
                    .accessibilityHidden(!controlsInteractive)
            }
    }

    private var controlsInteractive: Bool {
        presentation.isFocused && presentation.showsEdges && !presentation.isCollapsed
    }

    private var header: some View {
        let insetAdjustment = presentation.showsTasks ? 0 : NotePresentation.collapsedInset - panelInset
        return Group {
            if presentation.isCollapsed {
                HStack(spacing: 6) {
                    Text(note.list.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    remainingPill
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Expand \(note.list.name)")
                .accessibilityAction(.default, toggleCollapse)
            } else {
                ListTabs(note: note, palette: palette, isFocused: presentation.isFocused,
                         showsTabs: presentation.showsEdges,
                         countPill: remainingPill, toggleCollapse: toggleCollapse,
                         focusFooter: presentation.requestFooterFocus,
                         reportTitleFrame: { presentation.titleFrame = $0 })
            }
        }
        .padding(.horizontal, NotePresentation.contentPadding + insetAdjustment)
        .frame(height: presentation.windowLayout.isCompact ? NotePresentation.collapsedHeight : NotePresentation.headerHeight)
    }

    private var remainingPill: some View {
        let remaining = note.uncompletedCount
        return NoteCountBadge(title: Text(remaining, format: .number), palette: palette)
            .accessibilityLabel("\(remaining) uncompleted tasks")
    }
}

private struct NoteTaskFooter: View {
    let note: NoteTasks
    let palette: NotePalette
    let isInteractive: Bool
    let bottomInset: CGFloat
    let separatorHeight: CGFloat

    let focusRequest: Int
    let focusInput: () -> Void

    var body: some View {
        let actionHeight: CGFloat = 24
        let verticalPadding = (NotePresentation.footerHeight - separatorHeight - actionHeight - bottomInset) / 2
        let opticalOffset: CGFloat = 1
        let key = DraftKey(.newTask, note.list.id)
        let isAddingSubtask = note.footerParentID != nil
        let label = isAddingSubtask ? "Add subtask" : "Add task"
        let draft = Binding(get: { note.draft(for: key) ?? "" },
                            set: { note.saveDraft($0.isEmpty ? nil : $0, for: key) })
        let hasDraft = !draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let submit = { note.submitFooterDraft(in: key.targetID) }
        let setSubtaskMode: (Bool) -> Void = { note.setFooterSubtaskMode($0, in: key.targetID) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                Button {
                    if hasDraft { submit() }
                    focusInput()
                } label: {
                    TaskActionIcon(symbol: .add, palette: palette)
                        .frame(width: TaskRow.leadingIconColumnWidth, height: actionHeight, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
                TaskTextField(placeholder: label + "…", text: draft, palette: palette, isEnabled: isInteractive,
                              focusRequest: focusRequest, onEscape: { setSubtaskMode(false) },
                              onTab: { setSubtaskMode(true) }, onBacktab: { setSubtaskMode(false) },
                              undoScope: key.targetID, drawsPlaceholderInEditor: true, submit: submit)
#if SCRATCH_APPKIT_TESTS
                    .environment(\.edgeCapturesFooter, true)
#endif
                    .padding(.top, (actionHeight - TaskTextField.minimumMultilineHeight) / 2)
                    // Keep the former prompt baseline when using the editor's glyph layout.
                    .offset(y: 1)
            }
            .padding(.leading, isAddingSubtask ? TaskRow.subtaskIndent : 0)
            .padding(.top, verticalPadding + opticalOffset)
            .padding(.bottom, verticalPadding + bottomInset - opticalOffset)
            if let error = note.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(palette.ink)
                    .padding(.bottom, 8)
            }
        }
        .padding(.top, separatorHeight)
        .padding(.horizontal, NotePresentation.contentPadding)
    }
}

struct NoteRevealTransitionKey: TransactionKey {
    static let defaultValue = false
}

private struct NoteOutline: InsettableShape {
    var top: CGFloat
    var bottom: CGFloat
    var padding: CGFloat
    var strokeInset: CGFloat = 0

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { .init(.init(top, bottom), padding) }
        set { (top, bottom, padding) = (newValue.first.first, newValue.first.second, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let bounds = rect.insetBy(dx: padding + strokeInset, dy: padding + strokeInset)
        let outline = CGRect(x: bounds.minX, y: bounds.minY + top, width: bounds.width,
                             height: max(0, bounds.height - top - bottom))
        return RoundedRectangle(cornerRadius: 11 - strokeInset).path(in: outline)
    }

    func inset(by amount: CGFloat) -> Self {
        var outline = self
        outline.strokeInset += amount
        return outline
    }
}

private struct NoteEdgeClip: Shape {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    var minimumBottom: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(top, bottom) }
        set { (top, bottom) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY + top, width: rect.width,
                    height: max(0, rect.height - top - max(bottom, minimumBottom))))
    }
}

private struct NoteSeparator: View {
    @Environment(\.displayScale) private var displayScale
    let accent: Color

    var body: some View {
        Rectangle()
            .fill(accent.opacity(0.22))
            .frame(height: 1 / displayScale)
            .allowsHitTesting(false)
    }
}

struct NoteCountBadge: View {
    let title: Text
    let palette: NotePalette

    var body: some View {
        title
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(palette.accent)
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 16)
            .background(palette.accent.opacity(0.18), in: Capsule())
            .fixedSize()
    }
}

enum NoteAppearance: String {
    case system, light, dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    func overrideAfterToggle(systemColorScheme: ColorScheme) -> NoteAppearance? {
        let displayedScheme = colorScheme ?? systemColorScheme
        let selected: NoteAppearance = displayedScheme == .dark ? .light : .dark
        return selected.colorScheme == systemColorScheme ? nil : selected
    }

    static func ease(duration: Double) -> Animation {
        .timingCurve(0.25, 0.1, 0.25, 1, duration: duration)
    }
}
