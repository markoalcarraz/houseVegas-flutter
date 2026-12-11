import 'package:flutter_test/flutter_test.dart';
import 'package:house_vegas/domain/enums.dart';
import 'package:house_vegas/domain/money.dart';
import 'package:house_vegas/domain/rules.dart';

void main() {
  test('effectiveStatus priority', () {
    RoomStatus s(RoomBlock? b, [List<ContractStatus> c = const [], bool t = false]) =>
        effectiveStatus(block: b, openContracts: c, hasBlockingTicket: t);

    expect(s(null), RoomStatus.available);
    expect(s(RoomBlock.cleaningOrTurnover), RoomStatus.cleaningOrTurnover);
    expect(s(null, [ContractStatus.reserved]), RoomStatus.reserved);
    expect(s(RoomBlock.cleaningOrTurnover, [ContractStatus.reserved]), RoomStatus.reserved);
    expect(s(null, [ContractStatus.reserved, ContractStatus.active]), RoomStatus.occupied);
    expect(s(null, [ContractStatus.active], true), RoomStatus.maintenance);
    expect(s(RoomBlock.maintenance, [ContractStatus.active]), RoomStatus.maintenance);
    expect(s(RoomBlock.outOfService, [ContractStatus.active], true), RoomStatus.outOfService);
  });

  test('validateRoom', () {
    validateRoom(floor: 6, code: '601', ratesCents: [null, 0]);
    expect(() => validateRoom(floor: 0, code: 'A', ratesCents: []), throwsA(isA<DomainException>()));
    expect(() => validateRoom(floor: 7, code: 'A', ratesCents: []), throwsA(isA<DomainException>()));
    expect(() => validateRoom(floor: 1, code: ' ', ratesCents: []), throwsA(isA<DomainException>()));
    expect(() => validateRoom(floor: 1, code: 'A', ratesCents: [-1]), throwsA(isA<DomainException>()));
  });

  test('money', () {
    expect(formatSoles(0), 'S/ 0.00');
    expect(formatSoles(123456789), 'S/ 1,234,567.89');
    expect(formatSoles(-5), '-S/ 0.05');
    expect(parseSoles(''), null);
    expect(parseSoles('350'), 35000);
    expect(parseSoles('350.5'), 35050);
    expect(parseSoles('350,50'), 35050);
    expect(parseSoles('S/ 1,234.56'), 123456);
    expect(parseSoles('0.1'), 10);
    expect(() => parseSoles('1.234'), throwsFormatException);
    expect(() => parseSoles('-5'), throwsFormatException);
    expect(() => parseSoles('abc'), throwsFormatException);
  });
}
