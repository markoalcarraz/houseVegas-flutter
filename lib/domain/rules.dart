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
