import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingLayout = false
    /// The account being dragged to a new place in the sidebar; cleared when the drag ends or is cancelled.
    @GestureState private var dragging: UUID?
    /// Where each account tile (and the add button) sits, to tell which one the pointer is over.
    @State private var tileFrames: [UUID: CGRect] = [:]
    private static let addButtonKey = UUID()
    private static let space = "sidebarAccounts"

    var body: some View {
        let expanded = model.settings.sidebarExpanded
        let width = model.sidebarWidth
        let layout = model.sidebarLayout
        VStack(spacing: 0) {
            if !model.workspaces.isEmpty {
                WorkspaceSwitcher(expanded: expanded, width: width)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                Divider().padding(.horizontal, 14)
            }
            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    if expanded {
                        VStack(spacing: 2) {
                            accountButtons(expanded: true, layout: layout)
                            addButton(expanded: true, layout: layout).padding(.top, 4)
                        }
                    } else {
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.fixed(layout.cell), spacing: 0), count: layout.columns),
                            spacing: layout.names ? 10 : 8
                        ) {
                            accountButtons(expanded: false, layout: layout)
                            addButton(expanded: false, layout: layout)
                        }
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, expanded ? 8 : SidebarLayout.inset)
                .frame(maxWidth: .infinity)
                .coordinateSpace(name: Self.space)
                .onPreferenceChange(TileFramesKey.self) { tileFrames = $0 }
            }
            .contextMenu { sizeMenu(expanded: expanded) }

            Divider().padding(.horizontal, 14)
            let tools = Group {
                SidebarToolButton(
                    symbol: "tray.full", help: model.withShortcut("Hộp thư thông báo", .inbox),
                    active: model.panel == .inbox, badge: model.inboxUnread
                ) {
                    model.panel = model.panel == .inbox ? .web : .inbox
                }
                SidebarToolButton(
                    symbol: model.settings.doNotDisturb ? "moon.fill" : model.quietNow ? "moon.zzz.fill" : "moon",
                    help: model.doNotDisturbStatus.map { "Không làm phiền: \($0.prefix(1).lowercased() + $0.dropFirst()) — bấm để bật lại thông báo" }
                        ?? (model.quietNow ? "Đang trong giờ yên lặng (Cài đặt › Tập trung)"
                            : model.withShortcut("Không làm phiền", .doNotDisturb) + " · nhấn chuột phải để chọn thời gian"),
                    active: model.isQuiet, badge: 0
                ) {
                    model.setDoNotDisturb(model.settings.doNotDisturb ? nil : .untilOff)
                }
                .contextMenu {
                    ForEach(DoNotDisturbPreset.allCases) { preset in
                        Button(preset.label) { model.setDoNotDisturb(preset) }
                    }
                    if model.settings.doNotDisturb {
                        Divider()
                        Button("Tắt Không làm phiền") { model.setDoNotDisturb(nil) }
                    }
                }
                if !model.focusHidden.isEmpty {
                    let names = model.activeFocusSchedules.map(\.name).joined(separator: ", ")
                    SidebarToolButton(
                        symbol: "eye.slash",
                        help: "Lịch tập trung “\(names)” đang ẩn \(model.focusHidden.count) tài khoản. Bấm để xem lịch.",
                        active: true, badge: 0
                    ) {
                        model.showSettings(.focus)
                    }
                }
                SidebarToolButton(
                    symbol: "square.grid.2x2", help: "Bố cục thanh bên: số biểu tượng mỗi hàng, cỡ biểu tượng",
                    active: showingLayout, badge: 0
                ) {
                    showingLayout.toggle()
                }
                .popover(isPresented: $showingLayout, arrowEdge: .trailing) {
                    SidebarLayoutPopover().environmentObject(model)
                }
                if model.settings.lockEnabled {
                    SidebarToolButton(symbol: "lock", help: model.withShortcut("Khoá ngay", .lock), active: false, badge: 0) { model.lock() }
                }
                SidebarToolButton(symbol: "gearshape", help: model.withShortcut("Cài đặt", .settings), active: false, badge: 0) {
                    model.showSettings()
                }
            }
            Group {
                if expanded {
                    HStack(spacing: 4) { tools; Spacer(minLength: 0) }.padding(.horizontal, 10)
                } else {
                    let columns = max(1, Int((width - 2 * SidebarLayout.inset) / 42))
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(42), spacing: 0), count: columns), spacing: 6) { tools }
                }
            }
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) { SidebarResizeHandle() }
        .toolbar(removing: .sidebarToggle)
    }

    @ViewBuilder
    private func accountButtons(expanded: Bool, layout: SidebarLayout) -> some View {
        let visible = model.visibleAccounts
        ForEach(Array(visible.enumerated()), id: \.element.id) { index, account in
            SidebarAccountButton(account: account, index: index, count: visible.count, expanded: expanded, layout: layout)
                .reportsFrame(account.id, in: Self.space)
                .scaleEffect(dragging == account.id ? 1.08 : 1)
                .opacity(dragging == account.id ? 0.75 : 1)
                .zIndex(dragging == account.id ? 1 : 0)
                // A plain click never moves far enough to start this, so the button still gets it.
                .highPriorityGesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.space))
                        .updating($dragging) { _, state, _ in state = account.id }
                        .onChanged { value in dragged(account.id, to: value.location) }
                )
        }
    }

    /// Moves the dragged account into the place of the tile under the pointer, as a list reorders
    /// while you drag; over the add button it goes to the end.
    private func dragged(_ id: UUID, to point: CGPoint) {
        guard let target = tileFrames.first(where: { $0.key != id && $0.value.contains(point) })?.key else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            model.moveAccount(id, to: target == Self.addButtonKey ? nil : target)
        }
    }

    private func addButton(expanded: Bool, layout: SidebarLayout) -> some View {
        Button {
            model.showingAddAccount = true
        } label: {
            let size = expanded ? 36 : layout.tile
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: expanded ? 15 : (size * 0.4).rounded(), weight: .semibold))
                    .frame(width: size, height: size)
                    .background(
                        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                            .strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    )
                if expanded {
                    Text("Thêm tài khoản").font(.system(size: 13))
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, expanded ? 8 : 0)
            .padding(.vertical, expanded ? 4 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.withShortcut("Thêm tài khoản", .addAccount))
        .reportsFrame(Self.addButtonKey, in: Self.space)
    }

    @ViewBuilder
    private func sizeMenu(expanded: Bool) -> some View {
        let layout = model.sidebarLayout
        Section("Số biểu tượng mỗi hàng") {
            ForEach(1...SidebarLayout.maxColumns, id: \.self) { columns in
                Toggle("\(columns) cột", isOn: Binding(
                    get: { !expanded && layout.columns == columns },
                    set: { _ in model.setSidebarGrid(columns: columns) }
                ))
            }
        }
        Section("Cỡ biểu tượng") {
            ForEach(SidebarLayout.iconPresets, id: \.size) { preset in
                Toggle(preset.name, isOn: Binding(
                    get: { !expanded && abs(model.settings.sidebarIconSize - preset.size) < 1 },
                    set: { _ in model.setSidebarGrid(icon: preset.size) }
                ))
            }
        }
        Toggle("Hiện tên tài khoản", isOn: Binding(
            get: { model.settings.sidebarNames },
            set: { model.setSidebarGrid(names: $0) }
        ))
        Toggle("Mở rộng (tên và trạng thái)", isOn: Binding(
            get: { expanded },
            set: { _ in model.setSidebar(expanded: true, width: nil) }
        ))
        Divider()
        Text("Kéo mép phải thanh bên để đổi độ rộng")
    }
}

/// The sidebar's layout button: columns, icon size and names in one place.
private struct SidebarLayoutPopover: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let layout = model.sidebarLayout
        let expanded = model.settings.sidebarExpanded
        VStack(alignment: .leading, spacing: 12) {
            Text("Bố cục thanh bên").font(.headline)
            Picker("Kiểu", selection: Binding(
                get: { expanded },
                set: { model.setSidebar(expanded: $0, width: nil) }
            )) {
                Text("Biểu tượng").tag(false)
                Text("Mở rộng").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Group {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Số biểu tượng mỗi hàng").font(.subheadline).foregroundStyle(.secondary)
                    Picker("Số cột", selection: Binding(
                        get: { layout.columns },
                        set: { model.setSidebarGrid(columns: $0) }
                    )) {
                        ForEach(1...SidebarLayout.maxColumns, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Cỡ biểu tượng").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(model.settings.sidebarIconSize)) pt").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(get: { model.settings.sidebarIconSize }, set: { model.setSidebarGrid(icon: $0.rounded()) }),
                        in: Double(SidebarLayout.iconSizes.lowerBound)...Double(SidebarLayout.iconSizes.upperBound)
                    )
                }
                Toggle("Hiện tên dưới biểu tượng", isOn: Binding(
                    get: { model.settings.sidebarNames },
                    set: { model.setSidebarGrid(names: $0) }
                ))
                if model.settings.sidebarNames, !layout.names {
                    Text("Cột hẹp quá nên tên đang ẩn; giảm số cột hoặc kéo rộng thanh bên để hiện.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .disabled(expanded)
            Text("Cũng có thể kéo mép phải thanh bên để đổi độ rộng.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 260)
    }
}

private struct TileFramesKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    func reportsFrame(_ id: UUID, in space: String) -> some View {
        background(GeometryReader { geometry in
            Color.clear.preference(key: TileFramesKey.self, value: [id: geometry.frame(in: .named(space))])
        })
    }
}

/// How the narrow sidebar fits its width: icons of the chosen size, as many a row as fit (up to
/// four), names under them when there is room.
struct SidebarLayout: Equatable {
    /// Wide enough for four of the biggest icons a row.
    static let narrowWidths: ClosedRange<CGFloat> = 56...288
    static let wideWidths: ClosedRange<CGFloat> = 180...360
    static let iconSizes: ClosedRange<CGFloat> = 20...56
    static let defaultNarrow: CGFloat = 84
    static let defaultWide: CGFloat = 224
    static let iconPresets: [(name: String, size: CGFloat)] = [("Nhỏ", 28), ("Vừa", 36), ("Lớn", 44)]
    static let maxColumns = 4
    /// Space on each side of the icons.
    static let inset: CGFloat = 4
    /// Selection ring around the icon plus a little air between columns.
    static let iconPadding: CGFloat = 14
    /// Narrowest column whose name under the icon is still worth showing.
    static let nameCell: CGFloat = 54

    let columns: Int
    let cell: CGFloat
    let tile: CGFloat
    let names: Bool

    init(width: CGFloat, icon: CGFloat, names showNames: Bool) {
        let content = Self.clamp(width, expanded: false) - 2 * Self.inset
        let wanted = min(max(icon, Self.iconSizes.lowerBound), Self.iconSizes.upperBound)
        columns = min(Self.maxColumns, max(1, Int(content / Self.cellNeeded(icon: wanted, names: showNames))))
        cell = content / CGFloat(columns)
        tile = max(16, min(wanted, cell - Self.iconPadding).rounded(.down))
        names = showNames && cell >= Self.nameCell
    }

    /// Sidebar width that holds `columns` icons of `icon` points a row (with names when asked
    /// and there is room for them).
    static func width(columns: Int, icon: CGFloat, names: Bool) -> CGFloat {
        let icon = min(max(icon, iconSizes.lowerBound), iconSizes.upperBound)
        let cell = cellNeeded(icon: icon, names: names)
        let columns = min(max(columns, 1), maxColumns)
        return clamp((CGFloat(columns) * cell + 2 * inset).rounded(.up), expanded: false)
    }

    /// A column wide enough for the icon, and for a readable name under it when names are on.
    private static func cellNeeded(icon: CGFloat, names: Bool) -> CGFloat {
        max(icon + iconPadding, names ? nameCell + 8 : 0)
    }

    static func clamp(_ width: CGFloat, expanded: Bool) -> CGFloat {
        let range = expanded ? wideWidths : narrowWidths
        return min(max(width, range.lowerBound), range.upperBound)
    }

    var summary: String {
        "\(columns) cột · biểu tượng \(Int(tile)) pt" + (names ? " · có tên" : "")
    }
}

/// The sidebar's right edge: drag to change its width, double-click for the default.
private struct SidebarResizeHandle: View {
    @EnvironmentObject private var model: AppModel
    @State private var start: CGFloat?

    var body: some View {
        Color.clear
            .frame(width: 6)
            .frame(maxHeight: .infinity)
            .background(ResizeCursorArea())
            .contentShape(Rectangle())
            // Global: the handle moves with the edge, so local translations would jitter.
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let origin = start ?? model.sidebarWidth
                    start = origin
                    NSCursor.resizeLeftRight.set()
                    model.sidebarDragWidth = SidebarLayout.clamp(origin + value.translation.width, expanded: model.settings.sidebarExpanded)
                }
                .onEnded { _ in
                    start = nil
                    if let width = model.sidebarDragWidth { model.setSidebar(expanded: model.settings.sidebarExpanded, width: width) }
                })
            .onTapGesture(count: 2) {
                let expanded = model.settings.sidebarExpanded
                model.setSidebar(expanded: expanded, width: expanded ? SidebarLayout.defaultWide : SidebarLayout.defaultNarrow)
            }
            .help("Kéo để đổi độ rộng thanh bên, nhấp đúp để về mặc định")
    }
}

/// Shows the resize cursor over the handle; cursor rects work whatever view takes the clicks.
private struct ResizeCursorArea: NSViewRepresentable {
    final class CursorView: NSView {
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> NSView { CursorView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Top of the sidebar: which workspace's accounts are shown, with a dot when another
/// workspace has unread messages.
private struct WorkspaceSwitcher: View {
    @EnvironmentObject private var model: AppModel
    let expanded: Bool
    let width: CGFloat

    var body: some View {
        let current = model.currentWorkspace
        let elsewhere = model.totalUnread - model.unread(inWorkspace: model.currentWorkspaceID)
        Menu {
            Button {
                model.selectWorkspace(nil)
            } label: {
                Label(label("Tất cả tài khoản", unread: model.totalUnread), systemImage: current == nil ? "checkmark" : "square.stack")
            }
            Divider()
            ForEach(model.workspaces) { workspace in
                Button {
                    model.selectWorkspace(workspace.id)
                } label: {
                    Label(label(workspace.name, unread: model.unread(inWorkspace: workspace.id)),
                          systemImage: current?.id == workspace.id ? "checkmark" : workspace.symbol)
                }
            }
            Divider()
            Button("Quản lý nhóm…") { model.showSettings(.accounts) }
        } label: {
            let icon = Image(systemName: current?.symbol ?? "square.stack")
                .font(.system(size: 15, weight: .medium))
                .overlay(alignment: .topTrailing) {
                    if elsewhere > 0 {
                        Circle().fill(Color.red).frame(width: 7, height: 7).offset(x: 6, y: -3)
                    }
                }
            Group {
                if expanded {
                    HStack(spacing: 8) {
                        icon.frame(width: 22)
                        Text(current?.name ?? "Tất cả tài khoản")
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                    }
                    .padding(.horizontal, 14)
                    .frame(width: width, height: 34)
                } else {
                    VStack(spacing: 2) {
                        icon
                        Text(current?.name ?? "Tất cả")
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: min(70, width - 10))
                    }
                    .frame(width: min(72, width - 8), height: 40)
                }
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(elsewhere > 0 ? "Nhóm làm việc · nhóm khác có \(elsewhere) tin chưa đọc" : "Nhóm làm việc (⌃⌘0…⌃⌘9)")
    }

    private func label(_ name: String, unread: Int) -> String {
        unread > 0 ? "\(name) (\(unread))" : name
    }
}

private struct SidebarAccountButton: View {
    @EnvironmentObject private var model: AppModel
    let account: Account
    let index: Int
    let count: Int
    let expanded: Bool
    let layout: SidebarLayout

    var body: some View {
        let selected = model.selectedID == account.id && model.panel == .web
        let asleep = !model.awake.contains(account.id)
        let badge = account.showBadge ? (model.unread[account.id] ?? 0) : 0
        let dot = account.showBadge && model.unreadDot.contains(account.id)

        Button {
            model.select(account.id)
        } label: {
            Group {
                if expanded {
                    expandedRow(selected: selected, asleep: asleep, badge: badge, dot: dot)
                } else {
                    compactTile(selected: selected, asleep: asleep, badge: badge, dot: dot)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .contextMenu { menu(asleep: asleep) }
    }

    private func tile(size: CGFloat, asleep: Bool) -> some View {
        AccountTile(account: account, size: size)
            .opacity(asleep ? 0.45 : 1)
            .saturation(asleep ? 0.3 : 1)
            .overlay(alignment: .bottomTrailing) {
                if model.proxyDown.contains(account.id) {
                    statusIcon("exclamationmark", color: .orange, tile: size)
                } else if asleep {
                    statusIcon("moon.zzz.fill", tile: size)
                } else if !account.notificationsEnabled {
                    statusIcon("bell.slash.fill", tile: size)
                }
            }
    }

    private static let ringGap: CGFloat = 4

    private func compactTile(selected: Bool, asleep: Bool, badge: Int, dot: Bool) -> some View {
        let size = layout.tile
        return VStack(spacing: 4) {
            tile(size: size, asleep: asleep)
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        CountBadge(count: badge).offset(x: 8, y: -7)
                    } else if dot {
                        UnreadDot().offset(x: 4, y: -4)
                    }
                }
                .padding(Self.ringGap)
                .background {
                    // Concentric with the tile; the tint fills the corners left by round logos.
                    if selected {
                        RoundedRectangle(cornerRadius: size * 0.25 + Self.ringGap, style: .continuous)
                            .fill(Color.accentColor.opacity(0.22))
                            .overlay {
                                RoundedRectangle(cornerRadius: size * 0.25 + Self.ringGap, style: .continuous)
                                    .strokeBorder(Color.accentColor, lineWidth: 2)
                            }
                    }
                }
            if layout.names {
                Text(account.name)
                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: layout.cell - 6)
            }
        }
    }

    private func expandedRow(selected: Bool, asleep: Bool, badge: Int, dot: Bool) -> some View {
        HStack(spacing: 10) {
            tile(size: 36, asleep: asleep)
            VStack(alignment: .leading, spacing: 1) {
                Text(account.name)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected || !asleep ? .primary : .secondary)
                Text(status(asleep: asleep, badge: badge, dot: dot))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 0)
            if badge > 0 {
                CountBadge(count: badge)
            } else if dot {
                UnreadDot()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.2) : .clear)
        )
    }

    /// Second line of a wide sidebar row.
    private func status(asleep: Bool, badge: Int, dot: Bool) -> String {
        if model.proxyDown.contains(account.id) { return "Proxy không kết nối được" }
        if asleep { return account.sleepPolicy == .deep ? "Ngủ sâu" : "Đang ngủ" }
        if badge > 0 { return "\(badge) tin chưa đọc" }
        if dot { return "Có tin mới" }
        let note = account.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { return note }
        if !account.notificationsEnabled { return "Đã tắt thông báo" }
        return account.service.isCustom ? (account.defaultURL.host ?? account.service.name) : account.service.name
    }

    private var helpText: String {
        var parts = ["\(account.name) — \(account.service.name)"]
        if index < 9 { parts.append("⌘\(index + 1)") }
        if !model.awake.contains(account.id) { parts.append(account.sleepPolicy == .deep ? "Ngủ sâu, mở để tải" : "Đang ngủ") }
        if model.proxyDown.contains(account.id) { parts.append("Proxy không kết nối được") }
        let note = account.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return parts.joined(separator: " · ") + (note.isEmpty ? "" : "\n" + note)
    }

    /// Scaled with the icon so small icons are not covered by their status.
    private func statusIcon(_ name: String, color: Color = .gray, tile: CGFloat) -> some View {
        let side = min(17, max(11, (tile * 0.4).rounded()))
        return Image(systemName: name)
            .font(.system(size: (side * 0.53).rounded(), weight: .bold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(Circle().fill(color))
            .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: side > 13 ? 1.5 : 1))
            .offset(x: (side * 0.3).rounded(), y: (side * 0.3).rounded())
    }

    @ViewBuilder
    private func menu(asleep: Bool) -> some View {
        Button("Mở") { model.select(account.id) }
        Divider()
        Toggle("Thông báo", isOn: Binding(
            get: { account.notificationsEnabled },
            set: { value in model.update(account.id) { $0.notificationsEnabled = value } }
        ))
        Toggle("Hiện số tin chưa đọc", isOn: Binding(
            get: { account.showBadge },
            set: { value in model.update(account.id) { $0.showBadge = value } }
        ))
        Divider()
        Button("Di chuyển lên") { model.moveVisible(account.id, by: -1) }
            .disabled(index == 0)
        Button("Di chuyển xuống") { model.moveVisible(account.id, by: 1) }
            .disabled(index == count - 1)
        Divider()
        AccountActionItems(model: model, account: account)
    }
}

private struct SidebarToolButton: View {
    let symbol: String
    let help: String
    let active: Bool
    let badge: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : .secondary)
                .frame(width: 40, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(active ? Color.accentColor.opacity(0.15) : .clear)
                )
                .overlay(alignment: .topTrailing) {
                    if badge > 0 { CountBadge(count: badge).scaleEffect(0.85).offset(x: 6, y: -5) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
