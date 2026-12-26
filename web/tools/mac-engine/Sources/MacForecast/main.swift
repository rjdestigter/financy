import Foundation
import FinanceCore
// Reads households (version 5) and a day from stdin-listed files, writes what the engine forecasts.
struct Job: Codable { var file: String; var today: Day; var months: Int; var scenario: String? }
struct Item: Codable { var id: String; var date, nominal: Day; var name, detail: String; var account: UUID; var amount: Int; var to: UUID?; var category: UUID?; var estimate, transfer, late: Bool; var reason: String?; var lines: [Int]?; var slot: [String]? }
struct Out: Codable { var items, skipped, inBalance: [Item]; var daily: [String: [Int]]; var short: [Day]; var payoff: Day?; var totalInterest: Int? }
func item(_ i: ProjectedItem) -> Item {
  Item(id: i.id, date: i.date, nominal: i.nominal, name: i.name, detail: i.detail, account: i.accountID, amount: i.amount, to: i.toAccountID, category: i.categoryID, estimate: i.isEstimate, transfer: i.isTransfer, late: i.isLate, reason: i.movedReason, lines: i.lines?.map(\.amount),
    slot: i.cardSlot.map { ["\($0.planned)", "\($0.earliest)", "\($0.latest)", "\($0.floor)", "\($0.limit)"] })
}
let jobs = try JSONDecoder().decode([Job].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
var all: [Out] = []
for j in jobs {
  var d = try DataFile.decode(Data(contentsOf: URL(fileURLWithPath: j.file)))
  d.retirement = nil; d.payroll = nil; d.otherJobs = nil; d.budgetBook = nil
  for i in d.categories.indices { d.categories[i].monthlyBudget = 0; d.categories[i].budgetKind = nil; d.categories[i].monthPlans = nil; d.categories[i].planHistory = nil }
  for i in d.rules.indices { d.rules[i].bill = nil; d.rules[i].bills = nil }
  let t0 = Date()
  let p = ProjectionEngine.project(d, today: j.today, months: j.months, scenario: j.scenario.flatMap(RateScenario.init))
  FileHandle.standardError.write("\(j.file) \(Date().timeIntervalSince(t0))\n".data(using: .utf8)!)
  all.append(Out(items: p.items.map(item), skipped: p.skipped.map(item), inBalance: p.inBalance.map(item),
    daily: Dictionary(uniqueKeysWithValues: p.daily.map { ($0.key.uuidString, $0.value.map(\.balance)) }), short: p.shortfalls, payoff: p.mortgage?.payoffDate, totalInterest: p.mortgage?.totalInterest))
}
try enc.encode(all).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
