import Foundation
import SwiftData
import UserNotifications
import WidgetKit

/// Recordatorios de eventos y bloques. iOS admite 64 avisos pendientes por app: 12 son de las
/// fases del temporizador y aquí se usan hasta 40, en una ventana de los próximos días que se
/// reprograma al abrir la app, al editar el plan y al cambiar de modo.
@MainActor
final class ReminderScheduler {
    static let shared = ReminderScheduler()

    static let category = "planReminder"
    static let startAction = "startBlock"
    static let snoozeAction = "snooze"

    private static let maxScheduled = 40
    private static let window: TimeInterval = 14 * 24 * 3600
    private let ids = (0..<ReminderScheduler.maxScheduled).map { "reminder-\($0)" }
    /// «Hoy toca oficina»: uno por día de la semana que viene (12 + 40 + 7 < 64).
    private let commuteIDs = (0..<7).map { "commute-\($0)" }
    private let center = UNUserNotificationCenter.current()

    private init() {}

    func registerCategories() {
        let start = UNNotificationAction(identifier: Self.startAction, title: "Empezar a concentrarme", options: [.foreground])
        let snooze = UNNotificationAction(identifier: Self.snoozeAction, title: "Posponer 10 min")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [start, snooze], intentIdentifiers: []),
        ])
    }

    func reschedule() {
        // Se llama tras cada cambio del plan: también se actualiza la copia en el Calendario de iOS.
        CalendarMirror.shared.sync()
        center.removePendingNotificationRequests(withIdentifiers: ids + commuteIDs)
        scheduleCommutes(now: .now)

        let now = Date.now
        let visible = ModeController.shared.mode.visibleModes
        let range = DateInterval(start: now, duration: Self.window)
        let events = (try? PlanabyStore.container.mainContext.fetch(FetchDescriptor<CalendarEvent>())) ?? []
        saveAgenda(events, visible: visible, now: now)

        let upcoming = events
            .filter { $0.reminderMinutes != nil && visible.contains($0.mode) }
            .flatMap { event in
                AppEvents.occurrences(of: event, in: range).map { occurrence in
                    (event: event, start: occurrence.start, fire: occurrence.start.addingTimeInterval(-TimeInterval((event.reminderMinutes ?? 0) * 60)))
                }
            }
            .filter { $0.fire > now }
            .sorted { $0.fire < $1.fire }
            .prefix(Self.maxScheduled)

        for (index, item) in upcoming.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = item.event.title
            let minutes = item.event.reminderMinutes ?? 0
            let time = item.start.formatted(date: .omitted, time: .shortened)
            content.body = minutes == 0 ? "Ahora · \(item.event.mode.title)" : "A las \(time) · en \(minutes) min · \(item.event.mode.title)"
            content.sound = .default
            content.threadIdentifier = item.event.mode.rawValue
            if item.event.kind == .workBlock || item.event.kind == .habit {
                content.categoryIdentifier = Self.category
            }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, item.fire.timeIntervalSince(now)), repeats: false)
            center.add(UNNotificationRequest(identifier: ids[index], content: content, trigger: trigger))
        }
    }

    /// Los días con trayecto avisan 15 min antes de salir. Un día libre o en casa no tiene trayecto.
    private func scheduleCommutes(now: Date) {
        let rules = ModeController.shared.availability(for: .work)
        let calendar = Calendar.current
        for (offset, id) in commuteIDs.enumerated() {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                  let trip = rules.commute(on: day).first else { continue }
            let fire = trip.start.addingTimeInterval(-15 * 60)
            guard fire > now else { continue }
            let content = UNMutableNotificationContent()
            content.title = rules.hours(on: day)?.place == .office ? "Hoy toca oficina" : "Hoy trabajas fuera"
            content.body = "Sal a las \(trip.start.formatted(date: .omitted, time: .shortened)) para llegar a las \(trip.end.formatted(date: .omitted, time: .shortened))."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: fire.timeIntervalSince(now), repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    /// Lo próximo de los siete días siguientes para el widget «Plan».
    private func saveAgenda(_ events: [CalendarEvent], visible: Set<PlanMode>, now: Date) {
        let week = DateInterval(start: now, duration: 7 * 24 * 3600)
        let items = events
            .filter { visible.contains($0.mode) }
            .flatMap { event in
                AppEvents.occurrences(of: event, in: week).map { occurrence in
                    AgendaItem(
                        title: event.title, start: occurrence.start, end: occurrence.end,
                        modeRaw: event.modeRaw, kindRaw: event.kindRaw, isAllDay: event.isAllDay
                    )
                }
            }
            .filter { $0.end > now }
            .sorted { $0.start < $1.start }
        AgendaSnapshot.save(Array(items.prefix(24)), mode: ModeController.shared.mode)
        WidgetCenter.shared.reloadTimelines(ofKind: "AgendaWidget")
    }

    /// Repite un aviso dentro de 10 minutos.
    func snooze(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = Self.category
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 10 * 60, repeats: false)
        center.add(UNNotificationRequest(identifier: "snooze-\(UUID().uuidString)", content: content, trigger: trigger))
    }
}
