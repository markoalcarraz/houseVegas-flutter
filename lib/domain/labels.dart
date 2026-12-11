import 'enums.dart';

// Centralized Spanish labels; screens never hardcode status text.

const roomStatusLabel = {
  RoomStatus.available: 'Disponible',
  RoomStatus.reserved: 'Reservada',
  RoomStatus.occupied: 'Ocupada',
  RoomStatus.cleaningOrTurnover: 'Limpieza',
  RoomStatus.maintenance: 'Mantenimiento',
  RoomStatus.outOfService: 'Fuera de servicio',
};

const roomBlockLabel = {
  RoomBlock.cleaningOrTurnover: 'Limpieza',
  RoomBlock.maintenance: 'Mantenimiento',
  RoomBlock.outOfService: 'Fuera de servicio',
};

const contractStatusLabel = {
  ContractStatus.reserved: 'Reservado',
  ContractStatus.active: 'Activo',
  ContractStatus.ended: 'Finalizado',
  ContractStatus.cancelled: 'Cancelado',
};

const billingCycleLabel = {
  BillingCycle.monthly: 'Mensual',
  BillingCycle.nightly: 'Por noche',
  BillingCycle.hourly: 'Por hora',
};

const chargeTypeLabel = {
  ChargeType.rent: 'Alquiler',
  ChargeType.deposit: 'Garantía',
  ChargeType.utility: 'Servicios',
  ChargeType.penalty: 'Penalidad',
  ChargeType.other: 'Otro',
};

const paymentMethodLabel = {
  PaymentMethod.cash: 'Efectivo',
  PaymentMethod.transfer: 'Transferencia',
  PaymentMethod.yapePlin: 'Yape / Plin',
  PaymentMethod.card: 'Tarjeta',
};

const meterTypeLabel = {
  MeterType.electric: 'Luz (kWh)',
  MeterType.water: 'Agua (m³)',
};

const ticketStatusLabel = {
  TicketStatus.open: 'Abierto',
  TicketStatus.inProgress: 'En proceso',
  TicketStatus.resolved: 'Resuelto',
  TicketStatus.cancelled: 'Cancelado',
};

const ticketPriorityLabel = {
  TicketPriority.low: 'Baja',
  TicketPriority.medium: 'Media',
  TicketPriority.high: 'Alta',
};

const userRoleLabel = {
  UserRole.admin: 'Administrador',
  UserRole.operator: 'Operador',
};

const syncStatusLabel = {
  SyncStatus.pending: 'Pendiente',
  SyncStatus.synced: 'Sincronizado',
  SyncStatus.conflict: 'Conflicto',
  SyncStatus.error: 'Error',
};

String formatDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

String formatDateTime(DateTime d) =>
    '${formatDate(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

const chargeStateLabel = {
  ChargeState.paid: 'Pagado',
  ChargeState.partial: 'Pago parcial',
  ChargeState.pending: 'Pendiente',
  ChargeState.overdue: 'Vencido',
};

const installmentIntervalLabel = {
  InstallmentInterval.weekly: 'Semanal',
  InstallmentInterval.biweekly: 'Quincenal',
  InstallmentInterval.monthly: 'Mensual',
};
