import HACore
import HADashboard
import SwiftUI

/// Renders one Lovelace view with the layout engine matching its type, plus the
/// sheets and dialogs triggered by card actions. Entry point for the app.
public struct LovelaceViewRenderer: View {
    @Bindable var context: DashboardContext
    @Environment(\.colorScheme) private var colorScheme
    let view: ViewConfig
    let dashboardBackground: JSONValue?

    public init(context: DashboardContext, view: ViewConfig, dashboardBackground: JSONValue? = nil) {
        self.context = context
        self.view = view
        self.dashboardBackground = dashboardBackground
    }

    /// Theme of this view: the user's / default theme, or the view's own `theme:`.
    private var resolvedTheme: HAResolvedTheme {
        HAResolvedTheme.resolve(
            themes: context.client.themes,
            settings: context.client.themeSettings,
            viewTheme: view.theme,
            deviceIsDark: colorScheme == .dark
        )
    }

    public var body: some View {
        let theme = resolvedTheme
        let palette = ThemePalette(theme: theme)
        // Themes that only have a dark (or light) mode force it, like the frontend.
        let forcedScheme: ColorScheme? = theme.isDark == (colorScheme == .dark) ? nil : (theme.isDark ? .dark : .light)
        let background = ViewBackground(view.background) ?? ViewBackground(dashboardBackground)
            ?? ViewBackground(theme.value("lovelace-background").map(JSONValue.string))
        GeometryReader { proxy in
            ScrollView {
                content(width: proxy.size.width, height: proxy.size.height)
                    .frame(maxWidth: .infinity)
            }
        }
        .background { ViewBackgroundView(background: background, palette: palette) }
        .themePalette(palette, forcedScheme: forcedScheme)
        .onChange(of: palette, initial: true) { _, newValue in context.palette = newValue }
        .environment(context)
        .sheet(item: $context.presentedPopup) { target in
            BubblePopupSheet(popup: BubblePopups.collect(in: view)[target.hash], hash: target.hash)
                .environment(context)
        }
        .sheet(item: $context.moreInfoEntity) { target in
            MoreInfoSheet(entityID: target.entityID)
                .environment(context)
        }
        .sheet(item: $context.graphDetail) { target in
            GraphDetailSheet(target: target)
                .environment(context)
        }
        .confirmationDialog(
            context.pendingConfirmation?.text ?? "",
            isPresented: Binding(get: { context.pendingConfirmation != nil }, set: { if !$0 { context.pendingConfirmation = nil } }),
            titleVisibility: .visible,
            presenting: context.pendingConfirmation
        ) { pending in
            Button("Ausführen") { pending.run() }
            Button("Abbrechen", role: .cancel) {}
        }
        .overlay(alignment: .bottom) {
            if let error = context.actionError {
                ActionErrorBanner(message: error) { context.actionError = nil }
            }
        }
        .sensoryFeedback(.success, trigger: context.actionCount)
    }

    @ViewBuilder
    private func content(width: Double, height: Double) -> some View {
        switch view.layout {
        case .sections(let maxColumns, let dense, let topMargin):
            SectionsViewLayoutView(view: view, width: width, maxColumns: maxColumns, dense: dense, topMargin: topMargin)
        case .masonry:
            MasonryViewLayoutView(view: view, width: width)
        case .panel:
            PanelViewLayoutView(view: view, width: width, height: height)
        case .sidebar:
            SidebarViewLayoutView(view: view, width: width)
        case .unsupported(let type):
            ContentUnavailableView("Ansichtstyp nicht unterstützt", systemImage: "rectangle.dashed", description: Text(type))
                .padding(.top, 60)
        }
    }
}

private struct ActionErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Text(message).font(.footnote)
            Spacer()
            Button(action: dismiss) { Image(systemName: "xmark") }.buttonStyle(.borderless)
        }
        .padding(14)
        .glassSurface(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding()
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .task {
            try? await Task.sleep(for: .seconds(5))
            dismiss()
        }
    }
}

/// View header: optional header card and the view's badges.
struct ViewHeaderView: View {
    let view: ViewConfig

    var body: some View {
        let position = view.header?.badgesPosition ?? "bottom"
        VStack(spacing: 12) {
            if position == "top" { BadgesView(badges: view.badges, wrap: view.header?.badgesWrap != "scroll") }
            if let card = view.header?.card {
                CardView(card: card)
                    .frame(maxWidth: .infinity, alignment: view.header?.layout == "start" ? .leading : .center)
            }
            if position != "top" { BadgesView(badges: view.badges, wrap: view.header?.badgesWrap != "scroll") }
        }
    }
}

// MARK: - Sections view

struct SectionsViewLayoutView: View {
    @Environment(DashboardContext.self) private var context
    let view: ViewConfig
    let width: Double
    let maxColumns: Int
    let dense: Bool
    let topMargin: Bool

    var body: some View {
        let sidebarSections = view.sidebar?.sections ?? []
        // Measure with a provisional column count; conditions may reference `view_columns`.
        let provisional = SectionsViewMetrics(width: width, maxColumns: maxColumns, totalSectionSpan: maxColumns)
        let layout = DashboardLayoutInfo(width: width, viewColumns: provisional.columnCount)
        let sections = view.sections.filter { SectionVisibility.isVisible($0, context: context, layout: layout) }
        let visibleSidebar = sidebarSections.filter { SectionVisibility.isVisible($0, context: context, layout: layout) }
        let hasSidebar = !visibleSidebar.isEmpty
        let metrics = SectionsViewMetrics(
            width: width,
            maxColumns: maxColumns,
            totalSectionSpan: sections.map(\.columnSpan).reduce(0, +) + (hasSidebar ? 1 : 0)
        )
        let contentColumns = hasSidebar && metrics.columnCount > 1 ? metrics.columnCount - 1 : metrics.columnCount
        let placements = GridAutoPlacement.place(
            sections.map { GridAutoPlacement.Item(columnSpan: $0.columnSpan, rowSpan: $0.rowSpan ?? 1) },
            columns: contentColumns,
            dense: dense
        )
        let gap = CGFloat(metrics.columnGap)

        VStack(spacing: CGFloat(metrics.rowGap)) {
            if view.header?.card != nil || !view.badges.isEmpty {
                ViewHeaderView(view: view)
            }
            let grid = GridTrackLayout(columns: contentColumns, columnGap: gap, rowGap: CGFloat(metrics.rowGap), rowHeight: 0)
            HStack(alignment: .top, spacing: gap) {
                // Rows of sections that no section spans across are separate grids in a lazy
                // stack: large dashboards only build what is on screen.
                LazyVStack(spacing: CGFloat(metrics.rowGap)) {
                    ForEach(GridAutoPlacement.bands(placements)) { band in
                        grid {
                            ForEach(band.items, id: \.self) { index in
                                let placement = placements[index]
                                GridSectionView(section: sections[index], columnSpan: placement.columnSpan)
                                    .gridItem(GridPlacement(column: placement.column, row: placement.row - band.startRow, columnSpan: placement.columnSpan, rowSpan: placement.rowSpan), fixedRows: nil)
                                    .id(sections[index].id)
                            }
                        }
                    }
                }
                if hasSidebar && metrics.columnCount > 1 {
                    SidebarSectionsColumn(sections: visibleSidebar)
                        .frame(width: max(0, (min(width - 2 * gap, metrics.maxContentWidth) - gap * CGFloat(metrics.columnCount - 1)) / CGFloat(metrics.columnCount)))
                }
            }
            if hasSidebar && metrics.columnCount <= 1 {
                SidebarSectionsColumn(sections: visibleSidebar)
            }
        }
        .padding(.horizontal, gap)
        .padding(.vertical, topMargin ? CGFloat(metrics.rowGap) * 2 : CGFloat(metrics.rowGap) / 2)
        .frame(maxWidth: metrics.maxContentWidth + 2 * gap)
        .environment(\.dashboardLayout, DashboardLayoutInfo(width: width, viewColumns: metrics.columnCount))
    }
}

private struct SidebarSectionsColumn: View {
    let sections: [SectionConfig]

    var body: some View {
        VStack(spacing: 24) {
            ForEach(sections) { section in
                GridSectionView(section: section, columnSpan: 1)
            }
        }
    }
}

enum SectionVisibility {
    @MainActor
    static func isVisible(_ section: SectionConfig, context: DashboardContext, layout: DashboardLayoutInfo) -> Bool {
        guard !section.isDisabled else { return false }
        if !section.visibility.isEmpty {
            let conditions = VisibilityCondition.parse(section.visibility)
            guard VisibilityCondition.allMet(conditions, in: context.conditionContext(width: layout.width, viewColumns: layout.viewColumns)) else { return false }
        }
        // Like the frontend, a section whose cards are all hidden is hidden as well.
        if !section.cards.isEmpty, CardVisibility.visibleCards(section.cards, context: context, layout: layout).isEmpty {
            return false
        }
        return true
    }
}

/// A `grid` section: a 12 × column_span column grid with 56 pt rows and 8 pt gaps.
struct GridSectionView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dashboardLayout) private var layout
    let section: SectionConfig
    let columnSpan: Int

    var body: some View {
        if section.type != "grid" {
            UnsupportedSectionView(type: section.type)
        } else {
            let cards = CardVisibility.visibleCards(section.cards, context: context, layout: layout)
            let columns = GridOptions.columnCount * max(1, columnSpan)
            let sizes = cards.map { context.size(of: $0) }
            let placements = GridAutoPlacement.place(sizes.map { size in
                switch size.columns {
                case .full: GridAutoPlacement.Item(columnSpan: columns, rowSpan: size.rowSpan, fullWidth: true)
                case .count(let n): GridAutoPlacement.Item(columnSpan: n, rowSpan: size.rowSpan)
                }
            }, columns: columns)
            let grid = GridTrackLayout(columns: columns, columnGap: GridOptions.gap, rowGap: GridOptions.gap, rowHeight: GridOptions.rowHeight)

            VStack(alignment: .leading, spacing: 8) {
                if let title = section.title {
                    Text(title).font(.title3.weight(.semibold)).padding(.horizontal, 4)
                }
                grid {
                    ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                        context.cardView(for: card)
                            .environment(\.cardPlacement, CardPlacement(fillsCell: sizes[index].fixedRows != nil, layout: "grid"))
                            .gridItem(placements[index], fixedRows: sizes[index].fixedRows)
                    }
                }
                if !section.badges.isEmpty {
                    BadgesView(badges: section.badges, wrap: true)
                }
            }
            .padding(section.background != nil ? 8 : 0)
            .background {
                if let background = section.background {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill((background.color.flatMap(HAColor.named) ?? .secondary).opacity(background.opacity / 100 * 0.4))
                }
            }
        }
    }
}

private extension CardGridSize {
    var rowSpan: Int {
        if case .count(let n) = rows { return n }
        return 1
    }

    var fixedRows: Int? {
        if case .count(let n) = rows { return n }
        return nil
    }
}

private struct UnsupportedSectionView: View {
    let type: String

    var body: some View {
        Label("Section-Typ „\(type)“ wird nicht unterstützt", systemImage: "square.dashed")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .cardSurface()
    }
}

// MARK: - Masonry, panel, sidebar

struct MasonryViewLayoutView: View {
    @Environment(DashboardContext.self) private var context
    let view: ViewConfig
    let width: Double

    var body: some View {
        let layout = DashboardLayoutInfo(width: width, viewColumns: MasonryDistribution.columnCount(width: width))
        let cards = CardVisibility.visibleCards(view.cards, context: context, layout: layout)
        let columns = MasonryDistribution.distribute(sizes: cards.map(MasonryDistribution.estimatedSize), columns: layout.viewColumns ?? 1)

        VStack(spacing: 12) {
            if !view.badges.isEmpty { BadgesView(badges: view.badges, wrap: true) }
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, indices in
                    LazyVStack(spacing: 8) {
                        ForEach(indices, id: \.self) { index in
                            context.cardView(for: cards[index]).fixedSize(horizontal: false, vertical: true)
                                .id(cards[index].id)
                        }
                    }
                    .frame(maxWidth: 500)
                }
            }
        }
        .padding(8)
        .environment(\.dashboardLayout, layout)
    }
}

struct PanelViewLayoutView: View {
    @Environment(DashboardContext.self) private var context
    let view: ViewConfig
    let width: Double
    var height: Double = 0

    var body: some View {
        // The panel view shows only its first card, using the full width and height.
        if let card = view.cards.first {
            context.cardView(for: card)
                .environment(\.cardPlacement, CardPlacement(fillsCell: true, layout: "panel"))
                .frame(height: max(400, height - 16))
                .padding(8)
                .environment(\.dashboardLayout, DashboardLayoutInfo(width: width, viewColumns: 1))
        }
    }
}

struct SidebarViewLayoutView: View {
    @Environment(DashboardContext.self) private var context
    let view: ViewConfig
    let width: Double

    var body: some View {
        let layout = DashboardLayoutInfo(width: width, viewColumns: width >= 760 ? 2 : 1)
        let cards = CardVisibility.visibleCards(view.cards, context: context, layout: layout)
        let main = cards.filter { $0["view_layout"]?["position"]?.stringValue != "sidebar" }
        let side = cards.filter { $0["view_layout"]?["position"]?.stringValue == "sidebar" }
        let column = { (list: [CardConfig]) in
            VStack(spacing: 8) {
                ForEach(list) { context.cardView(for: $0).fixedSize(horizontal: false, vertical: true) }
            }
        }

        VStack(spacing: 12) {
            if !view.badges.isEmpty { BadgesView(badges: view.badges, wrap: true) }
            if width >= 760 {
                HStack(alignment: .top, spacing: 8) {
                    column(main).frame(maxWidth: .infinity)
                    column(side).frame(width: min(420, width / 3))
                }
            } else {
                column(main)
                column(side)
            }
        }
        .padding(8)
        .environment(\.dashboardLayout, layout)
    }
}

/// View background: image or colour from `background`, else the theme's background colour,
/// else the native grouped background.
struct ViewBackgroundView: View {
    let background: ViewBackground?
    let palette: ThemePalette

    var body: some View {
        ZStack {
            (background?.color.flatMap(CSSColor.init).map(Color.init(css:)) ?? palette.background ?? CardSurface.groupedBackground)
            if let image = background?.image {
                RemoteImage(path: image, contentMode: background?.size == .contain ? .fit : .fill, alignment: Self.alignment(background?.alignment))
                    .opacity(background?.opacity ?? 1)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    static func alignment(_ css: String?) -> Alignment {
        let words = Set((css ?? "center").split(separator: " ").map(String.init))
        let vertical: VerticalAlignment = words.contains("top") ? .top : words.contains("bottom") ? .bottom : .center
        let horizontal: HorizontalAlignment = words.contains("left") ? .leading : words.contains("right") ? .trailing : .center
        return Alignment(horizontal: horizontal, vertical: vertical)
    }
}
