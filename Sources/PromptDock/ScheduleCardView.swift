import PromptDockCore
import SwiftUI

/// 日程确认卡（spec 9.9）：显示模型解析出的草稿，可改标题、时间、日历与提醒；↩ 写入。
struct ScheduleCardView: View {
    @ObservedObject var model: PanelModel
    var onToggleKind: () -> Void
    var onConfirm: () -> Void
    var onUndo: () -> Void

    @FocusState private var titleFocused: Bool

    private var calendar: Calendar { .current }
    private var locked: Bool { model.scheduleSaved != nil || model.scheduleBusy }

    /// 草稿字段的绑定。读取不能强制解包：面板复位（重开面板、返回列表）会先把草稿清成 nil，
    /// 卡片里的输入框在被拆掉前 SwiftUI 还会再读一次绑定，强制解包会直接崩溃（2026-12-07 崩溃报告实测）。
    /// 此时退回渲染时的快照，写入则忽略。
    private func draftBinding<T>(_ snapshot: ScheduleDraft,
                                 _ get: @escaping (ScheduleDraft) -> T,
                                 _ set: @escaping (ScheduleDraft, T) -> ScheduleDraft) -> Binding<T> {
        Binding(
            get: { get(model.scheduleDraft ?? snapshot) },
            set: { value in
                guard let draft = model.scheduleDraft else { return }
                model.scheduleDraft = set(draft, value)
            })
    }

    var body: some View {
        if let draft = model.scheduleDraft {
            VStack(alignment: .leading, spacing: 12) {
                kindRow(draft)
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        label("标题")
                        TextField("标题", text: draftBinding(draft, { $0.title }, { d, v in var d = d; d.title = v; return d }))
                            .textFieldStyle(.roundedBorder)
                            .focused($titleFocused)
                    }
                    GridRow(alignment: .center) {
                        label("时间")
                        timeEditor(draft)
                    }
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        Text(ScheduleFormatter.summary(draft, calendar: calendar, now: Date()))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.dockAccent)
                    }
                    GridRow(alignment: .center) {
                        label(draft.kind == .event ? "日历" : "清单")
                        HStack(spacing: 16) {
                            calendarPicker(draft)
                            if draft.kind == .event { alertPicker }
                        }
                    }
                    if let location = draft.location {
                        GridRow { label("地点"); Text(location).textSelection(.enabled) }
                    }
                    if let notes = draft.notes {
                        GridRow { label("备注"); Text(notes).lineLimit(2).textSelection(.enabled) }
                    }
                    GridRow {
                        label("原文")
                        Text(model.activeInput.replacingOccurrences(of: "\n", with: " "))
                            .lineLimit(2).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                .disabled(locked)
                Spacer(minLength: 0)
                if let saved = model.scheduleSaved {
                    savedBar(saved)
                } else {
                    HStack {
                        Spacer()
                        if model.scheduleBusy { ProgressView().controlSize(.small) }
                        Button(draft.kind == .event ? "加入日历" : "加入提醒事项") { onConfirm() }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.scheduleBusy)
                    }
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 20).padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.locale, Locale(identifier: "zh_CN"))
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }

    private func kindRow(_ draft: ScheduleDraft) -> some View {
        HStack(spacing: 8) {
            ForEach([ScheduleKind.event, .reminder], id: \.self) { kind in
                let active = draft.kind == kind
                Button {
                    if !active { onToggleKind() }
                } label: {
                    Label(kind == .event ? "日程" : "待办",
                          systemImage: kind == .event ? "calendar" : "checklist")
                        .font(.system(size: 13, weight: active ? .semibold : .regular))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(active ? Color.dockAccent.opacity(0.15) : .clear))
                        .foregroundStyle(active ? Color.dockAccent : .secondary)
                }
                .buttonStyle(.plain)
                .disabled(locked)
            }
            if !locked {
                Text("⇥ 切换").font(.caption).foregroundStyle(.tertiary)
            }
            Spacer()
        }
    }

    @ViewBuilder private func timeEditor(_ draft: ScheduleDraft) -> some View {
        switch draft.kind {
        case .event:
            HStack(spacing: 8) {
                let parts: DatePickerComponents = draft.allDay ? [.date] : [.date, .hourAndMinute]
                DatePicker("", selection: draftBinding(draft, { $0.start ?? Date() }, { d, v in d.withStart(v) }),
                           displayedComponents: parts)
                    .labelsHidden().datePickerStyle(.field)
                Text("–").foregroundStyle(.secondary)
                DatePicker("", selection: draftBinding(draft, 
                    { d in
                        let end = d.end ?? Date()
                        // 全天的 end 存的是次日零点，界面显示包含在内的结束日
                        return d.allDay ? (calendar.date(byAdding: .day, value: -1, to: end) ?? end) : end
                    },
                    { d, v in d.withEnd(v, calendar: calendar) }), displayedComponents: parts)
                    .labelsHidden().datePickerStyle(.field)
                Toggle("全天", isOn: draftBinding(draft, { $0.allDay }, { d, v in
                    d.withAllDay(v, calendar: calendar, defaultDurationMinutes: model.scheduleDurationMinutes)
                }))
                .toggleStyle(.checkbox)
            }
        case .reminder:
            HStack(spacing: 8) {
                Toggle("日期", isOn: draftBinding(draft, { $0.due != nil }, { d, v in d.withDue(v, calendar: calendar, now: Date()) }))
                    .toggleStyle(.checkbox)
                if draft.due != nil {
                    DatePicker("", selection: draftBinding(draft, { $0.due ?? Date() }, { d, v in var d = d; d.due = v; return d }),
                               displayedComponents: draft.dueHasTime ? [.date, .hourAndMinute] : [.date])
                        .labelsHidden().datePickerStyle(.field)
                    Toggle("指定时间", isOn: draftBinding(draft, { $0.dueHasTime }, { d, v in d.withDueTime(v, calendar: calendar) }))
                        .toggleStyle(.checkbox)
                }
            }
        }
    }

    private func calendarPicker(_ draft: ScheduleDraft) -> some View {
        Picker("", selection: $model.scheduleCalendarID) {
            Text(model.scheduleDefaultTitle.map { "系统默认（\($0)）" } ?? "系统默认").tag("")
            ForEach(model.scheduleOptions, id: \.id) { option in
                HStack {
                    Image(nsImage: Self.dot(option.color))
                    Text(option.title)
                }
                .tag(option.id)
            }
        }
        .labelsHidden()
        .fixedSize()
    }

    private var alertPicker: some View {
        HStack(spacing: 6) {
            Text("提醒").foregroundStyle(.secondary)
            Picker("", selection: $model.scheduleAlert) {
                Text("不提醒").tag(ScheduleSettings.noAlert)
                Text("准时").tag(0)
                ForEach([5, 15, 30, 60], id: \.self) { Text("提前 \($0) 分钟").tag($0) }
                if ![ScheduleSettings.noAlert, 0, 5, 15, 30, 60].contains(model.scheduleAlert) {
                    Text("提前 \(model.scheduleAlert) 分钟").tag(model.scheduleAlert)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func savedBar(_ saved: SavedSchedule) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.dockAccent)
            Text("已加入「\(saved.calendarTitle)」\(saved.kind == .event ? "日历" : "清单")")
            Spacer()
            Button("撤销") { onUndo() }
            Button(saved.kind == .event ? "打开日历" : "打开提醒事项") { CalendarService.openApp(for: saved.kind) }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.dockAccent.opacity(0.08)))
    }

    /// 日历颜色圆点（Picker 菜单里只能放图片，不能放 SwiftUI 形状）。
    private static func dot(_ color: NSColor?) -> NSImage {
        let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            (color ?? .tertiaryLabelColor).setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        return image
    }
}
