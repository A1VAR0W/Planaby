import Foundation
import SwiftData
import Testing

struct ExchangeTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: - Plan de estudios

    // El ejemplo de las instrucciones se lee entero: lo que se le pide a la otra IA, Planaby lo entiende.
    @Test func instructionsExampleRoundTrips() {
        let result = StudyPlanFormat.parse(StudyPlanFormat.instructions(year: 2027), calendar: calendar)
        #expect(result.problems.isEmpty)
        #expect(result.entries.count == 2)
        let task = result.entries.first { !$0.isExam }
        #expect(task?.subject == "Física")
        #expect(task?.title == "Tema 3: cinemática")
        #expect(task?.date == date(2027, 1, 12, 20))
        #expect(task?.minutes == 240)
        let exam = result.entries.first(where: \.isExam)
        #expect(exam?.date == date(2027, 1, 20, 9))
        #expect(exam?.minutes == 120)
    }

    // La IA suele envolver el JSON en ```json y texto; las horas con coma; lo repetido, una vez.
    @Test func readsWrappedAnswerAndSkipsRepeats() {
        let text = """
        Aquí tienes tu plan:
        ```json
        {"asignaturas": [{"nombre": "Mates", "tareas": [
          {"titulo": "Derivadas", "hasta": "2027-01-10", "horas": "1,5"},
          {"titulo": "Derivadas", "hasta": "2027-01-10", "horas": "1,5"},
          {"titulo": "Integrales"}
        ], "examenes": [{"titulo": "Parcial", "fecha": "2027-01-18"}]}]}
        ```
        ¡Suerte!
        """
        let result = StudyPlanFormat.parse(text, calendar: calendar)
        #expect(result.problems.isEmpty)
        #expect(result.entries.count == 3)
        #expect(result.entries[0].minutes == 90)
        // Sin fecha ni horas: se elige al revisar.
        #expect(result.entries[1].date == nil && result.entries[1].minutes == nil)
        // Examen sin hora: a las 9, dos horas.
        #expect(result.entries[2].date == date(2027, 1, 18, 9) && result.entries[2].minutes == 120)
    }

    @Test func reportsImpossibleDatesAndBadJSON() {
        let text = """
        {"asignaturas": [{"nombre": "Física", "tareas": [{"titulo": "Tema 1", "hasta": "2027-02-30"}],
          "examenes": [{"titulo": "Final", "fecha": "2027-06-01", "desde": "11:00", "hasta": "10:00"}]}]}
        """
        let result = StudyPlanFormat.parse(text, calendar: calendar)
        #expect(result.problems.count == 2)
        #expect(result.entries.first?.date == nil)
        #expect(!result.entries.contains(where: \.isExam))
        #expect(StudyPlanFormat.parse("no es json", calendar: calendar).problems.count == 1)
    }

    // MARK: - Importar sin repetir

    @Test func dedupIgnoresCaseAccentsAndRepeats() {
        let start = date(2027, 1, 20, 9)
        let existing: Set<ImportDedup.Key> = [ImportDedup.key("Examen de Física", start)]
        let known = UUID()
        let items: [(UUID?, String, Date)] = [
            (nil, " examen de fisica ", start),
            (known, "Otra cosa", start),
            (nil, "Nueva", start),
            (nil, "Nueva", start),
            (nil, "Nueva", start.addingTimeInterval(3600)),
        ]
        let fresh = ImportDedup.fresh(items, existing: existing, existingUIDs: [known], uid: { $0.0 }, key: { ImportDedup.key($0.1, $0.2) })
        #expect(fresh.map { $0.1 } == ["Nueva", "Nueva"])
        #expect(fresh.map { $0.2 } == [start, start.addingTimeInterval(3600)])
    }

    // MARK: - Exportar

    @MainActor
    @Test func exportsMarkdownAndJSON() throws {
        let schema = Schema([PlanTask.self, TaskAttachment.self, Note.self, CalendarEvent.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let studies = PlanabyExport.Space(id: UUID(), name: "Estudios", mode: "work")

        let task = PlanTask(title: "Tema 3", mode: .work, deadline: date(2027, 1, 12, 20), estimatedMinutes: 240, priority: 2, notes: "Ejercicios 1 a 5")
        task.schedulesBlocks = true
        task.spaceID = studies.id
        context.insert(task)
        let done = PlanTask(title: "Hecha", mode: .personal, deadline: date(2027, 1, 2, 20), estimatedMinutes: 30, priority: 0, notes: "")
        done.isDone = true
        context.insert(done)
        let gone = PlanTask(title: "Borrada", mode: .personal, deadline: date(2027, 1, 2, 20), estimatedMinutes: 30, priority: 0, notes: "")
        gone.deletedAt = .now
        context.insert(gone)

        let note = Note(title: "", body: "Fórmulas del tema\nRepasar", spaceID: studies.id, taskUID: task.stableID)
        note.updatedAt = date(2027, 1, 1, 8)
        context.insert(note)
        let photo = TaskAttachment(name: "pizarra.jpg", kind: .image, fileName: "x.jpg", extractedText: "F = m·a")
        context.insert(photo)
        photo.note = note
        try context.save()

        let export = PlanabyExport(tasks: [done, gone, task], notes: [note], spaces: [studies], schedules: [:], now: date(2027, 1, 1, 9))
        #expect(export.tasks.map(\.title) == ["Tema 3", "Hecha"])
        #expect(export.tasks[0].focusMinutes == 240 && export.tasks[0].space == "Estudios")
        #expect(export.notes.first?.title == "Fórmulas del tema")

        let markdown = export.markdown(calendar: calendar)
        #expect(markdown.contains("### Estudios\n- [ ] Tema 3 · hasta el "))
        #expect(markdown.contains("4 h de concentración · prioridad alta"))
        #expect(markdown.contains("  Ejercicios 1 a 5"))
        #expect(markdown.contains("## Hechas\n- [x] Hecha"))
        #expect(!markdown.contains("Borrada"))
        #expect(markdown.contains("### Fórmulas del tema\n\n_Estudios · tarea «Tema 3»_"))
        #expect(markdown.contains("> Adjunto: pizarra.jpg — texto leído:\n> F = m·a"))

        let decoded = try PlanabyExport.decode(try export.json())
        #expect(decoded == export)
        #expect(String(decoding: try export.json(), as: UTF8.self).contains("\"format\" : \"planaby.export/1\""))
    }

    @Test func durationsStayInHours() {
        #expect(PlanabyExport.duration(45) == "45 min")
        #expect(PlanabyExport.duration(60) == "1 h")
        #expect(PlanabyExport.duration(90) == "1 h 30 min")
        #expect(PlanabyExport.duration(1500) == "25 h")
    }
}
