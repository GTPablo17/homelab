# 0001 – Usar RAIDZ1 para el pool de datos

- **Fecha:** 2026-12-21
- **Estado:** Aceptada

## Contexto

El servidor tiene 3 discos duros que venían en la Mac Pro, disponibles para datos (multimedia y backups):

| Disco | Modelo | SMART | Sectores dañados | Horas de uso |
|---|---|---|---|---|
| sdb | WD Green 3 TB (WD30EZRX) | PASSED | 0 | ~52.900 (~6 años) |
| sdc | WD Green 3 TB (WD30EZRX) | PASSED | 0 | ~116.200 (~13 años) |
| sdd | WD Green 3 TB (WD30EZRX) | PASSED | 0 | ~116.200 (~13 años) |

Hoy los discos están sanos, pero tienen mucho uso. La probabilidad de que alguno falle en los próximos años es alta,
así que el diseño del almacenamiento tiene que asumir que **un disco va a fallar**.

## Opciones consideradas

| Opción | Espacio útil | Discos que pueden fallar | Evaluación |
|---|---|---|---|
| **Stripe** (sin redundancia) | ~8.1 TB | 0 | ❌ Máximo espacio, pero si falla un disco se pierde todo el pool. Inaceptable con discos tan usados. |
| **Mirror de 2 + 1 de repuesto** | ~2.7 TB | 1 | ❌ Protege bien, pero desperdicia dos tercios del espacio. |
| **Mirror de 3** (3 copias) | ~2.7 TB | 2 | ❌ Máxima protección, pero solo un tercio del espacio. Excesivo para multimedia y backups. |
| **RAIDZ1** (paridad) | ~5.4 TB | 1 | ✅ Buen equilibrio: aguanta la falla de un disco y aprovecha dos tercios del espacio. |

## Decisión

Crear el pool `tank` en **RAIDZ1** con los 3 discos, con compresión `on` (lz4) y `ashift=12`.

## Consecuencias

**Lo que gano:**

- Si falla un disco, el pool sigue funcionando (estado `DEGRADED`) y no se pierden datos.
- ~5.4 TB útiles, suficiente para la biblioteca multimedia y los backups.
- ZFS revisa la integridad de los datos con checksums y un *scrub* mensual automático, y repara errores usando la paridad.
- Con OpenZFS 2.3+ (incluido en Proxmox 9) se puede **agregar un 4.º disco** al RAIDZ sin rehacer el pool.

**Lo que pierdo:**

- La capacidad de un disco (~2.7 TB) se usa para paridad.
- Si fallan **dos discos al mismo tiempo**, se pierde todo el pool.
- La escritura es algo más lenta que en un mirror. No es un problema para multimedia y backups.

**Lo que queda pendiente:**

- Si un disco falla, **reemplazarlo cuanto antes**: mientras el pool está `DEGRADED` no hay protección.
  La reconstrucción (*resilver*) exige mucho a los discos restantes, que también son viejos.
- Configurar alertas (correo o n8n) para enterarme si un disco falla o el scrub encuentra errores.
- **RAID no es backup:** no protege contra borrados accidentales, ransomware ni la pérdida del servidor.
  Los datos importantes necesitan backup aparte (Proxmox Backup Server y una copia fuera del servidor).
- Planear el reemplazo de los discos por modelos NAS (WD Red Plus o Seagate IronWolf).
