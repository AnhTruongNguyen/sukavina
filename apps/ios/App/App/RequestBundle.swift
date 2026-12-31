import SwiftUI

// Several requests filled in at once ("+" in "Tạo đơn mới") and sent
// together: the approver gets one notification and decides them at once.
// Both forms (SwiftUI on iOS 18+, UIKit on iOS 16/17) keep their cards as
// `RequestDraft`s and check and send them through `RequestDraftContext`.

/// One request being filled in.
struct RequestDraft: Identifiable {
    var id = UUID()
    var kind: EmployeeRequestKind
    var from: Date
    var to: Date
    /// The day of Đi trễ / Về sớm.
    var day: Date
    var reason: String
    /// The day of Xác nhận giờ công, and its punches once loaded.
    var attendanceDate: Date
    var attendanceDay: AttendanceDay?
    var destination: String
    var transport: String
    var distanceText: String
    var lunch: Bool
    var dinner: Bool
    var durationMinutes: Int
    var breakMinutes: Int
    var recipients: Set<String>
    var hasChosenManagedEmployee = false
    var approverID: String?

    /// "Xin nghỉ · 05/01"
    var summary: String {
        let shown: Date
        switch kind {
        case .attendance: shown = attendanceDate
        case .late, .early: shown = day
        default: shown = from
        }
        return "\(kind.title) · \(VietnamTime.dayMonth.string(from: shown))"
    }

    /// "+": the same content on a card of its own.
    func copy() -> RequestDraft {
        var copy = self
        copy.id = UUID()
        return copy
    }
}

/// What checking and sending a draft needs besides the draft itself.
struct RequestDraftContext {
    let employees: [ManagedRequestEmployee]
    let loaded: Bool
    let approvers: ApproverChoices
    let existing: [RequestFormRules.ExistingRequest]
    let workStart: String?
    let workEnd: String?
    let superAdmin: Bool

    @MainActor
    init(session: SessionStore, loaded: Bool, workStart: String?, workEnd: String?) {
        let store = session.requests
        employees = store.managedEmployees
        self.loaded = loaded
        approvers = store.directory.approverChoices
        existing = store.activeOwnRequests(employeeCode: session.profile?.employeeCode)
        self.workStart = workStart
        self.workEnd = workEnd
        superAdmin = session.profile?.accountType == "SUPER_ADMIN"
    }

    /// The times as sent: Đi trễ / Về sớm follow the shift of the chosen day.
    func dates(of draft: RequestDraft) -> (start: Date, end: Date) {
        RequestFormRules.submissionDates(
            kind: draft.kind.form, start: draft.from, end: draft.to, day: draft.day,
            durationMinutes: draft.durationMinutes, workStart: workStart, workEnd: workEnd,
            calendar: VietnamTime.calendar
        )
    }

    /// What each card still needs, nil when it can be sent.
    func problems(of drafts: [RequestDraft]) -> [String?] {
        let items = drafts.map { draft -> RequestFormRules.BundleItem in
            let dates = dates(of: draft)
            return RequestFormRules.BundleItem(
                kind: draft.kind.form, start: dates.start, end: dates.end,
                people: loaded ? draft.recipients : nil
            )
        }
        return drafts.indices.map { index in
            problem(of: drafts[index]) ?? RequestFormRules.bundleClashMessage(items, at: index)
        }
    }

    private func problem(of draft: RequestDraft) -> String? {
        let dates = dates(of: draft)
        return RequestFormRules.missingRequirement(
            RequestFormRules.Draft(
                kind: draft.kind.form,
                reason: draft.reason,
                destination: draft.destination,
                transport: draft.transport,
                distanceText: draft.distanceText,
                durationMinutesText: Double(draft.durationMinutes),
                start: dates.start,
                end: dates.end,
                recipientsLoaded: loaded,
                selectedRecipientCount: draft.recipients.count,
                existingRequests: existing,
                includesSelf: !loaded || employees.contains { $0.isSelf && draft.recipients.contains($0.id) },
                breakMinutes: RequestFormRules.sentBreakMinutes(kind: draft.kind.form, minutes: draft.breakMinutes),
                now: Date(),
                superAdmin: superAdmin
            ),
            calendar: VietnamTime.calendar
        )
    }

    func body(of draft: RequestDraft) -> RequestBody {
        let dates = dates(of: draft)
        let reason = draft.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        // Business fields only for Công tác.
        let business = RequestFormRules.businessFields(
            kind: draft.kind.form, destination: draft.destination, transport: draft.transport,
            distanceText: draft.distanceText, lunchMeal: draft.lunch, dinnerMeal: draft.dinner
        )
        let offered = approvers.offered(employees: employees, selected: draft.recipients)
        let approver = offered.first { $0.id == draft.approverID } ?? offered.first
        return RequestBody.make(
            kind: draft.kind, from: dates.start, to: dates.end,
            reason: draft.kind.form.usesDuration
                ? RequestFormRules.durationReason(kindTitle: draft.kind.title, minutes: draft.durationMinutes, reason: reason)
                : reason,
            destination: business.destination, transport: business.transport,
            distanceKm: business.distanceKm, expense: nil,
            lunchMeal: business.lunchMeal, dinnerMeal: business.dinnerMeal,
            employeeIds: loaded ? Array(draft.recipients) : nil,
            breakMinutes: draft.breakMinutes,
            approverEmployeeId: approver.flatMap { $0.isDefault ? nil : $0.id }
        )
    }
}

/// Under the title of the SwiftUI form: "+", and one chip for each request
/// once there are several.
struct RequestCardsBar: View {
    /// The request on screen: a solid chip, dark enough for small white text
    /// in light and dark mode.
    static let activeRed = UIColor(red: 208 / 255, green: 32 / 255, blue: 43 / 255, alpha: 1)
    static let activeWarning = UIColor(red: 1, green: 213 / 255, blue: 79 / 255, alpha: 1)

    let cards: [RequestDraft]
    let activeID: UUID
    let problems: [String?]
    let enabled: Bool
    let select: (Int) -> Void
    let remove: (Int) -> Void
    let add: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if cards.count > 1 {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                                chip(card, number: index + 1, problem: problems.indices.contains(index) ? problems[index] : nil)
                            }
                        }
                        // Room for the chosen chip's shadow.
                        .padding(.horizontal, 2)
                        .padding(.top, 2)
                        .padding(.bottom, 8)
                    }
                    .onAppear { proxy.scrollTo(activeID) }
                    .onValueChange(of: activeID) { _, id in proxy.scrollTo(id) }
                }
            }
            if cards.count < RequestFormRules.maxBundle {
                Button(action: add) {
                    Label(cards.count > 1 ? "Thêm đơn" : "Thêm đơn giống đơn này", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.redText)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(AppTheme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            if cards.count > 1 {
                Text("Mỗi đơn sửa riêng được. Bấm gửi một lần là gửi cả \(cards.count) đơn.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(!enabled)
    }

    private func chip(_ card: RequestDraft, number: Int, problem: String?) -> some View {
        let active = card.id == activeID
        return HStack(spacing: 0) {
            Button { select(number - 1) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if active { Image(systemName: "pencil").font(.caption.weight(.bold)).foregroundStyle(.white) }
                        Text("Đơn \(number)").font(.subheadline.weight(.bold)).foregroundStyle(active ? Color.white : Color.primary)
                        if problem != nil {
                            Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(active ? Color(uiColor: Self.activeWarning) : Color.orange)
                        }
                    }
                    Text(card.summary).font(.caption).foregroundStyle(active ? Color.white : AppTheme.muted)
                }
                .fixedSize()
                .padding(.leading, 12)
                .padding(.vertical, 7)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Đơn \(number)")
            .accessibilityValue(problem.map { "\(card.summary), cần sửa: \($0)" } ?? card.summary)
            .accessibilityAddTraits(active ? .isSelected : [])
            Button { remove(number - 1) } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(active ? Color.white : AppTheme.muted)
                    .frame(width: 40)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Bỏ đơn \(number)")
        }
        .background(active ? Color(uiColor: Self.activeRed) : AppTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(active ? Color.clear : Color.primary.opacity(0.08), lineWidth: 0.75)
        }
        .shadow(color: active ? Color(uiColor: Self.activeRed).opacity(0.35) : Color.clear, radius: 4, y: 2)
        .id(card.id)
    }
}

extension EmployeeRequest {
    /// One entry of a sending: a group by its groupId, so it stays the same
    /// when a member cancels.
    var unitKey: String { groupId ?? id }
}

/// "Xử lý đơn": every request of one sending with its own "Duyệt / Từ chối".
/// All start as "Duyệt", so only what is refused needs a tap; one button
/// below the list sends everything.
struct RequestBundlePicker: View {
    let requests: [EmployeeRequest]
    /// `unitKey` of the requests to reject.
    @Binding var rejected: Set<String>

    private static let green = Color(uiColor: UIColor(red: 31 / 255, green: 128 / 255, blue: 67 / 255, alpha: 1))
    private static let red = Color(uiColor: RequestCardsBar.activeRed)

    private var allRejected: Bool { requests.allSatisfy { rejected.contains($0.unitKey) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Chọn cho từng đơn").font(.headline)
                Spacer(minLength: 8)
                Button(allRejected ? "Duyệt tất cả" : "Từ chối tất cả") {
                    rejected = allRejected ? [] : Set(requests.map(\.unitKey))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.redText)
                .frame(minHeight: 44)
            }
            ForEach(Array(requests.enumerated()), id: \.element.id) { index, request in
                card(request, number: index + 1)
            }
        }
    }

    private func card(_ request: EmployeeRequest, number: Int) -> some View {
        let no = rejected.contains(request.unitKey)
        let members = (request.groupMembers ?? []).filter { $0.status == "pending" }
        let person = members.count > 1 ? members.map(\.fullName).joined(separator: ", ") : request.employee?.fullName ?? ""
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: request.kind.icon)
                    .foregroundStyle(request.kind.color)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(number). \(request.kind.title)" + (members.count > 1 ? " · \(members.count) người" : ""))
                        .font(.subheadline.weight(.semibold))
                    if !person.isEmpty {
                        Text(person).font(.caption).foregroundStyle(AppTheme.muted)
                    }
                    Text("\(request.from.requestDateTimeText) – \(request.to.requestDateTimeText)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.muted)
                    if !request.reason.isEmpty {
                        Text(request.reason).font(.footnote)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                choice("Duyệt", icon: "checkmark", chosen: !no, color: Self.green, number: number) {
                    rejected.remove(request.unitKey)
                }
                choice("Từ chối", icon: "xmark", chosen: no, color: Self.red, number: number) {
                    rejected.insert(request.unitKey)
                }
            }
        }
        .padding(12)
        .background(AppTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(no ? Self.red : Color.primary.opacity(0.08), lineWidth: no ? 1.5 : 0.75)
        }
    }

    private func choice(
        _ title: String, icon: String, chosen: Bool, color: Color, number: Int, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.footnote.weight(.bold))
                Text(title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(chosen ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(chosen ? color : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(chosen ? Color.clear : Color.primary.opacity(0.25), lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) đơn \(number)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Why a request was refused, with a label so it is not read as its reason.
struct RequestRejectionNote: View {
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Lý do từ chối").font(.caption.weight(.bold)).foregroundStyle(AppTheme.redText)
            Text(note).font(.footnote).foregroundStyle(.primary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(AppTheme.red.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// "Chi tiết N đơn": what became of each request of one sending.
struct RequestBundleDetail: View {
    let requests: [EmployeeRequest]
    let canResubmit: (EmployeeRequest) -> Bool
    let onResubmit: (EmployeeRequest) -> Void

    /// "2 đơn đã duyệt · 1 đơn từ chối", only what there is.
    private var result: String {
        let parts: [(EmployeeRequestStatus, String)] = [
            (.approved, "đã duyệt"), (.rejected, "từ chối"), (.pending, "chờ duyệt"), (.cancelled, "đã hủy"),
        ]
        return parts.compactMap { status, label in
            let count = requests.filter { $0.status == status }.count
            return count > 0 ? "\(count) đơn \(label)" : nil
        }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(result).font(.headline).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(requests.enumerated()), id: \.element.id) { index, request in
                card(request, number: index + 1)
            }
        }
    }

    private func card(_ request: EmployeeRequest, number: Int) -> some View {
        let members = request.groupMembers ?? []
        let person = members.count > 1
            ? members.map(\.fullName).joined(separator: ", ")
            : [request.employee?.fullName, request.employee?.employeeCode].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: request.kind.icon).foregroundStyle(request.kind.color).frame(width: 24)
                Text("\(number). \(request.kind.title)").font(.subheadline.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(request.status.title)
                    .font(.caption.bold())
                    .foregroundStyle(request.status.color)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(request.status.color.opacity(0.14))
                    .clipShape(Capsule())
            }
            if !person.isEmpty { Text(person).font(.caption).foregroundStyle(AppTheme.muted) }
            Text("\(request.from.requestDateTimeText) – \(request.to.requestDateTimeText)").font(.caption).foregroundStyle(AppTheme.muted)
            if !request.reason.isEmpty { Text(request.reason).font(.footnote) }
            if let note = request.decisionNote, !note.isEmpty {
                if request.status == .rejected { RequestRejectionNote(note: note) } else { Text(note).font(.caption).foregroundStyle(AppTheme.muted) }
            }
            if canResubmit(request) {
                Button { onResubmit(request) } label: {
                    Label("Tạo lại đơn này", systemImage: "arrow.clockwise")
                        .font(.subheadline.bold())
                        .foregroundStyle(AppTheme.redText)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(AppTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
