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

const billingCycleLabel = {
  BillingCycle.monthly: 'Mensual',
  BillingCycle.nightly: 'Por noche',
  BillingCycle.hourly: 'Por hora',
};

const syncStatusLabel = {
  SyncStatus.pending: 'Pendiente',
  SyncStatus.synced: 'Sincronizado',
  SyncStatus.conflict: 'Conflicto',
  SyncStatus.error: 'Error',
};
