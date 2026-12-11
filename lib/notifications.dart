import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'data/local/contracts_ops.dart';
import 'data/local/db.dart';
import 'domain/enums.dart';
import 'domain/labels.dart';
import 'domain/money.dart';
import 'domain/rules.dart';
import 'ui/room_detail_page.dart';

/// Local (offline) payment reminders. Tapping one opens the room.
/// Rescheduled from local data whenever contracts or the ledger change.
class Notifier {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static final navigatorKey = GlobalKey<NavigatorState>();

  /// Room to open once the user is logged in (app launched from a notification).
  static String? pendingRoomId;

  static bool get supported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'cobranza',
      'Cobranza y vencimientos',
      channelDescription: 'Alquileres, cuotas y estadías por vencer',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );

  static Future<void> init() async {
    if (!supported) return;
    tzdata.initializeTimeZones();
    // ponytail: building is in Peru; use flutter_timezone if devices may run in another zone.
    tz.setLocalLocation(tz.getLocation('America/Lima'));
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
      ),
      onDidReceiveNotificationResponse: (r) => openRoom(r.payload),
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) pendingRoomId = launch!.notificationResponse?.payload;
    await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
  }

  /// True while a user is logged in (HomePage mounted). Rooms never open from the login screen.
  static bool loggedIn = false;

  static void openRoom(String? roomId) {
    final nav = navigatorKey.currentState;
    if (roomId == null || roomId.isEmpty) return;
    if (nav == null || !loggedIn) {
      pendingRoomId = roomId;
      return;
    }
    nav.push(MaterialPageRoute(builder: (_) => RoomDetailPage(roomId: roomId)));
  }

  /// Call after login: opens the room of the notification that launched the app.
  static void consumePending() {
    final id = pendingRoomId;
    pendingRoomId = null;
    if (id != null) openRoom(id);
  }

  /// Re-plans all reminders whenever contracts / ledger change (debounced). Cancel on logout.
  static StreamSubscription<void> watch(AppDb db) {
    Timer? debounce;
    return db
        .customSelect('SELECT 1', readsFrom: {db.contracts, db.charges, db.payments, db.rooms, db.syncMeta})
        .watch()
        .listen((_) {
      debounce?.cancel();
      debounce = Timer(const Duration(seconds: 2), () => reschedule(db));
    });
  }

  static Future<void> reschedule(AppDb db) async {
    if (!supported) return;
    await _plugin.cancelAll();
    if (await db.getMeta('notify_enabled') == 'false') return;
    final days = int.tryParse(await db.getMeta('notify_days_before') ?? '') ?? 3;
    final reminders = buildReminders(await reminderInputs(db), DateTime.now(), daysBefore: days, money: formatSoles);
    for (final (i, r) in reminders.indexed) {
      await _plugin.zonedSchedule(
        id: i,
        title: r.title,
        body: r.body,
        payload: r.roomId,
        scheduledDate: tz.TZDateTime.from(r.at, tz.local),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  }

  static Future<void> cancelAll() async {
    if (supported) await _plugin.cancelAll();
  }
}

Future<List<ReminderInput>> reminderInputs(AppDb db) async => [
      for (final v in await db.activeContractViews())
        ReminderInput(
          roomId: v.room.id,
          roomCode: v.room.code,
          occupant: v.occupant.fullName,
          cycle: v.contract.billingCycle,
          startAt: v.contract.startAt,
          endAt: v.contract.endAt,
          dueDay: v.contract.dueDay,
          rateCents: v.contract.rateCents,
          openCharges: [
            for (final c in v.ledger.charges)
              if (c.remainingCents > 0)
                (
                  label: c.charge.description.isEmpty ? chargeTypeLabel[c.charge.type]! : c.charge.description,
                  remainingCents: c.remainingCents,
                  dueDate: c.charge.dueDate,
                ),
          ],
          chargeDueDays: {
            for (final c in v.ledger.charges)
              if (c.charge.type == ChargeType.rent && c.charge.dueDate != null)
                DateTime(c.charge.dueDate!.year, c.charge.dueDate!.month, c.charge.dueDate!.day),
          },
        ),
    ];
