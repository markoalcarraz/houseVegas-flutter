# House Vegas — App Flutter

Gestión de habitaciones de un edificio de 6 pisos. Offline-first con SQLite (drift);
sincronización explícita con el backend .NET + MySQL ([houseVegas-backend](https://github.com/markoalcarraz/houseVegas-backend))
mediante el botón **Sincronizar**. Android, iOS, Windows y web desde el mismo código.

## Funciones

- **Pisos**: los 6 pisos con el estado de cada habitación (disponible, reservada, ocupada, limpieza,
  mantenimiento, fuera de servicio), bloqueo manual, alta/edición (admin).
- **Contratos y estadías**: alquiler mensual, por noche o por hora; reserva → check-in → check-out;
  sin superposiciones; al salir la habitación pasa a limpieza.
- **Cobranza**: cargos y pagos (efectivo, transferencia, Yape/Plin, tarjeta) con **fecha de pago** y
  **fecha de vencimiento**; estado de cada cargo (pagado, parcial, pendiente, vencido); saldo, vencido,
  próximo vencimiento y saldo a favor por contrato; anulaciones (admin); alquileres del mes; deudores.
- **Cuotas**: cualquier cargo (o la garantía) en N cuotas semanales, quincenales o mensuales que suman
  exacto; dividir un cargo impago en cuotas (admin); un pago puede aplicarse a un cargo concreto o,
  en automático, al vencimiento más antiguo.
- **Garantía**: si se entregó o no al ingresar (y con qué medio), en cuotas, y su estado
  (no entregada / parcial / recibida).
- **Día de pago** mensual por contrato (31 → último día en meses cortos), **prórroga** de vencimientos
  y **extender** estadías o contratos (cobra las noches/horas extra).
- **Notificaciones** locales (sin internet, aunque la app esté cerrada): alquiler por vencer
  (N días antes y el mismo día), cuotas, pagos vencidos y fin de estadías. **Al tocarla abre la
  habitación.** Se configuran en Ajustes.
- **Medidores**: lecturas de luz y agua; con tarifa configurada (Ajustes) ofrece cargar el consumo.
- **Incidencias**: tickets de mantenimiento; los que bloquean ponen la habitación en mantenimiento.
- **Sincronizar**: pendientes, última sincronización, progreso, conflictos ("usar la mía / la del
  servidor") y rechazos ("descartar").
- **Usuarios** (admin, en línea): crear operadores, cambiar rol/contraseña, desactivar.

## Inicio de sesión

El primer ingreso necesita conexión con la API (luego trabaja offline). Servidor: `http://IP_DE_TU_PC:5209`
(emulador Android: `http://10.0.2.2:5209`). Credenciales iniciales de desarrollo: **admin / Vegas2026!**
(ver README del backend).

## Estructura

```
lib/
  domain/        enums (formato de cable), reglas puras, dinero (céntimos PEN), etiquetas
  data/local/    esquema drift + outbox; operaciones: habitaciones, contratos, libro, mantenimiento
  data/remote/   cliente HTTP de la API
  sync/          motor de sincronización y resolución de conflictos
  session.dart   usuario, rol, servidor y dispositivo (persistidos en sync_meta)
  ui/            pantallas
web/             sqlite3.wasm + drift_worker.js (SQLite en el navegador)
test/            reglas, dinero, outbox, contratos, libro, medidores, sincronización
```

## Reglas clave

- `id` UUID del cliente = PK en MySQL. `version` la asigna el servidor (0 = nunca sincronizado).
- Toda escritura guarda la fila **y** encola en `sync_queue` en la misma transacción.
- Estado de habitación **derivado** (`effectiveStatus`), no guardado.
- Cargos/pagos solo-inserción; saldo = cargos − pagos (sin anulados). Dinero en céntimos enteros.
- Las reglas se repiten en la API, que es la autoridad.

## Desarrollo

```bash
flutter pub get
dart run build_runner build   # regenera lib/data/local/db.g.dart tras cambiar tablas
flutter test
flutter run                   # o: flutter run -d chrome
flutter build apk --release   # build/app/outputs/flutter-apk/app-release.apk
flutter build web             # build/web (servir con cualquier servidor estático)
```

Android usa HTTP sin TLS (`usesCleartextTraffic`) para la API en red local; en producción usar HTTPS.

## Hitos

- [x] H1 — Esquema, outbox, habitaciones por piso, bloqueo manual
- [x] H2 — API .NET + MySQL, push/pull idempotente, panel Sincronizar, conflictos
- [x] H3 — Ocupantes, contratos/estadías, check-in/out, anti-solapamiento
- [x] H4 — Cargos, pagos, anulaciones, saldos, alquileres del mes
- [x] H5 — Medidores con cargo de consumo, incidencias que bloquean
- [x] H6 — Login JWT, roles admin/operador, usuarios, build web
- [x] H7 — Notificaciones, fechas de pago/vencimiento, garantía, cuotas, prórroga, extensiones
