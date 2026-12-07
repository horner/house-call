import SwiftUI

enum TVDeviceSeenTime {
    static func text(for seen: Date, relativeTo now: Date, locale: Locale, calendar: Calendar) -> Text {
        let age = now.timeIntervalSince(seen)
        if (0..<3600).contains(age) {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.unitsStyle = .short
            formatter.dateTimeStyle = .named
            formatter.formattingContext = .beginningOfSentence
            let minutes = Int(age / 60)
            let elapsed = minutes == 0 ? DateComponents(second: 0) : DateComponents(minute: -minutes)
            return Text(verbatim: formatter.localizedString(from: elapsed))
        }

        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        if calendar.isDate(seen, inSameDayAs: now) {
            style = style.hour().minute()
        } else {
            style = style.month(.abbreviated).day()
            if !calendar.isDate(seen, equalTo: now, toGranularity: .year) {
                style = style.year()
            }
        }
        return Text(verbatim: seen.formatted(style))
    }
}
