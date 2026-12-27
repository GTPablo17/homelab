# 04 – Respaldos automáticos de VMs y contenedores

- **Fecha:** 2026-12-26
- **Estado:** En progreso. Tarea creada y respaldo manual del CT 102 probado ✅. Falta ejecutar la tarea completa,
  el respaldo de la base de NetBox (`pg_dump`) y una prueba de restauración.

![Tarea de respaldo en Proxmox](../img/proxmox-tarea-respaldo.png)

## Objetivo

Que la VM `docker-host` (100), el CT `zabbix` (101) y el CT `jellyfin` (102) se respalden **solos**, sin depender de
acordarse, y que las copias viejas se borren solas para no llenar el disco.

## Contexto

- Las VMs y contenedores viven en el **SSD** (`local-lvm`). Si el SSD falla, se pierden todos.
- Los respaldos van al pool ZFS **`tank`** (3 HDD en RAIDZ1), dataset `tank/backups` con **cuota de 1 TB**,
  registrado en Proxmox como storage **`backups`** (tipo *Directory*, contenido *Backup*).
- El servidor **no está encendido 24/7**: se apaga días completos o ratos cuando no se usa. Eso condiciona la
  programación (ver *Repetir perdidos*).

## Pasos

### 1. Revisar el destino

```bash
pvesm status            # el storage "backups" debe estar "active"
zfs list tank/backups   # espacio usado y disponible
```

### 2. Crear la tarea

**Centro de datos → Respaldo → Agregar**:

| Campo | Valor | Por qué |
|---|---|---|
| Nodo | Todos | Hay un solo nodo (`server`) |
| Almacenamiento | `backups` | Los respaldos quedan en **otros discos** (HDD) distintos a los de las VMs (SSD) |
| Programación | `mon..fri 00:00` | De lunes a viernes a medianoche |
| Selección | `100, 101, 102` | docker-host, Zabbix y Jellyfin |
| Modo | Snapshot | Respalda **sin apagar** los servicios |
| Compresión | ZSTD | Rápida y con buena compresión |
| Avanzado → Repetir perdidos | ✅ | Si el servidor estaba apagado a la hora programada, el respaldo corre **al encenderlo** |

### 3. Retención

Pestaña **Retención**: `keep-daily=7`, `keep-weekly=4`.

Al crearla, la columna *Retention* decía **"Fallback from storage config"**: la tarea no tenía retención propia y
usaba la del storage, que por defecto **guarda todos los respaldos**. Con tres respaldos por día, la cuota de 1 TB se
llenaría en unos meses y los respaldos empezarían a fallar. Con 7 diarios + 4 semanales, Proxmox borra solo los
viejos.

`keep-daily=7` guarda los **últimos 7 días que tuvieron respaldo**, no los últimos 7 días del calendario: si el
servidor estuvo apagado, no se pierden copias por eso.

### 4. Primera prueba (manual, CT 102)

La tarea todavía no se había ejecutado nunca: `pvesh get /nodes/server/tasks --typefilter vzdump` no mostraba nada
y `/tank/backups/dump/` estaba vacío. Para ver el proceso y cualquier error en vivo, se respaldó a mano el CT más
chico:

```bash
vzdump 102 --storage backups --mode snapshot --compress zstd
```

```
INFO: excluding bind mount point mp0 ('/media') from backup (not a volume)
INFO: create storage snapshot 'vzdump'
INFO: creating vzdump archive '/tank/backups/dump/vzdump-lxc-102-….tar.zst'
INFO: Total bytes written: 1441556480 (1.4GiB, 49MiB/s)
INFO: archive file size: 546MB
INFO: Finished Backup of VM 102 (00:00:30)
```

- **30 segundos** y **546 MB** (1,4 GB comprimidos con ZSTD).
- El *bind mount* de las películas quedó **excluido**, como se esperaba.
- Snapshot: el LXC se "congeló" un instante y **Jellyfin nunca se apagó**.
- Los comandos se corren en el **host** (`root@server`): dentro de un LXC no existe `/tank`.

## Qué NO cubre este respaldo

| Qué | Por qué | Cómo cubrirlo |
|---|---|---|
| Las películas (`/tank/media`) | Llegan al CT 102 por **bind mount**, y vzdump no respalda bind mounts (bueno: no copia terabytes) | Solo las protege el RAIDZ1 |
| La configuración del **propio Proxmox** (`/etc/pve`, red, `zfs.conf`) | vzdump respalda VMs y contenedores, no el host | Script o playbook de Ansible (pendiente) |
| El **MikroTik** | No es una VM | `mikrotik/hex-s.rsc` a mano; a futuro Oxidized o Ansible |
| Una copia **fuera de la casa** | Todo queda en el mismo servidor | Regla 3-2-1 (3 copias, 2 medios, 1 fuera): a futuro Proxmox Backup Server y copia externa |

## Verificación

- [x] La tarea aparece con `keep-daily=7,keep-weekly=4` y la selección `100,101,102`.
- [x] Respaldo manual del CT 102 → `Backup job finished successfully` (546 MB).
- [ ] **Run now** de la tarea completa → `TASK OK` en el registro de tareas.
- [ ] `ls -lh /tank/backups/dump/` muestra un archivo `vzdump-qemu-100-…` y dos `vzdump-lxc-…`.
- [ ] Prueba de restauración: restaurar el CT 102 con otro ID, arrancarlo, comprobar y borrarlo.

## Problemas

| Problema | Causa | Solución |
|---|---|---|
| Retención "Fallback from storage config" | La tarea no tenía retención propia | Definir `keep-daily` y `keep-weekly` en la tarea |
| `ls /tank/backups/dump/` → *No such file or directory* | Comando ejecutado dentro del LXC de Zabbix | Mirar el prompt: `/tank` está en `root@server` |
| La carpeta `dump` seguía vacía | La tarea nunca se ejecutó (el *Run now* no llegó a correr) | Seleccionar la fila de la tarea → **Run now → Yes**; comprobar con `pvesh get /nodes/server/tasks --typefilter vzdump` |
| El storage tiene `prune-backups keep-all=1` | Valor por defecto al crearlo | La tarea usa su propia retención; los respaldos **manuales** no se borran solos |
| El servidor se apaga a ratos y puede estar apagado a la hora del respaldo | Uso doméstico, no 24/7 | **Repetir perdidos**; no apagar mientras haya un respaldo en curso (registro de tareas) |

## Por qué es urgente: el SSD está gastado

SMART (vía Zabbix) mostró que el SSD donde viven Proxmox y las VMs tiene **~18 % de vida restante** (ver
[zabbix/README.md, sección 3.5](../../zabbix/README.md#35-salud-de-los-discos-con-smart)). Con respaldos al día, perder
el SSD es una tarde de restaurar en un disco nuevo, no rehacer el homelab.

## Pendientes

- `pg_dump` de NetBox antes del respaldo de la VM 100 (copia consistente de la base de datos).
- Prueba de restauración.
- Respaldo de la configuración del host Proxmox.
