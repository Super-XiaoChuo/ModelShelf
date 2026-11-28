import Foundation
import ModelShelfControl
import ModelShelfCore

/// How each model is used, kept on this Mac only (`usage.json`, 0600). Models
/// are known by their place inside the library, the same on both sides, so
/// the record follows a model when it moves.
public final class UsageLog {
  struct Record: Codable {
    /// Day ("2026-11-28") → the programs seen using it that day.
    var days: [String: [String]] = [:]
    var fetches: [Date] = []
    var aiFetches: [Date] = []
    var aiRequests = 0
  }
  struct Book: Codable {
    var since: Date
    var models: [String: Record] = [:]
    /// Days on which the app was running and looked at what was in use.
    var sampled: [String]? = []
  }
  private let store: JournalStore
  private var book: Book
  private var dirty = false, lastSave = Date.distantPast
  /// How long days of use are kept.
  static let keepDays = 180

  public init(store: JournalStore, now: Date = Date()) {
    self.store = store
    book = (try? store.read(Book.self, name: "usage.json")) ?? Book(since: now)
  }
  public var since: Date { book.since }

  static func day(_ date: Date) -> String {
    let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }
  /// Programs that had a model's files open, or had probably loaded it.
  public func noteUse(_ users: [String: [String]], now: Date = Date()) {
    let today = Self.day(now)
    if book.sampled?.contains(today) != true {
      book.sampled = Array(((book.sampled ?? []) + [today]).suffix(Self.keepDays))
      dirty = true
    }
    for (target, apps) in users where !apps.isEmpty {
      var record = book.models[target] ?? Record()
      let seen = record.days[today] ?? []
      let merged = seen + apps.filter { !seen.contains($0) }
      guard merged != seen || record.days[today] == nil else { continue }
      record.days[today] = merged
      book.models[target] = record
      dirty = true
    }
    saveSoon(now)
  }
  public func noteFetch(_ target: String, byAI: Bool, now: Date = Date()) {
    var record = book.models[target] ?? Record()
    if byAI { record.aiFetches.append(now) } else { record.fetches.append(now) }
    record.fetches = Array(record.fetches.suffix(200))
    record.aiFetches = Array(record.aiFetches.suffix(200))
    book.models[target] = record
    dirty = true
    save(now)
  }
  public func noteRequest(_ target: String, now: Date = Date()) {
    var record = book.models[target] ?? Record()
    record.aiRequests += 1
    book.models[target] = record
    dirty = true
    saveSoon(now)
  }
  public func summary(_ target: String, now: Date = Date()) -> UsageSummary {
    let cal = Calendar(identifier: .gregorian)
    let start30 = Self.day(cal.date(byAdding: .day, value: -29, to: now) ?? now)
    let start90 = Self.day(cal.date(byAdding: .day, value: -89, to: now) ?? now)
    let sampled = book.sampled ?? []
    let sampled30 = sampled.filter { $0 >= start30 }.count, sampled90 = sampled.filter { $0 >= start90 }.count
    guard let record = book.models[target] else { return UsageSummary(daysSampled30: sampled30, daysSampled90: sampled90) }
    let days = record.days.keys.sorted()
    var counts = [String: Int]()
    for apps in record.days.values { for app in apps { counts[app, default: 0] += 1 } }
    let lastDay = days.last.flatMap { day -> Date? in
      let f = DateFormatter()
      f.calendar = cal
      f.locale = Locale(identifier: "en_US_POSIX")
      f.dateFormat = "yyyy-MM-dd"
      return f.date(from: day)
    }
    let allFetches = (record.fetches + record.aiFetches).sorted()
    return UsageSummary(
      daysUsed30: days.filter { $0 >= start30 }.count,
      daysUsed90: days.filter { $0 >= start90 }.count,
      lastUsed: lastDay,
      apps: counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key),
      fetches: record.fetches.count, aiFetches: record.aiFetches.count, lastFetched: allFetches.last,
      aiRequests: record.aiRequests, daysSampled30: sampled30, daysSampled90: sampled90)
  }
  /// Writes at most once a minute while only days of use change.
  private func saveSoon(_ now: Date) {
    guard dirty, now.timeIntervalSince(lastSave) >= 60 else { return }
    save(now)
  }
  public func save(_ now: Date = Date()) {
    guard dirty else { return }
    let oldest = Self.day(Calendar(identifier: .gregorian).date(byAdding: .day, value: -Self.keepDays, to: now) ?? now)
    for (target, var record) in book.models {
      record.days = record.days.filter { $0.key >= oldest }
      book.models[target] = record
    }
    do {
      try store.save(book, name: "usage.json")
      dirty = false
      lastSave = now
    } catch {}
  }
}
