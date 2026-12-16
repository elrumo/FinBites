import FinanceCore
import Foundation
import SwiftData

// The SwiftData schema (DATA_AND_SYNC.md). The same models back the iCloud store and the server cache. CloudKit's
// rules hold in both: a default on every attribute, no unique constraints, optional relationships with inverses, and
// once the schema is in production, changes are additive only (a new SchemaV2 with new optional attributes or models).

public enum SchemaV1: VersionedSchema {
  public static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
  public static var models: [any PersistentModel.Type] {
    [PayslipRecord.self, StoredPDF.self, TaxProfileRecord.self, ChatRecord.self, ChatTurnRecord.self,
     DashboardRecord.self, WidgetRecord.self]
  }

  @Model public final class PayslipRecord {
    /// The server's objectId in server mode.
    public var id: String = UUID().uuidString
    public var year: Int = 0
    public var month: Int = 0
    public var kind: String?
    /// JSON `[PayslipItem]` (unkeyed rows), in order.
    public var itemsData: Data = Data()
    /// JSON `[[label, amount]]`.
    public var employerData: Data = Data()
    public var gross: Double = 0
    public var ded: Double = 0
    public var net: Double = 0
    public var rate: Double = 0
    public var ssbase: Double = 0
    public var ssacc: Double = 0
    public var taxbaseacc: Double = 0
    public var taxacc: Double = 0
    public var pensionMonthly: Double = 0
    /// Always from `checked()`, never typed in.
    public var status: String = "review"
    public var note: String?
    public var createdAt: Date = Date.now
    public var updatedAt: Date = Date.now
    @Relationship(inverse: \StoredPDF.payslips) public var pdf: StoredPDF?
    public init() {}
  }

  /// One file can hold several payslips (the ordinaria and the extra, a whole year).
  @Model public final class StoredPDF {
    /// Synced, so every device breaks a tie between two copies of a file the same way (Deduplicator).
    public var id: String = UUID().uuidString
    public var sha256: String = ""
    public var fileName: String?
    /// A CKAsset in CloudKit; nil in the server cache (the file is in Caches).
    @Attribute(.externalStorage) public var data: Data?
    @Relationship(deleteRule: .nullify) public var payslips: [PayslipRecord]? = []
    public init() {}
  }

  @Model public final class TaxProfileRecord {
    /// Synced, so every device merges two profiles of one year into the same record (Deduplicator).
    public var id: String = UUID().uuidString
    public var year: Int = 0
    /// The whole `TaxProfile` as JSON.
    public var json: Data = Data()
    public var updatedAt: Date = Date.now
    public init() {}
  }

  @Model public final class ChatRecord {
    public var id: String = UUID().uuidString
    public var title: String = ""
    public var createdAt: Date = Date.now
    public var updatedAt: Date = Date.now
    @Relationship(deleteRule: .cascade, inverse: \ChatTurnRecord.chat) public var turns: [ChatTurnRecord]? = []
    public init() {}
  }

  /// One record per turn, so two devices' turns merge instead of overwriting each other.
  @Model public final class ChatTurnRecord {
    public var id: String = UUID().uuidString
    public var at: Date = Date.now
    public var role: String = "user"
    public var content: String = ""
    /// JSON: context, reasoning, tool events.
    public var stepsData: Data?
    /// JSON `[{name, type, url?, text?}]`; images as data URLs.
    @Attribute(.externalStorage) public var filesData: Data?
    public var chat: ChatRecord?
    public init() {}
  }

  @Model public final class DashboardRecord {
    public var id: String = UUID().uuidString
    public var title: String = ""
    public var updatedAt: Date = Date.now
    @Relationship(deleteRule: .cascade, inverse: \WidgetRecord.dashboard) public var widgets: [WidgetRecord]? = []
    public init() {}
  }

  @Model public final class WidgetRecord {
    public var id: String = UUID().uuidString
    /// Fractional, so an insert doesn't rewrite its siblings.
    public var order: Double = 0
    public var title: String = ""
    public var prompt: String = ""
    /// ≤ 20 kB (cleanDashboard).
    public var body: String = ""
    public var wide: Bool = false
    public var dashboard: DashboardRecord?
    public init() {}
  }
}

/// V1 plus accounts and movements (Cuentas, Movimientos). New models only, so the migration is lightweight and the
/// CloudKit schema grows by two record types (deploy them to production before shipping a build that has them).
public enum SchemaV2: VersionedSchema {
  public static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
  public static var models: [any PersistentModel.Type] { SchemaV1.models + [AccountRecord.self, TransactionRecord.self] }

  /// One account (MoneyBook, shared/utils/money.ts › Account).
  @Model public final class AccountRecord {
    public var id: String = UUID().uuidString
    /// The whole `Account` as JSON.
    public var json: Data = Data()
    public init() {}
  }

  /// One movement. `account`, `externalId` and `bookingDate` are columns too, to fetch and fold duplicates by them.
  @Model public final class TransactionRecord {
    public var id: String = UUID().uuidString
    public var account: String = ""
    /// The bank's id or `keyOf()`: two devices importing one file make the same ones (Deduplicator).
    public var externalId: String = ""
    /// YYYY-MM-DD
    public var bookingDate: String = ""
    /// The whole `Txn` as JSON.
    public var json: Data = Data()
    public init() {}
  }
}

public enum FinanceMigrations: SchemaMigrationPlan {
  public static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self] }
  public static var stages: [MigrationStage] { [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)] }
}

/// The current schema, for every container.
let currentSchema = Schema(versionedSchema: SchemaV2.self)

public typealias PayslipRecord = SchemaV1.PayslipRecord
public typealias StoredPDF = SchemaV1.StoredPDF
public typealias TaxProfileRecord = SchemaV1.TaxProfileRecord
public typealias ChatRecord = SchemaV1.ChatRecord
public typealias ChatTurnRecord = SchemaV1.ChatTurnRecord
public typealias DashboardRecord = SchemaV1.DashboardRecord
public typealias WidgetRecord = SchemaV1.WidgetRecord
public typealias AccountRecord = SchemaV2.AccountRecord
public typealias TransactionRecord = SchemaV2.TransactionRecord

// MARK: - Mapping to and from FinanceCore's values

extension PayslipRecord {
  public var items: [PayslipItem] {
    get { (try? JSONDecoder().decode([PayslipItem].self, from: itemsData)) ?? [] }
    set { itemsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
  }
  public var employer: [EmployerLine] {
    get { (try? JSONDecoder().decode([EmployerLine].self, from: employerData)) ?? [] }
    set { employerData = (try? JSONEncoder().encode(newValue)) ?? Data() }
  }

  /// The payslip's fields, with status and note from `checked()`. `createdAt` and `updatedAt` are kept when they're
  /// dates; the PDF isn't touched.
  public func apply(_ payslip: Payslip) {
    let p = checked(payslip)
    id = p.id; year = p.year; month = p.month; kind = p.kind; items = p.items; employer = p.employer
    gross = p.gross; ded = p.ded; net = p.net; rate = p.rate; ssbase = p.ssbase; ssacc = p.ssacc
    taxbaseacc = p.taxbaseacc; taxacc = p.taxacc; pensionMonthly = p.pensionMonthly
    status = p.status.rawValue; note = p.note
    if let d = p.createdAt.flatMap(parseISODate) { createdAt = d }
    updatedAt = p.updatedAt.flatMap(parseISODate) ?? Date.now
  }
}

extension Payslip {
  public init(_ r: PayslipRecord) {
    self.init(id: r.id, year: r.year, month: r.month, kind: r.kind, items: r.items, employer: r.employer,
              gross: r.gross, ded: r.ded, net: r.net, rate: r.rate, ssbase: r.ssbase, ssacc: r.ssacc,
              taxbaseacc: r.taxbaseacc, taxacc: r.taxacc, pensionMonthly: r.pensionMonthly,
              status: PayslipStatus(rawValue: r.status) ?? .review, note: r.note, fileName: r.pdf?.fileName,
              hasPdf: r.pdf == nil ? nil : true, createdAt: isoString(r.createdAt), updatedAt: isoString(r.updatedAt))
  }
}

extension AccountRecord {
  public var account: Account? { try? JSONDecoder().decode(Account.self, from: json) }
  public func apply(_ a: Account) {
    id = a.id
    json = (try? JSONEncoder().encode(a)) ?? Data()
  }
}

extension TransactionRecord {
  public var txn: Txn? { try? JSONDecoder().decode(Txn.self, from: json) }
  public func apply(_ t: Txn) {
    var t = t
    t.eur = nil
    id = t.id; account = t.account; externalId = t.externalId; bookingDate = t.bookingDate
    json = (try? JSONEncoder().encode(t)) ?? Data()
  }
}

extension TaxProfileRecord {
  public func apply(_ p: TaxProfile) {
    year = p.year
    json = Data(p.json.stringify().utf8)
    updatedAt = Date.now
  }
}

extension TaxProfile {
  /// nil when the stored JSON isn't a valid profile.
  public init?(_ r: TaxProfileRecord) {
    guard let v = try? JSONValue.parse(r.json), let p = try? cleanProfile(v) else { return nil }
    self = p
  }
}
