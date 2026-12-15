#if os(macOS)
import SwiftUI
import WorkbenchCore

/// 补卡 / 订正打卡。校验规则和 Windows 版、旧版相同：下班不晚于上班按跨夜处理（顺延一天）、不能填未来、
/// 不能和已有打卡重叠（首尾相接可以，没下班的那条视为延伸到无穷远）。补卡必须填下班时间。
struct CheckinEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let checkin: Checkin?

    @State private var date = Date()
    @State private var clockIn = Date()
    @State private var hasClockOut = true
    @State private var clockOut = Date()

    var body: some View {
        let result = build()
        VStack(alignment: .leading, spacing: 0) {
            Text(checkin == nil ? "补卡" : "订正打卡")
                .font(.title2.weight(.semibold))
                .padding([.horizontal, .top], 20)

            Form {
                DatePicker("日期", selection: $date, displayedComponents: .date)
                DatePicker("上班时间", selection: $clockIn, displayedComponents: .hourAndMinute)
                if checkin != nil {
                    Toggle("已下班", isOn: $hasClockOut)
                }
                if hasClockOut {
                    DatePicker("下班时间", selection: $clockOut, displayedComponents: .hourAndMinute)
                }
                Text("下班时间早于上班时间时按跨夜处理（顺延一天）。").font(.caption).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)

            HStack {
                if case .failure(let message) = result {
                    Text(message).foregroundStyle(.red).font(.callout)
                }
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") { save(result) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!result.isValid)
            }
            .padding(20)
        }
        .frame(width: 420)
        .onAppear { load() }
    }

    private enum Draft {
        case success(clockInAt: String, clockOutAt: String?)
        case failure(String)
        var isValid: Bool { if case .success = self { true } else { false } }
    }

    private func load() {
        let clock = model.workbench.clock
        if let checkin {
            date = toDate(checkin.clockInAt)
            clockIn = toDate(checkin.clockInAt)
            hasClockOut = checkin.clockOutAt != nil
            clockOut = checkin.clockOutAt.map { toDate($0) } ?? Date()
        } else {
            let today = DateKeys.today(clock)
            date = Date()
            clockIn = DateKeys.combine(today, "09:00").map { toDate($0) } ?? Date()
            let hour = TimeZone.current.localFields(clock.nowMs).hour
            clockOut = hour >= 9 ? Date() : (DateKeys.combine(today, "18:00").map { toDate($0) } ?? Date())
        }
    }

    private func toDate(_ iso: String) -> Date { Date(timeIntervalSince1970: Double(Iso.ms(iso)) / 1000) }

    private func hhmm(_ value: Date) -> String {
        let fields = TimeZone.current.localFields(Int64(value.timeIntervalSince1970 * 1000))
        return String(format: "%02ld:%02ld", fields.hour, fields.minute)
    }

    private func build() -> Draft {
        let workbench = model.workbench
        let now = workbench.clock.nowMs
        let dateKey = DateKeys.of(ms: Int64(date.timeIntervalSince1970 * 1000))
        guard let start = DateKeys.combine(dateKey, hhmm(clockIn)) else { return .failure("上班时间不正确。") }
        if Iso.ms(start) > now + 60_000 { return .failure("上班时间不能晚于现在。") }

        var end: String?
        if hasClockOut {
            guard var endAt = DateKeys.combine(dateKey, hhmm(clockOut)) else { return .failure("下班时间不正确。") }
            // 下班不晚于上班，说明跨过了午夜
            if Iso.ms(endAt) <= Iso.ms(start) { endAt = Iso.addDays(endAt, 1) }
            if Iso.ms(endAt) > now + 60_000 { return .failure("下班时间不能晚于现在。") }
            end = endAt
        } else if checkin == nil {
            return .failure("请填写下班时间；如果还没下班，请直接打卡而不是补卡。")
        }

        if let overlap = Summaries.findCheckinOverlap(workbench.live.checkins, clockInAt: start, clockOutAt: end, ignoreId: checkin?.id) {
            let overlapEnd = overlap.clockOutAt.map { Format.time($0) } ?? "进行中"
            return .failure("和已有的打卡重叠：\(Format.date(overlap.clockInAt)) \(Format.time(overlap.clockInAt)) – \(overlapEnd)。")
        }
        return .success(clockInAt: start, clockOutAt: end)
    }

    private func save(_ result: Draft) {
        guard case .success(let start, let end) = result else { return }
        if let checkin {
            model.workbench.updateCheckin(checkin.id, clockInAt: start, clockOutAt: end)
        } else {
            model.workbench.addCheckin(clockInAt: start, clockOutAt: end)
        }
        dismiss()
    }
}
#endif
