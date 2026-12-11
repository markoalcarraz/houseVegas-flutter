import 'enums.dart';

const floorCount = 6;

class DomainException implements Exception {
  DomainException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Single source of truth for what a room "is" right now. Mirrored in the API.
/// Priority: out of service > maintenance > occupied > reserved > cleaning > available.
RoomStatus effectiveStatus({
  required RoomBlock? block,
  required Iterable<ContractStatus> openContracts,
  bool hasBlockingTicket = false,
}) {
  if (block == RoomBlock.outOfService) return RoomStatus.outOfService;
  if (block == RoomBlock.maintenance || hasBlockingTicket) {
    return RoomStatus.maintenance;
  }
  // ACTIVE = checked in and not checked out (overstay still counts as occupied).
  if (openContracts.contains(ContractStatus.active)) return RoomStatus.occupied;
  if (openContracts.contains(ContractStatus.reserved)) return RoomStatus.reserved;
  if (block == RoomBlock.cleaningOrTurnover) {
    return RoomStatus.cleaningOrTurnover;
  }
  return RoomStatus.available;
}

void validateRoom({
  required int floor,
  required String code,
  required Iterable<int?> ratesCents,
}) {
  if (floor < 1 || floor > floorCount) {
    throw DomainException('El piso debe estar entre 1 y $floorCount');
  }
  if (code.trim().isEmpty) throw DomainException('El código es obligatorio');
  if (ratesCents.any((r) => r != null && r < 0)) {
    throw DomainException('Las tarifas no pueden ser negativas');
  }
}

// ---------------- contracts ----------------

/// Half-open intervals [start, end); null end = open-ended. Same SQL rule in the API.
bool overlaps(DateTime aStart, DateTime? aEnd, DateTime bStart, DateTime? bEnd) =>
    (bEnd == null || aStart.isBefore(bEnd)) && (aEnd == null || bStart.isBefore(aEnd));

void validateContract({
  required BillingCycle cycle,
  required DateTime start,
  required DateTime? end,
  required int rateCents,
  required int depositCents,
}) {
  if (end != null && !end.isAfter(start)) {
    throw DomainException('La fecha de fin debe ser posterior al inicio');
  }
  if (cycle != BillingCycle.monthly && end == null) {
    throw DomainException('Las estadías por noche u hora requieren fecha de fin');
  }
  if (rateCents < 0 || depositCents < 0) {
    throw DomainException('Los montos no pueden ser negativos');
  }
}

/// Nights or hours billed for a stay (any started unit counts). Monthly -> 1 period.
int stayUnits(BillingCycle cycle, DateTime start, DateTime end) {
  final minutes = end.difference(start).inMinutes;
  return switch (cycle) {
    BillingCycle.monthly => 1,
    BillingCycle.nightly => ((minutes + 24 * 60 - 1) ~/ (24 * 60)).clamp(1, 1 << 30),
    BillingCycle.hourly => ((minutes + 59) ~/ 60).clamp(1, 1 << 30),
  };
}

/// "2026-12"
String periodOf(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

/// Day [day] of month (y, m), clamped to the month's last day (31 -> 28/29/30).
DateTime clampedDate(int y, int m, int day) {
  final last = DateTime(y, m + 1, 0).day;
  return DateTime(y, m, day > last ? last : day);
}

/// Same day-of-month [months] later, clamped (31 Jan + 1 -> 28/29 Feb).
DateTime addMonths(DateTime d, int months, {int? day}) =>
    clampedDate(d.year, d.month + months, day ?? d.day);

/// Rent due date within [period] ("YYYY-MM"): the contract's pay day (default: start day).
DateTime monthlyDueDate(DateTime leaseStart, String period, {int? dueDay}) =>
    clampedDate(int.parse(period.substring(0, 4)), int.parse(period.substring(5, 7)), dueDay ?? leaseStart.day);

/// Next monthly due date on or after [now]'s day (the first one is the lease start).
DateTime nextMonthlyDue(DateTime leaseStart, DateTime now, {int? dueDay}) {
  final today = DateTime(now.year, now.month, now.day);
  final start = DateTime(leaseStart.year, leaseStart.month, leaseStart.day);
  if (!start.isBefore(today)) return start;
  final thisMonth = monthlyDueDate(leaseStart, periodOf(today), dueDay: dueDay);
  return thisMonth.isBefore(today)
      ? monthlyDueDate(leaseStart, periodOf(DateTime(today.year, today.month + 1)), dueDay: dueDay)
      : thisMonth;
}

void validateDueDay(int? d) {
  if (d != null && (d < 1 || d > 31)) throw DomainException('El día de pago debe estar entre 1 y 31');
}

/// Splits [totalCents] into [n] installments that add up exactly (first ones absorb the remainder).
List<({int amountCents, DateTime dueDate})> installments(
    int totalCents, int n, DateTime firstDue, InstallmentInterval every) {
  if (n < 1 || n > 60) throw DomainException('Entre 1 y 60 cuotas');
  if (totalCents < n) throw DomainException('El monto es muy pequeño para $n cuotas');
  final base = totalCents ~/ n, rest = totalCents % n;
  return [
    for (var i = 0; i < n; i++)
      (
        amountCents: base + (i < rest ? 1 : 0),
        dueDate: switch (every) {
          InstallmentInterval.weekly => firstDue.add(Duration(days: 7 * i)),
          InstallmentInterval.biweekly => firstDue.add(Duration(days: 15 * i)),
          InstallmentInterval.monthly => addMonths(firstDue, i),
        },
      ),
  ];
}

// ---------------- ledger ----------------

typedef LedgerLine = ({String id, int amountCents, String? voidsId});

/// Sum of lines that are neither voided nor void entries themselves.
int ledgerTotal(Iterable<LedgerLine> lines) {
  final voided = {for (final l in lines) if (l.voidsId != null) l.voidsId};
  return lines
      .where((l) => l.voidsId == null && !voided.contains(l.id))
      .fold(0, (s, l) => s + l.amountCents);
}

/// Positive = the occupant owes money.
int balanceCents(Iterable<LedgerLine> charges, Iterable<LedgerLine> payments) =>
    ledgerTotal(charges) - ledgerTotal(payments);

typedef ChargeLine = ({String id, int amountCents, DateTime? dueDate, DateTime createdAt, String? voidsId});
typedef PaymentLine = ({String id, int amountCents, String? chargeId, String? voidsId});

class Allocation {
  Allocation(this.paid, this.creditCents);

  /// Live charge id -> amount covered by payments.
  final Map<String, int> paid;

  /// Payments left over after covering every charge (saldo a favor).
  final int creditCents;
}

/// Spreads payments over charges: payments aimed at a charge go there first (overflow
/// goes to the pool), the rest pays the oldest-due charges first (FIFO).
/// Invariant: Σ(charge − paid) − credit == balanceCents(...).
Allocation allocatePayments(List<ChargeLine> charges, List<PaymentLine> payments) {
  final voidedC = {for (final l in charges) if (l.voidsId != null) l.voidsId};
  final voidedP = {for (final l in payments) if (l.voidsId != null) l.voidsId};
  final cs = charges.where((l) => l.voidsId == null && !voidedC.contains(l.id)).toList()
    ..sort((a, b) {
      final c = (a.dueDate ?? a.createdAt).compareTo(b.dueDate ?? b.createdAt);
      return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
    });
  final amount = {for (final c in cs) c.id: c.amountCents};
  final paid = {for (final c in cs) c.id: 0};
  var pool = 0;
  for (final p in payments.where((l) => l.voidsId == null && !voidedP.contains(l.id))) {
    final target = p.chargeId;
    if (target != null && amount.containsKey(target)) {
      final take = p.amountCents < amount[target]! - paid[target]! ? p.amountCents : amount[target]! - paid[target]!;
      paid[target] = paid[target]! + take;
      pool += p.amountCents - take;
    } else {
      pool += p.amountCents;
    }
  }
  for (final c in cs) {
    if (pool == 0) break;
    final need = c.amountCents - paid[c.id]!;
    final take = pool < need ? pool : need;
    paid[c.id] = paid[c.id]! + take;
    pool -= take;
  }
  return Allocation(paid, pool);
}

ChargeState chargeState(int amountCents, int paidCents, DateTime? dueDate, DateTime now) {
  if (paidCents >= amountCents) return ChargeState.paid;
  if (dueDate != null && dueDate.isBefore(DateTime(now.year, now.month, now.day))) return ChargeState.overdue;
  return paidCents > 0 ? ChargeState.partial : ChargeState.pending;
}

// ---------------- reminders (local notifications) ----------------

class ReminderInput {
  ReminderInput({
    required this.roomId,
    required this.roomCode,
    required this.occupant,
    required this.cycle,
    required this.startAt,
    required this.endAt,
    required this.dueDay,
    required this.rateCents,
    required this.openCharges,
    required this.chargeDueDays,
  });
  final String roomId, roomCode, occupant;
  final BillingCycle cycle;
  final DateTime startAt;
  final DateTime? endAt;
  final int? dueDay;
  final int rateCents;

  /// Unpaid charges (remaining > 0).
  final List<({String label, int remainingCents, DateTime? dueDate})> openCharges;

  /// Due days (y-m-d) of every live rent charge, paid or not (to avoid duplicate rent reminders).
  final Set<DateTime> chargeDueDays;
}

typedef Reminder = ({DateTime at, String title, String body, String roomId});

/// Upcoming reminders for active contracts, soonest first, at most [max] (iOS keeps 64).
List<Reminder> buildReminders(List<ReminderInput> contracts, DateTime now,
    {int daysBefore = 3, int hour = 9, int max = 60, String Function(int cents)? money}) {
  money ??= (c) => 'S/ ${(c / 100).toStringAsFixed(2)}';
  final out = <Reminder>[];
  DateTime at(DateTime day, {int daysEarlier = 0}) => DateTime(day.year, day.month, day.day - daysEarlier, hour);
  final nextMorning = now.hour < hour ? at(now) : at(now.add(const Duration(days: 1)));

  void dueReminders(ReminderInput c, DateTime due, String what) {
    final who = 'Hab. ${c.roomCode} · ${c.occupant}';
    if (daysBefore > 0) {
      out.add((at: at(due, daysEarlier: daysBefore), title: 'Vence en $daysBefore días: $what', body: who, roomId: c.roomId));
    }
    out.add((at: at(due), title: 'Vence hoy: $what', body: who, roomId: c.roomId));
  }

  for (final c in contracts) {
    var overdue = 0;
    for (final ch in c.openCharges) {
      final due = ch.dueDate;
      if (due == null) continue;
      if (DateTime(due.year, due.month, due.day).isBefore(DateTime(now.year, now.month, now.day))) {
        overdue += ch.remainingCents;
      } else {
        dueReminders(c, due, '${ch.label} ${money(ch.remainingCents)}');
      }
    }
    if (overdue > 0) {
      out.add((
        at: nextMorning,
        title: 'Pago vencido: ${money(overdue)}',
        body: 'Hab. ${c.roomCode} · ${c.occupant}',
        roomId: c.roomId,
      ));
    }
    if (c.cycle == BillingCycle.monthly) {
      final next = nextMonthlyDue(c.startAt, now, dueDay: c.dueDay);
      final day = DateTime(next.year, next.month, next.day);
      final beforeEnd = c.endAt == null || next.isBefore(c.endAt!);
      if (beforeEnd && !c.chargeDueDays.contains(day)) {
        dueReminders(c, next, 'alquiler ${money(c.rateCents)}');
      }
    }
    final end = c.endAt;
    if (end != null) {
      final monthly = c.cycle == BillingCycle.monthly;
      out.add((
        at: monthly ? at(end, daysEarlier: 7) : end.subtract(const Duration(hours: 1)),
        title: monthly ? 'Contrato termina el ${end.day}/${end.month}' : 'Estadía termina a las ${end.hour}:${end.minute.toString().padLeft(2, '0')}',
        body: 'Hab. ${c.roomCode} · ${c.occupant}',
        roomId: c.roomId,
      ));
    }
  }
  return (out.where((r) => r.at.isAfter(now)).toList()..sort((a, b) => a.at.compareTo(b.at))).take(max).toList();
}

// ---------------- meters ----------------

/// Consumption (milli-units) × tariff (céntimos per unit), rounded half up.
int utilityChargeCents(int previousMilli, int currentMilli, int tariffCentsPerUnit) {
  if (currentMilli < previousMilli) {
    throw DomainException('La lectura no puede ser menor que la anterior');
  }
  return ((currentMilli - previousMilli) * tariffCentsPerUnit + 500) ~/ 1000;
}
