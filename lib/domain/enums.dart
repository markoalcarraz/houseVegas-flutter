// Enum names are the wire format (stored as text in SQLite, sent to the API).
// C# side parses them case-insensitively, so never rename a value.

enum SyncStatus { pending, synced, conflict, error }

/// Manual block set by staff. Occupied/reserved are derived from contracts.
enum RoomBlock { cleaningOrTurnover, maintenance, outOfService }

/// Effective status shown to the user, computed by [effectiveStatus].
enum RoomStatus {
  available,
  reserved,
  occupied,
  cleaningOrTurnover,
  maintenance,
  outOfService,
}

enum ContractStatus { reserved, active, ended, cancelled }

/// Monthly = normal rent; nightly/hourly = stays.
enum BillingCycle { monthly, nightly, hourly }

enum ChargeType { rent, deposit, utility, penalty, other }

enum PaymentMethod { cash, transfer, yapePlin, card }

enum MeterType { electric, water }

enum TicketStatus { open, inProgress, resolved, cancelled }

enum TicketPriority { low, medium, high }

enum UserRole { admin, operator }

// ---- local only (not stored / not synced) ----

/// Per-charge payment state, derived by [allocatePayments].
enum ChargeState { paid, partial, pending, overdue }

/// Spacing between installments (cuotas).
enum InstallmentInterval { weekly, biweekly, monthly }
