// SPDX-License-Identifier: MIT
import Foundation
import Testing

@testable import NotchFeatures

struct FrenchInputTests {
    @Test(arguments: [
        ("Payer le loyer vendredi 9h", "Payer le loyer", 9, 0),
        ("Appeler Sam demain à 14h30", "Appeler Sam", 14, 30),
        ("Déjeuner demain 13h", "Déjeuner", 13, 0),
        ("Dîner avec Léa vendredi à 20h", "Dîner avec Léa", 20, 0),
    ])
    func reminderTimes(line: String, title: String, hour: Int, minute: Int) throws {
        let draft = TaskDraft.parse(line)
        let due = try #require(draft.due)
        #expect(draft.title == title)
        #expect(draft.hasTime)
        #expect(Calendar.current.component(.hour, from: due) == hour)
        #expect(Calendar.current.component(.minute, from: due) == minute)
    }

    @Test func eventLength() throws {
        let draft = try #require(EventDraft.parse("Réunion demain 10h pendant 1h30"))
        #expect(draft.title == "Réunion")
        #expect(draft.duration == 5400)
        let hour = try #require(EventDraft.parse("Déjeuner demain 13h pendant 1h"))
        #expect(hour.duration == 3600)
        #expect(hour.title == "Déjeuner")
    }

    @Test func repeats() {
        #expect(TaskDraft.parse("Arroser tous les jours").repeats == .daily)
        let weekly = TaskDraft.parse("Sortir les poubelles chaque lundi")
        #expect(weekly.repeats == .weekly)
        #expect(weekly.due.map { Calendar.current.component(.weekday, from: $0) } == 2)
        #expect(weekly.title == "Sortir les poubelles")
    }
}
