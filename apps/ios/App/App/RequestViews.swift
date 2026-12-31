import UIKit
import SwiftUI
import Combine
import Security
import UserNotifications
import Network
import LocalAuthentication
import WidgetKit
import AVFoundation
import CoreImage.CIFilterBuiltins

/// Direct-report picker shared by a manager creating a request for one or
/// more people. Its two-column tiles intentionally match the meal-order flow.
private struct RequestRecipientsPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.sessionActions) private var actions
    private var session: SessionStore { actions.store }
    @ObservedObject var store: EmployeeRequestStore
    let token: String?
    @Binding var selectedIDs: Set<String>
    @State private var sheetHeight: CGFloat = 1
    /// A new request opens with only the manager selected. That default should
    /// be replaced once by the first direct report, but must never make a
    /// later tap on another employee silently remove “Tôi” again.
    @State private var hasChosenManagedEmployee = false

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
    private var allIDs: Set<String> { Set(store.managedEmployees.map(\.id)) }
    private var allSelected: Bool { !allIDs.isEmpty && selectedIDs.isSuperset(of: allIDs) }

    private func toggle(_ id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    /// Shared with the iOS 17 picker (`RequestFormRules.toggle`): the first
    /// direct report replaces the default “Tôi”, later ones join.
    private func toggleManagedEmployee(_ id: String) {
        let result = RequestFormRules.toggle(
            id, employees: store.managedEmployees, selected: selectedIDs,
            hasChosenManagedEmployee: hasChosenManagedEmployee
        )
        selectedIDs = result.selected
        hasChosenManagedEmployee = result.hasChosenManagedEmployee
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Tạo đơn cho").font(.title2.bold())
                    Spacer(minLength: 12)
                    Button("Hoàn tất") { dismiss() }
                        .font(.headline)
                        .foregroundStyle(AppTheme.red)
                }
                if !store.managedEmployeesLoaded {
                    // A first-time network sync must not replace the known
                    // signed-in person with an empty, full-height spinner.
                    // Direct reports appear as soon as the shared cache/API
                    // confirms the actual server-side management relationship.
                    VStack(alignment: .leading, spacing: 12) {
                        RequestRecipientChoiceTile(
                            title: "Tôi",
                            selected: true
                        ) {
                            if let selfID = session.profile?.id, !selfID.isEmpty {
                                selectedIDs = [selfID]
                            }
                        }
                        if let error = store.managedEmployeesError {
                            Text(error).font(.footnote).foregroundStyle(AppTheme.muted)
                            Button("Thử lại") {
                                Task {
                                    await store.loadManagedEmployees(
                                        token, employeeCode: session.profile?.employeeCode, force: true
                                    )
                                }
                            }
                            .buttonStyle(.borderedProminent).tint(AppTheme.red)
                        } else {
                            Text("Đang đồng bộ danh sách nhân viên lần đầu…")
                                .font(.footnote).foregroundStyle(AppTheme.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    let selfPerson = store.managedEmployees.first(where: \.isSelf)
                    let employees = store.managedEmployees.filter { !$0.isSelf }
                    LazyVGrid(columns: columns, spacing: 8) {
                        if let selfPerson {
                            RequestRecipientChoiceTile(
                                title: "Tôi",
                                selected: selectedIDs.contains(selfPerson.id)
                            ) { toggle(selfPerson.id) }
                        }
                        RequestRecipientChoiceTile(title: "Tất cả", selected: allSelected) {
                            hasChosenManagedEmployee = true
                            selectedIDs = allSelected ? [] : allIDs
                        }
                    }
                    if let teams = RequestFormRules.pickerTeams(store.managedEmployees) {
                        Text("TẠO ĐƠN CÙNG NHÂN VIÊN")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AppTheme.muted)
                            .kerning(0.8)
                        TeamRecipientList(
                            teams: teams, people: employees, selected: selectedIDs,
                            toggle: { toggleManagedEmployee($0.id) },
                            toggleTeam: { ids in
                                let result = RequestFormRules.toggleTeam(
                                    ids, employees: store.managedEmployees, selected: selectedIDs,
                                    hasChosenManagedEmployee: hasChosenManagedEmployee
                                )
                                selectedIDs = result.selected
                                hasChosenManagedEmployee = result.hasChosenManagedEmployee
                            },
                            // The sheet grows to 82% of the screen; the title,
                            // "Tôi"/"Tất cả", search and count take about 290 pt.
                            maxListHeight: max(240, UIScreen.main.bounds.height * 0.82 - 290)
                        )
                    } else if !employees.isEmpty {
                        Text("TẠO ĐƠN CÙNG NHÂN VIÊN")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AppTheme.muted)
                            .kerning(0.8)
                        PairedNameGrid(items: employees, name: \.fullName) { employee in
                            RequestRecipientChoiceTile(
                                title: employee.fullName,
                                selected: selectedIDs.contains(employee.id)
                            ) { toggleManagedEmployee(employee.id) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, 24)
            .padding(.bottom, 18)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: MealSheetHeightPreferenceKey.self, value: proxy.size.height)
                }
            }
        }
        .background(AppTheme.ink.ignoresSafeArea())
        .onPreferenceChange(MealSheetHeightPreferenceKey.self) { height in
            guard height > 0 else { return }
            let maximumHeight = UIScreen.main.bounds.height * 0.82
            let measuredHeight = min(ceil(height + 8), maximumHeight)
            if abs(sheetHeight - measuredHeight) > 1 {
                sheetHeight = measuredHeight
            }
        }
        .fittedMealSheetSizing(fallbackHeight: sheetHeight)
        .presentationScrollsFirst()
        .presentationDragIndicator(.visible)
        .attachedMealSheetCorners()
        .task {
            // The composer may still be loading when the picker is first
            // presented; restore independently and deduplicate the GET.
            await store.loadManagedEmployees(
                token, employeeCode: session.profile?.employeeCode
            )
        }
    }
}

/// Two-column name tiles where names that need two lines share rows and
/// both tiles of a row are as tall (RequestFormRules.pairedRows). Tiles fill
/// the height they are given.
struct PairedNameGrid<Item: Identifiable, Tile: View>: View {
    let items: [Item]
    let name: (Item) -> String
    @ViewBuilder let tile: (Item) -> Tile
    @State private var width: CGFloat = 0
    // Re-pairs when the text size changes.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let rows = RequestFormRules.pairedRows(items) { needsTwoLines(name($0)) }
        VStack(spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 8) {
                    ForEach(row) { item in
                        tile(item).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if row.count == 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { width = proxy.size.width }
                    .onValueChange(of: proxy.size.width) { _, newWidth in width = newWidth }
            }
        }
    }

    /// Semibold subheadline in a tile of half the row, 12 pt inset each side.
    private func needsTwoLines(_ text: String) -> Bool {
        guard width > 0 else { return false }
        let size = UIFont.preferredFont(forTextStyle: .subheadline).pointSize
        let font = UIFont.systemFont(ofSize: size, weight: .semibold)
        let available = (width - 8) / 2 - 24
        return (text as NSString).size(withAttributes: [.font: font]).width > available
    }
}

private struct RequestRecipientChoiceTile: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                // maxHeight: as tall as its row's neighbour (PairedNameGrid).
                .frame(maxWidth: .infinity, minHeight: 46, maxHeight: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .foregroundStyle(selected ? Color.green : Color.primary)
                .background(selected ? Color.green.opacity(0.16) : AppTheme.card)
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(selected ? Color.green.opacity(0.65) : Color.primary.opacity(0.10), lineWidth: 1)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// The picker by team, for a manager with many people below them
/// (`RequestFormRules.recipientTeams`). The search field and the count stay
/// on top; below them one compact list: someone with people below them is a
/// group line (tick = all of them, tap = open), an open group starts with
/// "Chỉ chọn <tên>", and levels are shown by thin guide lines. Searching
/// lists the matching people with their group. Shared by the request picker
/// and the meal-order sheet.
struct TeamRecipientList<Person: RequestRecipient & Identifiable>: View where Person.ID == String {
    let teams: [RecipientTeam<Person>]
    /// Everyone listed, without the user.
    let people: [Person]
    let selected: Set<String>
    /// The meal sheet greys out people who already have a meal.
    let isEnabled: (Person) -> Bool
    let disabledNote: String?
    let toggle: (Person) -> Void
    let toggleTeam: ([String]) -> Void
    @State private var query = ""
    @State private var expanded: Set<String> = []
    @State private var listHeight: CGFloat = 0
    /// The list scrolls inside this height; the search stays visible. The
    /// list is as tall as its lines up to this, so the sheet is short for a
    /// short list and uses the room for a long one.
    private let maxListHeight: CGFloat

    // Explicit: the meal sheet (another file) creates it too, and private
    // state would make the synthesized initializer file-private.
    init(
        teams: [RecipientTeam<Person>],
        people: [Person],
        selected: Set<String>,
        isEnabled: @escaping (Person) -> Bool = { _ in true },
        disabledNote: String? = nil,
        toggle: @escaping (Person) -> Void,
        toggleTeam: @escaping ([String]) -> Void,
        maxListHeight: CGFloat = min(420, UIScreen.main.bounds.height * 0.5)
    ) {
        self.maxListHeight = maxListHeight
        self.teams = teams
        self.people = people
        self.selected = selected
        self.isEnabled = isEnabled
        self.disabledNote = disabledNote
        self.toggle = toggle
        self.toggleTeam = toggleTeam
    }

    var body: some View {
        let chosen = people.filter { selected.contains($0.id) }.count
        let searching = !RequestFormRules.searchKey(query).isEmpty
        let rows: [RecipientRow<Person>] = searching
            ? RequestFormRules.searchRecipients(people, query: query).map {
                RecipientRow(kind: .person, person: $0, depth: 0, ids: [$0.id])
            }
            : RequestFormRules.recipientRows(teams, expanded: expanded)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.muted)
                TextField("Tìm tên hoặc mã nhân viên", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(AppTheme.muted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Xóa tìm kiếm")
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(AppTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(chosen == 0 ? "\(people.count) người · \(teams.count) nhóm" : "Đã chọn \(chosen)/\(people.count) người")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(chosen == 0 ? AppTheme.muted : Color.green)
            if searching && rows.isEmpty {
                Text("Không tìm thấy nhân viên phù hợp.").font(.footnote).foregroundStyle(AppTheme.muted)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.key) { index, row in
                            if index > 0 { Divider().padding(.leading, 12) }
                            rowView(row, searching: searching)
                        }
                    }
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(key: TeamListHeightKey.self, value: proxy.size.height)
                        }
                    }
                }
                .frame(height: min(max(listHeight, 44), maxListHeight))
                .onPreferenceChange(TeamListHeightKey.self) { height in
                    if abs(height - listHeight) > 0.5 { listHeight = height }
                }
                .background(AppTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    @ViewBuilder private func rowView(_ row: RecipientRow<Person>, searching: Bool) -> some View {
        switch row.kind {
        case .group: groupRow(row)
        case .onlySelf:
            personRow(row, title: "Chỉ chọn \(RequestFormRules.givenName(row.person.fullName))", caption: nil, faint: true)
        case .person:
            personRow(
                row, title: row.person.fullName.isEmpty ? row.person.employeeCode : row.person.fullName,
                caption: RequestFormRules.personCaption(row.person, in: people, searching: searching), faint: false
            )
        }
    }

    private func groupRow(_ row: RecipientRow<Person>) -> some View {
        let byID = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = row.ids.filter { byID[$0].map(isEnabled) ?? false }
        let state = RequestFormRules.teamSelection(ids, selected: selected)
        let picked = row.ids.filter(selected.contains).count
        let open = expanded.contains(row.person.id)
        return HStack(spacing: 0) {
            guides(row.depth)
            Button { toggleTeam(ids) } label: {
                tick(state, enabled: !ids.isEmpty).frame(width: 44, height: 50)
            }
            .buttonStyle(.plain)
            .disabled(ids.isEmpty)
            .accessibilityLabel("Chọn cả nhóm \(row.person.fullName)")
            Button {
                if open { expanded.remove(row.person.id) } else { expanded.insert(row.person.id) }
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.person.fullName)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(2)
                        Text(RequestFormRules.groupSubtitle(row.person, count: row.ids.count, picked: picked, state: state))
                            .font(.caption)
                            .foregroundStyle(AppTheme.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.muted)
                }
                .padding(.vertical, 6)
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("team-header")
        }
        // Guide lines as tall as the line.
        .fixedSize(horizontal: false, vertical: true)
        .background(state == .none ? Color.clear : Color.green.opacity(0.10))
    }

    private func personRow(_ row: RecipientRow<Person>, title: String, caption: String?, faint: Bool) -> some View {
        let enabled = isEnabled(row.person)
        let on = selected.contains(row.person.id)
        let note = enabled ? caption : (disabledNote ?? caption)
        return Button { toggle(row.person) } label: {
            HStack(spacing: 0) {
                guides(row.depth)
                tick(on ? .all : .none, enabled: enabled).frame(width: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(faint ? .footnote : .subheadline.weight(.semibold))
                        .foregroundStyle(enabled && !faint ? Color.primary : AppTheme.muted)
                        .lineLimit(2)
                    if let note {
                        Text(note).font(.caption).foregroundStyle(AppTheme.muted).lineLimit(1)
                    }
                }
                .padding(.vertical, 5)
                Spacer(minLength: 0)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, minHeight: faint ? 38 : 44, alignment: .leading)
            .background(on ? Color.green.opacity(0.14) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    /// One thin line per level, so it stays clear who is below whom without
    /// pushing names far to the right.
    private func guides(_ depth: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<min(depth, 6), id: \.self) { _ in
                Rectangle().fill(AppTheme.muted.opacity(0.3)).frame(width: 1).padding(.leading, 11)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func tick(_ state: TeamSelection, enabled: Bool) -> some View {
        Image(systemName: state == .all ? "checkmark.circle.fill" : state == .some ? "minus.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(state == .none ? AppTheme.muted.opacity(enabled ? 1 : 0.4) : Color.green)
    }
}

private struct TeamListHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

enum EmployeeRequestStatus: String, Codable, CaseIterable {
    case pending, approved, rejected, cancelled
    var title: String {
        switch self { case .pending: return "Chờ duyệt"; case .approved: return "Đã duyệt"; case .rejected: return "Từ chối"; case .cancelled: return "Đã hủy" }
    }
    var color: Color {
        switch self { case .pending: return .orange; case .approved: return .green; case .rejected: return AppTheme.red; case .cancelled: return .gray }
    }
}

enum EmployeeRequestKind: String, Codable, CaseIterable, Identifiable {
    // "sunday" (Làm chủ nhật) and "night" (Làm ca đêm) only ever come from
    // EmployeeRequest.kind below: the API stores them as "overtime" with
    // sundayWork / nightWork, so released apps can still decode the list.
    // "flexible" (Tăng ca linh động) likewise, with flexibleOvertime.
    case leave, late, early, overtime, business, attendance, gate, sunday, night, flexible
    var id: String { rawValue }
    var title: String {
        switch self { case .leave: return "Xin nghỉ"; case .late: return "Đi trễ"; case .early: return "Về sớm"; case .overtime: return "Tăng ca"; case .business: return "Công tác"; case .attendance: return "Xác nhận giờ công"; case .gate: return "Ra cổng"; case .sunday: return "Làm chủ nhật"; case .night: return "Làm ca đêm"; case .flexible: return "Tăng ca linh động" }
    }
    var icon: String {
        switch self {
        case .leave: return "calendar.badge.minus"
        case .late: return "clock.badge.exclamationmark"
        case .early: return "figure.walk.departure"
        // Hourglass with a plus ("more time", SF Symbols 2 / iOS 14+), as
        // Android's MoreTime clock-plus and the web's ClockPlus (2026-12-05):
        // no longer a moon, so it cannot be mistaken for Làm ca đêm.
        case .overtime: return "hourglass.badge.plus"
        case .business: return "airplane"; case .attendance: return "checkmark.circle"; case .gate: return "rectangle.portrait.and.arrow.right"
        case .sunday: return "calendar"
        // Moon with "zz" (Android's NightsStay).
        case .night: return "moon.zzz.fill"
        case .flexible: return "timer"
        }
    }
    var color: Color {
        switch self {
        case .leave: return .blue
        case .late: return .orange
        case .early: return Color(red: 0.9, green: 0.22, blue: 0.52)
        case .overtime: return Color(red: 124.0 / 255.0, green: 58.0 / 255.0, blue: 237.0 / 255.0)
        case .business: return Color(red: 0.0, green: 0.5, blue: 0.5); case .attendance: return .green; case .gate: return .purple
        case .sunday: return Color(red: 249.0 / 255.0, green: 115.0 / 255.0, blue: 22.0 / 255.0)
        case .night: return Color(red: 79.0 / 255.0, green: 70.0 / 255.0, blue: 229.0 / 255.0)
        case .flexible: return Color(red: 192.0 / 255.0, green: 38.0 / 255.0, blue: 211.0 / 255.0)
        }
    }
}

extension EmployeeRequestKind {
    /// This kind for the composer rules shared by the iOS 17 and iOS 18+
    /// forms (`App/Shared/RequestFormRules`).
    var form: RequestFormKind {
        switch self {
        case .leave: return .leave
        case .late: return .late
        case .early: return .early
        case .overtime: return .overtime
        case .business: return .business
        case .attendance: return .attendance
        case .gate: return .gate
        case .sunday: return .sunday
        case .night: return .night
        case .flexible: return .flexible
        }
    }
}

struct EmployeeRequest: Codable, Identifiable, Equatable {
    struct EmployeeSummary: Codable, Equatable {
        let fullName: String
        let employeeCode: String
        let department: String?
    }
    let id: String
    private let storedKind: EmployeeRequestKind
    /// Set on "Làm chủ nhật" requests, which the API stores as "overtime".
    let sundayWork: Bool?
    /// Set on "Làm ca đêm" requests, also stored as "overtime". Nil from
    /// older servers and in caches written before it existed.
    let nightWork: Bool?
    /// Set on "Tăng ca linh động" requests, also stored as "overtime".
    let flexibleOvertime: Bool?
    /// The kind shown in the app.
    var kind: EmployeeRequestKind {
        let shown = RequestFormKind.shownRawValue(storedKind: storedKind.rawValue, sundayWork: sundayWork, nightWork: nightWork, flexibleOvertime: flexibleOvertime)
        return EmployeeRequestKind(rawValue: shown) ?? storedKind
    }
    let from: Date
    let to: Date
    let reason: String
    let status: EmployeeRequestStatus
    let createdAt: Date
    let dueAt: Date
    let decisionNote: String?
    let autoApproved: Bool
    let employee: EmployeeSummary?
    /// One person's place in a group request.
    struct GroupMember: Codable, Equatable {
        let requestId: String
        let fullName: String
        let status: String
    }
    /// A manager's request for several people: one request per person
    /// sharing groupId, approved or rejected together by the manager's
    /// superior. Older servers send none of these.
    let groupId: String?
    let groupMembers: [GroupMember]?
    /// Requests filled in and sent together ("+", servers from 2026-12-31):
    /// the approver may decide all of them at once.
    let bundleId: String?
    let createdBy: EmployeeSummary?
    // Business-trip details, used to prefill a resubmitted request.
    let businessDestination: String?
    let businessTransport: String?
    let businessDistanceKm: Double?
    let businessExpense: Double?
    let businessLunchMeal: Bool?
    let businessDinnerMeal: Bool?
    /// Làm chủ nhật: the mid-shift break in minutes ("Nghỉ giữa ca"), taken
    /// off the day's overtime. Nil from older servers, from requests sent by
    /// older apps and in caches written before it existed (an optional, so
    /// it is decoded only if present).
    let breakMinutes: Int?

    enum CodingKeys: String, CodingKey {
        case id, reason, status, createdAt, dueAt, decisionNote, autoApproved, employee
        case groupId, groupMembers, bundleId, createdBy
        case storedKind = "kind"
        case sundayWork, nightWork, flexibleOvertime, breakMinutes
        case businessDestination, businessTransport, businessDistanceKm, businessExpense, businessLunchMeal, businessDinnerMeal
        case from = "startsAt"
        case to = "endsAt"
    }
}

struct RequestBody: Encodable {
    let kind: String
    let startsAt: Date
    let endsAt: Date
    let reason: String
    let businessDestination: String?
    let businessTransport: String?
    let businessDistanceKm: Double?
    let businessExpense: Double?
    let businessLunchMeal: Bool?
    let businessDinnerMeal: Bool?
    /// Used only by the batch endpoint. The ordinary endpoint ignores it so
    /// older server versions remain compatible with a request for yourself.
    let employeeIds: [String]?
    /// Nghỉ giữa ca, Làm chủ nhật and Làm ca đêm only; nil (left out of the
    /// JSON) for every other kind.
    let breakMinutes: Int?
    /// Chosen from `ApproverChoices`; nil (left out) for the usual approver.
    let approverEmployeeId: String?

    /// The body `EmployeeRequestStore.submit` sends (also written by the
    /// DEBUG form preview as what would be sent).
    static func make(
        kind: EmployeeRequestKind, from: Date, to: Date, reason: String,
        destination: String?, transport: String?, distanceKm: Double?, expense: Double?,
        lunchMeal: Bool?, dinnerMeal: Bool?, employeeIds: [String]?, breakMinutes: Int?,
        approverEmployeeId: String? = nil
    ) -> RequestBody {
        RequestBody(
            kind: kind.rawValue,
            startsAt: from,
            endsAt: to,
            reason: reason,
            businessDestination: destination,
            businessTransport: transport,
            businessDistanceKm: distanceKm,
            businessExpense: expense,
            businessLunchMeal: lunchMeal,
            businessDinnerMeal: dinnerMeal,
            employeeIds: employeeIds,
            breakMinutes: RequestFormRules.sentBreakMinutes(kind: kind.form, minutes: breakMinutes),
            approverEmployeeId: approverEmployeeId
        )
    }
}
struct ManagedRequestEmployee: Codable, Identifiable, Equatable, RequestRecipient {
    let id: String
    let employeeCode: String
    let fullName: String
    let department: String
    let isSelf: Bool
    // The management chain, for the picker by team (servers from
    // 2026-11-23); absent from older servers and caches.
    var jobTitle: String? = nil
    var teamLeadId: String? = nil
    var teamLevel: Int? = nil
    var teamOrder: Int? = nil
}
/// Someone who may approve a new request; the usual approver has `isDefault`.
struct RequestApprover: Decodable, Identifiable, Equatable {
    let id: String
    let fullName: String
    let jobTitle: String?
    let isDefault: Bool

    /// "Phó phòng kỹ thuật · Mặc định"; nil when there is nothing to add.
    var detail: String? {
        var parts: [String] = []
        if let jobTitle, !jobTitle.isEmpty { parts.append(jobTitle) }
        if isDefault { parts.append("Mặc định") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
/// "Người duyệt đơn" (servers from 2026-12-30): whom a new request may go to.
struct ApproverChoices: Decodable, Equatable {
    var items: [RequestApprover] = []
    /// For a request with other people on it.
    var groupItems: [RequestApprover] = []
    var groupNeedsApproval = false

    /// The approvers to offer, empty when there is no choice: one approver
    /// only, or a request for others that its creator approves at once.
    func offered(employees: [ManagedRequestEmployee], selected: Set<String>) -> [RequestApprover] {
        let forOthers = employees.contains { !$0.isSelf && selected.contains($0.id) }
        let list: [RequestApprover]
        if !forOthers {
            list = items
        } else if groupNeedsApproval || employees.contains(where: { $0.isSelf && selected.contains($0.id) }) {
            list = groupItems
        } else {
            list = []
        }
        return list.count > 1 ? list : []
    }
}
private struct BatchCreatedRequests: Codable { let requests: [EmployeeRequest] }
private struct RequestBundleBody: Encodable { let requests: [RequestBody] }
struct RequestDecisionBody: Encodable {
    let status: String
    let note: String?
    /// true: every request sent together with this one that still waits.
    /// Left out (nil) for this request alone.
    var bundle: Bool? = nil
    /// With `bundle`: the requests to reject while the others are approved.
    var rejectedIds: [String]? = nil
}

/// The manager's directory alone, for views that need nothing else (the
/// request composer, the meal sheet). Observing all of EmployeeRequestStore
/// redrew the composer, while typing, on every list load, flag or message.
@MainActor
final class ManagedDirectoryState: ObservableObject {
    @Published fileprivate(set) var employees: [ManagedRequestEmployee] = []
    @Published fileprivate(set) var loaded = false
    @Published fileprivate(set) var approverChoices = ApproverChoices()
}

@MainActor
final class EmployeeRequestStore: ObservableObject {
    private struct CachedRequests: Codable {
        let savedAt: Date
        let requests: [EmployeeRequest]
        let approvals: [EmployeeRequest]
    }

    private struct CachedManagedDirectory: Codable {
        let employees: [ManagedRequestEmployee]
    }

    // Every change of these two lists ends with one rebuildIndex() call
    // (a didSet on each rebuilt it two or three times per change).
    @Published private(set) var requests: [EmployeeRequest] = []
    @Published private(set) var approvals: [EmployeeRequest] = []
    @Published private(set) var managedEmployees: [ManagedRequestEmployee] = [] {
        didSet { if directory.employees != managedEmployees { directory.employees = managedEmployees } }
    }
    @Published private(set) var managedEmployeesLoaded = false {
        didSet { if directory.loaded != managedEmployeesLoaded { directory.loaded = managedEmployeesLoaded } }
    }
    /// Mirror of the two properties above for narrow observers.
    let directory = ManagedDirectoryState()
    @Published private(set) var managedEmployeesError: String?
    /// Derived once per change of the lists, not on every redraw of the
    /// screens that show them (they redraw far more often than data changes).
    private var byID: [String: EmployeeRequest] = [:]
    private var pendingApprovalIDs: Set<String> = []
    private var ownIDs: Set<String> = []
    /// Approvals and own requests, de-duplicated, newest first.
    private(set) var combined: [EmployeeRequest] = []
    private var combinedByStatus: [EmployeeRequestStatus: [EmployeeRequest]] = [:]

    func request(id: String) -> EmployeeRequest? { byID[id] }

    /// The combined list, optionally only one status.
    func list(status: EmployeeRequestStatus?) -> [EmployeeRequest] {
        guard let status else { return combined }
        return combinedByStatus[status] ?? []
    }

    /// An approval assigned to this user that still awaits a decision.
    func isPendingApproval(_ id: String) -> Bool { pendingApprovalIDs.contains(id) }

    /// The requests sent together with this one that still wait for this
    /// approver, a group once, in the order they were filled in. Empty for
    /// a request sent alone.
    func sentTogether(with request: EmployeeRequest) -> [EmployeeRequest] {
        guard let bundleId = request.bundleId else { return [] }
        var seen = Set<String>()
        return approvals
            .filter { $0.bundleId == bundleId && $0.status == .pending }
            .sorted { $0.createdAt == $1.createdAt ? $0.from < $1.from : $0.createdAt < $1.createdAt }
            .filter { seen.insert($0.groupId ?? $0.id).inserted }
    }

    /// Everything sent together with `request`, decided or not, a group once,
    /// in the order it was filled in; empty for a request sent alone. In a
    /// group, the member that was opened stands for it.
    func sending(of request: EmployeeRequest) -> [EmployeeRequest] {
        guard let bundleId = request.bundleId else { return [] }
        var seen = Set<String>()
        let all = ([request] + requests + approvals)
            .filter { $0.bundleId == bundleId && seen.insert($0.unitKey).inserted }
            .sorted { $0.createdAt == $1.createdAt ? $0.from < $1.from : $0.createdAt < $1.createdAt }
        return all.count > 1 ? all : []
    }

    /// The user's own pending or approved requests, so the composer warns
    /// about an overlap with one of the same kind before sending. The server
    /// enforces the same rule; requests created for direct reports
    /// (delegated) belong to them and are left out.
    func activeOwnRequests(employeeCode: String?) -> [RequestFormRules.ExistingRequest] {
        let code = employeeCode?.trimmingCharacters(in: .whitespacesAndNewlines)
        let owner = (code?.isEmpty == false ? code : nil) ?? cacheEmployeeCode
        return requests.compactMap { request in
            guard request.status == .pending || request.status == .approved else { return nil }
            if let owner, let requestOwner = request.employee?.employeeCode, requestOwner != owner { return nil }
            // Làm chủ nhật and Làm ca đêm compare as the overtime they are stored as.
            let stored = RequestFormRules.storedKind(request.kind.form)
            return RequestFormRules.ExistingRequest(kind: stored, start: request.from, end: request.to, approved: request.status == .approved)
        }
    }

    /// The user's own rejected request, which can be sent again. A request this
    /// user rejected as an approver belongs to someone else.
    func canResubmit(_ request: EmployeeRequest) -> Bool {
        request.status == .rejected && ownIDs.contains(request.id)
    }

    private func rebuildIndex() {
        byID = Dictionary(requests.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            .merging(approvals.map { ($0.id, $0) }, uniquingKeysWith: { mine, _ in mine })
        pendingApprovalIDs = Set(approvals.lazy.filter { $0.status == .pending }.map(\.id))
        ownIDs = Set(requests.lazy.map(\.id))
        var seen = Set<String>()
        // A group request shows once: for its approver the first still
        // pending member (approvals list pending first), for the manager who
        // made it their own or the first member's request.
        combined = (approvals + requests)
            .filter { seen.insert($0.id).inserted && seen.insert("group:" + ($0.groupId ?? $0.id)).inserted }
            .sorted { $0.createdAt > $1.createdAt }
        combinedByStatus = Dictionary(grouping: combined, by: \.status)
    }
    @Published var message: String?
    /** A first load is running and nothing is known yet. */
    @Published private(set) var isLoading = false
    /** The first load failed and nothing is cached; the lists show a retry. */
    @Published private(set) var loadError: String?
    var hasLoaded: Bool { lastLoadedAt != nil }
    private let cachePrefix = "native-employee-requests-cache-"
    private let managedDirectoryCachePrefix = "native-managed-request-directory-"
    private var cacheEmployeeCode: String?
    private var managedDirectoryCacheOwner: String?
    private var lastLoadedAt: Date?
    private var loadTask: Task<Void, Never>?
    private var loadTaskID: UUID?
    private var managedEmployeesTask: Task<Void, Never>?
    private var managedEmployeesTaskID: UUID?
    /// Coalesce Admin changes received while an older directory GET runs.
    private var managedEmployeesRerunRequested = false
    /// A forced load arrived while one was running: run once more.
    private var rerunRequested = false
    private let refreshTTL: TimeInterval = 60

    /// Restore first so a previously loaded request list remains usable when
    /// the network is unavailable. Data is namespaced to the signed-in person.
    func restoreCache(employeeCode: String?) {
        guard let employeeCode = employeeCode?.trimmingCharacters(in: .whitespacesAndNewlines),
              !employeeCode.isEmpty else { return }
        // Direct-report data uses an independent lifetime and never expires.
        restoreManagedDirectoryCache(employeeCode: employeeCode)
        // Shared by the Requests and Notifications tabs: once this account's
        // lists are in memory, the disk copy is never newer.
        if cacheEmployeeCode == employeeCode, lastLoadedAt != nil { return }
        cacheEmployeeCode = employeeCode
        guard let data = AccountDocumentStore.shared.data(forKey: cachePrefix + employeeCode),
              let cached = try? JSONDecoder().decode(CachedRequests.self, from: data) else { return }
        // Shown until replaced (offline included); lastLoadedAt = savedAt
        // makes an old copy revalidate at once.
        requests = cached.requests
        approvals = cached.approvals
        rebuildIndex()
        lastLoadedAt = cached.savedAt
    }

    /// Sign-out: the next account must not see these lists.
    func reset() {
        loadTask?.cancel()
        loadTask = nil
        loadTaskID = nil
        rerunRequested = false
        requests = []
        approvals = []
        managedEmployeesTask?.cancel()
        managedEmployeesTask = nil
        managedEmployeesTaskID = nil
        managedEmployeesRerunRequested = false
        managedEmployees = []
        managedEmployeesLoaded = false
        managedEmployeesError = nil
        directory.approverChoices = ApproverChoices()
        managedDirectoryCacheOwner = nil
        rebuildIndex()
        message = nil
        cacheEmployeeCode = nil
        lastLoadedAt = nil
        isLoading = false
        loadError = nil
    }

    private func saveCache() {
        guard let employeeCode = cacheEmployeeCode,
              let data = try? JSONEncoder().encode(CachedRequests(savedAt: Date(), requests: requests, approvals: approvals)) else { return }
        AccountDocumentStore.shared.set(data, forKey: cachePrefix + employeeCode)
    }

    private static func actionMessage(_ error: Error, fallback: String) -> String {
        let text = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? fallback : text
    }

    /// Read the last server-authorized directory immediately. Stored per
    /// account in file-protected Application Support and purged on sign-out.
    /// Revalidation is event-driven; there is deliberately no time-based TTL.
    func restoreManagedDirectoryCache(employeeCode: String?) {
        guard let employeeCode = employeeCode?.trimmingCharacters(in: .whitespacesAndNewlines),
              !employeeCode.isEmpty else { return }
        guard managedDirectoryCacheOwner != employeeCode else { return }
        managedEmployeesTask?.cancel()
        managedEmployeesTask = nil
        managedEmployeesTaskID = nil
        managedEmployeesRerunRequested = false
        managedDirectoryCacheOwner = employeeCode
        managedEmployees = []
        managedEmployeesLoaded = false
        managedEmployeesError = nil
        directory.approverChoices = ApproverChoices()
        guard let data = AccountDocumentStore.shared.data(forKey: managedDirectoryCachePrefix + employeeCode),
              let cached = try? JSONDecoder().decode(CachedManagedDirectory.self, from: data) else { return }
        managedEmployees = cached.employees
        managedEmployeesLoaded = true
    }

    /// Both the request composer and the meal-order picker share one
    /// indefinite, account-scoped employee directory. The live menu includes
    /// the same people with additional per-day meal statuses. Only names/IDs
    /// are saved here; meal selections stay in TodayMenu.
    func reconcileManagedDirectoryFromMenu(_ menu: TodayMenu, profile: Profile?) {
        guard let employees = menu.managedEmployees,
              let profile, !profile.id.isEmpty, !profile.employeeCode.isEmpty else { return }
        restoreManagedDirectoryCache(employeeCode: profile.employeeCode)
        let previousSelf = managedEmployees.first(where: \.isSelf)
        let selfEntry = ManagedRequestEmployee(
            id: profile.id,
            employeeCode: profile.employeeCode,
            fullName: previousSelf.flatMap { $0.fullName.isEmpty ? nil : $0.fullName } ?? profile.name,
            department: previousSelf?.department ?? "",
            isSelf: true
        )
        let directory = [selfEntry] + employees
            .filter { !$0.id.isEmpty && $0.id != profile.id }
            .map {
                ManagedRequestEmployee(
                    id: $0.id,
                    employeeCode: $0.employeeCode,
                    fullName: $0.fullName,
                    department: $0.department,
                    isSelf: false,
                    jobTitle: $0.jobTitle,
                    teamLeadId: $0.teamLeadId,
                    teamLevel: $0.teamLevel,
                    teamOrder: $0.teamOrder
                )
            }
        guard !managedEmployeesLoaded || managedEmployees != directory else { return }
        managedEmployees = directory
        managedEmployeesLoaded = true
        managedEmployeesError = nil
        if let data = try? JSONEncoder().encode(CachedManagedDirectory(employees: directory)) {
            AccountDocumentStore.shared.set(
                data, forKey: managedDirectoryCachePrefix + profile.employeeCode
            )
        }
    }

    /// Whom a new request may go to; loaded each time the form opens, since
    /// the admin may change the list. On failure (or an older server) the
    /// form offers no choice and the request goes to the usual approver.
    func loadApproverChoices(_ token: String?) async {
        guard let token else { return }
        let requestedFor = managedDirectoryCacheOwner
        guard let choices: ApproverChoices = try? await APIClient.shared.request("me/requests/approvers", token: token),
              managedDirectoryCacheOwner == requestedFor,
              directory.approverChoices != choices else { return }
        directory.approverChoices = choices
    }

    /// Load only on first use, an Admin-scoped realtime change, or stream
    /// reconnection (which uses a conditional HTTP GET / ETag 304).
    func loadManagedEmployees(_ token: String?, employeeCode: String? = nil, force: Bool = false) async {
        if let employeeCode { restoreManagedDirectoryCache(employeeCode: employeeCode) }
        guard let token else { return }
        if !force, managedEmployeesLoaded { return }
        if let task = managedEmployeesTask {
            if force { managedEmployeesRerunRequested = true }
            await task.value
            return
        }
        let requestedFor = managedDirectoryCacheOwner
        let taskID = UUID()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let employees: [ManagedRequestEmployee] = try await APIClient.shared.request(
                    "me/requests/managed-employees", token: token
                )
                guard !Task.isCancelled, self.managedDirectoryCacheOwner == requestedFor else { return }
                let changed = self.managedEmployees != employees
                if changed { self.managedEmployees = employees }
                if !self.managedEmployeesLoaded { self.managedEmployeesLoaded = true }
                if self.managedEmployeesError != nil { self.managedEmployeesError = nil }
                if let requestedFor, changed,
                   let encoded = try? JSONEncoder().encode(CachedManagedDirectory(employees: employees)) {
                    AccountDocumentStore.shared.set(encoded, forKey: self.managedDirectoryCachePrefix + requestedFor)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.managedDirectoryCacheOwner == requestedFor else { return }
                let message = Self.actionMessage(error, fallback: "Không tải được danh sách nhân viên.")
                if self.managedEmployeesError != message { self.managedEmployeesError = message }
            }
        }
        managedEmployeesTask = task
        managedEmployeesTaskID = taskID
        await task.value
        if managedEmployeesTaskID == taskID {
            managedEmployeesTask = nil
            managedEmployeesTaskID = nil
            if managedEmployeesRerunRequested {
                managedEmployeesRerunRequested = false
                await loadManagedEmployees(token, employeeCode: requestedFor, force: true)
            }
        }
    }

    func load(_ token: String?, force: Bool = false) async {
        guard let token else { return }

        if !force,
           let lastLoadedAt,
           Date().timeIntervalSince(lastLoadedAt) < refreshTTL {
            return
        }

        if let existing = loadTask {
            // The running request may predate the change a forced load
            // reacts to; joining it could keep showing the old lists.
            if force { rerunRequested = true }
            await existing.value
            return
        }

        let taskID = UUID()
        if !hasLoaded { isLoading = true }
        loadError = nil
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoading = false }
            do {
                var loadedRequests: [EmployeeRequest]
                var loadedApprovals: [EmployeeRequest]
                var delegatedRequests: [EmployeeRequest]
                repeat {
                    self.rerunRequested = false
                    async let mine: [EmployeeRequest] = APIClient.shared.request("me/requests", token: token)
                    async let assigned: [EmployeeRequest] = APIClient.shared.request("me/requests/approvals", token: token)
                    async let delegated: [EmployeeRequest] = APIClient.shared.request("me/requests/delegated", token: token)
                    loadedRequests = try await mine
                    loadedApprovals = try await assigned
                    delegatedRequests = try await delegated
                } while self.rerunRequested && !Task.isCancelled
                guard !Task.isCancelled else { return }
                var seenRequestIDs = Set<String>()
                let merged = (loadedRequests + delegatedRequests).filter { seenRequestIDs.insert($0.id).inserted }
                self.lastLoadedAt = Date()
                // Most reloads (request events, foreground) return the same
                // lists: assigning them anyway redrew the Requests and
                // Notifications tabs and re-encoded the cache on the main actor.
                guard merged != self.requests || loadedApprovals != self.approvals else { return }
                self.requests = merged
                self.approvals = loadedApprovals
                self.rebuildIndex()
                self.saveCache()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                // Lists already shown (cache or an earlier load) stay a valid
                // offline result; with nothing known the screens show a retry.
                if !self.hasLoaded {
                    self.loadError = Self.actionMessage(error, fallback: "Không tải được danh sách đơn.")
                }
            }
        }

        loadTask = task
        loadTaskID = taskID
        await task.value
        if loadTaskID == taskID {
            loadTask = nil
            loadTaskID = nil
        }
    }

    /// Nil on success, otherwise the message to show in the form (which
    /// stays open). Several requests ("+") are sent together, all or none.
    func submit(token: String?, bodies: [RequestBody]) async -> String? {
        guard let token else { return "Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại." }
        guard let body = bodies.first else { return nil }
        do {
            loadTask?.cancel()
            loadTask = nil
            loadTaskID = nil
            let created: [EmployeeRequest]
            if bodies.count > 1 {
                let result: BatchCreatedRequests = try await APIClient.shared.request(
                    "me/requests/bundle", method: "POST", token: token, body: RequestBundleBody(requests: bodies)
                )
                created = result.requests
            } else if body.employeeIds != nil {
                // The single and the batch (employeeIds) endpoint get the
                // same body.
                let result: BatchCreatedRequests = try await APIClient.shared.request(
                    "me/requests/batch", method: "POST", token: token, body: body
                )
                created = result.requests
            } else {
                let request: EmployeeRequest = try await APIClient.shared.request(
                    "me/requests", method: "POST", token: token, body: body
                )
                created = [request]
            }
            let createdIDs = Set(created.map(\.id))
            requests.removeAll { createdIDs.contains($0.id) }
            requests.insert(contentsOf: created, at: 0)
            rebuildIndex()
            lastLoadedAt = Date()
            saveCache()
            Task { [weak self] in await self?.load(token, force: true) }
            return nil
        } catch {
            return Self.actionMessage(error, fallback: "Không gửi được đơn. Vui lòng thử lại.")
        }
    }

    /// Nil on success, otherwise the message to show.
    func cancel(token: String?, id: String) async -> String? {
        guard let token else { return "Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại." }
        do {
            loadTask?.cancel()
            loadTask = nil
            loadTaskID = nil
            let cancelled: EmployeeRequest = try await APIClient.shared.request(
                "me/requests/\(id)",
                method: "DELETE",
                token: token
            )
            if let index = requests.firstIndex(where: { $0.id == id }) {
                requests[index] = cancelled
            } else {
                requests.insert(cancelled, at: 0)
            }
            approvals.removeAll { $0.id == id }
            rebuildIndex()
            lastLoadedAt = Date()
            saveCache()
            Task { [weak self] in await self?.load(token, force: true) }
            return nil
        } catch {
            return Self.actionMessage(error, fallback: "Không hủy được đơn. Vui lòng thử lại.")
        }
    }

    /// Nil on success, otherwise the message to show in the decision sheet.
    func decide(token: String?, id: String, body: RequestDecisionBody) async -> String? {
        guard let token else { return "Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại." }
        do {
            loadTask?.cancel()
            loadTask = nil
            loadTaskID = nil
            let decided: EmployeeRequest = try await APIClient.shared.request(
                "me/requests/\(id)/decision",
                method: "PATCH",
                token: token,
                body: body
            )
            if let index = approvals.firstIndex(where: { $0.id == id }) {
                approvals[index] = decided
            } else {
                approvals.insert(decided, at: 0)
            }
            // A group request is decided as a whole: hide its other pending
            // members until the reload brings their new status.
            if let groupId = decided.groupId {
                approvals.removeAll { $0.groupId == groupId && $0.id != decided.id && $0.status == .pending }
            }
            if body.bundle == true, let bundleId = decided.bundleId {
                approvals.removeAll { $0.bundleId == bundleId && $0.id != decided.id && $0.status == .pending }
            }
            rebuildIndex()
            lastLoadedAt = Date()
            saveCache()
            Task { [weak self] in await self?.load(token, force: true) }
            return nil
        } catch {
            return Self.actionMessage(error, fallback: "Không xử lý được đơn. Vui lòng thử lại.")
        }
    }
}

struct RequestsView: View {
    @Environment(\.sessionActions) private var actions
    /// Methods and non-published values only; observing the whole session
    /// redrew this screen on every unrelated session change.
    private var session: SessionStore { actions.store }
    @EnvironmentObject private var revisions: DataRevisions
    // One store per session, shared with the Notifications tab.
    @EnvironmentObject private var store: EmployeeRequestStore
    let initialFilter: EmployeeRequestStatus?
    @State private var filter: EmployeeRequestStatus?
    @State private var composing = false
    /// A rejected request being sent again.
    @State private var resubmitting: EmployeeRequest?
    @State private var reviewing: EmployeeRequest?
    @State private var cancelling: EmployeeRequest?
    @State private var filterIndex = 0

    var body: some View {
        NavigationStack {
            // Every version hosts this page in a native tab bar controller
            // (iOS 17 too, LegacyEmployeePortalController). The pager runs
            // under the translucent bar and the button floats above it. The
            // former iOS 17 branch reserved a bottom safe-area inset for an
            // app-drawn tab bar that no longer exists: it covered the list
            // with an empty strip above the tab bar.
            requestPages
                .overlay(alignment: .bottomTrailing) {
                    createRequestButton
                        .padding(.trailing, 20)
                        .padding(.bottom, 18)
                }
            .background(AppTheme.ink.ignoresSafeArea()).navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $composing) {
                requestComposerSheet(template: nil)
            }
            .sheet(item: $resubmitting) { request in
                requestComposerSheet(template: request)
            }
            .sheet(item: $reviewing) { request in
                RequestDecisionView(request: request, together: store.sentTogether(with: request)) { id, body in
                    await store.decide(token: session.token, id: id, body: body)
                }
            }
            .alert(item: $cancelling) { request in
                Alert(
                    title: Text("Hủy đơn này?"),
                    message: Text("Đơn \(request.kind.title) sẽ chuyển sang trạng thái đã hủy và người quản lý sẽ nhận được thông báo. Thao tác không thể hoàn tác."),
                    primaryButton: .destructive(Text("Xác nhận hủy")) {
                        Task {
                            if let error = await store.cancel(token: session.token, id: request.id) {
                                store.message = error
                            } else {
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                            }
                        }
                    },
                    secondaryButton: .cancel(Text("Giữ lại"))
                )
            }
            .task {
                store.restoreCache(employeeCode: session.profile?.employeeCode ?? session.dashboard?.employeeCode)
                await store.load(session.token)
            }
            // A realtime request_changed event (another device, a manager's
            // decision) reloads this shared store in SessionStore, once for
            // the Requests and Notifications screens alike.
            .alert("Đơn từ", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) { Button("Đóng") { store.message = nil } } message: { Text(store.message ?? "") }
        }
    }

    // Share the same pager, filters and state between iOS 17 and 18+.
    private var requestPages: some View {
        VStack(spacing: 10) {
            PortalPageTitle("Đơn từ")
                .padding(.horizontal, 20)
                .padding(.top, 12)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterButton("Tất cả", nil)
                        ForEach(EmployeeRequestStatus.allCases, id: \.self) { filterButton($0.title, $0) }
                    }
                    .padding(.horizontal, 16)
                }
                .onValueChange(of: filterIndex) { _, newIndex in
                    guard filterOptions.indices.contains(newIndex) else { return }
                    withAnimation(.easeInOut(duration: 0.24)) {
                        proxy.scrollTo(filterID(filterOptions[newIndex]), anchor: .center)
                    }
                }
            }

            // Only the scrollable pager draws under the system tab bar; its
            // scroll views still inset their content by the safe area.
            requestPager
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .padding(.top, 8)
        .onValueChange(of: filterIndex) { _, newIndex in
            guard filterOptions.indices.contains(newIndex) else { return }
            filter = filterOptions[newIndex]
            UISelectionFeedbackGenerator().selectionChanged()
        }
        .onValueChange(of: initialFilter, initial: true) { _, value in
            selectFilter(value, animated: false)
        }
    }

    private var requestPager: some View {
        TabView(selection: $filterIndex) {
            ForEach(filterOptions.indices, id: \.self) { index in
                requestPage(filterOptions[index])
                    .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .animation(.easeInOut(duration: 0.22), value: filterIndex)
    }

    /// Apple's prominent button in its circle shape, where the drawn red
    /// circle was. It stays over the list: the navigation bar is hidden on
    /// every tab, which draws its own title.
    private var createRequestButton: some View {
        Button { composing = true } label: {
            Image(systemName: "plus")
                .font(.title2.weight(.bold))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.borderedProminent)
        .circleButtonShape()
        .tint(AppTheme.red)
        .accessibilityLabel("Tạo đơn mới")
    }

    private func filterButton(_ title: String, _ value: EmployeeRequestStatus?) -> some View {
        Button(title) {
            selectFilter(value)
        }.font(.subheadline.bold()).padding(.horizontal, 14).padding(.vertical, 9)
            .background(filter == value ? AppTheme.red : AppTheme.card)
            .foregroundStyle(filter == value ? Color.white : Color.primary)
            .overlay(Capsule().stroke(filter == value ? Color.clear : Color.primary.opacity(0.12), lineWidth: 1))
            .clipShape(Capsule())
            .id(filterID(value))
    }

    private func selectFilter(_ value: EmployeeRequestStatus?, animated: Bool = true) {
        guard let index = filterOptions.firstIndex(where: { $0 == value }) else { return }
        let update = {
            filter = value
            filterIndex = index
        }
        if animated { withAnimation(.easeInOut(duration: 0.22), update) }
        else { update() }
    }

    private func filterID(_ value: EmployeeRequestStatus?) -> String {
        value?.rawValue ?? "all"
    }

    private var filterOptions: [EmployeeRequestStatus?] {
        [nil] + EmployeeRequestStatus.allCases.map(Optional.some)
    }

    @ViewBuilder private func requestPage(_ status: EmployeeRequestStatus?) -> some View {
        let requests = store.list(status: status)
        ScrollView(showsIndicators: false) {
            // "No requests" only once the lists are known; before that show
            // loading, or the failure with a retry.
            if requests.isEmpty, let loadError = store.loadError {
                UnavailableContent {
                    Label("Không tải được danh sách đơn", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("Thử lại") { Task { await store.load(session.token, force: true) } }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.red)
                }
                .padding(.top, 70)
            } else if requests.isEmpty, !store.hasLoaded {
                ProgressView("Đang tải đơn từ…")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 90)
            } else if requests.isEmpty {
                UnavailableContent(
                    "Chưa có đơn",
                    systemImage: "doc.text"
                )
                .padding(.top, 70)
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(requests) { request in
                        if store.isPendingApproval(request.id) {
                            Button { reviewing = request } label: {
                                RequestCard(request: request, canCancel: false, sentWith: store.sentTogether(with: request).count, cancel: {})
                            }
                            .buttonStyle(.plain)
                        } else if store.canResubmit(request) {
                            Button { resubmitting = request } label: {
                                RequestCard(request: request, canCancel: false, resubmittable: true, cancel: {})
                            }
                            .buttonStyle(.plain)
                        } else {
                            RequestCard(request: request) { cancelling = request }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                // Room to scroll the last card clear of the floating "+",
                // which covered its "Hủy đơn".
                .padding(.bottom, 88)
            }
        }
        .scrollIndicators(.hidden)
        .refreshable { await store.load(session.token, force: true) }
    }

    private func requestComposerSheet(template: EmployeeRequest?) -> some View {
        PlatformRequestComposer(template: template, submit: submitRequest)
    }

    private func submitRequest(_ bodies: [RequestBody]) async -> String? {
        await store.submit(token: session.token, bodies: bodies)
    }
}

struct RequestCard: View {
    let request: EmployeeRequest
    var canCancel = true
    /// The user's rejected request: tapping the card opens it to send again.
    var resubmittable = false
    // Only request cards presented from Notifications use high-contrast
    // white/black body text; other tabs keep their established appearance.
    var readableNotificationText = false
    /// How many requests sent together with this one still wait.
    var sentWith = 0
    let cancel: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var usesExpandedLayout: Bool { dynamicTypeSize > .large }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if usesExpandedLayout {
                expandedHeader
            } else {
                compactHeader
            }

            requestPeriod
            if sentWith > 1 {
                Label("Gửi cùng \(sentWith) đơn, bấm để duyệt chung", systemImage: "square.stack.3d.up")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let groupText {
                Label(groupText, systemImage: "person.3.fill")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(request.reason)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if let note = request.decisionNote, !note.isEmpty, request.status == .rejected {
                RequestRejectionNote(note: note)
            } else if let note = request.decisionNote, !note.isEmpty { Label(note, systemImage: "text.bubble").font(.caption).foregroundStyle(readableNotificationText ? Color(uiColor: .label) : AppTheme.muted) }
            if canCancel && request.status == .pending { Button("Hủy đơn", role: .destructive, action: cancel).font(.subheadline.bold()).frame(maxWidth: .infinity, alignment: .trailing) }
            if resubmittable {
                Label("Tạo lại đơn", systemImage: "arrow.clockwise")
                    .font(.subheadline.bold())
                    .foregroundStyle(AppTheme.redText)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(16)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        // Shadow on the background shape only: on the whole card (text
        // included) it needed an offscreen pass per row while scrolling.
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(AppTheme.card)
                .shadow(color: Color.black.opacity(0.035), radius: 5, y: 2)
        )
    }

    private var compactHeader: some View {
        HStack(spacing: 12) {
            requestIcon
            VStack(alignment: .leading, spacing: 6) {
                Text(creatorName)
                    .font(.headline)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                // The department has its own line: beside the two badges it
                // cut all three to "…" on small iPhones ("Chờ du…").
                HStack(spacing: 7) {
                    kindBadge
                    Spacer(minLength: 4)
                    statusBadge.fixedSize()
                }
                departmentLabel
            }
        }
    }

    private var expandedHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                requestIcon
                Text(creatorName)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            // Large text: one above the other when they do not fit side by side.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    kindBadge.fixedSize()
                    Spacer(minLength: 8)
                    statusBadge.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    kindBadge
                    statusBadge
                }
            }
            departmentLabel
        }
    }

    /// "Gồm: An, Bình (đã hủy)" for a group request, "Tạo bởi: …" for a
    /// request a manager made for one person, nil otherwise.
    private var groupText: String? {
        guard request.groupId != nil else { return nil }
        let members = request.groupMembers ?? []
        if members.count > 1 {
            return "Gồm: " + members.map { $0.status == "cancelled" ? "\($0.fullName) (đã hủy)" : $0.fullName }
                .joined(separator: ", ")
        }
        guard let creator = request.createdBy?.fullName, !creator.isEmpty else { return nil }
        return "Tạo bởi: \(creator)"
    }

    private var creatorName: String {
        let members = request.groupMembers ?? []
        if members.count > 1 {
            let creator = request.createdBy?.fullName ?? request.employee?.fullName ?? ""
            return creator.isEmpty ? "\(members.count) người" : "\(creator) · \(members.count) người"
        }
        let name = request.employee?.fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = request.employee?.employeeCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name, !name.isEmpty else { return "Đơn của tôi" }
        guard let code, !code.isEmpty else { return name }
        return "\(name) · \(code)"
    }

    private var departmentLabel: some View {
        Text(departmentName)
            .font(.caption)
            .foregroundStyle(readableNotificationText ? Color(uiColor: .label) : AppTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var departmentName: String {
        let department = request.employee?.department?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return department.isEmpty ? "Chưa cập nhật bộ phận" : department
    }

    private var requestIcon: some View {
        Image(systemName: request.kind.icon)
            .frame(width: 42, height: 42)
            .background(request.kind.color.opacity(0.16))
            .foregroundStyle(request.kind.color)
            .clipShape(RoundedRectangle(cornerRadius: 13))
    }

    private var kindBadge: some View {
        Text(request.kind.title)
            .font(.caption.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(request.kind.color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(request.kind.color.opacity(0.14))
            .clipShape(Capsule())
    }

    private var statusBadge: some View {
        Text(request.status.title)
            .font(.caption.bold())
            .lineLimit(1)
            .foregroundStyle(request.status.color)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(request.status.color.opacity(0.14))
            .clipShape(Capsule())
    }

    @ViewBuilder
    private var requestPeriod: some View {
        // Two labelled rows remain unambiguous even when the dates span days.
        VStack(alignment: .leading, spacing: 6) {
            requestPeriodLine("Từ", request.from.requestDateTimeText)
            requestPeriodLine("Đến", request.to.requestDateTimeText)
            // Làm chủ nhật: "Nghỉ giữa ca: 1 giờ"; nothing when the request
            // has no recorded break (older servers and apps).
            if let breakText = RequestFormRules.breakDetailValue(kind: request.kind.form, minutes: request.breakMinutes) {
                requestPeriodLine("Nghỉ giữa ca", breakText)
            }
        }
    }

    private func requestPeriodLine(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title + ":")
                .font(.subheadline.weight(.semibold))
            Text(value)
                .font(.subheadline)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        // Calendar dates in both Requests and notification detail use
        // system primary text: white in Dark Mode, black in Light Mode.
        .foregroundStyle(Color(uiColor: .label))
    }
}

extension Date {
    var requestDateTimeText: String {
        VietnamTime.clockDate.string(from: self)
    }
}

struct RequestDecisionView: View {
    private let opened: EmployeeRequest
    /// The request's id and the decision. Returns nil on success, otherwise
    /// the message to show here.
    private let decide: (String, RequestDecisionBody) async -> String?
    /// Sent together and still waiting when this opened (kept: the store's
    /// list changes while the sheet closes).
    @State private var together: [EmployeeRequest]
    /// Of `together`: the ones marked "Từ chối" (`unitKey`).
    @State private var refusedKeys: Set<String> = []
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var working = false
    @State private var rejectingSingle = false
    @State private var error: String?

    init(
        request: EmployeeRequest, together: [EmployeeRequest] = [], refusing: Set<String> = [],
        decide: @escaping (String, RequestDecisionBody) async -> String?
    ) {
        opened = request
        self.decide = decide
        _together = State(initialValue: together.count > 1 ? together : [])
        _refusedKeys = State(initialValue: refusing)
    }

    private var request: EmployeeRequest { opened }
    private var refused: [EmployeeRequest] { together.filter { refusedKeys.contains($0.unitKey) } }
    /// A reason is needed as soon as one request is refused.
    private var rejecting: Bool { together.isEmpty ? rejectingSingle : !refused.isEmpty }
    private var rejectsAll: Bool { together.isEmpty ? rejectingSingle : refused.count == together.count }

    private var decision: RequestDecisionBody {
        RequestDecisionBody(
            status: rejectsAll ? "rejected" : "approved",
            note: trimmedNote.isEmpty ? nil : trimmedNote,
            bundle: together.isEmpty ? nil : true,
            rejectedIds: rejecting && !rejectsAll ? refused.map(\.id) : nil
        )
    }

    private var noteTitle: String {
        if rejecting && !rejectsAll { return "Lý do từ chối \(refused.count) đơn" }
        return rejecting ? "Lý do từ chối" : "Ghi chú cho nhân viên (tùy chọn)"
    }

    private var trimmedNote: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A group request is decided for everyone still pending in it.
    private var decisionTitle: String {
        if !working, !together.isEmpty {
            if rejecting && !rejectsAll { return "Duyệt \(together.count - refused.count) đơn, từ chối \(refused.count) đơn" }
            return rejecting ? "Từ chối cả \(together.count) đơn" : "Duyệt cả \(together.count) đơn"
        }
        let group = (request.groupMembers ?? []).filter { $0.status == "pending" }.count
        if working { return "Đang xử lý…" }
        if group > 1 { return rejecting ? "Từ chối cả \(group) người" : "Duyệt cả \(group) người" }
        return rejecting ? "Xác nhận từ chối" : "Duyệt đơn"
    }

    var body: some View {
        NavigationStack {
            // Scrolls so the note and the buttons stay reachable above the keyboard.
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !together.isEmpty {
                        RequestBundlePicker(requests: together, rejected: $refusedKeys)
                            .disabled(working)
                    } else {
                        RequestCard(request: request, canCancel: false, cancel: {})
                        // A choice that can be changed back, instead of a one-way "Từ chối" button.
                        Picker("Quyết định", selection: $rejectingSingle) {
                            Text("Duyệt").tag(false)
                            Text("Từ chối").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .disabled(working)
                    }
                    Text(noteTitle).font(.headline)
                    TextEditor(text: $note).scrollIndicators(.hidden).scrollContentBackground(.hidden).padding(12).frame(minHeight: 130)
                        .background(AppTheme.card).clipShape(RoundedRectangle(cornerRadius: 18))
                    if rejecting && trimmedNote.count < 5 {
                        Text("Lý do từ chối là bắt buộc, tối thiểu 5 ký tự.").font(.caption).foregroundStyle(AppTheme.redText)
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(AppTheme.redText)
                    }
                    Button {
                        working = true
                        error = nil
                        Task {
                            let failure = await decide(together.first?.id ?? request.id, decision)
                            working = false
                            if let failure {
                                error = failure
                            } else {
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                                dismiss()
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if working { ProgressView().tint(.white) }
                            Text(decisionTitle)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(rejectsAll ? AppTheme.red : .green)
                    .disabled(working || (rejecting && trimmedNote.count < 5))
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppTheme.ink.ignoresSafeArea()).navigationTitle(together.isEmpty ? "Xử lý đơn" : "Xử lý \(together.count) đơn")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() }.disabled(working) } }
        }
        .interactiveDismissDisabled(working)
    }
}

/// Cơm trưa / Cơm chiều of a Công tác request, shared by reference with the
/// SwiftUI composer so that only `RequestMealButtons` observes it.
final class RequestMealChoice: ObservableObject {
    @Published var lunch: Bool
    @Published var dinner: Bool

    init(lunch: Bool = false, dinner: Bool = false) {
        self.lunch = lunch
        self.dinner = dinner
    }
}

/// The two meal toggles (iOS 18+): system Buttons whose style has no
/// animation, so the colour changes the moment the finger lifts. `.plain`
/// (and a style with `.animation`) faded the change in, which felt slow.
private struct RequestMealButtons: View {
    @ObservedObject var meals: RequestMealChoice
    let onChange: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            toggle("Cơm trưa", isOn: $meals.lunch)
            toggle("Cơm chiều", isOn: $meals.dinner)
        }
    }

    private func toggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
            onChange()
        } label: {
            Text(title)
        }
        .buttonStyle(MealToggleButtonStyle(isOn: isOn.wrappedValue))
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }
}

/// Draws the selected/pressed state directly, with every animation removed.
private struct MealToggleButtonStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isOn ? Color.green : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isOn ? Color.green.opacity(0.14) : AppTheme.card)
            .overlay { shape.stroke(isOn ? Color.green.opacity(0.8) : AppTheme.fieldBorder, lineWidth: 1) }
            .clipShape(shape)
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.6 : 1)
            // No inherited or implicit animation: the change is immediate.
            .transaction { $0.animation = nil }
    }
}

/// The request composer for the running iOS. TestFlight 144 still crashed in
/// AttributeGraph while the large SwiftUI composer was built on iOS 17, so
/// iOS 17 gets the native UIKit form and iOS 18+ the SwiftUI one. Every entry
/// point (Requests tab, "Tạo lại đơn" from Notifications) must present this,
/// never `RequestComposer` directly: Notifications used to, on iOS 17 too.
struct PlatformRequestComposer: View {
    /// The filled-in requests (one, or several with "+"); returns nil on
    /// success, otherwise the message to show.
    typealias Submit = ([RequestBody]) async -> String?

    let template: EmployeeRequest?
    let submit: Submit
    // Not observed: the iOS 18 composer must not redraw on every request-
    // store change (it observes only ManagedDirectoryState).
    @Environment(\.sessionActions) private var sessionActions

    var body: some View {
        if #available(iOS 18.0, *) {
            RequestComposer(template: template, submit: submit)
                .presentationDetents([.large])
                .presentationContentInteraction(.resizes)
                .presentationDragIndicator(.hidden)
        } else {
            let session = sessionActions.store
            LegacyRequestComposerUIKitView(
                token: session.token,
                session: session,
                store: session.requests,
                workStartTime: session.dashboard?.workStartTime,
                workEndTime: session.dashboard?.workEndTime,
                template: template,
                submit: submit
            )
        }
    }
}

// MARK: - iOS 16/17 form style

/// The look of the iOS 18+ composer for the iOS 16/17 UIKit form: `AppTheme`'s
/// colours (the same values, as UIColors, so light and dark mode match) and
/// Dynamic Type fonts.
@MainActor
private enum LegacyRequestStyle {
    /// `AppTheme.ink`: the grey the sections sit on.
    static let background = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 1)
            : UIColor(red: 0.906, green: 0.914, blue: 0.929, alpha: 1)
    }
    /// `AppTheme.card`: tiles, fields and cards.
    static let card = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.12, green: 0.12, blue: 0.15, alpha: 1) : .white
    }
    /// `AppTheme.muted`: captions and chevrons.
    static let muted = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.66, green: 0.65, blue: 0.68, alpha: 1)
            : UIColor(red: 0.36, green: 0.35, blue: 0.38, alpha: 1)
    }
    /// `AppTheme.fieldBorder`.
    static let fieldBorder = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.08)
            : UIColor(red: 0.63, green: 0.66, blue: 0.71, alpha: 0.42)
    }
    /// `AppTheme.red`.
    static let red = UIColor(red: 0.91, green: 0.12, blue: 0.16, alpha: 1)

    static func font(_ style: UIFont.TextStyle, _ weight: UIFont.Weight = .regular) -> UIFont {
        let font = UIFont.preferredFont(forTextStyle: style)
        return weight == .regular ? font : font.requestWeight(weight)
    }

    /// Digits of one width (times, durations), scaled with Dynamic Type.
    static func digits(_ style: UIFont.TextStyle, _ weight: UIFont.Weight = .regular) -> UIFont {
        let size = UIFont.preferredFont(
            forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)
        ).pointSize
        return UIFontMetrics(forTextStyle: style).scaledFont(for: .monospacedDigitSystemFont(ofSize: size, weight: weight))
    }

    static func label(_ text: String?, _ font: UIFont, color: UIColor, lines: Int = 0) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = lines
        return label
    }

    static func symbol(_ name: String, _ style: UIFont.TextStyle, weight: UIImage.SymbolWeight, color: UIColor) -> UIImageView {
        let configuration = UIImage.SymbolConfiguration(textStyle: style).applying(UIImage.SymbolConfiguration(weight: weight))
        let image = UIImageView(image: UIImage(systemName: name, withConfiguration: configuration))
        image.tintColor = color
        image.contentMode = .center
        image.adjustsImageSizeForAccessibilityContentSizeCategory = true
        image.setContentHuggingPriority(.required, for: .horizontal)
        image.setContentCompressionResistancePriority(.required, for: .horizontal)
        return image
    }

    /// A flexible gap in a horizontal stack.
    static func spacer() -> UIView {
        let view = UIView()
        view.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        view.setContentCompressionResistancePriority(UILayoutPriority(1), for: .horizontal)
        return view
    }

    /// Text at most the default size (SwiftUI `dynamicTypeSize <= .large`).
    static func isCompact(_ traits: UITraitCollection) -> Bool {
        traits.preferredContentSizeCategory <= .large
    }

    /// `content` on a rounded card, its top at `insets.top`: like SwiftUI's
    /// `frame(minHeight:alignment: .topLeading)`, a taller card (a minimum
    /// height) leaves the room below the content.
    static func makeCard(_ content: UIView, insets: NSDirectionalEdgeInsets, radius: CGFloat) -> UIView {
        let card = UIView()
        card.backgroundColor = Self.card as UIColor
        card.layer.cornerRadius = radius
        card.layer.cornerCurve = .continuous
        pin(content, in: card, insets: insets)
        return card
    }

    /// A card whose whole area opens `control` (a date popover, the
    /// recipients): `control` fills it underneath and takes every tap; the
    /// drawn face on top takes none and VoiceOver reads the control.
    static func makeTappableCard(_ content: UIView, control: UIControl, insets: NSDirectionalEdgeInsets, radius: CGFloat) -> UIView {
        let tile = UIView()
        tile.layer.cornerRadius = radius
        tile.layer.cornerCurve = .continuous
        tile.clipsToBounds = true
        control.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(control)
        let face = makeCard(content, insets: insets, radius: 0)
        face.isUserInteractionEnabled = false
        face.accessibilityElementsHidden = true
        face.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(face)
        NSLayoutConstraint.activate([
            control.topAnchor.constraint(equalTo: tile.topAnchor),
            control.bottomAnchor.constraint(equalTo: tile.bottomAnchor),
            control.leadingAnchor.constraint(equalTo: tile.leadingAnchor),
            control.trailingAnchor.constraint(equalTo: tile.trailingAnchor),
            face.topAnchor.constraint(equalTo: tile.topAnchor),
            face.bottomAnchor.constraint(equalTo: tile.bottomAnchor),
            face.leadingAnchor.constraint(equalTo: tile.leadingAnchor),
            face.trailingAnchor.constraint(equalTo: tile.trailingAnchor),
        ])
        return tile
    }

    private static func pin(_ content: UIView, in container: UIView, insets: NSDirectionalEdgeInsets) {
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        let fit = content.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom)
        // Below a label's hugging (251): a minimum height leaves room under
        // the content instead of stretching its labels.
        fit.priority = UILayoutPriority(200)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.leading),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.trailing),
            content.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -insets.bottom),
            fit,
        ])
    }
}

// MARK: - iOS 16/17 "Loại đơn" (request kind) selector

extension LegacyRequestStyle {
    /// `color` at `alpha` over `base`, as one opaque colour (light and dark).
    static func tint(_ color: UIColor, _ alpha: CGFloat, over base: UIColor) -> UIColor {
        UIColor { traits in
            let top = SRGB(color.resolvedColor(with: traits))
            let bottom = SRGB(base.resolvedColor(with: traits))
            let mix = { (front: Double, back: Double) in CGFloat(front * Double(alpha) + back * (1 - Double(alpha))) }
            return UIColor(red: mix(top.red, bottom.red), green: mix(top.green, bottom.green), blue: mix(top.blue, bottom.blue), alpha: 1)
        }
    }

    /// A fixed-size font that still follows Dynamic Type (`@ScaledMetric`).
    static func scaled(_ size: CGFloat, _ weight: UIFont.Weight, relativeTo style: UIFont.TextStyle) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight))
    }
}

/// "Loại đơn" on iOS 16/17, drawn as the iOS 18+ `RequestKindCard`: only the
/// chosen kind, tinted in its colour, with a "Đổi" pill. The whole card is
/// one button opening `LegacyRequestKindPickerController`.
private final class LegacyRequestKindCard: UIControl {
    private let iconTile = UIView()
    private let iconView = UIImageView()
    private let titleLabel = LegacyRequestStyle.label(nil, LegacyRequestStyle.scaled(16, .heavy, relativeTo: .headline), color: .label, lines: 1)
    private let descriptionLabel = LegacyRequestStyle.label(nil, LegacyRequestStyle.scaled(12, .regular, relativeTo: .caption1), color: LegacyRequestStyle.muted, lines: 0)
    private let pill = LegacyCapsuleView()
    private var kind: EmployeeRequestKind?

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        layer.borderWidth = 1

        iconTile.layer.cornerRadius = 13
        iconTile.layer.cornerCurve = .continuous
        iconView.tintColor = .white
        iconView.contentMode = .center
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconTile.addSubview(iconView)
        iconTile.translatesAutoresizingMaskIntoConstraints = false

        descriptionLabel.lineBreakMode = .byTruncatingTail
        let texts = UIStackView(arrangedSubviews: [titleLabel, descriptionLabel])
        texts.axis = .vertical
        texts.spacing = 2
        texts.setContentHuggingPriority(.defaultLow, for: .horizontal)
        texts.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        descriptionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // "Đổi": a solid capsule in the kind's colour, a swap icon and the word.
        let swap = UIImageView(image: UIImage(systemName: "arrow.up.arrow.down"))
        swap.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: LegacyRequestStyle.scaled(15, .semibold, relativeTo: .footnote))
        swap.tintColor = .white
        swap.contentMode = .center
        let word = UILabel()
        word.attributedText = NSAttributedString(string: "Đổi", attributes: [
            .font: LegacyRequestStyle.scaled(13, .heavy, relativeTo: .footnote), .kern: 0.2, .foregroundColor: UIColor.white,
        ])
        word.adjustsFontForContentSizeCategory = true
        let pillRow = UIStackView(arrangedSubviews: [swap, word])
        pillRow.spacing = 4
        pillRow.alignment = .center
        pillRow.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(pillRow)
        pill.layer.shadowColor = UIColor.black.cgColor
        pill.layer.shadowOpacity = 0.18
        pill.layer.shadowRadius = 3
        pill.layer.shadowOffset = CGSize(width: 0, height: 1.5)
        pill.setContentHuggingPriority(.required, for: .horizontal)
        pill.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [iconTile, texts, pill])
        row.alignment = .center
        row.setCustomSpacing(12, after: iconTile)
        row.setCustomSpacing(8, after: texts)
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            iconTile.widthAnchor.constraint(equalToConstant: 42),
            iconTile.heightAnchor.constraint(equalToConstant: 42),
            iconView.centerXAnchor.constraint(equalTo: iconTile.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconTile.centerYAnchor),
            pillRow.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
            pillRow.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -13),
            pillRow.topAnchor.constraint(greaterThanOrEqualTo: pill.topAnchor, constant: 4),
            pillRow.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            pill.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
            row.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 10),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 64),
        ])
        // As small as the content allows: the pill 34 pt, the card 64 pt.
        let hug = row.topAnchor.constraint(equalTo: topAnchor, constant: 10)
        hug.priority = .defaultLow
        let pillHug = pill.heightAnchor.constraint(equalToConstant: 34)
        pillHug.priority = .defaultLow
        // The pill only as wide as its content; the texts take the rest.
        let pillWidth = pill.widthAnchor.constraint(equalToConstant: 0)
        pillWidth.priority = UILayoutPriority(260)
        NSLayoutConstraint.activate([hug, pillHug, pillWidth])

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { nil }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.72 : 1 }
    }

    /// Shows `kind`; a change of kind fades the colours over 0.14 s.
    func render(_ next: EmployeeRequestKind, animated: Bool) {
        let changed = kind != nil && kind != next
        kind = next
        iconView.image = UIImage(systemName: next.icon)
        titleLabel.text = next.title
        descriptionLabel.text = next.pickerDescription
        accessibilityLabel = "Loại đơn: \(next.title). Chạm để đổi loại đơn"
        let apply = { self.applyColors() }
        if animated && changed && window != nil {
            UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState], animations: apply)
        } else {
            apply()
        }
    }

    private func applyColors() {
        guard let kind else { return }
        let color = UIColor(kind.color)
        backgroundColor = LegacyRequestStyle.tint(color, 0.10, over: LegacyRequestStyle.card)
        layer.borderColor = color.withAlphaComponent(0.38).resolvedColor(with: traitCollection).cgColor
        iconTile.backgroundColor = color
        pill.backgroundColor = color
        titleLabel.textColor = UIColor(AppTheme.text(kind.color, chipAlpha: 0.10))
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        applyColors()
    }
}

/// A capsule ("Đổi"): rounded and shadowed from its own size after layout.
private final class LegacyCapsuleView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).cgPath
    }
}

/// One kind in the iOS 16/17 sheet, as the iOS 18+ tile: its icon over its
/// name; the chosen one is filled and ticked.
private final class LegacyRequestKindTile: UIControl {
    private let item: EmployeeRequestKind
    private let isChosen: Bool

    init(_ item: EmployeeRequestKind, selected: Bool) {
        self.item = item
        self.isChosen = selected
        super.init(frame: .zero)
        let color = UIColor(item.color)
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.borderWidth = selected ? 1.5 : 1
        backgroundColor = selected ? LegacyRequestStyle.tint(color, 0.14, over: LegacyRequestStyle.card) : LegacyRequestStyle.card

        let iconTile = UIView()
        iconTile.backgroundColor = selected ? color : color.withAlphaComponent(0.14)
        iconTile.layer.cornerRadius = 11
        iconTile.layer.cornerCurve = .continuous
        let icon = UIImageView(image: UIImage(systemName: item.icon))
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        icon.tintColor = selected ? .white : color
        icon.contentMode = .center
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconTile.addSubview(icon)
        iconTile.translatesAutoresizingMaskIntoConstraints = false

        let title = LegacyRequestStyle.label(
            item.title,
            LegacyRequestStyle.scaled(12, selected ? .heavy : .semibold, relativeTo: .caption1),
            color: selected ? UIColor(AppTheme.text(item.color, chipAlpha: 0.14)) : .label,
            lines: 2
        )
        title.textAlignment = .center

        let column = UIStackView(arrangedSubviews: [iconTile, title])
        column.axis = .vertical
        column.alignment = .center
        column.spacing = 6
        column.isUserInteractionEnabled = false
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)

        NSLayoutConstraint.activate([
            iconTile.widthAnchor.constraint(equalToConstant: 36),
            iconTile.heightAnchor.constraint(equalToConstant: 36),
            icon.centerXAnchor.constraint(equalTo: iconTile.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconTile.centerYAnchor),
            column.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            column.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -10),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 84),
        ])
        // As short as its content allows; a row's tiles share the tallest.
        let hug = heightAnchor.constraint(equalToConstant: 84)
        hug.priority = .defaultLow
        hug.isActive = true

        if selected {
            let tick = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
            tick.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 16)
            tick.tintColor = color
            tick.isUserInteractionEnabled = false
            tick.translatesAutoresizingMaskIntoConstraints = false
            addSubview(tick)
            NSLayoutConstraint.activate([
                tick.topAnchor.constraint(equalTo: topAnchor, constant: 5),
                tick.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            ])
        }

        isAccessibilityElement = true
        accessibilityLabel = item.title + (selected ? ", đang chọn" : "")
        accessibilityTraits = selected ? [.button, .selected] : .button
        refreshBorder()
    }

    required init?(coder: NSCoder) { nil }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }

    private func refreshBorder() {
        let border = isChosen ? UIColor(item.color).withAlphaComponent(0.75) : UIColor.opaqueSeparator.withAlphaComponent(0.5)
        layer.borderColor = border.resolvedColor(with: traitCollection).cgColor
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        refreshBorder()
    }
}

/// "Chọn loại đơn" on iOS 16/17: the iOS 18+ `RequestKindPickerSheet` in
/// UIKit. A tap changes the form's kind at once (`choose`), then the sheet
/// closes; the chosen kind only closes it. As tall as its tiles (a custom
/// detent), scrolling at large text sizes.
private final class LegacyRequestKindPickerController: UIViewController {
    private let kinds: [EmployeeRequestKind]
    private let selected: EmployeeRequestKind
    private let choose: (EmployeeRequestKind) -> Void
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private static let topInset: CGFloat = 22
    private static let bottomInset: CGFloat = 20

    init(kinds: [EmployeeRequestKind], selected: EmployeeRequestKind, choose: @escaping (EmployeeRequestKind) -> Void) {
        self.kinds = kinds
        self.selected = selected
        self.choose = choose
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
        if let sheet = sheetPresentationController {
            sheet.detents = [
                .custom(identifier: UISheetPresentationController.Detent.Identifier("request-kinds")) { [weak self] context in
                    self?.fittedHeight(maximum: context.maximumDetentValue)
                },
                .large(),
            ]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        }
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = LegacyRequestStyle.background
        // As the composer: text grows up to accessibilityMedium.
        view.maximumContentSizeCategory = .accessibilityMedium
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: Self.topInset),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -Self.bottomInset),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),
        ])

        // One line (shrinks if needed): a wrapping label in a baseline-
        // aligned stack can make layout pass after pass.
        let heading = LegacyRequestStyle.label("Chọn loại đơn", LegacyRequestStyle.scaled(19, .heavy, relativeTo: .title3), color: .label, lines: 1)
        heading.adjustsFontSizeToFitWidth = true
        heading.minimumScaleFactor = 0.7
        heading.accessibilityTraits = .header
        heading.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let chosen = LegacyRequestStyle.label(
            selected.title, LegacyRequestStyle.scaled(13, .bold, relativeTo: .footnote),
            color: UIColor(AppTheme.text(selected.color)), lines: 1
        )
        chosen.isAccessibilityElement = false
        chosen.setContentHuggingPriority(.required, for: .horizontal)
        chosen.setContentCompressionResistancePriority(.required, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [heading, chosen])
        header.alignment = .lastBaseline
        header.spacing = 8
        stack.addArrangedSubview(header)

        for group in EmployeeRequestKind.pickerGroups(offering: kinds) {
            let caption = UILabel()
            caption.attributedText = NSAttributedString(string: group.title.uppercased(), attributes: [
                .font: LegacyRequestStyle.scaled(11, .bold, relativeTo: .caption2), .kern: 0.7, .foregroundColor: LegacyRequestStyle.muted,
            ])
            caption.adjustsFontForContentSizeCategory = true
            caption.accessibilityTraits = .header
            let captionRow = UIStackView(arrangedSubviews: [caption])
            captionRow.isLayoutMarginsRelativeArrangement = true
            captionRow.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 0)

            let rows = group.rows.map { kinds -> UIView in
                let row = UIStackView()
                row.axis = .horizontal
                row.spacing = 8
                row.alignment = .fill
                row.distribution = .fillEqually
                for item in kinds {
                    let tile = LegacyRequestKindTile(item, selected: item == selected)
                    tile.addAction(UIAction { [weak self] _ in self?.pick(item) }, for: .touchUpInside)
                    row.addArrangedSubview(tile)
                }
                // A short group keeps the tiles a third wide.
                for _ in kinds.count..<max(kinds.count, group.rowLength) { row.addArrangedSubview(UIView()) }
                return row
            }

            let column = UIStackView(arrangedSubviews: [captionRow] + rows)
            column.axis = .vertical
            column.spacing = 6
            for row in rows.dropLast() { column.setCustomSpacing(8, after: row) }
            stack.addArrangedSubview(column)
        }
    }

    /// As a tap on a tile: the form changes first, then the sheet closes.
    func pick(_ item: EmployeeRequestKind) {
        if item != selected { choose(item) }
        dismiss(animated: true)
    }

    /// The content's height, measured after layout (a first guess before).
    private var measuredHeight: CGFloat?
    /// Detent updates so far: a few at most, so sizes can never feed back
    /// into each other without end.
    private var resizes = 0

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = ceil(stack.frame.height + Self.topInset + Self.bottomInset)
        guard stack.frame.height > 0, abs(height - (measuredHeight ?? 0)) > 1, resizes < 3 else { return }
        measuredHeight = height
        resizes += 1
        // After this layout pass, not inside it.
        DispatchQueue.main.async { [weak self] in
            guard let sheet = self?.sheetPresentationController else { return }
            sheet.animateChanges { sheet.invalidateDetents() }
        }
    }

    private func fittedHeight(maximum: CGFloat) -> CGFloat {
        min(maximum, measuredHeight ?? 470)
    }
}

// MARK: - iOS 16/17 meal toggle

/// "Cơm trưa" / "Cơm chiều" on iOS 16/17: a `.custom` UIButton (no
/// UIButton.Configuration). Configuration buttons animate every highlight
/// and selection change, which faded the colour in; this one sets its
/// colours directly in `isSelected` / `isHighlighted`, without animation.
/// Drawn as the iOS 18+ `MealToggleButtonStyle`.
private final class MealToggleButton: UIButton {
    override var isSelected: Bool {
        didSet { if isSelected != oldValue { render() } }
    }

    override var isHighlighted: Bool {
        didSet { if isHighlighted != oldValue { render() } }
    }

    init(title: String) {
        super.init(frame: .zero)
        setTitle(title, for: .normal)
        titleLabel?.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 17, weight: .semibold))
        titleLabel?.adjustsFontForContentSizeCategory = true
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.8
        setTitleColor(.label, for: .normal)
        setTitleColor(.systemGreen, for: .selected)
        setTitleColor(.systemGreen, for: [.selected, .highlighted])
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        render()
    }

    required init?(coder: NSCoder) { nil }

    private func render() {
        UIView.performWithoutAnimation {
            backgroundColor = isSelected ? UIColor.systemGreen.withAlphaComponent(0.14) : LegacyRequestStyle.card
            layer.borderColor = (isSelected ? UIColor.systemGreen.withAlphaComponent(0.8) : LegacyRequestStyle.fieldBorder)
                .resolvedColor(with: traitCollection).cgColor
            alpha = isHighlighted ? 0.6 : 1
            layoutIfNeeded()
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        render()
    }
}

// MARK: - iOS 16/17 date field

/// A Bắt đầu / Kết thúc row: the title beside the date and time when both
/// fit whole, else the field under the title. The title is never cut short.
final class LegacyDateRowStack: UIStackView {
    weak var title: UIView?
    weak var field: UIView?
    weak var spacer: UIView?
    /// False with large text sizes: always stacked.
    var allowsBeside = true {
        didSet { if oldValue != allowsBeside { setNeedsLayout() } }
    }

    override func layoutSubviews() {
        if let title, let field, bounds.width > 0 {
            let need = title.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width + 6
                + field.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
            arrange(beside: allowsBeside && need <= bounds.width)
        }
        super.layoutSubviews()
    }

    private func arrange(beside: Bool) {
        let axis: NSLayoutConstraint.Axis = beside ? .horizontal : .vertical
        guard self.axis != axis || spacer?.isHidden == beside else { return }
        self.axis = axis
        alignment = beside ? .center : .leading
        spacing = beside ? 6 : 8
        spacer?.isHidden = !beside
    }
}

/// A date, time, or date and time field of the iOS 16/17 form, drawn as the
/// iOS 18+ `DatePopoverField`: the time, then the date ("07:30", "ngày 3
/// thg 12, 2026"), each in the system's tertiary fill and each its own
/// `DatePopoverControl` (Apple's wheels or calendar in a popover), in
/// Vietnam time. It keeps and shows `date` exactly: `minuteInterval` only
/// sets the wheels' step. (A UIDatePicker with a 5-minute interval showed a
/// recorded 07:28 as 07:25.) Sends `.valueChanged` when the employee picks.
private final class LegacyRequestDateField: UIControl {
    var mode: UIDatePicker.Mode = .dateAndTime {
        didSet {
            timeBox.isHidden = mode == .date
            dateBox.isHidden = mode == .time
            render()
        }
    }
    var minuteInterval = 1 {
        didSet { timeControl.minuteInterval = minuteInterval }
    }
    var date = Date() {
        didSet { previousDate = oldValue; render() }
    }
    /// The date before the last change (Làm ca đêm keeps its length when
    /// the start moves).
    private(set) var previousDate = Date()
    /// What VoiceOver calls the field ("Bắt đầu"); its time is "Bắt đầu, giờ".
    var fieldName = "" {
        didSet { render() }
    }

    override var isEnabled: Bool {
        didSet {
            timeControl.isEnabled = isEnabled
            dateControl.isEnabled = isEnabled
            alpha = isEnabled ? 1 : 0.5
        }
    }

    private let timeLabel = UILabel()
    private let dateLabel = UILabel()
    private let timeControl = DatePopoverControl()
    private let dateControl = DatePopoverControl()
    private lazy var timeBox = box(timeLabel, control: timeControl)
    private lazy var dateBox = box(dateLabel, control: dateControl)

    override init(frame: CGRect) {
        super.init(frame: frame)
        timeControl.mode = .time
        dateControl.mode = .date
        timeControl.addTarget(self, action: #selector(picked(_:)), for: .valueChanged)
        dateControl.addTarget(self, action: #selector(picked(_:)), for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [timeBox, dateBox])
        row.axis = .horizontal
        row.spacing = 6
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        render()
    }

    required init?(coder: NSCoder) { nil }

    private func box(_ label: UILabel, control: DatePopoverControl) -> UIView {
        let box = UIView()
        box.backgroundColor = .tertiarySystemFill
        box.layer.cornerRadius = 8
        box.layer.cornerCurve = .continuous
        label.font = LegacyRequestStyle.digits(.body)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        label.isAccessibilityElement = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        control.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        box.addSubview(control)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6),
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 11),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -11),
            control.topAnchor.constraint(equalTo: box.topAnchor),
            control.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            control.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            control.trailingAnchor.constraint(equalTo: box.trailingAnchor),
        ])
        return box
    }

    private func render() {
        let time = VietnamTime.clock.string(from: date)
        let day = VietnamTime.mediumDate.string(from: date)
        timeLabel.text = time
        dateLabel.text = day
        if timeControl.date != date { timeControl.date = date }
        if dateControl.date != date { dateControl.date = date }
        timeControl.accessibilityLabel = mode == .time ? fieldName : "\(fieldName), giờ"
        timeControl.accessibilityValue = time
        dateControl.accessibilityLabel = fieldName
        dateControl.accessibilityValue = day
    }

    /// `.time` keeps the day, `.date` keeps the time (`DatePopoverControl`).
    @objc private func picked(_ control: DatePopoverControl) {
        guard control.date != date else { return }
        date = control.date
        sendActions(for: .valueChanged)
    }
}

/// The iOS 18+ composer's text field: no border, white card, 14 pt inside.
private final class LegacyInsetTextField: UITextField {
    private let inset = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
    override func textRect(forBounds bounds: CGRect) -> CGRect { bounds.inset(by: inset) }
    override func editingRect(forBounds bounds: CGRect) -> CGRect { bounds.inset(by: inset) }
    override func placeholderRect(forBounds bounds: CGRect) -> CGRect { bounds.inset(by: inset) }
}
// MARK: - iOS 17 native request composer

/// The iOS 17 form's scroll view: with `delaysContentTouches` off, controls
/// react on touch-down, and a drag starting on a button or field still scrolls.
private final class LegacyFormScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        view is UIControl ? true : super.touchesShouldCancel(in: view)
    }
}

/// Intentionally a thin representable.  The form itself is UIKit so opening a
/// new request on iOS 17 never asks SwiftUI/AttributeGraph to construct the
/// large, stateful composer tree that appears in the TestFlight crash logs.
private struct LegacyRequestComposerUIKitView: UIViewControllerRepresentable {
    let token: String?
    let session: SessionStore
    let store: EmployeeRequestStore
    let workStartTime: String?
    let workEndTime: String?
    let template: EmployeeRequest?
    let submit: PlatformRequestComposer.Submit

    func makeUIViewController(context: Context) -> UINavigationController {
        UINavigationController(rootViewController: LegacyRequestComposerController(
            token: token, session: session, store: store, workStartTime: workStartTime,
            workEndTime: workEndTime, template: template, submit: submit
        ))
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

/// "+" and the chips of several requests, as `RequestCardsBar` on iOS 18+.
@MainActor
private final class LegacyRequestCardsView: UIView {
    var onSelect: (Int) -> Void = { _ in }
    var onRemove: (Int) -> Void = { _ in }
    var onAdd: () -> Void = {}
    private let column = UIStackView()
    private let scroll = UIScrollView()
    private let chips = UIStackView()
    private let addButton = UIButton(type: .system)
    private let note = LegacyRequestStyle.label(nil, LegacyRequestStyle.font(.caption1), color: LegacyRequestStyle.muted)
    private var rendered: [String] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        column.axis = .vertical
        column.spacing = 10
        column.alignment = .fill
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        chips.spacing = 8
        chips.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.addSubview(chips)
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = LegacyRequestStyle.card
        configuration.baseForegroundColor = LegacyRequestStyle.red
        configuration.background.cornerRadius = 14
        configuration.cornerStyle = .fixed
        configuration.image = UIImage(systemName: "plus.circle.fill")
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .subheadline)
        configuration.imagePadding = 6
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = LegacyRequestStyle.font(.subheadline, .semibold)
            return attributes
        }
        addButton.configuration = configuration
        addButton.addAction(UIAction { [weak self] _ in self?.onAdd() }, for: .touchUpInside)
        let addRow = UIStackView(arrangedSubviews: [addButton, LegacyRequestStyle.spacer()])
        [scroll, addRow, note].forEach(column.addArrangedSubview)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            chips.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            chips.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            chips.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            chips.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            chips.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func render(cards: [RequestDraft], active: Int, problems: [String?], enabled: Bool) {
        // Called on every keystroke: rebuilt only when something shown changed.
        let content = cards.enumerated().map { index, card in
            "\(card.id)|\(card.summary)|\(problems[index] ?? "")"
        } + ["\(active)|\(enabled)"]
        guard content != rendered else { return }
        rendered = content
        let several = cards.count > 1
        addButton.isEnabled = enabled
        addButton.configuration?.title = several ? "Thêm đơn" : "Thêm đơn giống đơn này"
        addButton.superview?.isHidden = cards.count >= RequestFormRules.maxBundle
        note.text = "Mỗi đơn sửa riêng được. Bấm gửi một lần là gửi cả \(cards.count) đơn."
        note.isHidden = !several
        scroll.isHidden = !several
        chips.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard several else { return }
        for (index, card) in cards.enumerated() {
            chips.addArrangedSubview(chip(card, index: index, active: index == active, problem: problems[index], enabled: enabled))
        }
        // The new or chosen chip in view, once laid out.
        DispatchQueue.main.async { [weak self] in
            guard let self, chips.arrangedSubviews.indices.contains(active) else { return }
            layoutIfNeeded()
            scroll.scrollRectToVisible(chips.arrangedSubviews[active].frame, animated: false)
        }
    }

    private func chip(_ card: RequestDraft, index: Int, active: Bool, problem: String?, enabled: Bool) -> UIView {
        let number = LegacyRequestStyle.label("Đơn \(index + 1)", LegacyRequestStyle.font(.subheadline, .bold), color: active ? .white : .label, lines: 1)
        let title = UIStackView(arrangedSubviews: [number])
        if active { title.insertArrangedSubview(LegacyRequestStyle.symbol("pencil", .caption1, weight: .bold, color: .white), at: 0) }
        title.spacing = 5
        title.alignment = .center
        if problem != nil {
            title.addArrangedSubview(LegacyRequestStyle.symbol("exclamationmark.triangle.fill", .caption2, weight: .regular, color: active ? RequestCardsBar.activeWarning : .systemOrange))
        }
        title.addArrangedSubview(LegacyRequestStyle.spacer())
        let summary = LegacyRequestStyle.label(card.summary, LegacyRequestStyle.font(.caption1), color: active ? .white : LegacyRequestStyle.muted, lines: 1)
        let texts = UIStackView(arrangedSubviews: [title, summary])
        texts.axis = .vertical
        texts.spacing = 2
        texts.isUserInteractionEnabled = false
        texts.translatesAutoresizingMaskIntoConstraints = false
        let open = UIButton(type: .custom)
        open.addSubview(texts)
        open.isEnabled = enabled
        open.accessibilityLabel = "Đơn \(index + 1)"
        open.accessibilityValue = problem.map { "\(card.summary), cần sửa: \($0)" } ?? card.summary
        if active { open.accessibilityTraits.insert(.selected) }
        open.addAction(UIAction { [weak self] _ in self?.onSelect(index) }, for: .touchUpInside)
        let remove = UIButton(type: .system)
        remove.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1).applying(UIImage.SymbolConfiguration(weight: .bold))), for: .normal)
        remove.tintColor = active ? .white : LegacyRequestStyle.muted
        remove.isEnabled = enabled
        remove.accessibilityLabel = "Bỏ đơn \(index + 1)"
        remove.addAction(UIAction { [weak self] _ in self?.onRemove(index) }, for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [open, remove])
        // The request on screen: solid red with a pencil, as on iOS 18+.
        row.backgroundColor = active ? RequestCardsBar.activeRed : LegacyRequestStyle.card
        row.layer.cornerRadius = 14
        row.layer.cornerCurve = .continuous
        NSLayoutConstraint.activate([
            texts.topAnchor.constraint(equalTo: open.topAnchor, constant: 7),
            texts.bottomAnchor.constraint(equalTo: open.bottomAnchor, constant: -7),
            texts.leadingAnchor.constraint(equalTo: open.leadingAnchor, constant: 12),
            texts.trailingAnchor.constraint(equalTo: open.trailingAnchor),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            remove.widthAnchor.constraint(equalToConstant: 40),
        ])
        return row
    }
}

/// "Tạo đơn mới" on iOS 16/17, in UIKit, drawn as the iOS 18+ SwiftUI
/// `RequestComposer`: the same sections on the grey background, tiles,
/// date fields, cards and footer. Rules, defaults, validation and the sent
/// fields are shared (`RequestFormRules`); only the controls are UIKit.
@MainActor
private final class LegacyRequestComposerController: UIViewController, UITextViewDelegate {
    private let token: String?
    private let session: SessionStore
    private let store: EmployeeRequestStore
    private let workStartTime: String?
    private let workEndTime: String?
    private let template: EmployeeRequest?
    private let submitRequest: PlatformRequestComposer.Submit
    private let scrollView = LegacyFormScrollView()
    private let stack = UIStackView()
    /// Bắt đầu / Kết thúc (Giờ vào / Giờ ra without attendance data), the
    /// day of Đi trễ / Về sớm and the day of Xác nhận giờ công. Each keeps
    /// the exact time it holds: what is sent is what is shown.
    private let fromPicker = LegacyRequestDateField()
    private let toPicker = LegacyRequestDateField()
    private let dayPicker = LegacyRequestDateField()
    private let attendanceDatePicker = LegacyRequestDateField()
    /// Xác nhận giờ công: a missing Giờ vào / Giờ ra, chosen on its card.
    private let checkInControl = DatePopoverControl()
    private let checkOutControl = DatePopoverControl()
    /// The Giờ vào / Giờ ra cards (or fields, before the attendance loads).
    private let attendanceTimes = UIStackView()
    private weak var checkInChosenLabel: UILabel?
    private weak var checkOutChosenLabel: UILabel?
    /// Đi trễ, Về sớm, Làm thêm giờ: minutes, chosen on Apple's time wheels
    /// in `RequestFormRules.durationStep` steps (`DurationClock`).
    private var durationMinutes = RequestFormRules.defaultDurationMinutes
    private let durationControl = DatePopoverControl()
    private let durationValueLabel = UILabel()
    /// Nghỉ giữa ca (Làm chủ nhật, Làm ca đêm), on Thời lượng's wheels from
    /// 00:00 ("Không nghỉ"); the kind's default (1 giờ / Không nghỉ), or the
    /// template's own.
    private var breakMinutes = RequestFormRules.defaultBreakMinutes
    private let breakControl = DatePopoverControl()
    private let breakValueLabel = UILabel()
    private let destinationField = LegacyInsetTextField()
    private let distanceField = LegacyInsetTextField()
    private let expenseField = UITextField()
    private let lunchMealButton = MealToggleButton(title: "Cơm trưa")
    private let dinnerMealButton = MealToggleButton(title: "Cơm chiều")
    private static let transports = [("personal_vehicle", "Xe cá nhân"), ("grab", "Grab"), ("company_vehicle", "Xe công ty")]
    private let transportControl = UISegmentedControl(items: LegacyRequestComposerController.transports.map { $0.1 })
    private var transport = "personal_vehicle"
    /// SỐ KM, only for Xe cá nhân.
    private weak var distanceSection: UIView?
    /// The whole "Tạo đơn cho" row; VoiceOver reads "Tạo đơn cho", the people.
    private let recipientsButton = UIButton(type: .custom)
    private let recipientsValueLabel = UILabel()
    private let reasonView = UITextView()
    private let reasonHolder = UIView()
    private let reasonPlaceholder = UILabel()
    private let bottomBar = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let submitButton = UIButton(type: .system)
    private let warningView = UIView()
    private let validationLabel = UILabel()
    /// Bắt đầu / Kết thúc rows: the label beside the field at the default
    /// text sizes, above it at larger ones (as the iOS 18+ `dateRow`).
    private var dateRows: [(row: LegacyDateRowStack, spacer: UIView)] = []
    private var kind: EmployeeRequestKind
    /// "Loại đơn" (kept across rebuilds, so a new kind's colours fade in).
    private lazy var kindCard: LegacyRequestKindCard = {
        let card = LegacyRequestKindCard()
        card.addTarget(self, action: #selector(openKindPicker), for: .touchUpInside)
        return card
    }()
    private var selectedRecipientIDs = Set<String>()
    /// The "Tạo đơn cho" section, hidden for someone who creates requests
    /// for themself only.
    private weak var recipientsCardView: UIView?
    /// "Gửi 1 đơn chung cho N người · …", under the recipients row.
    private lazy var groupNoteLabel: UILabel = {
        let label = LegacyRequestStyle.label(nil, LegacyRequestStyle.font(.caption1), color: LegacyRequestStyle.muted)
        label.isHidden = true
        return label
    }()
    private var recipientsLoaded = false
    /// "Người duyệt đơn", hidden while there is no choice.
    private let approverButton = UIButton(type: .custom)
    private let approverValueLabel = UILabel()
    private weak var approverCardView: UIView?
    private var chosenApproverID: String?
    private var offeredApprovers: [RequestApprover] {
        store.directory.approverChoices.offered(employees: store.managedEmployees, selected: selectedRecipientIDs)
    }
    private var chosenApprover: RequestApprover? {
        let offered = offeredApprovers
        return offered.first { $0.id == chosenApproverID } ?? offered.first
    }
    /// Only the first direct-report choice replaces the default manager.
    /// Kept by the composer (rather than the pushed picker) so returning to
    /// the picker cannot make a later choice silently remove “Tôi”.
    private var hasChosenManagedEmployee = false
    private var isSending = false
    /// "+": every request while there are several, else empty. The entry on
    /// screen (`activeDraft`) lives in the controls; `cards` has it current.
    private var drafts: [RequestDraft] = []
    private var activeDraft = 0
    private var cardID = UUID()
    /// Punches being fetched: they belong to the card on screen, so the
    /// others wait for them.
    private var attendanceLoads = 0
    private let cardsView = LegacyRequestCardsView()
    private weak var headingLabel: UILabel?
    private var attendanceDay: AttendanceDay?
    private var keepTemplateAttendanceTimes: Bool
    private var initialInput: [String] = []
    private var scheduleEdited = false
    private var lunchMeal = false
    private var dinnerMeal = false

    init(
        token: String?, session: SessionStore, store: EmployeeRequestStore, workStartTime: String?, workEndTime: String?, template: EmployeeRequest?,
        submit: @escaping PlatformRequestComposer.Submit
    ) {
        self.token = token
        self.session = session
        self.store = store
        self.workStartTime = workStartTime
        self.workEndTime = workEndTime
        self.template = template
        self.submitRequest = submit
        self.kind = template?.kind ?? .leave
        self.keepTemplateAttendanceTimes = template?.kind == .attendance
        super.init(nibName: nil, bundle: nil)
        if let template {
            fromPicker.date = template.from
            toPicker.date = template.to
            dayPicker.date = template.from
            let prefill = RequestReasonPrefill(
                reason: template.reason, kindTitle: template.kind.title,
                usesDuration: template.kind.form.usesDuration
            )
            reasonView.text = prefill.reason
            if let minutes = prefill.durationMinutes { durationMinutes = minutes }
            breakMinutes = RequestFormRules.breakMinutes(fromTemplate: template.breakMinutes, kind: template.kind.form)
            destinationField.text = template.businessDestination
            distanceField.text = template.businessDistanceKm.map(Self.numberText)
            expenseField.text = template.businessExpense.map(Self.numberText)
            lunchMeal = template.businessLunchMeal ?? false
            dinnerMeal = template.businessDinnerMeal ?? false
            if let transport = template.businessTransport, !transport.isEmpty { self.transport = transport }
        } else {
            let now = Date()
            fromPicker.date = now
            toPicker.date = VietnamTime.calendar.date(byAdding: .hour, value: 8, to: now) ?? now
            dayPicker.date = now
        }
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        // No title in the bar: the large heading is in the form (iOS 18+).
        // A pushed screen's back button still names the form.
        navigationItem.backButtonTitle = heading
        view.backgroundColor = LegacyRequestStyle.background
        // As the iOS 18+ composer (`.dynamicTypeSize(... .accessibility1)`).
        view.maximumContentSizeCategory = .accessibilityMedium
        let cancel = UIBarButtonItem(title: "Hủy", style: .plain, target: self, action: #selector(close))
        cancel.tintColor = LegacyRequestStyle.muted
        navigationItem.leftBarButtonItem = cancel
        configureControls()
        #if DEBUG
        if template == nil, let previewKind = RequestFormPreview.kind { kind = previewKind }
        NotificationCenter.default.addObserver(self, selector: #selector(previewOpenKinds), name: RequestFormPreview.openKindsNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(previewPickKind(_:)), name: RequestFormPreview.pickKindNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(previewCard(_:)), name: RequestFormPreview.cardNotification, object: nil)
        #endif
        if template == nil { applyScheduleDefaults(for: kind) }
        cardsView.onAdd = { [weak self] in self?.addDraft() }
        cardsView.onSelect = { [weak self] in self?.selectDraft($0) }
        cardsView.onRemove = { [weak self] in self?.removeDraft($0) }
        configureLayout()
        configureNavigationBar()
        rebuildForm()
        initialInput = currentInput
        // iOS 17 UIKit: restore the same protected, account-scoped directory
        // synchronously before first paint. It must not wait for a network
        // task and momentarily turn "Tôi" into a loading state.
        store.restoreManagedDirectoryCache(employeeCode: session.profile?.employeeCode)
        recipientsLoaded = store.managedEmployeesLoaded
        selectedRecipientIDs = Set(store.managedEmployees.filter(\.isSelf).map(\.id))
        updateRecipientsTitle()
        renderValidation()
        Task { [weak self] in
            guard let self else { return }
            await store.loadApproverChoices(token)
            guard !Task.isCancelled else { return }
            renderApprover()
        }
        Task { [weak self] in
            guard let self else { return }
            await store.loadManagedEmployees(token, employeeCode: session.profile?.employeeCode)
            guard !Task.isCancelled else { return }
            recipientsLoaded = store.managedEmployeesLoaded
            if selectedRecipientIDs.isEmpty && !recipientsLoaded {
                // First install/offline: preserve the visible self label; do
                // not invent or submit an employee ID not verified by API.
                updateRecipientsTitle()
                renderValidation()
                return
            }
            let own = Set(store.managedEmployees.filter(\.isSelf).map(\.id))
            if selectedRecipientIDs.isEmpty { selectedRecipientIDs = own }
            for index in drafts.indices where drafts[index].recipients.isEmpty { drafts[index].recipients = own }
            updateRecipientsTitle()
            renderValidation()
        }
    }

    private var heading: String {
        if drafts.count > 1 { return "Tạo \(drafts.count) đơn mới" }
        return template == nil ? "Tạo đơn mới" : "Tạo lại đơn"
    }

    // MARK: Several requests

    private var currentDraft: RequestDraft {
        RequestDraft(
            id: cardID, kind: kind, from: fromPicker.date, to: toPicker.date, day: dayPicker.date,
            reason: reasonView.text ?? "", attendanceDate: attendanceDatePicker.date, attendanceDay: attendanceDay,
            destination: destinationField.text ?? "", transport: transport, distanceText: distanceField.text ?? "",
            lunch: lunchMeal, dinner: dinnerMeal, durationMinutes: durationMinutes, breakMinutes: breakMinutes,
            recipients: selectedRecipientIDs, hasChosenManagedEmployee: hasChosenManagedEmployee, approverID: chosenApproverID
        )
    }

    private var cards: [RequestDraft] {
        guard drafts.indices.contains(activeDraft) else { return [currentDraft] }
        var all = drafts
        all[activeDraft] = currentDraft
        return all
    }

    private var draftContext: RequestDraftContext {
        RequestDraftContext(session: session, loaded: recipientsLoaded, workStart: workStartTime, workEnd: workEndTime)
    }

    private var canChangeCards: Bool { !isSending && attendanceLoads == 0 }

    private func addDraft() {
        guard canChangeCards else { return }
        let all = cards
        guard all.count < RequestFormRules.maxBundle else { return }
        openDraft(all + [currentDraft.copy()], all.count)
    }

    private func selectDraft(_ index: Int) {
        guard canChangeCards, index != activeDraft, drafts.indices.contains(index) else { return }
        openDraft(cards, index)
    }

    private func removeDraft(_ index: Int) {
        guard canChangeCards, drafts.count > 1, drafts.indices.contains(index) else { return }
        var all = cards
        all.remove(at: index)
        openDraft(all, index < activeDraft ? activeDraft - 1 : min(activeDraft, all.count - 1))
    }

    /// Puts one of the requests on screen.
    private func openDraft(_ all: [RequestDraft], _ index: Int) {
        view.window?.endEditing(true)
        let card = all[index]
        drafts = all.count > 1 ? all : []
        activeDraft = index
        cardID = card.id
        kind = card.kind
        fromPicker.date = card.from
        toPicker.date = card.to
        dayPicker.date = card.day
        attendanceDatePicker.date = card.attendanceDate
        attendanceDay = card.attendanceDay
        // Its own times, not the punches' again.
        keepTemplateAttendanceTimes = card.kind == .attendance
        reasonView.text = card.reason
        updateReasonPlaceholder()
        destinationField.text = card.destination
        distanceField.text = card.distanceText
        transport = card.transport
        transportControl.selectedSegmentIndex = Self.transports.firstIndex { $0.0 == transport } ?? UISegmentedControl.noSegment
        lunchMeal = card.lunch
        dinnerMeal = card.dinner
        lunchMealButton.isSelected = lunchMeal
        dinnerMealButton.isSelected = dinnerMeal
        durationMinutes = card.durationMinutes
        breakMinutes = card.breakMinutes
        selectedRecipientIDs = card.recipients
        hasChosenManagedEmployee = card.hasChosenManagedEmployee
        chosenApproverID = card.approverID
        rebuildForm()
        scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.adjustedContentInset.top), animated: false)
        UIAccessibility.post(notification: .layoutChanged, argument: headingLabel)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        refreshBorders()
        if previous?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            updateDateRowAxes()
            if kind == .attendance { renderAttendanceTimes() }
        }
    }

    /// The bar is clear over the grey background at the top, as on iOS 18+,
    /// and the system's frosted bar once the form scrolls under it.
    private func configureNavigationBar() {
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        let standard = UINavigationBarAppearance()
        standard.configureWithDefaultBackground()
        navigationItem.scrollEdgeAppearance = edge
        navigationItem.compactScrollEdgeAppearance = edge
        navigationItem.standardAppearance = standard
        navigationItem.compactAppearance = standard
        setContentScrollView(scrollView, for: .top)
    }

    private func configureControls() {
        fromPicker.fieldName = "Bắt đầu"
        toPicker.fieldName = "Kết thúc"
        fromPicker.addAction(UIAction { [weak self] _ in self?.fromTimeDidChange() }, for: .valueChanged)
        toPicker.addAction(UIAction { [weak self] _ in self?.toTimeDidChange() }, for: .valueChanged)
        dayPicker.mode = .date
        dayPicker.fieldName = "Ngày xảy ra"
        attendanceDatePicker.mode = .date
        attendanceDatePicker.fieldName = "Ngày chấm công"
        [dayPicker, attendanceDatePicker].forEach { $0.addAction(UIAction { [weak self] _ in self?.scheduleEdited = true; self?.renderValidation() }, for: .valueChanged) }
        attendanceDatePicker.date = template?.from ?? Date()
        attendanceDatePicker.addAction(UIAction { [weak self] _ in self?.loadAttendanceForSelectedDay() }, for: .valueChanged)

        checkInControl.mode = .time
        checkOutControl.mode = .time
        checkInControl.accessibilityLabel = "Bổ sung giờ vào"
        checkOutControl.accessibilityLabel = "Bổ sung giờ ra"
        checkInControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.fromPicker.date = self.checkInControl.date
            self.renderAttendanceChoices()
            self.fromTimeDidChange()
        }, for: .valueChanged)
        checkOutControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.toPicker.date = self.checkOutControl.date
            self.renderAttendanceChoices()
            self.toTimeDidChange()
        }, for: .valueChanged)
        attendanceTimes.spacing = 10

        // Thời lượng: Apple's time wheels read as a length ("01:30" is 1 giờ
        // 30 phút), as on iOS 18+.
        let calendar = VietnamTime.calendar
        durationControl.minuteInterval = RequestFormRules.durationStep
        durationControl.minimumDate = DurationClock.date(forMinutes: RequestFormRules.durationRange.lowerBound, calendar: calendar)
        durationControl.maximumDate = DurationClock.date(forMinutes: RequestFormRules.durationRange.upperBound, calendar: calendar)
        durationControl.accessibilityLabel = "Thời lượng"
        durationControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.durationMinutes = DurationClock.minutes(
                from: self.durationControl.date,
                step: RequestFormRules.durationStep,
                range: RequestFormRules.durationRange,
                calendar: VietnamTime.calendar
            )
            self.durationDidChange()
        }, for: .valueChanged)
        durationValueLabel.font = LegacyRequestStyle.digits(.headline, .bold)
        durationValueLabel.adjustsFontForContentSizeCategory = true
        durationValueLabel.textColor = .label

        // Nghỉ giữa ca: the same wheels, from 00:00 ("Không nghỉ").
        breakControl.minuteInterval = RequestFormRules.breakStep
        breakControl.minimumDate = DurationClock.date(forMinutes: RequestFormRules.breakRange.lowerBound, calendar: calendar)
        breakControl.maximumDate = DurationClock.date(forMinutes: RequestFormRules.breakRange.upperBound, calendar: calendar)
        breakControl.accessibilityLabel = "Nghỉ giữa ca"
        breakControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.breakMinutes = DurationClock.minutes(
                from: self.breakControl.date,
                step: RequestFormRules.breakStep,
                range: RequestFormRules.breakRange,
                calendar: VietnamTime.calendar
            )
            self.scheduleEdited = true
            self.renderBreak()
            self.renderValidation()
        }, for: .valueChanged)
        breakValueLabel.font = LegacyRequestStyle.digits(.headline, .bold)
        breakValueLabel.adjustsFontForContentSizeCategory = true
        breakValueLabel.textColor = .label

        approverButton.accessibilityLabel = "Người duyệt đơn"
        approverButton.showsMenuAsPrimaryAction = true
        approverValueLabel.font = LegacyRequestStyle.font(.body, .semibold)
        approverValueLabel.adjustsFontForContentSizeCategory = true
        approverValueLabel.textColor = .label
        approverValueLabel.lineBreakMode = .byTruncatingTail
        approverValueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        recipientsButton.accessibilityLabel = "Tạo đơn cho"
        recipientsButton.addTarget(self, action: #selector(showRecipients), for: .touchUpInside)
        recipientsValueLabel.font = LegacyRequestStyle.font(.body, .semibold)
        recipientsValueLabel.adjustsFontForContentSizeCategory = true
        recipientsValueLabel.textColor = .label
        recipientsValueLabel.lineBreakMode = .byTruncatingTail
        recipientsValueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        transportControl.selectedSegmentIndex = Self.transports.firstIndex { $0.0 == transport } ?? UISegmentedControl.noSegment
        transportControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let index = self.transportControl.selectedSegmentIndex
            guard Self.transports.indices.contains(index) else { return }
            self.transport = Self.transports[index].0
            self.distanceSection?.isHidden = self.transport != "personal_vehicle"
            self.renderValidation()
        }, for: .valueChanged)

        styleField(destinationField, placeholder: "Nhập địa điểm công tác")
        destinationField.autocapitalizationType = .sentences
        styleField(distanceField, placeholder: "Nhập số km")
        distanceField.keyboardType = .decimalPad
        [destinationField, distanceField].forEach {
            $0.addAction(UIAction { [weak self] _ in self?.renderValidation() }, for: .editingChanged)
        }
        lunchMealButton.isSelected = lunchMeal
        lunchMealButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.lunchMeal.toggle()
            self.lunchMealButton.isSelected = self.lunchMeal
        }, for: .touchUpInside)
        dinnerMealButton.isSelected = dinnerMeal
        dinnerMealButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.dinnerMeal.toggle()
            self.dinnerMealButton.isSelected = self.dinnerMeal
        }, for: .touchUpInside)

        // Nội dung đơn: the iOS 18+ editor's card, border and insets.
        reasonView.font = .preferredFont(forTextStyle: .body)
        reasonView.adjustsFontForContentSizeCategory = true
        reasonView.backgroundColor = .clear
        reasonView.delegate = self
        reasonView.textContainerInset = UIEdgeInsets(top: 17, left: 12, bottom: 17, right: 12)
        reasonView.accessibilityLabel = "Nội dung đơn"
        reasonPlaceholder.text = "Mô tả lý do và thông tin cần người duyệt lưu ý"
        reasonPlaceholder.textColor = LegacyRequestStyle.muted.withAlphaComponent(0.72)
        reasonPlaceholder.font = .preferredFont(forTextStyle: .body)
        reasonPlaceholder.adjustsFontForContentSizeCategory = true
        reasonPlaceholder.numberOfLines = 0
        reasonPlaceholder.isUserInteractionEnabled = false
        reasonPlaceholder.isAccessibilityElement = false
        reasonHolder.backgroundColor = LegacyRequestStyle.card
        reasonHolder.layer.cornerRadius = 18
        reasonHolder.layer.cornerCurve = .continuous
        reasonHolder.layer.borderWidth = 1
        reasonHolder.clipsToBounds = true
        reasonHolder.addSubview(reasonView)
        reasonHolder.addSubview(reasonPlaceholder)
        reasonView.translatesAutoresizingMaskIntoConstraints = false
        reasonPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            reasonView.leadingAnchor.constraint(equalTo: reasonHolder.leadingAnchor),
            reasonView.trailingAnchor.constraint(equalTo: reasonHolder.trailingAnchor),
            reasonView.topAnchor.constraint(equalTo: reasonHolder.topAnchor),
            reasonView.bottomAnchor.constraint(equalTo: reasonHolder.bottomAnchor),
            reasonView.heightAnchor.constraint(equalToConstant: 150),
            reasonPlaceholder.leadingAnchor.constraint(equalTo: reasonHolder.leadingAnchor, constant: 17),
            reasonPlaceholder.trailingAnchor.constraint(equalTo: reasonHolder.trailingAnchor, constant: -17),
            reasonPlaceholder.topAnchor.constraint(equalTo: reasonHolder.topAnchor, constant: 17),
        ])
        updateReasonPlaceholder()
    }

    private func styleField(_ field: UITextField, placeholder: String) {
        field.placeholder = placeholder
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.borderStyle = .none
        field.backgroundColor = LegacyRequestStyle.card
        field.layer.cornerRadius = 14
        field.layer.cornerCurve = .continuous
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
    }

    private func configureLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        // Buttons highlight on touch-down instead of ~150 ms later; a drag
        // that starts on a control still scrolls (LegacyFormScrollView).
        scrollView.delaysContentTouches = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.keyboardDismissMode = .interactive
        scrollView.alwaysBounceVertical = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 22
        // The iOS 18+ footer: a frosted rounded card, the warning above Gửi đơn.
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.layer.cornerRadius = 25
        bottomBar.layer.cornerCurve = .continuous
        bottomBar.clipsToBounds = true
        bottomBar.layer.borderWidth = 0.75
        let warningIcon = LegacyRequestStyle.symbol("exclamationmark.triangle.fill", .footnote, weight: .semibold, color: .systemRed)
        validationLabel.font = LegacyRequestStyle.font(.footnote, .semibold)
        validationLabel.adjustsFontForContentSizeCategory = true
        validationLabel.textColor = .systemRed
        validationLabel.numberOfLines = 0
        let warningRow = UIStackView(arrangedSubviews: [warningIcon, validationLabel])
        warningRow.spacing = 8
        warningRow.alignment = .firstBaseline
        warningRow.translatesAutoresizingMaskIntoConstraints = false
        warningView.addSubview(warningRow)
        warningView.backgroundColor = .secondarySystemBackground
        warningView.layer.cornerRadius = 20
        warningView.layer.cornerCurve = .continuous
        warningView.layer.borderWidth = 0.75
        NSLayoutConstraint.activate([
            warningRow.topAnchor.constraint(equalTo: warningView.topAnchor, constant: 10),
            warningRow.bottomAnchor.constraint(equalTo: warningView.bottomAnchor, constant: -10),
            warningRow.leadingAnchor.constraint(equalTo: warningView.leadingAnchor, constant: 12),
            warningRow.trailingAnchor.constraint(equalTo: warningView.trailingAnchor, constant: -12),
        ])
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .fixed
        configuration.background.cornerRadius = 17
        configuration.image = UIImage(systemName: "paperplane.fill")
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .headline, scale: .small)
        configuration.imagePadding = 10
        configuration.title = "Gửi đơn"
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.preferredFont(forTextStyle: .headline)
            return attributes
        }
        // Disabled, the system greys it, as SwiftUI's prominent button.
        configuration.baseBackgroundColor = LegacyRequestStyle.red
        configuration.baseForegroundColor = .white
        submitButton.configuration = configuration
        submitButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        submitButton.addTarget(self, action: #selector(send), for: .touchUpInside)
        let footerStack = UIStackView(arrangedSubviews: [warningView, submitButton])
        footerStack.axis = .vertical; footerStack.spacing = 8
        footerStack.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.contentView.addSubview(footerStack)
        view.addSubview(scrollView)
        view.addSubview(bottomBar)
        scrollView.addSubview(stack)
        NSLayoutConstraint.activate([
            bottomBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            bottomBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            bottomBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8),
            footerStack.topAnchor.constraint(equalTo: bottomBar.contentView.topAnchor, constant: 8),
            footerStack.leadingAnchor.constraint(equalTo: bottomBar.contentView.leadingAnchor, constant: 8),
            footerStack.trailingAnchor.constraint(equalTo: bottomBar.contentView.trailingAnchor, constant: -8),
            footerStack.bottomAnchor.constraint(equalTo: bottomBar.contentView.bottomAnchor, constant: -8),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomBar.topAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40)
        ])
        refreshBorders()
    }

    /// Layer borders are CGColors, which do not follow light and dark mode.
    private func refreshBorders() {
        let traits = traitCollection
        let reasonBorder = reasonView.isFirstResponder ? LegacyRequestStyle.red.withAlphaComponent(0.78) : LegacyRequestStyle.fieldBorder
        reasonHolder.layer.borderColor = reasonBorder.resolvedColor(with: traits).cgColor
        bottomBar.layer.borderColor = UIColor.label.withAlphaComponent(0.07).resolvedColor(with: traits).cgColor
        // SwiftUI's `.opacity(0.40)` multiplies the separator's own alpha.
        let separator = UIColor.separator.resolvedColor(with: traits)
        warningView.layer.borderColor = separator.withAlphaComponent(separator.cgColor.alpha * 0.40).cgColor
    }

    private func rebuildForm() {
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        dateRows = []
        stack.addArrangedSubview(headerView())
        stack.addArrangedSubview(cardsView)
        // Match the iOS 18+ composer: the recipient is the first choice a
        // manager sees, before selecting the request type.
        let recipients = recipientsSection()
        stack.addArrangedSubview(recipients)
        recipientsCardView = recipients
        recipients.isHidden = !RequestFormRules.offersOtherRecipients(
            employees: store.managedEmployees, loaded: recipientsLoaded
        )
        stack.addArrangedSubview(section("Loại đơn", icon: "square.grid.2x2", [kindCard]))
        // After it is back on screen: a removed view loses its animations.
        kindCard.render(kind, animated: true)

        // As on iOS 18+: Làm thêm giờ moves in Thời lượng's 5-minute steps,
        // the other times to the minute. A time is never rounded when set.
        let step = kind.form.isOvertimeRange ? RequestFormRules.durationStep : 1
        fromPicker.minuteInterval = step
        toPicker.minuteInterval = step
        fromPicker.mode = kind == .attendance ? .time : .dateAndTime
        toPicker.mode = kind == .attendance ? .time : .dateAndTime
        // Recorded punches lock the fields; no other kind may keep that.
        if kind != .attendance {
            fromPicker.isEnabled = true
            toPicker.isEnabled = true
        }
        fromPicker.fieldName = kind == .attendance ? "Giờ vào" : "Bắt đầu"
        toPicker.fieldName = kind == .attendance ? "Giờ ra" : "Kết thúc"
        if kind == .attendance {
            stack.addArrangedSubview(section("Ngày đối chiếu", icon: "calendar.badge.clock", [leading(attendanceDatePicker), attendanceTimes]))
            renderAttendanceTimes()
            loadAttendanceForSelectedDay()
        } else if kind.form.isOvertimeRange {
            stack.addArrangedSubview(timeRangeSection("Thời gian tăng ca"))
            stack.addArrangedSubview(section("Thời lượng", icon: "timer", [durationTile()]))
        } else if [.late, .early].contains(kind) {
            stack.addArrangedSubview(section(kind == .late ? "Ngày đi trễ" : "Ngày về sớm", icon: "calendar", [leading(dayPicker)]))
            stack.addArrangedSubview(section("Thời lượng", icon: "timer", [durationTile()]))
        } else {
            stack.addArrangedSubview(timeRangeSection(dateTitle))
        }
        if RequestFormRules.hasBreak(kind.form) {
            // Under Bắt đầu / Kết thúc, as on iOS 18+.
            stack.addArrangedSubview(section("Nghỉ giữa ca", icon: "cup.and.saucer", [breakTile()]))
        }
        if kind == .business {
            stack.addArrangedSubview(businessSection())
        }
        stack.addArrangedSubview(section("Nội dung đơn", icon: "text.alignleft", [reasonHolder]))
        let approver = approverSection()
        stack.addArrangedSubview(approver)
        approverCardView = approver
        updateDateRowAxes()
        renderDuration()
        renderBreak()
        updateRecipientsTitle()
        renderValidation()
    }

    /// The red document icon over the large title, as on iOS 18+.
    private func headerView() -> UIView {
        let icon = UIImageView(image: UIImage(systemName: "doc.badge.plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 25, weight: .semibold)))
        icon.tintColor = LegacyRequestStyle.red
        icon.contentMode = .center
        icon.backgroundColor = LegacyRequestStyle.red.withAlphaComponent(0.16)
        icon.layer.cornerRadius = 16
        icon.layer.cornerCurve = .continuous
        icon.isAccessibilityElement = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 52), icon.heightAnchor.constraint(equalToConstant: 52)])
        let title = LegacyRequestStyle.label(heading, LegacyRequestStyle.font(.title1, .bold), color: .label)
        title.accessibilityTraits = .header
        headingLabel = title
        let column = UIStackView(arrangedSubviews: [icon, title])
        column.axis = .vertical
        column.spacing = 7
        column.alignment = .leading
        return column
    }

    /// An icon and bold title over the section's content, on the background.
    private func section(_ title: String, icon: String, _ content: [UIView], spacing: CGFloat = 12) -> UIStackView {
        let column = UIStackView(arrangedSubviews: [sectionTitle(title, icon: icon, style: .subheadline)] + content)
        column.axis = .vertical
        column.spacing = spacing
        return column
    }

    private func sectionTitle(_ text: String, icon: String, style: UIFont.TextStyle) -> UIView {
        let image = LegacyRequestStyle.symbol(icon, style, weight: .bold, color: .label)
        image.isAccessibilityElement = false
        let title = LegacyRequestStyle.label(text, LegacyRequestStyle.font(style, .bold), color: .label)
        title.accessibilityTraits = .header
        let row = UIStackView(arrangedSubviews: [image, title])
        row.alignment = .center
        row.spacing = 8
        return row
    }

    /// A caption ("NƠI ĐẾN") over a field.
    private func field(_ title: String, _ control: UIView, spacing: CGFloat) -> UIStackView {
        let caption = LegacyRequestStyle.label(title.uppercased(), LegacyRequestStyle.font(.caption1, .semibold), color: LegacyRequestStyle.muted)
        let column = UIStackView(arrangedSubviews: [caption, control])
        column.axis = .vertical
        column.spacing = spacing
        return column
    }

    /// `view` at its own width, on the leading side.
    private func leading(_ view: UIView) -> UIView {
        let row = UIStackView(arrangedSubviews: [view, LegacyRequestStyle.spacer()])
        row.alignment = .center
        return row
    }

    private func recipientsSection() -> UIView {
        let chevron = LegacyRequestStyle.symbol("chevron.down", .caption1, weight: .bold, color: LegacyRequestStyle.muted)
        let content = UIStackView(arrangedSubviews: [recipientsValueLabel, LegacyRequestStyle.spacer(), chevron])
        content.alignment = .center
        content.spacing = 10
        let row = LegacyRequestStyle.makeTappableCard(
            content, control: recipientsButton,
            insets: NSDirectionalEdgeInsets(top: 13, leading: 14, bottom: 13, trailing: 14), radius: 14
        )
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        let column = UIStackView(arrangedSubviews: [sectionTitle("Tạo đơn cho", icon: "person.2.fill", style: .headline), row, groupNoteLabel])
        column.axis = .vertical
        column.spacing = 8
        return column
    }

    private func approverSection() -> UIView {
        let chevron = LegacyRequestStyle.symbol("chevron.up.chevron.down", .caption1, weight: .bold, color: LegacyRequestStyle.muted)
        let content = UIStackView(arrangedSubviews: [approverValueLabel, LegacyRequestStyle.spacer(), chevron])
        content.alignment = .center
        content.spacing = 10
        let row = LegacyRequestStyle.makeTappableCard(
            content, control: approverButton,
            insets: NSDirectionalEdgeInsets(top: 13, leading: 14, bottom: 13, trailing: 14), radius: 14
        )
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        return section("Người duyệt đơn", icon: "person.crop.circle.badge.checkmark", [row])
    }

    private func renderApprover() {
        let chosen = chosenApprover
        approverCardView?.isHidden = chosen == nil
        approverValueLabel.text = chosen?.fullName
        approverButton.accessibilityValue = chosen?.fullName
        approverButton.menu = UIMenu(children: offeredApprovers.map { person in
            let action = UIAction(title: person.fullName, state: person.id == chosen?.id ? .on : .off) { [weak self] _ in
                self?.chosenApproverID = person.id
                self?.renderApprover()
            }
            action.subtitle = person.detail
            return action
        })
    }

    /// The kinds the form offers: pairs that belong together, as on iOS 18+
    /// (`RequestComposer.compactRequestKinds`), Android and web.
    private static let kindChoices: [EmployeeRequestKind] = [.leave, .business, .late, .early, .overtime, .flexible, .sunday, .night, .gate, .attendance]

    /// "Loại đơn": only the chosen kind; a tap opens every kind in a sheet.
    @objc private func openKindPicker() {
        guard presentedViewController == nil else { return }
        view.window?.endEditing(true)
        let picker = LegacyRequestKindPickerController(kinds: Self.kindChoices, selected: kind) { [weak self] picked in
            self?.chooseKind(picked)
        }
        present(picker, animated: true)
    }

    /// The old grid's tap: the kind, its schedule defaults, the form.
    private func chooseKind(_ item: EmployeeRequestKind) {
        guard item != kind else { return }
        kind = item
        applyScheduleDefaults(for: item)
        rebuildForm()
    }

    /// Bắt đầu and Kết thúc on one card.
    private func timeRangeSection(_ title: String) -> UIView {
        let rows = UIStackView(arrangedSubviews: [dateRow("Bắt đầu", fromPicker, start: true), dateRow("Kết thúc", toPicker, start: false)])
        rows.axis = .vertical
        rows.spacing = 10
        let card = LegacyRequestStyle.makeCard(rows, insets: NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14), radius: 18)
        return section(title, icon: "calendar.badge.clock", [card])
    }

    /// "● Bắt đầu" in red or "✓ Kết thúc" in green, then the field.
    private func dateRow(_ title: String, _ field: LegacyRequestDateField, start: Bool) -> UIView {
        let color = start ? LegacyRequestStyle.red : UIColor.systemGreen
        let icon = LegacyRequestStyle.symbol(start ? "arrow.right.circle.fill" : "checkmark.circle.fill", .subheadline, weight: .semibold, color: color)
        let text = LegacyRequestStyle.label(title, LegacyRequestStyle.font(.subheadline, .semibold), color: color, lines: 1)
        // Never cut to "Bắt…" / "Kết th…": when the row is too narrow the
        // field moves under the title instead (`LegacyDateRowStack`).
        text.setContentCompressionResistancePriority(.required, for: .horizontal)
        let label = UIStackView(arrangedSubviews: [icon, text])
        label.spacing = 4
        label.alignment = .center
        // VoiceOver reads the field's own label instead.
        label.accessibilityElementsHidden = true
        let spacer = LegacyRequestStyle.spacer()
        let row = LegacyDateRowStack(arrangedSubviews: [label, spacer, field])
        row.title = label
        row.field = field
        row.spacer = spacer
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        dateRows.append((row, spacer))
        return row
    }

    private func updateDateRowAxes() {
        let compact = LegacyRequestStyle.isCompact(traitCollection)
        for (row, _) in dateRows {
            row.allowsBeside = compact
        }
    }

    /// Thông tin công tác: NƠI ĐẾN, PHƯƠNG TIỆN, SỐ KM, SUẤT ĂN.
    private func businessSection() -> UIView {
        let meals = UIStackView(arrangedSubviews: [lunchMealButton, dinnerMealButton])
        meals.axis = .horizontal
        meals.distribution = .fillEqually
        meals.spacing = 8
        let distance = field("Số km", distanceField, spacing: 6)
        distance.isHidden = transport != "personal_vehicle"
        distanceSection = distance
        return section("Thông tin công tác", icon: "airplane", [
            field("Nơi đến", destinationField, spacing: 6),
            field("Phương tiện", transportControl, spacing: 8),
            distance,
            field("Suất ăn", meals, spacing: 8),
        ], spacing: 14)
    }

    /// The Thời lượng tile: icon and chevron, caption, bold value; the whole
    /// tile opens Apple's time wheels (`durationControl`).
    private func durationTile() -> UIView {
        let icon = LegacyRequestStyle.symbol("timer", .body, weight: .regular, color: UIColor(kind.color))
        let chevron = LegacyRequestStyle.symbol("chevron.down", .caption1, weight: .bold, color: LegacyRequestStyle.muted)
        let top = UIStackView(arrangedSubviews: [icon, LegacyRequestStyle.spacer(), chevron])
        top.alignment = .center
        let caption = LegacyRequestStyle.label("Thời lượng", LegacyRequestStyle.font(.caption1), color: LegacyRequestStyle.muted)
        let content = UIStackView(arrangedSubviews: [top, caption, durationValueLabel])
        content.axis = .vertical
        content.spacing = 7
        return LegacyRequestStyle.makeTappableCard(
            content, control: durationControl,
            insets: NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12), radius: 14
        )
    }

    private func renderDuration() {
        let title = DurationClock.title(minutes: durationMinutes)
        durationValueLabel.text = title
        durationControl.accessibilityValue = title
        let clock = DurationClock.date(forMinutes: durationMinutes, calendar: VietnamTime.calendar)
        if durationControl.date != clock { durationControl.date = clock }
    }

    /// The Nghỉ giữa ca tile, as Thời lượng's (`breakControl`).
    private func breakTile() -> UIView {
        let icon = LegacyRequestStyle.symbol("cup.and.saucer", .body, weight: .regular, color: UIColor(kind.color))
        let chevron = LegacyRequestStyle.symbol("chevron.down", .caption1, weight: .bold, color: LegacyRequestStyle.muted)
        let top = UIStackView(arrangedSubviews: [icon, LegacyRequestStyle.spacer(), chevron])
        top.alignment = .center
        let caption = LegacyRequestStyle.label("Nghỉ giữa ca", LegacyRequestStyle.font(.caption1), color: LegacyRequestStyle.muted)
        let content = UIStackView(arrangedSubviews: [top, caption, breakValueLabel])
        content.axis = .vertical
        content.spacing = 7
        return LegacyRequestStyle.makeTappableCard(
            content, control: breakControl,
            insets: NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12), radius: 14
        )
    }

    private func renderBreak() {
        let title = RequestFormRules.breakTitle(minutes: breakMinutes)
        breakValueLabel.text = title
        breakControl.accessibilityValue = title
        let clock = DurationClock.date(forMinutes: breakMinutes, calendar: VietnamTime.calendar)
        if breakControl.date != clock { breakControl.date = clock }
    }

    /// Xác nhận giờ công: GIỜ VÀO and GIỜ RA side by side (one over the
    /// other at accessibility text sizes). A recorded time is shown as it
    /// is, in green, and cannot be changed; a missing one is "Thiếu" in red
    /// with the time to send, chosen on the card. Before the attendance is
    /// known: the two time fields.
    private func renderAttendanceTimes() {
        attendanceTimes.arrangedSubviews.forEach { attendanceTimes.removeArrangedSubview($0); $0.removeFromSuperview() }
        checkInChosenLabel = nil
        checkOutChosenLabel = nil
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        attendanceTimes.axis = large ? .vertical : .horizontal
        if let day = attendanceDay {
            attendanceTimes.alignment = large ? .fill : .center
            attendanceTimes.distribution = large ? .fill : .fillEqually
            attendanceTimes.addArrangedSubview(attendanceCard(title: "GIỜ VÀO", name: "Giờ vào", recorded: day.checkIn, control: checkInControl, isCheckIn: true))
            attendanceTimes.addArrangedSubview(attendanceCard(title: "GIỜ RA", name: "Giờ ra", recorded: day.checkOut, control: checkOutControl, isCheckIn: false))
        } else {
            attendanceTimes.alignment = large ? .leading : .center
            attendanceTimes.distribution = .fill
            attendanceTimes.addArrangedSubview(fromPicker)
            attendanceTimes.addArrangedSubview(toPicker)
            if !large { attendanceTimes.addArrangedSubview(LegacyRequestStyle.spacer()) }
        }
        renderAttendanceChoices()
    }

    private func attendanceCard(title: String, name: String, recorded: String?, control: DatePopoverControl, isCheckIn: Bool) -> UIView {
        let compact = LegacyRequestStyle.isCompact(traitCollection)
        let missing = recorded == nil
        let muted = LegacyRequestStyle.muted
        var top: [UIView] = [
            LegacyRequestStyle.label(title, LegacyRequestStyle.font(.caption1, .semibold), color: muted, lines: 1),
            LegacyRequestStyle.spacer(),
        ]
        if missing { top.append(LegacyRequestStyle.symbol("chevron.down", .caption1, weight: .bold, color: muted)) }
        let topRow = UIStackView(arrangedSubviews: top)
        topRow.alignment = .center
        topRow.spacing = 4
        let valueText = recorded.flatMap(VietnamTime.date(fromISO8601:)).map { VietnamTime.clock.string(from: $0) } ?? "Thiếu"
        let value = LegacyRequestStyle.label(
            valueText, LegacyRequestStyle.digits(compact ? .headline : .title3, .bold),
            color: missing ? LegacyRequestStyle.red : .systemGreen, lines: 1
        )
        let content = UIStackView(arrangedSubviews: [topRow, value])
        content.axis = .vertical
        content.spacing = compact ? 4 : 6
        if missing {
            let clock = LegacyRequestStyle.symbol("clock", .body, weight: .semibold, color: .label)
            let chosen = LegacyRequestStyle.label(nil, LegacyRequestStyle.digits(.body, .semibold), color: .label, lines: 1)
            let row = UIStackView(arrangedSubviews: [clock, chosen, LegacyRequestStyle.spacer()])
            row.alignment = .center
            row.spacing = 6
            content.addArrangedSubview(row)
            if isCheckIn { checkInChosenLabel = chosen } else { checkOutChosenLabel = chosen }
        } else {
            content.addArrangedSubview(LegacyRequestStyle.label(
                "Đã ghi nhận", LegacyRequestStyle.font(.caption1), color: UIColor.systemGreen.withAlphaComponent(0.8)
            ))
        }
        let inset: CGFloat = compact ? 10 : 12
        let insets = NSDirectionalEdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset)
        let card: UIView
        if missing {
            card = LegacyRequestStyle.makeTappableCard(content, control: control, insets: insets, radius: 14)
        } else {
            card = LegacyRequestStyle.makeCard(content, insets: insets, radius: 14)
            card.isAccessibilityElement = true
            card.accessibilityLabel = name
            card.accessibilityValue = "\(valueText), đã ghi nhận"
        }
        card.heightAnchor.constraint(greaterThanOrEqualToConstant: compact ? (missing ? 88 : 76) : 106).isActive = true
        return card
    }

    /// The time a missing Giờ vào / Giờ ra card sends, and its wheels.
    private func renderAttendanceChoices() {
        let fromText = VietnamTime.clock.string(from: fromPicker.date)
        let toText = VietnamTime.clock.string(from: toPicker.date)
        checkInChosenLabel?.text = fromText
        checkOutChosenLabel?.text = toText
        if checkInControl.date != fromPicker.date { checkInControl.date = fromPicker.date }
        if checkOutControl.date != toPicker.date { checkOutControl.date = toPicker.date }
        checkInControl.accessibilityValue = fromText
        checkOutControl.accessibilityValue = toText
    }

    // Defaults, durations, validation and the sent fields are the iOS 18+
    // composer's rules (`App/Shared/RequestFormRules`), not a copy of them.
    private func applyScheduleDefaults(for nextKind: EmployeeRequestKind) {
        breakMinutes = RequestFormRules.defaultBreakMinutes(for: nextKind.form)
        guard let defaults = RequestFormRules.defaults(
            for: nextKind.form, now: Date(), currentStart: fromPicker.date,
            workStart: workStartTime, workEnd: workEndTime, calendar: VietnamTime.calendar
        ) else { return }
        fromPicker.date = defaults.start
        toPicker.date = defaults.end
        if nextKind == .late || nextKind == .early { dayPicker.date = defaults.start }
        if let minutes = defaults.durationMinutes { durationMinutes = minutes; renderDuration() }
    }

    private var overtimeDurationMinutes: Int {
        RequestFormRules.validDuration(Double(durationMinutes)) ?? RequestFormRules.defaultDurationMinutes
    }

    private func setOvertimeDuration(_ minutes: Int) {
        durationMinutes = minutes
        renderDuration()
    }

    private func durationDidChange() {
        scheduleEdited = true
        if kind.form.isOvertimeRange, let minutes = RequestFormRules.validDuration(Double(durationMinutes)) {
            toPicker.date = fromPicker.date.addingTimeInterval(TimeInterval(minutes * 60))
        }
        renderDuration()
        renderValidation()
    }

    private func fromTimeDidChange() {
        scheduleEdited = true
        if kind == .night {
            // As on iOS 18+ and Android: the end moves with the start.
            toPicker.date = RequestFormRules.nightEndAfterStartChange(
                previousStart: fromPicker.previousDate, previousEnd: toPicker.date, start: fromPicker.date
            )
            renderValidation()
            return
        }
        guard kind.form.isOvertimeRange else { renderValidation(); return }
        // The end is always start + duration, so it gives the previous start.
        let adjusted = RequestFormRules.overtimeAfterStartChange(
            previousStart: toPicker.date.addingTimeInterval(TimeInterval(-overtimeDurationMinutes * 60)),
            start: fromPicker.date, end: toPicker.date, minutes: overtimeDurationMinutes
        )
        setOvertimeDuration(adjusted.minutes)
        toPicker.date = adjusted.end
        renderValidation()
    }

    private func toTimeDidChange() {
        scheduleEdited = true
        guard kind.form.isOvertimeRange else { renderValidation(); return }
        let adjusted = RequestFormRules.overtimeAfterEndChange(
            start: fromPicker.date, end: toPicker.date, minutes: overtimeDurationMinutes
        )
        setOvertimeDuration(adjusted.minutes)
        fromPicker.date = adjusted.start
        toPicker.date = adjusted.end
        renderValidation()
    }

    private func scheduledTime(_ value: String?, on date: Date, fallbackHour: Int, fallbackMinute: Int) -> Date {
        RequestFormRules.shiftTime(value, on: date, fallbackHour: fallbackHour, fallbackMinute: fallbackMinute, calendar: VietnamTime.calendar)
    }

    /// Mirrors the iOS 18 composer: a confirmation request starts from the
    /// recorded check-in/check-out of the selected day.  Only a missing clock
    /// can be edited manually; a recorded clock remains evidence, not a
    /// value that a request form can accidentally overwrite.
    private func loadAttendanceForSelectedDay() {
        guard kind == .attendance else { return }
        #if DEBUG
        if let preview = RequestFormPreview.attendance {
            applyAttendance(preview, selectedKey: VietnamTime.dayKey.string(from: attendanceDatePicker.date), keepTimes: false)
            return
        }
        #endif
        guard let token else { return }
        let month = VietnamTime.monthKey.string(from: attendanceDatePicker.date)
        let selectedKey = VietnamTime.dayKey.string(from: attendanceDatePicker.date)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let keepTimes = keepTemplateAttendanceTimes
            keepTemplateAttendanceTimes = false
            if let cached = session.cachedAttendanceMonth(month) { applyAttendance(cached, selectedKey: selectedKey, keepTimes: keepTimes) }
            else {
                attendanceDay = nil
                fromPicker.isEnabled = true; toPicker.isEnabled = true
                renderAttendanceTimes()
            }
            guard session.shouldRevalidateAttendanceMonth(month) else { return }
            attendanceLoads += 1
            renderValidation()
            let refreshed = try? await session.loadAttendanceMonth(month, token: token)
            attendanceLoads -= 1
            if let refreshed { applyAttendance(refreshed, selectedKey: selectedKey, keepTimes: keepTimes) }
            renderValidation()
        }
    }

    /// A recorded time is kept exactly as recorded (07:28 stays 07:28, sent
    /// with its seconds): nothing rounds it to a picker's minute interval.
    private func applyAttendance(_ data: AttendanceMonth, selectedKey: String, keepTimes: Bool) {
        guard kind == .attendance,
              VietnamTime.dayKey.string(from: attendanceDatePicker.date) == selectedKey else { return }
        attendanceDay = data.days.first { $0.date == selectedKey }
        let scheduleStart = attendanceDay?.startTime ?? data.startTime
        let scheduleEnd = attendanceDay?.endTime ?? data.endTime
        if !keepTimes {
            fromPicker.date = attendanceDay?.checkIn.flatMap(VietnamTime.date(fromISO8601:))
                ?? scheduledTime(scheduleStart, on: attendanceDatePicker.date, fallbackHour: 7, fallbackMinute: 30)
            toPicker.date = attendanceDay?.checkOut.flatMap(VietnamTime.date(fromISO8601:))
                ?? scheduledTime(scheduleEnd, on: attendanceDatePicker.date, fallbackHour: 16, fallbackMinute: 30)
        }
        fromPicker.isEnabled = attendanceDay?.checkIn == nil
        toPicker.isEnabled = attendanceDay?.checkOut == nil
        renderAttendanceTimes()
        renderValidation()
    }

    private var dateTitle: String {
        switch kind {
        case .leave: return "Thời gian xin nghỉ"
        case .business: return "Thời gian công tác"
        case .gate: return "Thời gian ra cổng"
        case .sunday: return "Thời gian làm chủ nhật"
        case .night: return "Thời gian làm ca đêm"
        case .attendance: return "Thời gian chấm công"
        default: return "Thời gian"
        }
    }

    private func updateRecipientsTitle() {
        // The selection is initialised when the directory loads.
        let summary = RequestFormRules.recipientSummary(
            employees: store.managedEmployees, selected: selectedRecipientIDs,
            loaded: recipientsLoaded, initialized: true
        )
        recipientsValueLabel.text = summary
        recipientsButton.accessibilityValue = summary
        let note = RequestFormRules.groupRoutingNote(
            employees: store.managedEmployees, selected: selectedRecipientIDs, loaded: recipientsLoaded
        )
        groupNoteLabel.text = note
        groupNoteLabel.isHidden = note == nil
        // Only for someone who may create requests for others.
        recipientsCardView?.isHidden = !RequestFormRules.offersOtherRecipients(
            employees: store.managedEmployees, loaded: recipientsLoaded
        )
        renderApprover()
    }

    @objc private func showRecipients() {
        guard recipientsLoaded else { return }
        let picker = LegacyRequestRecipientsController(
            employees: store.managedEmployees,
            selectedIDs: selectedRecipientIDs,
            hasChosenManagedEmployee: hasChosenManagedEmployee
        ) { [weak self] selected, hasChosenManagedEmployee in
            self?.selectedRecipientIDs = selected
            self?.hasChosenManagedEmployee = hasChosenManagedEmployee
            self?.updateRecipientsTitle()
            self?.renderValidation()
        }
        navigationController?.pushViewController(picker, animated: true)
    }

    @objc private func close() {
        guard drafts.count > 1 else { dismiss(animated: true); return }
        let alert = UIAlertController(title: "Bỏ \(drafts.count) đơn đang soạn?", message: "Các đơn này chưa được gửi.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Soạn tiếp", style: .cancel))
        alert.addAction(UIAlertAction(title: "Bỏ đơn", style: .destructive) { [weak self] _ in self?.dismiss(animated: true) })
        present(alert, animated: true)
    }

    #if DEBUG
    /// Screenshots (`RequestFormPreview`, the `kinds` shots): as the taps.
    @objc private func previewOpenKinds() { openKindPicker() }

    @objc private func previewCard(_ note: Notification) {
        if let index = note.object as? Int { selectDraft(index) } else { addDraft() }
    }

    @objc private func previewPickKind(_ note: Notification) {
        guard let raw = note.object as? String, let item = EmployeeRequestKind(rawValue: raw) else { return }
        if let picker = presentedViewController as? LegacyRequestKindPickerController {
            picker.pick(item)
        } else {
            chooseKind(item)
        }
    }
    #endif

    private func renderValidation() {
        let all = cards
        let problems = draftContext.problems(of: all)
        let warning = isSending ? nil : RequestFormRules.bundleWarning(problems)
        validationLabel.text = warning
        warningView.isHidden = warning == nil
        var configuration = submitButton.configuration
        configuration?.title = isSending ? "Đang gửi…" : all.count > 1 ? "Gửi \(all.count) đơn" : "Gửi đơn"
        configuration?.showsActivityIndicator = isSending
        submitButton.configuration = configuration
        submitButton.isEnabled = warning == nil && !isSending
        headingLabel?.text = heading
        cardsView.render(cards: all, active: drafts.isEmpty ? 0 : activeDraft, problems: problems, enabled: canChangeCards)
        navigationController?.isModalInPresentation = isSending || scheduleEdited || all.count > 1 || currentInput != initialInput
    }

    private var currentInput: [String] {
        [reasonView.text, destinationField.text, distanceField.text, String(lunchMeal), String(dinnerMeal)]
            .map { ($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    @objc private func send() {
        guard !isSending else { return }
        let all = cards
        let context = draftContext
        if let warning = RequestFormRules.bundleWarning(context.problems(of: all)) { showError(warning); return }
        isSending = true
        renderValidation()
        Task { [weak self] in
            guard let self else { return }
            let error = await submitRequest(all.map(context.body(of:)))
            guard !Task.isCancelled else { return }
            isSending = false
            renderValidation()
            if let error {
                // "Đơn 2: …": show that request.
                if let index = RequestFormRules.bundleIndex(inError: error), index != activeDraft, drafts.indices.contains(index) {
                    openDraft(cards, index)
                }
                showError(error)
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss(animated: true)
            }
        }
    }

    private func showError(_ text: String) {
        let alert = UIAlertController(title: "Chưa thể gửi đơn", message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Đã hiểu", style: .default))
        present(alert, animated: true)
    }

    func textViewDidChange(_ textView: UITextView) { updateReasonPlaceholder(); renderValidation() }
    func textViewDidBeginEditing(_ textView: UITextView) { refreshBorders() }
    func textViewDidEndEditing(_ textView: UITextView) { refreshBorders() }
    private func updateReasonPlaceholder() { reasonPlaceholder.isHidden = !reasonView.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private static func numberText(_ value: Double) -> String { RequestFormRules.numberText(value) }
}

@MainActor
private final class LegacyRequestRecipientsController: UIViewController {
    private let employees: [ManagedRequestEmployee]
    private var selectedIDs: Set<String>
    private var hasChosenManagedEmployee: Bool
    private let completion: (Set<String>, Bool) -> Void
    private let scroll = UIScrollView()
    private let content = UIStackView()
    /// The picker by team (many people, new server): kept across renders so
    /// typing never loses focus.
    private lazy var teams = RequestFormRules.pickerTeams(employees)
    private let searchField = UITextField()
    /// Search and count stay above the scrolling list.
    private let header = UIStackView()
    private let countLabel = UILabel()
    private var query = ""
    private var expanded: Set<String> = []

    init(
        employees: [ManagedRequestEmployee],
        selectedIDs: Set<String>,
        hasChosenManagedEmployee: Bool,
        completion: @escaping (Set<String>, Bool) -> Void
    ) {
        self.employees = employees
        self.selectedIDs = selectedIDs
        self.hasChosenManagedEmployee = hasChosenManagedEmployee
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Tạo đơn cho"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Xong", style: .done, target: self, action: #selector(done))
        view.backgroundColor = .systemGroupedBackground
        scroll.translatesAutoresizingMaskIntoConstraints = false; scroll.showsVerticalScrollIndicator = false
        content.translatesAutoresizingMaskIntoConstraints = false; content.axis = .vertical; content.spacing = 12
        view.addSubview(scroll); scroll.addSubview(content)
        let byTeam = teams != nil && employees.contains { !$0.isSelf }
        if byTeam {
            searchField.placeholder = "Tìm tên hoặc mã nhân viên"
            searchField.borderStyle = .roundedRect
            searchField.clearButtonMode = .whileEditing
            searchField.autocorrectionType = .no
            searchField.autocapitalizationType = .none
            searchField.font = UIFont.preferredFont(forTextStyle: .body)
            searchField.adjustsFontForContentSizeCategory = true
            searchField.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            searchField.addTarget(self, action: #selector(searchChanged), for: .editingChanged)
            countLabel.font = UIFont.preferredFont(forTextStyle: .footnote).requestWeight(.semibold)
            header.axis = .vertical; header.spacing = 8
            header.translatesAutoresizingMaskIntoConstraints = false
            header.addArrangedSubview(searchField); header.addArrangedSubview(countLabel)
            view.addSubview(header)
            NSLayoutConstraint.activate([
                header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
                header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
                header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            ])
        }
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            byTeam ? scroll.topAnchor.constraint(equalTo: header.bottomAnchor) : scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20), content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20), content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        ])
        render()
    }

    private func render() {
        // The search field is outside `content` (rebuilding it would end typing).
        content.arrangedSubviews.forEach { content.removeArrangedSubview($0); $0.removeFromSuperview() }
        let selfPerson = employees.first(where: \.isSelf)
        let allIDs = Set(employees.map(\.id))
        let firstRow = UIStackView(); firstRow.axis = .horizontal; firstRow.spacing = 8; firstRow.distribution = .fillEqually
        if let selfPerson { firstRow.addArrangedSubview(tile("Tôi", selected: selectedIDs.contains(selfPerson.id)) { [weak self] in self?.toggle(selfPerson.id) }) }
        firstRow.addArrangedSubview(tile("Tất cả", selected: !allIDs.isEmpty && selectedIDs.isSuperset(of: allIDs)) { [weak self] in
            guard let self else { return }
            self.hasChosenManagedEmployee = true
            self.selectedIDs = self.selectedIDs.isSuperset(of: allIDs) ? [] : allIDs
            self.render()
        })
        if selfPerson == nil { firstRow.addArrangedSubview(UIView()) }
        content.insertArrangedSubview(firstRow, at: 0)
        let directReports = employees.filter { !$0.isSelf }
        guard !directReports.isEmpty else { return }
        if let teams {
            renderTeams(teams, people: directReports)
            return
        }
        let title = UILabel(); title.text = "TẠO ĐƠN CÙNG NHÂN VIÊN"; title.font = UIFont.preferredFont(forTextStyle: .caption1).requestWeight(.bold); title.textColor = .secondaryLabel
        content.addArrangedSubview(title)
        // Two-line names share rows (both tiles of a row are as tall: the
        // stack's fill alignment).
        let rowWidth = (view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width) - 40
        let tileFont = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: UIFont.systemFont(ofSize: 17, weight: .semibold), maximumPointSize: 22
        )
        let rows = RequestFormRules.pairedRows(directReports) { person in
            (person.fullName as NSString).size(withAttributes: [.font: tileFont]).width > (rowWidth - 8) / 2 - 24
        }
        for people in rows {
            let row = UIStackView(); row.axis = .horizontal; row.spacing = 8; row.distribution = .fillEqually
            for person in people {
                row.addArrangedSubview(tile(person.fullName, selected: selectedIDs.contains(person.id)) { [weak self] in self?.toggleManagedEmployee(person.id) })
            }
            if people.count == 1 { row.addArrangedSubview(UIView()) }
            content.addArrangedSubview(row)
        }
    }

    // MARK: By team (same rules as the SwiftUI `TeamRecipientList`)

    private func renderTeams(_ teams: [RecipientTeam<ManagedRequestEmployee>], people: [ManagedRequestEmployee]) {
        let chosen = people.filter { selectedIDs.contains($0.id) }.count
        countLabel.text = chosen == 0 ? "\(people.count) người · \(teams.count) nhóm" : "Đã chọn \(chosen)/\(people.count) người"
        countLabel.textColor = chosen == 0 ? .secondaryLabel : .systemGreen
        let searching = !RequestFormRules.searchKey(query).isEmpty
        let rows: [RecipientRow<ManagedRequestEmployee>] = searching
            ? RequestFormRules.searchRecipients(people, query: query).map {
                RecipientRow(kind: .person, person: $0, depth: 0, ids: [$0.id])
            }
            : RequestFormRules.recipientRows(teams, expanded: expanded)
        guard !rows.isEmpty else {
            let none = UILabel(); none.text = "Không tìm thấy nhân viên phù hợp."
            none.font = UIFont.preferredFont(forTextStyle: .footnote); none.textColor = .secondaryLabel
            content.addArrangedSubview(none)
            return
        }
        let list = UIStackView()
        list.axis = .vertical
        list.backgroundColor = .secondarySystemGroupedBackground
        list.layer.cornerRadius = 12
        list.clipsToBounds = true
        for (index, row) in rows.enumerated() {
            if index > 0 {
                let line = UIView(); line.backgroundColor = .separator
                line.heightAnchor.constraint(equalToConstant: 1 / max(UIScreen.main.scale, 1)).isActive = true
                list.addArrangedSubview(line)
            }
            switch row.kind {
            case .group: list.addArrangedSubview(groupRow(row))
            case .onlySelf:
                list.addArrangedSubview(personRow(
                    row.person, depth: row.depth,
                    title: "Chỉ chọn \(RequestFormRules.givenName(row.person.fullName))", caption: nil, faint: true
                ))
            case .person:
                list.addArrangedSubview(personRow(
                    row.person, depth: row.depth,
                    title: row.person.fullName.isEmpty ? row.person.employeeCode : row.person.fullName,
                    caption: RequestFormRules.personCaption(row.person, in: people, searching: searching), faint: false
                ))
            }
        }
        content.addArrangedSubview(list)
    }

    private func groupRow(_ row: RecipientRow<ManagedRequestEmployee>) -> UIView {
        let ids = row.ids
        let state = RequestFormRules.teamSelection(ids, selected: selectedIDs)
        let picked = ids.filter(selectedIDs.contains).count
        let open = expanded.contains(row.person.id)
        let id = row.person.id
        var config = UIButton.Configuration.plain()
        config.title = row.person.fullName
        config.subtitle = RequestFormRules.groupSubtitle(row.person, count: ids.count, picked: picked, state: state)
        config.image = UIImage(systemName: open ? "chevron.up" : "chevron.down")
        config.imagePlacement = .trailing
        config.imagePadding = 8
        config.titleAlignment = .leading
        config.baseForegroundColor = .label
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 12)
        let opener = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            if open { self.expanded.remove(id) } else { self.expanded.insert(id) }
            self.render()
        })
        opener.contentHorizontalAlignment = .leading
        opener.accessibilityIdentifier = "team-header"
        let tickButton = UIButton(type: .system)
        tickButton.setImage(tickImage(state), for: .normal)
        tickButton.tintColor = state == .none ? .secondaryLabel : .systemGreen
        tickButton.accessibilityLabel = "Chọn cả nhóm \(row.person.fullName)"
        tickButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        tickButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let result = RequestFormRules.toggleTeam(
                ids, employees: self.employees, selected: self.selectedIDs,
                hasChosenManagedEmployee: self.hasChosenManagedEmployee
            )
            self.selectedIDs = result.selected
            self.hasChosenManagedEmployee = result.hasChosenManagedEmployee
            self.render()
        }, for: .primaryActionTriggered)
        let stack = UIStackView(arrangedSubviews: [guides(row.depth), tickButton, opener])
        stack.axis = .horizontal
        stack.backgroundColor = state == .none ? .clear : UIColor.systemGreen.withAlphaComponent(0.10)
        stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        return stack
    }

    private func personRow(_ person: ManagedRequestEmployee, depth: Int, title: String, caption: String?, faint: Bool) -> UIView {
        let on = selectedIDs.contains(person.id)
        var config = UIButton.Configuration.plain()
        config.title = title
        config.subtitle = caption
        config.image = tickImage(on ? .all : .none)
        config.imagePadding = 10
        config.titleAlignment = .leading
        config.baseForegroundColor = faint ? .secondaryLabel : .label
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 12)
        if faint {
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = UIFont.preferredFont(forTextStyle: .footnote)
                return attributes
            }
        }
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.toggleManagedEmployee(person.id) })
        button.contentHorizontalAlignment = .leading
        button.tintColor = on ? .systemGreen : .secondaryLabel
        let stack = UIStackView(arrangedSubviews: [guides(depth), button])
        stack.axis = .horizontal
        stack.backgroundColor = on ? UIColor.systemGreen.withAlphaComponent(0.14) : .clear
        stack.heightAnchor.constraint(greaterThanOrEqualToConstant: faint ? 38 : 44).isActive = true
        return stack
    }

    /// One thin line per level (who is below whom) without pushing names far right.
    private func guides(_ depth: Int) -> UIView {
        let levels = min(depth, 6)
        let container = UIView()
        container.widthAnchor.constraint(equalToConstant: CGFloat(levels) * 12).isActive = true
        for level in 0..<levels {
            let line = UIView()
            line.backgroundColor = UIColor.secondaryLabel.withAlphaComponent(0.3)
            line.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(line)
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 11 + CGFloat(level) * 12),
                line.widthAnchor.constraint(equalToConstant: 1),
                line.topAnchor.constraint(equalTo: container.topAnchor),
                line.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
        }
        return container
    }

    private func tickImage(_ state: TeamSelection) -> UIImage? {
        UIImage(systemName: state == .all ? "checkmark.circle.fill" : state == .some ? "minus.circle.fill" : "circle",
                withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3))
    }

    @objc private func searchChanged() {
        query = searchField.text ?? ""
        render()
    }

    private func tile(_ title: String, selected: Bool, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.title = title; config.titleAlignment = .leading
        config.titleLineBreakMode = .byWordWrapping
        config.baseForegroundColor = selected ? .systemGreen : .label
        config.background.backgroundColor = selected ? UIColor.systemGreen.withAlphaComponent(0.14) : .secondarySystemGroupedBackground
        config.background.strokeColor = selected ? UIColor.systemGreen.withAlphaComponent(0.65) : UIColor.separator.withAlphaComponent(0.25)
        config.background.strokeWidth = 1; config.background.cornerRadius = 12
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        button.titleLabel?.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: UIFont.systemFont(ofSize: 17, weight: .semibold),
            maximumPointSize: 22
        )
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 2
        button.titleLabel?.lineBreakMode = .byWordWrapping
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        return button
    }

    private func toggle(_ id: String) { if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }; render() }
    private func toggleManagedEmployee(_ id: String) {
        // Same rule as the iOS 18+ picker (`RequestFormRules.toggle`).
        let result = RequestFormRules.toggle(
            id, employees: employees, selected: selectedIDs, hasChosenManagedEmployee: hasChosenManagedEmployee
        )
        selectedIDs = result.selected
        hasChosenManagedEmployee = result.hasChosenManagedEmployee
        render()
    }
    @objc private func done() { completion(selectedIDs, hasChosenManagedEmployee); navigationController?.popViewController(animated: true) }
}

private extension UIFont {
    func requestWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: 0)
    }
}

// MARK: - "Loại đơn" (request kind) selector

extension EmployeeRequestKind {
    /// One line under the chosen kind's title (`RequestFormKind.pickerDescription`).
    var pickerDescription: String { form.pickerDescription }

    /// The "Loại đơn" sheet's groups for the kinds a form offers: Vắng mặt,
    /// Giờ công, Làm thêm (`RequestFormKind.offeredPickerGroups`).
    static func pickerGroups(offering kinds: [EmployeeRequestKind]) -> [RequestKindGroup<EmployeeRequestKind>] {
        RequestFormKind.offeredPickerGroups(kinds.map { $0.form }).map { group in
            RequestKindGroup(title: group.title, kinds: group.kinds.compactMap { EmployeeRequestKind(rawValue: $0.rawValue) })
        }
    }
}

/// "Loại đơn" on iOS 18+: only the chosen kind, on a card tinted in its
/// colour with a "Đổi" pill; a tap opens `RequestKindPickerSheet`. Replaces
/// the 9-tile grid (as Android's `RequestKindSelector`, 2026-12-04).
struct RequestKindCard: View {
    let kind: EmployeeRequestKind
    let action: () -> Void
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .caption) private var descriptionSize: CGFloat = 12
    @ScaledMetric(relativeTo: .footnote) private var pillTextSize: CGFloat = 13
    @ScaledMetric(relativeTo: .footnote) private var pillIconSize: CGFloat = 15

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(kind.color)
                    .frame(width: 42, height: 42)
                    .overlay {
                        Image(systemName: kind.icon)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title)
                        .font(.system(size: titleSize, weight: .heavy))
                        .foregroundStyle(AppTheme.text(kind.color, chipAlpha: 0.10))
                        .lineLimit(1)
                    // As many lines as it needs: on a small iPhone one line
                    // cut the text short ("Nghỉ phép, nghỉ việc riêng theo…"),
                    // and two were not enough with the largest text size.
                    Text(kind.pickerDescription)
                        .font(.system(size: descriptionSize))
                        .foregroundStyle(AppTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 12)
                .padding(.trailing, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: pillIconSize, weight: .semibold))
                    Text("Đổi")
                        .font(.system(size: pillTextSize, weight: .heavy))
                        .tracking(0.2)
                }
                .foregroundStyle(.white)
                .padding(.leading, 10)
                .padding(.trailing, 13)
                .frame(minHeight: 34)
                .background {
                    Capsule()
                        .fill(kind.color)
                        .shadow(color: .black.opacity(0.18), radius: 3, x: 0, y: 1.5)
                }
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background {
                // The kind's colour at 10% over the field surface (opaque).
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(AppTheme.card)
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(kind.color.opacity(0.10))
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(kind.color.opacity(0.38), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .animation(.easeOut(duration: 0.14), value: kind)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loại đơn: \(kind.title). Chạm để đổi loại đơn")
        .accessibilityAddTraits(.isButton)
    }
}

private struct RequestKindSheetHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// "Chọn loại đơn": every offered kind in three groups of three tiles. A tap
/// changes the form's kind at once, then closes the sheet (the form does not
/// wait for the slide); the chosen kind only closes it. The sheet is as tall
/// as its tiles and scrolls at large text sizes.
struct RequestKindPickerSheet: View {
    let kinds: [EmployeeRequestKind]
    let selected: EmployeeRequestKind
    let choose: (EmployeeRequestKind) -> Void
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .title3) private var headingSize: CGFloat = 19
    @ScaledMetric(relativeTo: .footnote) private var chosenSize: CGFloat = 13
    @ScaledMetric(relativeTo: .caption2) private var groupSize: CGFloat = 11
    @ScaledMetric(relativeTo: .caption) private var tileTitleSize: CGFloat = 12
    /// Measured content height (a first guess until measured).
    @State private var fittedHeight: CGFloat = 470
    @State private var detent = PresentationDetent.height(470)

    private var groups: [RequestKindGroup<EmployeeRequestKind>] {
        EmployeeRequestKind.pickerGroups(offering: kinds)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    Text("Chọn loại đơn")
                        .font(.system(size: headingSize, weight: .heavy))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    Text(selected.title)
                        .font(.system(size: chosenSize, weight: .bold))
                        .foregroundStyle(AppTheme.text(selected.color))
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(group.title.uppercased())
                            .font(.system(size: groupSize, weight: .bold))
                            .tracking(0.7)
                            .foregroundStyle(AppTheme.muted)
                            .padding(.leading, 2)
                            .accessibilityAddTraits(.isHeader)
                        VStack(spacing: 8) {
                            ForEach(group.rows, id: \.self) { kinds in
                                HStack(spacing: 8) {
                                    ForEach(kinds) { item in tile(item) }
                                    // A short group keeps the tiles a third wide.
                                    ForEach(0..<max(0, group.rowLength - kinds.count), id: \.self) { _ in
                                        Color.clear.frame(maxWidth: .infinity)
                                    }
                                }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 22)
            .padding(.bottom, 20)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: RequestKindSheetHeightKey.self, value: proxy.size.height)
                }
            }
        }
        .background(AppTheme.ink.ignoresSafeArea())
        .onPreferenceChange(RequestKindSheetHeightKey.self) { height in
            guard height > 0 else { return }
            let measured = ceil(height)
            guard abs(measured - fittedHeight) > 1 else { return }
            let followsContent = detent != .large
            fittedHeight = measured
            if followsContent { detent = .height(measured) }
        }
        // As the composer (a sheet does not always inherit it).
        .dynamicTypeSize(.xSmall ... .accessibility1)
        .presentationDetents([.height(fittedHeight), .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationScrollsFirst()
        .presentationBackgroundIfAvailable(AppTheme.ink)
    }

    private func tile(_ item: EmployeeRequestKind) -> some View {
        let isSelected = item == selected
        return Button {
            // The form changes first; the sheet slides away over it.
            if !isSelected { choose(item) }
            dismiss()
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? item.color : item.color.opacity(0.14))
                    .frame(width: 36, height: 36)
                    .overlay {
                        Image(systemName: item.icon)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white : item.color)
                    }
                Text(item.title)
                    .font(.system(size: tileTitleSize, weight: isSelected ? .heavy : .semibold))
                    .foregroundStyle(isSelected ? AppTheme.text(item.color, chipAlpha: 0.14) : Color.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .top)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AppTheme.card)
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(item.color.opacity(0.14))
                        }
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isSelected ? item.color.opacity(0.75) : Color(UIColor.opaqueSeparator).opacity(0.5),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            }
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(item.color)
                        .padding(5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title + (isSelected ? ", đang chọn" : ""))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

extension View {
    /// DEBUG screenshots (`RequestFormPreview`, the `kinds` shots): open the
    /// "Loại đơn" sheet and pick a kind as the taps would. Release: nothing.
    @ViewBuilder
    func requestKindPreviewHooks(
        open: @escaping () -> Void, pick: @escaping (EmployeeRequestKind) -> Void, card: @escaping (Int?) -> Void
    ) -> some View {
        #if DEBUG
        self
            .onReceive(NotificationCenter.default.publisher(for: RequestFormPreview.openKindsNotification)) { _ in open() }
            .onReceive(NotificationCenter.default.publisher(for: RequestFormPreview.pickKindNotification)) { note in
                if let raw = note.object as? String, let kind = EmployeeRequestKind(rawValue: raw) { pick(kind) }
            }
            .onReceive(NotificationCenter.default.publisher(for: RequestFormPreview.cardNotification)) { note in card(note.object as? Int) }
        #else
        self
        #endif
    }
}

struct RequestComposer: View {
    /// Đi trễ, Về sớm and Làm thêm giờ last 5 minutes to 23 giờ 55 phút, in
    /// 5-minute steps: what Apple's time picker can show as hh:mm
    /// (`DurationClock`).
    // Rules shared with the iOS 17 UIKit composer (`App/Shared/RequestFormRules`).
    private static let durationRange = RequestFormRules.durationRange
    private static let durationStep = RequestFormRules.durationStep
    private static let topID = "request-form-top"

    @Environment(\.dismiss) private var dismiss
    // Only calls session methods and reads the shift times once: the form
    // must not redraw (while typing) on every session change.
    @Environment(\.sessionActions) private var sessionActions
    // Observes only the managed directory; the store's methods are called
    // through the session without subscribing to its other changes.
    @EnvironmentObject private var directory: ManagedDirectoryState
    private var requestStore: EmployeeRequestStore { session.requests }
    private var session: SessionStore { sessionActions.store }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var kind = EmployeeRequestKind.leave
    @State private var from = Date()
    @State private var to = VietnamTime.calendar.date(byAdding: .hour, value: 8, to: Date()) ?? Date()
    @State private var reason = ""
    @State private var attendanceDate = VietnamTime.calendar.startOfDay(for: Date())
    @State private var attendanceDay: AttendanceDay?
    @State private var destination = ""
    @State private var transport = "personal_vehicle"
    @State private var distanceKm = ""
    @State private var expense = ""
    // Not observed here (a class in @State): a meal tap redraws only
    // RequestMealButtons. As @State Bools every tap rebuilt this whole form,
    // date pickers included, so the button changed colour visibly late.
    @State private var meals = RequestMealChoice()
    /// Set once on the first meal change, for the unsaved-input check.
    @State private var mealsEdited = false
    @State private var durationMinutes = 30
    /// Nghỉ giữa ca (Làm chủ nhật, Làm ca đêm): the kind's default (1 giờ /
    /// Không nghỉ), or the template's own.
    @State private var breakMinutes = RequestFormRules.defaultBreakMinutes
    @FocusState private var reasonFocused: Bool
    @State private var leaveScheduleWasInitialized = false
    @FocusState private var focusedInput: RequestInputFocus?

    private enum RequestInputFocus: Hashable {
        case destination
        case distance
        case expense
    }
    /// Returns nil on success, otherwise the reason the server rejected it.
    let submit: PlatformRequestComposer.Submit
    @State private var isSubmitting = false
    @State private var submitError: String?
    /// Typed content when the form opened; once it changes, a swipe down no
    /// longer closes the form, so a stray drag cannot lose the text. Hủy is
    /// an explicit choice and always closes at once.
    @State private var initialInput: [String]?
    /// Set when the employee changes a date or time. The form also assigns
    /// `from`, `to` and `attendanceDate` itself, after it has appeared, from
    /// the attendance month and the shift schedule; those must not count as
    /// input, so only changes made through a picker binding set this.
    @State private var scheduleEdited = false
    /// A rejected request this form starts from; nil for a new request.
    let template: EmployeeRequest?
    /// The first attendance lookup must not replace the template's times.
    @State private var keepTemplateAttendanceTimes = false
    @State private var selectedRecipientIDs = Set<String>()
    @State private var recipientsInitialized = false
    @State private var showingRecipientPicker = false
    @State private var chosenApproverID: String?
    /// "Chọn loại đơn" (the sheet of every kind) is open.
    @State private var showingKindPicker = false
    /// "+": every request while there are several, else empty. The entry on
    /// screen (`activeDraft`) lives in the fields above; `cards` has it current.
    @State private var drafts: [RequestDraft] = []
    @State private var activeDraft = 0
    @State private var cardID = UUID()
    /// Set while a card with another kind comes on screen: it keeps its own
    /// values instead of that kind's defaults.
    @State private var restoringKind: EmployeeRequestKind?
    /// The day whose punches are being fetched: they belong to the card on
    /// screen, so the others wait for them.
    @State private var attendanceLoading: String?
    @State private var showingDiscard = false

    init(
        template: EmployeeRequest? = nil,
        submit: @escaping PlatformRequestComposer.Submit
    ) {
        self.template = template
        self.submit = submit
        guard let template else { return }
        let prefill = RequestReasonPrefill(
            reason: template.reason,
            kindTitle: template.kind.title,
            usesDuration: template.kind.form.usesDuration
        )
        _kind = State(initialValue: template.kind)
        _from = State(initialValue: template.from)
        _to = State(initialValue: template.to)
        _reason = State(initialValue: prefill.reason)
        _attendanceDate = State(initialValue: VietnamTime.calendar.startOfDay(for: template.from))
        _destination = State(initialValue: template.businessDestination ?? "")
        _transport = State(initialValue: template.businessTransport.flatMap { $0.isEmpty ? nil : $0 } ?? "personal_vehicle")
        _distanceKm = State(initialValue: template.businessDistanceKm.map(Self.plainNumber) ?? "")
        _meals = State(initialValue: RequestMealChoice(
            lunch: template.businessLunchMeal ?? false,
            dinner: template.businessDinnerMeal ?? false
        ))
        if let minutes = prefill.durationMinutes {
            _durationMinutes = State(initialValue: minutes)
        }
        _breakMinutes = State(initialValue: RequestFormRules.breakMinutes(fromTemplate: template.breakMinutes, kind: template.kind.form))
        // Keep the template's own times on the first render.
        _leaveScheduleWasInitialized = State(initialValue: true)
        _keepTemplateAttendanceTimes = State(initialValue: template.kind == .attendance)
    }

    /// 12 -> "12", 12.5 -> "12.5" for the numeric text fields.
    private static func plainNumber(_ value: Double) -> String {
        RequestFormRules.numberText(value)
    }
    private var usesCompactDateRows: Bool { dynamicTypeSize <= .large }
    private var usesDurationInput: Bool { kind.form.usesDuration }
    /// Pairs that belong together: whole-day absence (Xin nghỉ, Công tác),
    /// shift deviations (Đi trễ, Về sớm), extra work (Làm thêm giờ, Làm chủ
    /// nhật, Làm ca đêm), then Ra cổng and Xác nhận giờ công. Same order on
    /// Android and web.
    private var compactRequestKinds: [EmployeeRequestKind] {
        [.leave, .business, .late, .early, .overtime, .flexible, .sunday, .night, .gate, .attendance]
    }
    /// "30 phút", "2 giờ", "1 giờ 30 phút": shown, and sent at the head of
    /// the reason, where `RequestReasonPrefill` reads it back.
    private var durationDescription: String { DurationClock.title(minutes: durationMinutes) }
    /// "Không nghỉ", "1 giờ", "1 giờ 30 phút".
    private var breakDescription: String { RequestFormRules.breakTitle(minutes: breakMinutes) }
    private var workStartTime: String? { session.dashboard?.workStartTime }
    private var workEndTime: String? { session.dashboard?.workEndTime }
    private var recipientSummary: String {
        RequestFormRules.recipientSummary(
            employees: directory.employees, selected: selectedRecipientIDs,
            loaded: directory.loaded, initialized: recipientsInitialized
        )
    }

    private var offeredApprovers: [RequestApprover] {
        directory.approverChoices.offered(employees: directory.employees, selected: selectedRecipientIDs)
    }
    private var chosenApprover: RequestApprover? {
        let offered = offeredApprovers
        return offered.first { $0.id == chosenApproverID } ?? offered.first
    }

    private func initializeRecipientsIfNeeded() {
        guard directory.loaded, !recipientsInitialized else { return }
        let own = Set(directory.employees.filter(\.isSelf).map(\.id))
        selectedRecipientIDs = own
        for index in drafts.indices { drafts[index].recipients = own }
        recipientsInitialized = true
    }

    // MARK: Several requests

    private var currentDraft: RequestDraft {
        RequestDraft(
            id: cardID, kind: kind, from: from, to: to, day: from, reason: reason,
            attendanceDate: attendanceDate, attendanceDay: attendanceDay,
            destination: destination, transport: transport, distanceText: distanceKm,
            lunch: meals.lunch, dinner: meals.dinner, durationMinutes: durationMinutes, breakMinutes: breakMinutes,
            recipients: selectedRecipientIDs, approverID: chosenApproverID
        )
    }

    private var cards: [RequestDraft] {
        guard drafts.indices.contains(activeDraft) else { return [currentDraft] }
        var all = drafts
        all[activeDraft] = currentDraft
        return all
    }

    private var draftContext: RequestDraftContext {
        RequestDraftContext(session: session, loaded: directory.loaded, workStart: workStartTime, workEnd: workEndTime)
    }

    private var title: String {
        if drafts.count > 1 { return "Tạo \(drafts.count) đơn mới" }
        return template == nil ? "Tạo đơn mới" : "Tạo lại đơn"
    }

    private var cardsBar: some View {
        let all = cards
        return RequestCardsBar(
            cards: all, activeID: cardID, problems: draftContext.problems(of: all),
            enabled: !isSubmitting && attendanceLoading == nil,
            select: { index in
                if index != activeDraft, drafts.indices.contains(index) { openDraft(cards, index) }
            },
            remove: { index in
                var left = cards
                guard left.count > 1, left.indices.contains(index) else { return }
                left.remove(at: index)
                openDraft(left, index < activeDraft ? activeDraft - 1 : min(activeDraft, left.count - 1))
            },
            add: {
                let all = cards
                guard all.count < RequestFormRules.maxBundle else { return }
                openDraft(all + [currentDraft.copy()], all.count)
            }
        )
    }

    /// Puts one of the requests on screen.
    private func openDraft(_ all: [RequestDraft], _ index: Int) {
        let card = all[index]
        focusedInput = nil
        reasonFocused = false
        submitError = nil
        // The lookup of its day runs again only when the kind or day changes
        // (`.task(id:)`); it must keep the card's own times.
        keepTemplateAttendanceTimes = card.kind == .attendance && (kind != .attendance || attendanceDate != card.attendanceDate)
        restoringKind = card.kind == kind ? nil : card.kind
        leaveScheduleWasInitialized = card.kind == .leave
        drafts = all.count > 1 ? all : []
        activeDraft = index
        cardID = card.id
        kind = card.kind
        from = card.from
        to = card.to
        reason = card.reason
        attendanceDate = card.attendanceDate
        attendanceDay = card.attendanceDay
        destination = card.destination
        transport = card.transport
        distanceKm = card.distanceText
        meals.lunch = card.lunch
        meals.dinner = card.dinner
        durationMinutes = card.durationMinutes
        breakMinutes = card.breakMinutes
        selectedRecipientIDs = card.recipients
        chosenApproverID = card.approverID
    }

    /// The employee's usual shift on today's Sunday, or the next one.
    /// The defaults for a newly chosen kind (shared with the iOS 17 form).
    private func applyKindDefaults(_ newKind: EmployeeRequestKind, now: Date) {
        breakMinutes = RequestFormRules.defaultBreakMinutes(for: newKind.form)
        guard let defaults = RequestFormRules.defaults(
            for: newKind.form, now: now, currentStart: from,
            workStart: workStartTime, workEnd: workEndTime, calendar: VietnamTime.calendar
        ) else { return }
        from = defaults.start
        to = defaults.end
        if let minutes = defaults.durationMinutes { durationMinutes = minutes }
    }

    private func applyInitialLeaveSchedule() {
        guard kind == .leave, !leaveScheduleWasInitialized else { return }
        applyKindDefaults(.leave, now: Date())
        leaveScheduleWasInitialized = true
    }

    @ViewBuilder private func labeledNumberField(
        _ title: String,
        placeholder: String,
        text: Binding<String>,
        focus: RequestInputFocus,
        scrollID: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(AppTheme.muted)
            TextField(placeholder, text: text).keyboardType(.decimalPad)
                .focused($focusedInput, equals: focus)
                .padding(.horizontal, 14).frame(height: 48)
                .background(AppTheme.card).clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .id(scrollID)
    }

    /// A missing time is chosen like the booking's Bắt đầu: the whole card
    /// is a button opening Apple's popover with Apple's time wheels
    /// (`DatePopoverButton`).
    @ViewBuilder private func attendanceTimeCard(title: String, value: String?, missingPrompt: String, selection: Binding<Date>) -> some View {
        if value == nil {
            attendanceTimeCardFace(title: title, value: value, chosen: selection.wrappedValue)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .overlay(DatePopoverButton(
                    selection: selection,
                    accessibilityLabel: missingPrompt,
                    accessibilityValue: VietnamTime.clock.string(from: selection.wrappedValue)
                ))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            attendanceTimeCardFace(title: title, value: value, chosen: nil)
        }
    }

    private func attendanceTimeCardFace(title: String, value: String?, chosen: Date?) -> some View {
        let compact = dynamicTypeSize <= .large
        return VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(AppTheme.muted)
                Spacer(minLength: 4)
                if chosen != nil {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.muted)
                }
            }
            Text(attendanceTime(value))
                .font(compact ? .headline.weight(.bold) : .title3.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(value == nil ? AppTheme.red : .green)
            if let chosen {
                Label(VietnamTime.clock.string(from: chosen), systemImage: "clock")
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
            } else {
                Text("Đã ghi nhận").font(.caption).foregroundStyle(Color.green.opacity(0.8))
            }
        }
        .frame(maxWidth: .infinity, minHeight: compact ? (value == nil ? 88 : 76) : 106, alignment: .topLeading)
        .padding(compact ? 10 : 12)
        .background(AppTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func attendanceTime(_ value: String?) -> String {
        guard let value, let date = VietnamTime.date(fromISO8601: value) else { return "Thiếu" }
        return VietnamTime.clock.string(from: date)
    }

    private func scheduledAttendanceTime(_ time: String?, on date: Date, fallbackHour: Int, fallbackMinute: Int) -> Date {
        RequestFormRules.shiftTime(time, on: date, fallbackHour: fallbackHour, fallbackMinute: fallbackMinute, calendar: VietnamTime.calendar)
    }

    /// What still blocks "Gửi đơn", so a disabled button is never a riddle.
    /// Same rules and order as the iOS 17 form (`RequestDraftContext`).
    private var missingRequirement: String? {
        RequestFormRules.bundleWarning(draftContext.problems(of: cards))
    }

    private var canSubmit: Bool {
        missingRequirement == nil
    }

    private func send() {
        guard canSubmit && !isSubmitting else { return }
        let all = cards
        let context = draftContext
        isSubmitting = true
        submitError = nil
        Task {
            let error = await submit(all.map(context.body(of:)))
            isSubmitting = false
            if let error {
                // "Đơn 2: …": show that request.
                if let index = RequestFormRules.bundleIndex(inError: error), index != activeDraft, drafts.indices.contains(index) {
                    openDraft(cards, index)
                }
                submitError = error
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            }
        }
    }

    private var currentInput: [String] {
        [reason, destination, distanceKm, String(meals.lunch), String(meals.dinner)].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private var hasUnsavedInput: Bool {
        scheduleEdited || mealsEdited || !drafts.isEmpty || (initialInput.map { $0 != currentInput } ?? false)
    }

    /// `binding`, marking the schedule as edited when a picker changes it.
    /// Never use this for the form's own prefill: that writes to the state
    /// directly so it stays out of `hasUnsavedInput`.
    private func editedByEmployee(_ binding: Binding<Date>) -> Binding<Date> {
        Binding(
            get: { binding.wrappedValue },
            set: { newValue in
                markScheduleEdited(from: binding.wrappedValue, to: newValue)
                binding.wrappedValue = newValue
            }
        )
    }

    /// Compared to the minute: `from` starts as `Date()` with seconds that no
    /// hour-and-minute picker shows, so a picker handing back the same minute
    /// without them is not an edit. Every real change moves at least a minute.
    private func markScheduleEdited(from old: Date, to new: Date) {
        if !VietnamTime.calendar.isDate(old, equalTo: new, toGranularity: .minute) {
            scheduleEdited = true
        }
    }

    private var requestStartBinding: Binding<Date> {
        Binding(
            get: { from },
            set: { newValue in
                markScheduleEdited(from: from, to: newValue)
                updateRequestStart(newValue)
            }
        )
    }

    private var overtimeStartBinding: Binding<Date> {
        Binding(
            get: { from },
            set: { selected in
                markScheduleEdited(from: from, to: selected)
                let adjusted = RequestFormRules.overtimeAfterStartChange(previousStart: from, start: selected, end: to, minutes: durationMinutes)
                from = adjusted.start
                durationMinutes = adjusted.minutes
                to = adjusted.end
            }
        )
    }

    private var overtimeEndBinding: Binding<Date> {
        Binding(
            get: { to },
            set: { selected in
                markScheduleEdited(from: to, to: selected)
                let adjusted = RequestFormRules.overtimeAfterEndChange(start: from, end: selected, minutes: durationMinutes)
                from = adjusted.start
                durationMinutes = adjusted.minutes
                to = adjusted.end
            }
        )
    }

    private func updateRequestStart(_ selected: Date) {
        let calendar = VietnamTime.calendar
        let previousFrom = from
        let previousTo = to

        guard !calendar.isDate(selected, inSameDayAs: previousFrom) else {
            from = selected
            if to < selected {
                to = calendar.date(byAdding: .hour, value: 1, to: selected) ?? selected
            }
            return
        }

        // A new start date creates a same-day request by default. Preserve the
        // chosen start/end clock times rather than adopting a picker or shift
        // default while the user changes only the calendar date.
        let day = calendar.startOfDay(for: selected)
        let startTime = calendar.dateComponents([.hour, .minute, .second], from: previousFrom)
        let endTime = calendar.dateComponents([.hour, .minute, .second], from: previousTo)
        from = calendar.date(byAdding: startTime, to: day) ?? selected
        to = calendar.date(byAdding: endTime, to: day) ?? selected
    }

    private func requestTimeRange(title: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            composerLabel(title, icon: icon)
            VStack(spacing: 10) {
                dateRow("Bắt đầu", selection: requestStartBinding)
                dateRow("Kết thúc", selection: editedByEmployee($to), range: from...)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(AppTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    /// Làm ca đêm: a new start keeps the length, so the end moves with it
    /// and stays on the next morning (as on Android).
    private var nightStartBinding: Binding<Date> {
        Binding(
            get: { from },
            set: { selected in
                markScheduleEdited(from: from, to: selected)
                let end = RequestFormRules.nightEndAfterStartChange(previousStart: from, previousEnd: to, start: selected)
                from = selected
                to = end
            }
        )
    }

    private func nightTimeRange() -> some View {
        VStack(alignment: .leading, spacing: 12) {
            composerLabel("Thời gian làm ca đêm", icon: "calendar.badge.clock")
            VStack(spacing: 10) {
                dateRow("Bắt đầu", selection: nightStartBinding)
                dateRow("Kết thúc", selection: editedByEmployee($to), range: from...)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(AppTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func overtimeTimeRange() -> some View {
        VStack(alignment: .leading, spacing: 12) {
            composerLabel("Thời gian tăng ca", icon: "calendar.badge.clock")
            VStack(spacing: 10) {
                dateRow("Bắt đầu", selection: overtimeStartBinding, minuteInterval: Self.durationStep)
                dateRow("Kết thúc", selection: overtimeEndBinding, minuteInterval: Self.durationStep)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(AppTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 7) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(AppTheme.red.opacity(0.16))
                            Image(systemName: "doc.badge.plus")
                                .font(.system(size: 25, weight: .semibold))
                                .foregroundStyle(AppTheme.red)
                        }
                        .frame(width: 52, height: 52)

                        Text(title)
                            .font(.title.bold())
                    }
                    .id(Self.topID)

                    cardsBar

                    // Only for someone who may create requests for others.
                    if RequestFormRules.offersOtherRecipients(employees: directory.employees, loaded: directory.loaded) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Tạo đơn cho", systemImage: "person.2.fill")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.primary)
                        Button { showingRecipientPicker = true } label: {
                            HStack(spacing: 10) {
                                Text(recipientSummary)
                                    .font(.body.weight(.semibold))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.down")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(AppTheme.muted)
                            }
                            .padding(.horizontal, 14)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(AppTheme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .sheet(isPresented: $showingRecipientPicker) {
                            RequestRecipientsPickerSheet(
                                store: requestStore,
                                token: session.token,
                                selectedIDs: $selectedRecipientIDs
                            )
                        }
                        if let note = RequestFormRules.groupRoutingNote(
                            employees: directory.employees, selected: selectedRecipientIDs, loaded: directory.loaded
                        ) {
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(AppTheme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        composerLabel("Loại đơn", icon: "square.grid.2x2")
                        // Only the chosen kind; "Đổi" opens every kind.
                        RequestKindCard(kind: kind) { showingKindPicker = true }
                            .sheet(isPresented: $showingKindPicker) {
                                RequestKindPickerSheet(kinds: compactRequestKinds, selected: kind) { kind = $0 }
                            }
                    }

                    if kind == .attendance {
                        VStack(alignment: .leading, spacing: 12) {
                            composerLabel("Ngày đối chiếu", icon: "calendar.badge.clock")
                            DatePopoverField(
                                selection: editedByEmployee($attendanceDate),
                                mode: .date,
                                accessibilityLabel: "Ngày chấm công"
                            )
                            if let day = attendanceDay {
                                if dynamicTypeSize.isAccessibilitySize {
                                    VStack(spacing: 10) {
                                        attendanceTimeCard(title: "GIỜ VÀO", value: day.checkIn, missingPrompt: "Bổ sung giờ vào", selection: editedByEmployee($from))
                                        attendanceTimeCard(title: "GIỜ RA", value: day.checkOut, missingPrompt: "Bổ sung giờ ra", selection: editedByEmployee($to))
                                    }
                                } else {
                                    HStack(spacing: 10) {
                                        attendanceTimeCard(title: "GIỜ VÀO", value: day.checkIn, missingPrompt: "Bổ sung giờ vào", selection: editedByEmployee($from))
                                        attendanceTimeCard(title: "GIỜ RA", value: day.checkOut, missingPrompt: "Bổ sung giờ ra", selection: editedByEmployee($to))
                                    }
                                }
                            } else {
                                // DatePopoverField, as the other date and
                                // time fields.
                                if dynamicTypeSize.isAccessibilitySize {
                                    VStack(alignment: .leading, spacing: 10) {
                                        CompactDateRow(label: "Giờ vào") {
                                            DatePopoverField(selection: editedByEmployee($from), mode: .time, accessibilityLabel: "Giờ vào")
                                        }
                                        CompactDateRow(label: "Giờ ra") {
                                            DatePopoverField(selection: editedByEmployee($to), mode: .time, accessibilityLabel: "Giờ ra")
                                        }
                                    }
                                } else {
                                    HStack {
                                        DatePopoverField(selection: editedByEmployee($from), mode: .time, accessibilityLabel: "Giờ vào")
                                            .fixedSize()
                                        DatePopoverField(selection: editedByEmployee($to), mode: .time, accessibilityLabel: "Giờ ra")
                                            .fixedSize()
                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                        }
                    }
                    if kind == .business {
                        requestTimeRange(title: "Thời gian công tác", icon: "calendar.badge.clock")
                        VStack(alignment: .leading, spacing: 14) {
                            composerLabel("Thông tin công tác", icon: "airplane")
                            VStack(alignment: .leading, spacing: 6) {
                                Text("NƠI ĐẾN").font(.caption.weight(.semibold)).foregroundStyle(AppTheme.muted)
                                TextField("Nhập địa điểm công tác", text: $destination)
                                    .textInputAutocapitalization(.sentences)
                                    .focused($focusedInput, equals: .destination)
                                    .padding(.horizontal, 14).frame(height: 48)
                                    .background(AppTheme.card).clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                            .id("request-destination")
                            VStack(alignment: .leading, spacing: 8) {
                                Text("PHƯƠNG TIỆN").font(.caption.weight(.semibold)).foregroundStyle(AppTheme.muted)
                                Picker("Phương tiện", selection: $transport) {
                                    Text("Xe cá nhân").tag("personal_vehicle")
                                    Text("Grab").tag("grab")
                                    Text("Xe công ty").tag("company_vehicle")
                                }
                                .pickerStyle(.segmented)
                            }
                            if transport == "personal_vehicle" {
                                labeledNumberField(
                                    "Số km",
                                    placeholder: "Nhập số km",
                                    text: $distanceKm,
                                    focus: .distance,
                                    scrollID: "request-distance"
                                )
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                Text("SUẤT ĂN").font(.caption.weight(.semibold)).foregroundStyle(AppTheme.muted)
                                RequestMealButtons(meals: meals) {
                                    if !mealsEdited { mealsEdited = true }
                                }
                            }
                        }
                    }
                    if kind == .gate {
                        requestTimeRange(title: "Thời gian ra cổng", icon: "calendar.badge.clock")
                    }
                    if kind == .sunday {
                        requestTimeRange(title: "Thời gian làm chủ nhật", icon: "calendar.badge.clock")
                        // Under Bắt đầu / Kết thúc, on Thời lượng's wheels.
                        VStack(alignment: .leading, spacing: 12) {
                            composerLabel("Nghỉ giữa ca", icon: "cup.and.saucer")
                            breakTile
                        }
                    }
                    if kind == .night {
                        nightTimeRange()
                        // As Làm chủ nhật's, from "Không nghỉ".
                        VStack(alignment: .leading, spacing: 12) {
                            composerLabel("Nghỉ giữa ca", icon: "cup.and.saucer")
                            breakTile
                        }
                    }
                    if kind == .leave {
                        requestTimeRange(title: "Thời gian xin nghỉ", icon: "calendar.badge.clock")
                    }

                    if kind.form.isOvertimeRange {
                        overtimeTimeRange()
                    }

                    if kind == .late || kind == .early {
                        VStack(alignment: .leading, spacing: 12) {
                            composerLabel(kind == .late ? "Ngày đi trễ" : "Ngày về sớm", icon: "calendar")
                            DatePopoverField(
                                selection: editedByEmployee($from),
                                mode: .date,
                                accessibilityLabel: "Ngày xảy ra"
                            )
                        }
                    }

                    if usesDurationInput {
                        VStack(alignment: .leading, spacing: 12) {
                            composerLabel("Thời lượng", icon: "timer")
                            durationTile
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        composerLabel("Nội dung đơn", icon: "text.alignleft")
                        ZStack(alignment: .topLeading) {
                            if reason.isEmpty {
                                Text("Mô tả lý do và thông tin cần người duyệt lưu ý")
                                    .font(.body)
                                    .foregroundStyle(AppTheme.muted.opacity(0.72))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 17)
                                    .allowsHitTesting(false)
                            }
                            // A UIViewRepresentable that writes height back to
                            // SwiftUI during updateUIView forms a layout/state
                            // feedback loop while this iOS 17 sheet is presented.
                            // Native TextEditor owns its own layout and scrolling.
                            TextEditor(text: $reason)
                                .focused($reasonFocused)
                                .font(.body)
                                .scrollContentBackground(.hidden)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .frame(minHeight: 150, maxHeight: 260)
                        }
                        .background(AppTheme.card)
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(reasonFocused ? AppTheme.red.opacity(0.78) : AppTheme.fieldBorder, lineWidth: 1)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .id("request-reason-editor")

                    }
                    .id("request-reason")
                    if let chosenApprover {
                        VStack(alignment: .leading, spacing: 12) {
                            composerLabel("Người duyệt đơn", icon: "person.crop.circle.badge.checkmark")
                            RequestApproverMenu(approvers: offeredApprovers, chosen: chosenApprover) { chosenApproverID = $0 }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                // The submit footer already reserves its own safe-area
                // space. Extra 120pt padding made a large empty strip
                // after the last input when the form was scrolled.
                .padding(.bottom, 16)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onValueChange(of: focusedInput) { _, field in
                    guard field != nil else { return }
                    keepActiveInputVisible(using: proxy)
                }
                .onValueChange(of: reasonFocused) { _, focused in
                    guard focused else { return }
                    keepActiveInputVisible(using: proxy)
                }
                // iOS 18 reports focus before it applies the keyboard inset.
                // Re-run the non-animated scroll after that inset changes.
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { _ in
                    guard focusedInput != nil || reasonFocused else { return }
                    keepActiveInputVisible(using: proxy)
                }
                // Another request ("+", a chip) starts at its top.
                .onValueChange(of: cardID) { _, _ in proxy.scrollTo(Self.topID, anchor: .top) }
            }
            .background(AppTheme.ink.ignoresSafeArea())
            .dynamicTypeSize(.xSmall ... .accessibility1)
            .onAppear {
                applyInitialLeaveSchedule()
                // iOS 18+ SwiftUI: hydrate before the first async request.
                // The old snapshot stays visible until an Admin-scoped
                // change/reconnect confirms different recipients.
                requestStore.restoreManagedDirectoryCache(employeeCode: session.profile?.employeeCode)
                initializeRecipientsIfNeeded()
            }
            .task { await requestStore.loadApproverChoices(session.token) }
            .task {
                await requestStore.loadManagedEmployees(session.token, employeeCode: session.profile?.employeeCode)
                initializeRecipientsIfNeeded()
            }
            .onValueChange(of: directory.loaded) { _, loaded in
                if loaded { initializeRecipientsIfNeeded() }
            }
            .onValueChange(of: kind) { _, nextKind in
                if nextKind == .leave {
                    applyInitialLeaveSchedule()
                } else {
                    leaveScheduleWasInitialized = false
                }
            }
            .task(id: kind.rawValue + String(attendanceDate.timeIntervalSince1970)) {
                guard kind == .attendance else { return }
                #if DEBUG
                if let preview = RequestFormPreview.attendance {
                    let previewKey = VietnamTime.dayKey.string(from: attendanceDate)
                    attendanceDay = preview.days.first { $0.date == previewKey }
                    from = attendanceDay?.checkIn.flatMap(VietnamTime.date(fromISO8601:))
                        ?? scheduledAttendanceTime(preview.startTime, on: attendanceDate, fallbackHour: 7, fallbackMinute: 30)
                    to = scheduledAttendanceTime(preview.endTime, on: attendanceDate, fallbackHour: 16, fallbackMinute: 30)
                    return
                }
                #endif
                guard let token = session.token else { return }
                let month = VietnamTime.monthKey.string(from: attendanceDate)
                let selectedKey = VietnamTime.dayKey.string(from: attendanceDate)
                // A resubmitted request keeps its own times for this first
                // lookup (cached and network); later day changes fill as usual.
                let keepTimes = keepTemplateAttendanceTimes
                keepTemplateAttendanceTimes = false

                func apply(_ data: AttendanceMonth) {
                    attendanceDay = data.days.first { $0.date == selectedKey }
                    guard !keepTimes else { return }
                    let scheduleStart = attendanceDay?.startTime ?? data.startTime
                    let scheduleEnd = attendanceDay?.endTime ?? data.endTime
                    from = attendanceDay?.checkIn.flatMap(VietnamTime.date(fromISO8601:))
                        ?? scheduledAttendanceTime(scheduleStart, on: attendanceDate, fallbackHour: 7, fallbackMinute: 30)
                    to = attendanceDay?.checkOut.flatMap(VietnamTime.date(fromISO8601:))
                        ?? scheduledAttendanceTime(scheduleEnd, on: attendanceDate, fallbackHour: 16, fallbackMinute: 30)
                }

                if let cached = session.cachedAttendanceMonth(month) {
                    apply(cached)
                } else {
                    attendanceDay = nil
                }

                guard session.shouldRevalidateAttendanceMonth(month) else { return }
                attendanceLoading = selectedKey
                let refreshed = try? await session.loadAttendanceMonth(month, token: token)
                if attendanceLoading == selectedKey { attendanceLoading = nil }
                // Another kind or day meanwhile: these times are not for it.
                if let refreshed, !Task.isCancelled { apply(refreshed) }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Hủy") {
                        if drafts.count > 1 { showingDiscard = true } else { dismiss() }
                    }
                    .foregroundStyle(AppTheme.muted)
                }
            }
            .alert("Bỏ \(drafts.count) đơn đang soạn?", isPresented: $showingDiscard) {
                Button("Soạn tiếp", role: .cancel) {}
                Button("Bỏ đơn", role: .destructive) { dismiss() }
            } message: {
                Text("Các đơn này chưa được gửi.")
            }
            .onAppear {
                if initialInput == nil { initialInput = currentInput }
                #if DEBUG
                // Screenshots: the preview type, as if tapped.
                if template == nil, let previewKind = RequestFormPreview.kind, kind != previewKind { kind = previewKind }
                #endif
            }
            .interactiveDismissDisabled(hasUnsavedInput || isSubmitting)
            .safeAreaInset(edge: .bottom) {
                // Match the meeting-booking confirmation footer: validation
                // and server errors share one visible warning immediately
                // above Gửi đơn, inside the same rounded frosted card.
                VStack(spacing: 8) {
                    if !isSubmitting, let warning = submitError ?? missingRequirement {
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                Color(uiColor: .secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .stroke(Color(uiColor: .separator).opacity(0.40), lineWidth: 0.75)
                            }
                    }

                    Button {
                        send()
                    } label: {
                        HStack(spacing: 10) {
                            if isSubmitting {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "paperplane.fill")
                            }
                            Text(isSubmitting ? "Đang gửi…" : drafts.count > 1 ? "Gửi \(drafts.count) đơn" : "Gửi đơn")
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                    }
                    // Apple's prominent button (it was a drawn red rectangle
                    // with a shadow); disabled, the system dims it.
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.roundedRectangle(radius: 17))
                    .controlSize(.large)
                    .tint(AppTheme.red)
                    .disabled(!canSubmit || isSubmitting)
                }
                .padding(8)
                .background {
                    RoundedRectangle(cornerRadius: 25, style: .continuous)
                        .fill(.regularMaterial)
                        .overlay {
                            RoundedRectangle(cornerRadius: 25, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                        }
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 8)
            }
            .onValueChange(of: from) { oldValue, newValue in
                // Làm thêm giờ and Làm ca đêm move their end themselves.
                guard !kind.form.isOvertimeRange, kind != .night else { return }
                if to < newValue {
                    to = newValue.addingTimeInterval(max(to.timeIntervalSince(oldValue), 60 * 60))
                }
            }
            .onValueChange(of: kind) { _, newKind in
                if restoringKind == newKind {
                    restoringKind = nil
                    return
                }
                // Xin nghỉ is set by applyInitialLeaveSchedule (once per switch).
                guard newKind != .leave else { return }
                applyKindDefaults(newKind, now: Date())
            }
            .requestKindPreviewHooks(open: { showingKindPicker = true }, pick: { picked in
                // As a tap on a tile: the kind first, then the sheet closes.
                if picked != kind { kind = picked }
                showingKindPicker = false
            }, card: { index in
                if let index { openDraft(cards, index) } else { openDraft(cards + [currentDraft.copy()], cards.count) }
            })
        }
        // Pickers show and select Vietnam time on any device time zone;
        // requests are sent as instants, so the server receives the time the
        // employee meant.
        .environment(\.timeZone, VietnamTime.timeZone)
        .environment(\.calendar, VietnamTime.calendar)
    }

    private func keepActiveInputVisible(using proxy: ScrollViewProxy) {
        let target: String?
        if reasonFocused {
            target = "request-reason-editor"
        } else {
            switch focusedInput {
            case .some(.destination): target = "request-destination"
            case .some(.distance): target = "request-distance"
            case .some(.expense): target = "request-expense"
            case .none: target = nil
            }
        }
        guard let target else { return }

        DispatchQueue.main.async {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo(target, anchor: .bottom)
            }
        }
    }

    private func composerLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.primary)
    }

    /// One row per moment: the label, then the date and time at full width
    /// ("08:00  18 thg 10, 2026"). Only the label adapts to the room left
    /// beside it. At accessibility text sizes the label goes over the value.
    @ViewBuilder
    private func dateRow(
        _ title: String,
        selection: Binding<Date>,
        range: PartialRangeFrom<Date>? = nil,
        minuteInterval: Int = 1
    ) -> some View {
        // Beside the picker only when the whole title fits there: on the
        // narrowest phones it was cut to "Bắt…" / "Kết th…".
        if usesCompactDateRows {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    requestDateLabel(title, besidePicker: true)
                        .fixedSize()
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    dateTimePicker(title, selection: selection, range: range, minuteInterval: minuteInterval)
                        .fixedSize()
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                stackedDateRow(title, selection: selection, range: range, minuteInterval: minuteInterval)
            }
        } else {
            stackedDateRow(title, selection: selection, range: range, minuteInterval: minuteInterval)
        }
    }

    /// The title above the picker.
    private func stackedDateRow(
        _ title: String,
        selection: Binding<Date>,
        range: PartialRangeFrom<Date>?,
        minuteInterval: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            requestDateLabel(title)
            dateTimePicker(title, selection: selection, range: range, minuteInterval: minuteInterval)
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
    }

    /// The icon beside the title, the same way in both rows. Beside the
    /// picker it is set one size smaller, so "Kết thúc", the longer title,
    /// fits as "Bắt đầu" does (02708ca chose a layout per row and drew
    /// "Kết thúc" as a small title under its icon). It shrinks a little,
    /// never wraps, on the narrowest phones.
    private func requestDateLabel(_ title: String, besidePicker: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: title == "Bắt đầu" ? "arrow.right.circle.fill" : "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
            Text(title)
                .font(besidePicker ? .subheadline.weight(.semibold) : .body.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(title == "Bắt đầu" ? AppTheme.red : Color.green)
    }

    /// The date and time, opening Apple's popover with its wheels
    /// (`DatePopoverField`). UIKit presents it: a SwiftUI `.popover` inside
    /// this sheet closed the whole composer when tapped (seen on iOS 27).
    private func dateTimePicker(
        _ title: String,
        selection: Binding<Date>,
        range: PartialRangeFrom<Date>?,
        minuteInterval: Int
    ) -> some View {
        DatePopoverField(
            selection: selection,
            mode: .dateAndTime,
            minuteInterval: minuteInterval,
            minimum: range?.lowerBound,
            accessibilityLabel: title
        )
    }

    /// The duration as the booking's Thời lượng: icon and chevron, caption,
    /// bold value, the whole tile a button opening Apple's popover with
    /// Apple's time wheels (`DatePopoverButton`). Their hours and minutes
    /// are the length: 01:30 is 1 giờ 30 phút.
    private var durationTile: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Image(systemName: "timer")
                    .foregroundStyle(kind.color)
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.muted)
            }
            Text("Thời lượng")
                .font(.caption)
                .foregroundStyle(AppTheme.muted)
            Text(durationDescription)
                .font(.headline.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay(DatePopoverButton(
            selection: durationClock,
            minuteInterval: Self.durationStep,
            minimum: DurationClock.date(forMinutes: Self.durationRange.lowerBound, calendar: VietnamTime.calendar),
            maximum: DurationClock.date(forMinutes: Self.durationRange.upperBound, calendar: VietnamTime.calendar),
            accessibilityLabel: "Thời lượng",
            accessibilityValue: durationDescription
        ))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// `durationMinutes` as the time Apple's time wheels show ("01:30").
    private var durationClock: Binding<Date> {
        Binding(
            get: { DurationClock.date(forMinutes: durationMinutes, calendar: VietnamTime.calendar) },
            set: {
                durationMinutes = DurationClock.minutes(
                    from: $0,
                    step: Self.durationStep,
                    range: Self.durationRange,
                    calendar: VietnamTime.calendar
                )
                if kind.form.isOvertimeRange {
                    to = from.addingTimeInterval(TimeInterval(durationMinutes * 60))
                }
            }
        )
    }

    /// Nghỉ giữa ca as Thời lượng's tile and wheels (`DurationClock`, 5-minute
    /// steps), from 00:00, shown as "Không nghỉ".
    private var breakTile: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Image(systemName: "cup.and.saucer")
                    .foregroundStyle(kind.color)
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.muted)
            }
            Text("Nghỉ giữa ca")
                .font(.caption)
                .foregroundStyle(AppTheme.muted)
            Text(breakDescription)
                .font(.headline.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay(DatePopoverButton(
            selection: breakClock,
            minuteInterval: RequestFormRules.breakStep,
            minimum: DurationClock.date(forMinutes: RequestFormRules.breakRange.lowerBound, calendar: VietnamTime.calendar),
            maximum: DurationClock.date(forMinutes: RequestFormRules.breakRange.upperBound, calendar: VietnamTime.calendar),
            accessibilityLabel: "Nghỉ giữa ca",
            accessibilityValue: breakDescription
        ))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// `breakMinutes` as the time the wheels show ("01:00").
    private var breakClock: Binding<Date> {
        Binding(
            get: { DurationClock.date(forMinutes: breakMinutes, calendar: VietnamTime.calendar) },
            set: {
                let minutes = DurationClock.minutes(
                    from: $0,
                    step: RequestFormRules.breakStep,
                    range: RequestFormRules.breakRange,
                    calendar: VietnamTime.calendar
                )
                if minutes != breakMinutes { scheduleEdited = true }
                breakMinutes = minutes
            }
        )
    }
}

#if DEBUG
// MARK: - Request form screenshots (DEBUG only)

extension EmployeeRequestStore {
    /// Made-up lists for `RequestFormPreview`; nothing is cached or sent.
    func showMadeUp(requests: [EmployeeRequest], approvals: [EmployeeRequest]) {
        self.requests = requests
        self.approvals = approvals
        rebuildIndex()
        lastLoadedAt = Date()
    }
}

/// Screenshots of "Tạo đơn mới" for every request type on iOS 16, 17 and 27
/// (.github/workflows/ios-request-forms.yml). Launch argument
/// `-UITestRequestFormPreview <kind>` opens the form as the app does, with
/// that type chosen and made-up attendance (no sign-in, no network). The CI
/// job and the app take turns through marker files in Documents/form-shot:
/// the app writes `ready-N` when page N is on screen, the job takes the
/// screenshot and writes `next-N`, the app scrolls one page; `done` at the
/// end. Nothing is ever sent: the submit callback refuses.
/// `sunday-break` opens Làm chủ nhật and shoots its Nghỉ giữa ca field
/// closed, then with its wheels open; `night-start` does the same with Làm
/// ca đêm's Bắt đầu time. `leave-kinds` shoots "Loại đơn": the card, the
/// open "Chọn loại đơn" sheet, then the card after Làm chủ nhật is picked.
/// `leave-several` taps "+" twice and goes back to the first request;
/// `leave-decide` opens the approver's sheet with three made-up requests
/// sent together, `leave-result` their creator's detail once decided;
/// `leave-decideone` / `leave-resultone` are the same for a single request.
/// `leave-list` (and `leave-list-pending`, `-approved`, `-rejected`,
/// `-cancelled`, `-empty`) is the Đơn từ tab with made-up requests of every
/// type (.github/workflows/ios-request-menu-test.yml). With
/// `-UITestNoShots` the screen only opens: the crawler drives it.
@MainActor
enum RequestFormPreview {
    /// Opens the composer's "Chọn loại đơn" sheet (as a tap on the card).
    nonisolated static let openKindsNotification = Notification.Name("RequestFormPreview.openKinds")
    /// Picks the kind named by the object (a raw value) as a tap on its tile.
    nonisolated static let pickKindNotification = Notification.Name("RequestFormPreview.pickKind")
    /// "+" (no object) or a tap on a request's chip (its index).
    nonisolated static let cardNotification = Notification.Name("RequestFormPreview.card")
    /// The type the form opens with (as if tapped), nil outside the preview.
    static var kind: EmployeeRequestKind?
    /// Made-up attendance for "Xác nhận giờ công": checked in, no check-out.
    static var attendance: AttendanceMonth?

    static func present(kindName: String, session: SessionStore, presenter: UIViewController) {
        let parts = kindName.split(separator: "-", maxSplits: 1).map(String.init)
        guard let first = parts.first, let chosen = EmployeeRequestKind(rawValue: first) else { return }
        let extra = parts.count > 1 ? parts[1] : ""
        if extra.hasPrefix("list") {
            presentList(presenter: presenter, session: session, part: extra.replacingOccurrences(of: "list-", with: "").replacingOccurrences(of: "list", with: ""))
            return
        }
        if ["decide", "result", "decideone", "resultone"].contains(extra) {
            presentDecision(presenter: presenter, decided: extra.hasPrefix("result"), single: extra.hasSuffix("one"))
            return
        }
        kind = chosen
        attendance = madeUpAttendance()
        let composer = PlatformRequestComposer(template: nil) { _ in
            "Bản xem trước: đơn không được gửi."
        }
        let host = UIHostingController(rootView: composer.sessionEnvironment(session))
        presenter.present(host, animated: false)
        if extra == "kinds" {
            runKindShots(in: host)
        } else if extra == "several" {
            runCardShots(in: host)
        } else if extra == "break" {
            runFieldShots(in: host, labelled: "Nghỉ giữa ca")
        } else if extra == "start" {
            runFieldShots(in: host, labelled: "Bắt đầu, giờ")
        } else {
            runShots(in: host)
        }
    }

    private static func madeUpAttendance() -> AttendanceMonth? {
        let now = Date()
        let day = VietnamTime.dayKey.string(from: now)
        let month = VietnamTime.monthKey.string(from: now)
        let json = """
        {"month":"\(month)","startTime":"07:30","endTime":"16:30","days":[
          {"date":"\(day)","checkIn":"\(day)T07:28:00+07:00","checkOut":null,"punchCount":1,"startTime":"07:30","endTime":"16:30"}
        ]}
        """
        return try? JSONDecoder().decode(AttendanceMonth.self, from: Data(json.utf8))
    }

    static var markers: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("form-shot")
    }

    static func mark(_ name: String) {
        guard let markers else { return }
        FileManager.default.createFile(atPath: markers.appendingPathComponent(name).path, contents: Data())
    }

    static func exists(_ name: String) -> Bool {
        guard let markers else { return false }
        return FileManager.default.fileExists(atPath: markers.appendingPathComponent(name).path)
    }

    /// The form's own vertical scroll view: the largest one on screen.
    /// Also used by MeetingBookingPreview (same markers and handshake).
    static func formScrollView(in view: UIView) -> UIScrollView? {
        var best: UIScrollView?
        var stack = [view]
        while let next = stack.popLast() {
            if let scroll = next as? UIScrollView, !(scroll is UITextView), scroll.isScrollEnabled, !scroll.isHidden {
                let area = scroll.bounds.width * scroll.bounds.height
                if area > (best.map { $0.bounds.width * $0.bounds.height } ?? 0) { best = scroll }
            }
            stack.append(contentsOf: next.subviews)
        }
        return best
    }

    private static let shooting = !ProcessInfo.processInfo.arguments.contains("-UITestNoShots")

    /// Texts of UIKit labels on screen that do not fit (the iOS 16/17 form;
    /// SwiftUI draws no labels), one line each in Documents/form-shot/cut.txt.
    private static func noteCutLabels(in view: UIView, page: Int) {
        guard let markers, let window = view.window, !view.isHidden, view.alpha > 0.05 else { return }
        if let label = view as? UILabel, let text = label.text, !text.isEmpty, label.bounds.width > 1,
           window.bounds.intersects(label.convert(label.bounds, to: window)) {
            let one = label.numberOfLines == 1
            let shrink = label.adjustsFontSizeToFitWidth ? max(label.minimumScaleFactor, 0.01) : 1
            let limit = CGSize(width: one ? .greatestFiniteMagnitude : label.bounds.width, height: .greatestFiniteMagnitude)
            let needed = label.textRect(forBounds: CGRect(origin: .zero, size: limit), limitedToNumberOfLines: one ? 1 : 0)
            let cut = one ? needed.width * shrink > label.bounds.width + 1 : needed.height > label.bounds.height + 2
            if cut, let line = "page \(page + 1): \(text)\n".data(using: .utf8) {
                let file = markers.appendingPathComponent("cut.txt")
                let known = (try? Data(contentsOf: file)) ?? Data()
                try? (known + line).write(to: file)
            }
        }
        for subview in view.subviews { noteCutLabels(in: subview, page: page) }
    }

    /// The list on screen: it lies in the filters' sideways pager, which is
    /// as large as the list and has neighbours just off screen.
    private static func listScrollView(in view: UIView) -> UIScrollView? {
        guard let window = view.window else { return nil }
        var stack = [view]
        while let next = stack.popLast() {
            if let scroll = next as? UIScrollView, scroll.contentSize.height > scroll.bounds.height + 1,
               scroll.bounds.height > window.bounds.height / 2 {
                let frame = scroll.convert(scroll.bounds, to: window)
                if window.bounds.contains(CGPoint(x: frame.midX, y: window.bounds.midY)) { return scroll }
            }
            stack.append(contentsOf: next.subviews)
        }
        return nil
    }

    private static func runShots(in host: UIViewController, list: Bool = false) {
        guard shooting, let markers else { return }
        try? FileManager.default.removeItem(at: markers)
        try? FileManager.default.createDirectory(at: markers, withIntermediateDirectories: true)
        Task { @MainActor in
            // The sheet slides up and the form lays out.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            for page in 0..<10 {
                host.view.window?.endEditing(true)
                noteCutLabels(in: host.view, page: page)
                mark("ready-\(page)")
                var waited = 0
                while !exists("next-\(page)") && waited < 400 {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    waited += 1
                }
                guard let scroll = list ? listScrollView(in: host.view) : formScrollView(in: host.view) else { break }
                let top = -scroll.adjustedContentInset.top
                let bottom = max(top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
                if scroll.contentOffset.y >= bottom - 2 { break }
                let step = scroll.bounds.height - scroll.adjustedContentInset.top - scroll.adjustedContentInset.bottom
                let target = min(scroll.contentOffset.y + max(120, step * 0.8), bottom)
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: target), animated: false)
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
            mark("done")
        }
    }

    /// "Loại đơn": the card, the open sheet, then the card after Làm chủ
    /// nhật is picked in the sheet (as the taps would). Nothing is sent.
    private static func runKindShots(in host: UIViewController) {
        guard shooting, let markers else { return }
        try? FileManager.default.removeItem(at: markers)
        try? FileManager.default.createDirectory(at: markers, withIntermediateDirectories: true)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await shoot(host, page: 0)
            NotificationCenter.default.post(name: openKindsNotification, object: nil)
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await shoot(host, page: 1)
            NotificationCenter.default.post(name: pickKindNotification, object: EmployeeRequestKind.sunday.rawValue)
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await shoot(host, page: 2)
            mark("done")
        }
    }

    /// "+" twice, the second copy with another type, then back to the
    /// first request, which must still show its own type and times.
    private static func runCardShots(in host: UIViewController) {
        guard shooting, let markers else { return }
        try? FileManager.default.removeItem(at: markers)
        try? FileManager.default.createDirectory(at: markers, withIntermediateDirectories: true)
        Task { @MainActor in
            @MainActor func step(_ name: Notification.Name, _ object: Any?) async {
                NotificationCenter.default.post(name: name, object: object)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await shoot(host, page: 0)
            await step(cardNotification, nil)
            await shoot(host, page: 1)
            await step(pickKindNotification, EmployeeRequestKind.sunday.rawValue)
            await step(cardNotification, nil)
            await shoot(host, page: 2)
            await step(cardNotification, 0)
            await shoot(host, page: 3)
            mark("done")
        }
    }

    private static func decode(_ json: String) -> [EmployeeRequest] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            return VietnamTime.date(fromISO8601: text) ?? Date()
        }
        return (try? decoder.decode([EmployeeRequest].self, from: Data(json.utf8))) ?? []
    }

    /// The Đơn từ tab with every type and state, long texts included; its
    /// store has no sign-in, so every action answers before any request.
    private static func presentList(presenter: UIViewController, session: SessionStore, part: String) {
        func made(_ number: Int, _ kind: String, _ status: String, _ reason: String, person: String, extra: String = "") -> String {
            let day = String(format: "2027-01-%02d", 3 + number)
            return """
            {\(extra)"id":"m\(number)","kind":"\(kind)","startsAt":"\(day)T00:30:00.000Z","endsAt":"\(day)T09:30:00.000Z",
             "reason":"\(reason)","status":"\(status)","createdAt":"2027-01-02T01:00:\(String(format: "%02d", 40 - number)).000Z",
             "dueAt":"2027-01-02T05:00:00.000Z","autoApproved":false,
             "employee":{"fullName":"\(person)","employeeCode":"00000","department":"Phòng Kế hoạch sản xuất mẫu"}}
            """
        }
        let me = "Nhân viên Mẫu", other = "Nguyễn Phạm Hoàng Minh Mẫu"
        let long = "Lý do mẫu khá dài để xem nội dung đơn xuống dòng có đủ chỗ trên màn hình nhỏ nhất hay không."
        let group = """
        "groupId":"g","groupMembers":[{"requestId":"m12","fullName":"Nhân viên Mẫu Một","status":"pending"},
         {"requestId":"m13","fullName":"Nhân viên Mẫu Hai","status":"cancelled"},{"requestId":"m14","fullName":"Nhân viên Mẫu Ba","status":"pending"}],
        """
        let own = decode("[" + [
            made(1, "leave", "pending", long, person: me),
            made(2, "business", "approved", "Đi công tác mẫu", person: me),
            made(3, "late", "rejected", "Kẹt xe", person: me, extra: "\"decisionNote\":\"\(long)\","),
            made(4, "early", "cancelled", "Có việc riêng", person: me, extra: "\"decisionNote\":\"Người tạo đã hủy đơn.\","),
            made(5, "overtime", "approved", "Tăng ca: 3 giờ.", person: me, extra: "\"decisionNote\":\"Đồng ý\","),
            made(6, "overtime", "pending", "Làm chủ nhật mẫu", person: me, extra: "\"sundayWork\":true,"),
            made(7, "overtime", "approved", "Làm ca đêm mẫu", person: me, extra: "\"nightWork\":true,"),
            made(8, "overtime", "rejected", "Tăng ca linh động mẫu", person: me, extra: "\"flexibleOvertime\":true,\"decisionNote\":\"Chưa cần\","),
            made(9, "gate", "approved", "Ra cổng mẫu", person: me),
            made(10, "attendance", "pending", "Quên chấm công", person: me),
        ].joined(separator: ",") + "]")
        let waiting = decode("[" + [
            made(11, "leave", "pending", "Đơn chờ duyệt mẫu", person: other),
            made(12, "overtime", "pending", long, person: "Nhân viên Mẫu Một", extra: group),
            made(15, "overtime", "pending", "Gửi cùng lúc 1", person: other, extra: "\"bundleId\":\"b\","),
            made(16, "gate", "pending", "Gửi cùng lúc 2", person: other, extra: "\"bundleId\":\"b\","),
        ].joined(separator: ",") + "]")
        // A changed model must not pass as an empty list.
        precondition(own.count == 10 && waiting.count == 4, "RequestFormPreview: the made-up requests do not decode")
        let store = EmployeeRequestStore()
        store.showMadeUp(requests: part == "empty" ? [] : own, approvals: part == "empty" ? [] : waiting)
        let host = UIHostingController(rootView: RequestsView(initialFilter: EmployeeRequestStatus(rawValue: part))
            .environmentObject(store)
            .sessionEnvironment(session))
        host.modalPresentationStyle = .fullScreen
        presenter.present(host, animated: false)
        runShots(in: host, list: true)
    }

    private static func presentDecision(presenter: UIViewController, decided: Bool, single: Bool) {
        func made(_ number: Int, _ kind: String, _ day: String, _ from: String, _ to: String) -> String {
            let status = !decided ? "pending" : number == 2 ? "rejected" : "approved"
            let note = decided && number == 2 ? "\"decisionNote\":\"Hôm đó thiếu người làm\"," : ""
            return """
            {\(note)"id":"p\(number)","kind":"\(kind)","startsAt":"\(day)T\(from):00.000Z","endsAt":"\(day)T\(to):00.000Z",
             "reason":"Lý do mẫu số \(number)","status":"\(status)","createdAt":"2027-01-02T01:00:00.00\(number)Z",
             "dueAt":"2027-01-02T05:00:00.000Z","autoApproved":false,"bundleId":"b",
             "employee":{"fullName":"Nhân viên Mẫu","employeeCode":"00000","department":"Bộ phận mẫu"}}
            """
        }
        let json = "[" + [
            made(1, "leave", "2027-01-04", "00:30", "09:30"),
            made(2, "late", "2027-01-05", "00:30", "01:00"),
            made(3, "business", "2027-01-06", "01:00", "05:00"),
        ].joined(separator: ",") + "]"
        let requests = decode(json)
        // The second one is the rejected one.
        guard requests.count == 3 else { return }
        let first = requests[single ? 1 : 0]
        let together = single ? [] : requests
        let resubmit: (() -> Void)? = single ? { () -> Void in } : nil
        if decided {
            let host = UIHostingController(rootView: RequestNotificationDetail(
                request: first, onResubmit: resubmit, together: together, canResubmit: { $0.status == .rejected }
            ))
            presenter.present(host, animated: false)
            runShots(in: host)
            return
        }
        let host = UIHostingController(rootView: RequestDecisionView(request: first, together: together, refusing: single ? [] : ["p2"]) { _, _ in
            "Bản xem trước: không duyệt thật."
        })
        presenter.present(host, animated: false)
        runShots(in: host)
    }

    /// Marks page N ready and waits for the job's screenshot.
    private static func shoot(_ host: UIViewController, page: Int) async {
        host.view.window?.endEditing(true)
        noteCutLabels(in: host.presentedViewController?.view ?? host.view, page: page)
        mark("ready-\(page)")
        var waited = 0
        while !exists("next-\(page)") && waited < 400 {
            try? await Task.sleep(nanoseconds: 300_000_000)
            waited += 1
        }
    }

    private static func control(labelled label: String, in view: UIView) -> DatePopoverControl? {
        if let control = view as? DatePopoverControl, control.accessibilityLabel == label { return control }
        for subview in view.subviews {
            if let found = control(labelled: label, in: subview) { return found }
        }
        return nil
    }

    /// A field (Nghỉ giữa ca, Bắt đầu's time) scrolled into view, closed,
    /// then its wheels open (as a tap opens them); closed again at the end.
    /// Nothing is sent.
    private static func runFieldShots(in host: UIViewController, labelled label: String) {
        guard shooting, let markers else { return }
        try? FileManager.default.removeItem(at: markers)
        try? FileManager.default.createDirectory(at: markers, withIntermediateDirectories: true)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let field = control(labelled: label, in: host.view) else {
                mark("done")
                return
            }
            if let scroll = formScrollView(in: host.view) {
                let rect = field.convert(field.bounds, to: scroll).insetBy(dx: 0, dy: -140)
                scroll.scrollRectToVisible(rect, animated: false)
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
            await shoot(host, page: 0)
            field.sendActions(for: .touchUpInside)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await shoot(host, page: 1)
            if let popover = host.presentedViewController as? DatePopoverController {
                popover.dismiss(animated: false)
            }
            try? await Task.sleep(nanoseconds: 800_000_000)
            mark("done")
        }
    }
}
#endif

/// "Người duyệt đơn" of the SwiftUI form: the chosen approver; a tap lists
/// the team's others.
private struct RequestApproverMenu: View {
    let approvers: [RequestApprover]
    let chosen: RequestApprover
    let choose: (String) -> Void

    var body: some View {
        Menu {
            ForEach(approvers) { person in
                Button { choose(person.id) } label: {
                    if person.id == chosen.id {
                        Label(person.fullName, systemImage: "checkmark")
                    } else {
                        Text(person.fullName)
                    }
                    if let detail = person.detail { Text(detail) }
                }
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(chosen.fullName)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let detail = chosen.detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(AppTheme.muted)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.muted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(AppTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Người duyệt đơn")
        .accessibilityValue(chosen.fullName)
    }
}
