import 'package:flutter/material.dart';

import '../data/local/db.dart';
import '../domain/enums.dart';
import '../domain/labels.dart';
import '../domain/rules.dart';
import 'room_detail_page.dart';
import 'room_form_page.dart';
import 'status_colors.dart';

class FloorsPage extends StatelessWidget {
  const FloorsPage({super.key, required this.db});
  final AppDb db;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('House Vegas'),
        actions: [
          StreamBuilder<int>(
            stream: db.watchPendingCount(),
            builder: (_, s) => Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Chip(
                avatar: const Icon(Icons.cloud_upload_outlined, size: 18),
                label: Text('Pendientes: ${s.data ?? 0}'),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: const Text('Habitación'),
        onPressed: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => RoomFormPage(db: db))),
      ),
      body: StreamBuilder<List<RoomView>>(
        stream: db.watchRoomViews(),
        builder: (context, s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final views = s.data!;
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
            children: [
              const _Legend(),
              for (var f = floorCount; f >= 1; f--)
                _FloorSection(
                  db: db,
                  floor: f,
                  views: views.where((v) => v.room.floor == f).toList(),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _FloorSection extends StatelessWidget {
  const _FloorSection({required this.db, required this.floor, required this.views});
  final AppDb db;
  final int floor;
  final List<RoomView> views;

  @override
  Widget build(BuildContext context) {
    final occupied = views.where((v) => v.status == RoomStatus.occupied).length;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Piso $floor  ·  $occupied/${views.length} ocupadas',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (views.isEmpty)
              const Text('Sin habitaciones')
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [for (final v in views) _RoomTile(db: db, view: v)],
              ),
          ],
        ),
      ),
    );
  }
}

class _RoomTile extends StatelessWidget {
  const _RoomTile({required this.db, required this.view});
  final AppDb db;
  final RoomView view;

  @override
  Widget build(BuildContext context) {
    final color = roomStatusColor[view.status]!;
    return Semantics(
      button: true,
      label: 'Habitación ${view.room.code}, ${roomStatusLabel[view.status]}',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => RoomDetailPage(db: db, roomId: view.room.id))),
        child: Container(
          width: 84,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            border: Border.all(color: color, width: 2),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            children: [
              Text(view.room.code,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              Text(roomStatusLabel[view.status]!,
                  style: TextStyle(fontSize: 11, color: color),
                  textAlign: TextAlign.center),
              if (view.room.syncStatus != SyncStatus.synced)
                const Icon(Icons.cloud_off, size: 12),
            ],
          ),
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        children: [
          for (final s in RoomStatus.values)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.square, size: 14, color: roomStatusColor[s]),
              const SizedBox(width: 4),
              Text(roomStatusLabel[s]!, style: const TextStyle(fontSize: 12)),
            ]),
        ],
      ),
    );
  }
}
