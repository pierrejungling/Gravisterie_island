// SPDX-License-Identifier: MIT
import EventKit
import NotchCore
import NotchTheme
import SwiftUI

/// A calendar or Reminders list to put something in, with the account it belongs to.
public struct CalendarChoice: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var account: String

    init(_ calendar: EKCalendar) {
        id = calendar.calendarIdentifier
        title = calendar.title
        account = calendar.source?.title ?? ""
    }

    static func order(_ lhs: CalendarChoice, _ rhs: CalendarChoice) -> Bool {
        (lhs.account.lowercased(), lhs.title.lowercased()) < (rhs.account.lowercased(), rhs.title.lowercased())
    }
}

/// A small menu of calendars or lists, grouped by account.
struct CalendarPicker: View {
    let choices: [CalendarChoice]
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        Menu {
            ForEach(Array(Set(choices.map(\.account))).sorted(), id: \.self) { account in
                Section(account) {
                    ForEach(choices.filter { $0.account == account }) { choice in
                        Toggle(choice.title, isOn: Binding(get: { choice.id == selected }, set: { _ in pick(choice.id) }))
                    }
                }
            }
        } label: {
            Text(choices.first { $0.id == selected }?.title ?? "Choisir")
                .themeFont(.body, size: 10.5, weight: .semibold)
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .foregroundStyle(.themeAccent)
    }
}
