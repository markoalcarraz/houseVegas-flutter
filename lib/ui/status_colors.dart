import 'package:flutter/material.dart';

import '../domain/enums.dart';

const roomStatusColor = {
  RoomStatus.available: Color(0xFF2E7D32),
  RoomStatus.reserved: Color(0xFF1565C0),
  RoomStatus.occupied: Color(0xFFC62828),
  RoomStatus.cleaningOrTurnover: Color(0xFFF9A825),
  RoomStatus.maintenance: Color(0xFFEF6C00),
  RoomStatus.outOfService: Color(0xFF616161),
};
