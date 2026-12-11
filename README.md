# House Vegas — App Flutter

Gestión de habitaciones de un edificio de 6 pisos. Offline-first con SQLite (drift);
sincronización explícita con el backend .NET + MySQL ([houseVegas-backend](https://github.com/markoalcarraz/houseVegas-backend)) mediante el botón **Sincronizar**.

## Estructura

```
lib/
  domain/      enums (formato de cable), reglas puras, dinero (céntimos PEN), etiquetas
  data/local/  esquema drift, outbox (sync_queue), operaciones con validación
  ui/          pantallas (solo leen/escriben vía AppDb)
test/          reglas de dominio, dinero y outbox
```

## Reglas clave

- `id` UUID generado en el cliente = PK también en MySQL (no hay `server_id`).
- `version` la asigna el servidor (0 = nunca sincronizado) y se envía como `base_version`.
- Toda escritura actualiza la fila (`sync_status = pending`) **y** encola en `sync_queue` en la misma transacción.
- Borrado lógico (`deleted_at`). Dinero en céntimos enteros (PEN).
- Estado de habitación **derivado** (`effectiveStatus`): fuera de servicio > mantenimiento > ocupada > reservada > limpieza > disponible.
- Contratos: ciclo `monthly` (alquiler), `nightly` / `hourly` (estadías), un solo titular.

## Desarrollo

```bash
flutter pub get
dart run build_runner build   # regenera lib/data/local/db.g.dart tras cambiar tablas
flutter test
flutter run
```

## Hitos

- [x] H1 — Esquema completo, outbox, habitaciones por piso, bloqueo manual
- [ ] H2 — API .NET + MySQL, push/pull, panel Sincronizar
- [ ] H3 — Ocupantes, contratos, check-in/out, anti-solapamiento
- [ ] H4 — Cargos, pagos, saldos
- [ ] H5 — Medidores y mantenimiento
- [ ] H6 — Usuarios/roles y build web
