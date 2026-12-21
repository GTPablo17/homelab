# Bitácora del Homelab

Registro diario de lo que hago en el homelab: cambios, problemas encontrados y cómo los resolví.

---

## 2026-12-20

### Instalación de Proxmox

- Instalé **Proxmox Virtual Environment 9.3.1** (basado en Debian 13 "trixie").
- Proxmox quedó en el SSD de 240 GB del servidor.

---

## 2026-12-21

### Repositorios y actualización

- Desactivé los repositorios **enterprise** (`pve-enterprise` y `ceph-tentacle`).
- Agregué el repositorio **`pve-no-subscription`**.
- Actualicé el sistema desde **Updates → Refresh → Upgrade**.
- El kernel pasó de `7.0.14-30-pve` a `7.0.14-36-pve`, así que reinicié el servidor.

```bash
uname -r                          # kernel en uso
proxmox-boot-tool kernel list     # kernels instalados
```

**¿Por qué?** El repositorio enterprise requiere una suscripción de pago; sin ella, las actualizaciones fallan.
El repositorio no-subscription es gratuito y recibe los mismos paquetes. El reinicio es necesario porque un
kernel nuevo solo se carga al arrancar el sistema.

### Problema 1: la actualización falló por DNS

- **Síntoma:** al hacer Refresh en Updates salió `Temporary failure resolving 'deb.debian.org'`.
- **Diagnóstico:**

```bash
ip -br a                  # interfaces y sus IPs
ip r                      # rutas y gateway
cat /etc/resolv.conf      # servidor DNS configurado
ping -c 3 8.8.8.8         # respondió
ping -c 3 google.com      # falló
```

- **Causa:** el DNS configurado era `192.168.0.1` (router del ISP) y no respondía.
  El ping a una **IP** funcionó, así que había salida a Internet; el ping a un **nombre** falló,
  así que el problema estaba solo en la traducción de nombres a IPs (DNS).
- **Solución:** cambié el DNS a `1.1.1.1` y `8.8.8.8` en **System → DNS**.
- **Lección aprendida:** probar primero con una IP y luego con un nombre separa un problema de red de uno de DNS.

### Problema 2: el servidor está conectado por WiFi

- **Síntoma:** con `ip -br a` vi que la única interfaz activa era el WiFi.

| Interfaz | Estado | Detalle |
|---|---|---|
| `wlan0` | UP | 192.168.0.200, por aquí sale todo |
| `nic0`, `nic1` | DOWN | puertos Ethernet sin cable |
| `vmbr0` | DOWN | puente de las VMs, sobre `nic0` (192.168.100.2) |

- **Causa:** el puente `vmbr0`, al que se conectan las VMs y contenedores, depende de `nic0`, que no tiene cable.
  Además, una conexión WiFi no permite hacer puente para varias VMs, porque el WiFi no deja que un equipo
  presente varias direcciones MAC a la red.
- **Solución (pendiente):** conectar el servidor por cable Ethernet y reconfigurar `vmbr0`.
- **Lección aprendida:** un servidor de virtualización necesita conexión por cable.

### Descarga de ISOs y plantilla LXC

- Plantilla LXC: `debian-13-standard_13.6-1` (desde **CT Templates → Templates**).
- ISOs (desde **ISO Images → Download from URL**):

| Archivo | Tamaño | Uso |
|---|---|---|
| `debian-13.8.0-amd64-netinst.iso` | 758 MiB | VM docker-host |
| `proxmox-backup-server_4.2-1.iso` | 1.38 GiB | VM de backups |

- Ambas ISOs verificadas con **SHA-256** (opción *Advanced* → *Hash algorithm*). El log mostró `checksum verified`.
- **Problema:** la primera vez salió "Connection error". La causa probable fue que la URL no apuntaba directamente
  al archivo `.iso`. Con la URL directa, *Query URL* funcionó.
- **¿Qué es un checksum?** Es la "huella digital" de un archivo. Si el archivo descargado tiene la misma huella
  que publica el sitio oficial, no se dañó en la descarga ni fue alterado.

### Almacenamiento: pool ZFS

**Discos disponibles:**

| Disco | Modelo | SMART | Sectores dañados | Horas de uso |
|---|---|---|---|---|
| sdb | WD Green 3 TB | PASSED | 0 | ~52.900 (~6 años) |
| sdc | WD Green 3 TB | PASSED | 0 | ~116.200 (~13 años) |
| sdd | WD Green 3 TB | PASSED | 0 | ~116.200 (~13 años) |

**Configuración del pool:**

- Nombre: `tank`
- Tipo: **RAIDZ1** con los 3 discos → ~5.4 TB útiles
- Compresión: `on` (lz4)
- ashift: `12`
- Límite de RAM para la caché de ZFS (ARC): **8 GB**

```bash
echo "options zfs zfs_arc_max=8589934592" > /etc/modprobe.d/zfs.conf
update-initramfs -u -k all
# reinicio
cat /sys/module/zfs/parameters/zfs_arc_max    # 8589934592 = 8 GB
zpool status                                  # pool ONLINE, 0 errores
```

**¿Por qué RAIDZ1 y no usar los 9 TB completos?** Los discos tienen entre 6 y 13 años de uso. Con RAIDZ1,
si un disco falla no se pierde nada: se reemplaza y el pool se reconstruye. Sin redundancia, un solo disco dañado
haría perder todo el pool. Sacrifico el espacio de un disco a cambio de seguridad.

**¿Por qué limitar la RAM de ZFS?** Por defecto, ZFS puede usar hasta la mitad de la RAM (27 GB de 54) como caché.
Con el límite de 8 GB quedan unos 46 GB para las VMs y los contenedores.

**Decisión:** no hice la prueba SMART larga. Lo compenso con el *scrub* mensual de ZFS, que Proxmox ya trae
programado: revisa todos los datos y repara lo que encuentre dañado usando la redundancia del RAIDZ1.

### Pendientes

- [ ] Conectar el servidor por cable Ethernet y configurar `vmbr0`.
- [ ] Crear el primer LXC (Debian 13).
- [ ] Crear la VM docker-host.
