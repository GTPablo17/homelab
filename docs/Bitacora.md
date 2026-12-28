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

### Datasets ZFS

Creé dos datasets dentro del pool `tank`, cada uno con sus propias reglas:

```bash
zfs create -o recordsize=1M tank/media   # bloques de 1 MB, ideal para videos grandes
zfs create tank/backups
zfs set quota=1T tank/backups            # los backups nunca pueden pasar de 1 TB
zfs list
```

| Dataset | Uso | Reglas |
|---|---|---|
| `tank/media` | Películas y series (Jellyfin) | `recordsize=1M` |
| `tank/backups` | Respaldos de Proxmox | `quota=1T` |

- `tank/backups` lo registré en Proxmox (**Datacenter → Storage → Add → Directory**, contenido *Backup*)
  porque Proxmox guarda ahí los respaldos.
- `tank/media` **no** se registra en Proxmox: lo usará una aplicación (Jellyfin), no Proxmox.
- Ambos heredan la compresión lz4 del pool.

---

## 2026-12-23

### Red: el servidor pasa del WiFi al cable

Conecté el cable Ethernet al puerto `nic0` y moví la IP de gestión del WiFi al puente `vmbr0`.

- **Antes:** `wlan0` (WiFi) con `192.168.0.200` y el gateway; `vmbr0` con `192.168.100.2` (otra red).
- **Decisión:** usar en `vmbr0` la **misma IP** que tenía el WiFi (`192.168.0.200`), porque ya estaba registrada
  en `/etc/hosts` y no chocaba con otros equipos. La primera opción, `192.168.0.10`, respondió a un `ping`:
  ya la usaba otro equipo de la casa.

```bash
cp /etc/network/interfaces /etc/network/interfaces.bak   # respaldo antes de tocar nada
nano /etc/network/interfaces
```

Configuración final de `vmbr0` (y el bloque del WiFi comentado con `#`):

```
auto vmbr0
iface vmbr0 inet static
        address 192.168.0.200/24
        gateway 192.168.0.1
        bridge-ports nic0
        bridge-stp off
        bridge-fd 0
```

Después del reinicio, el WiFi seguía conectado por **IPv6**, así que lo apagué por completo:

```bash
systemctl disable --now wpa_supplicant   # servicio que mantiene la conexión WiFi
ip link set wlan0 down
ip -br a                                 # vmbr0 UP con 192.168.0.200, wlan0 DOWN
ping -c 3 google.com                     # sale por cable (IPv4)
```

- **Problema:** en la primera edición solo comenté una de las cinco líneas del WiFi. Las líneas sin comentar
  habrían quedado "pegadas" al bloque de `vmbr0` (IP y gateway duplicados) y la red podía no levantar.
  Lo detecté revisando el archivo con `cat` **antes** de reiniciar.
- **Lecciones aprendidas:**
  - Siempre hacer respaldo (`.bak`) y revisar el archivo antes de reiniciar.
  - Verificar **por dónde** sale el tráfico: aunque quité la IPv4 del WiFi, seguía saliendo por IPv6.

### VM docker-host

Creé la VM 100 `docker-host` (4 CPUs, 12 GB de RAM, 64 GB en `local-lvm`, red `vmbr0`) e inicié la instalación
de Debian 13. Detalle completo en [docs/proxmox/02-vm-docker-host.md](proxmox/02-vm-docker-host.md).

- Debian instalado sin escritorio, usuario con `sudo` (root sin contraseña) y `qemu-guest-agent` activo.
- Recibió por DHCP una IP de la red de la casa (`192.168.0.0/24`).
- Administración por **SSH** desde Windows, porque la consola de Proxmox (noVNC) no deja pegar comandos.

### Docker

Instalé Docker Engine y Docker Compose desde el **repositorio oficial de Docker** (no el paquete `docker.io`
de Debian, que trae versiones más viejas). Probé con `docker run hello-world` ✅.
Detalle en [docs/proxmox/03-docker.md](proxmox/03-docker.md).

### Pendientes

- [x] Conectar el servidor por cable Ethernet y configurar `vmbr0`.
- [x] Terminar la instalación de Debian en docker-host y verificarla.
- [x] Instalar Docker.
- [ ] Configurar el MikroTik hEX S con la red del lab `10.10.10.0/24`.
- [ ] Mover Proxmox (`10.10.10.10`) y docker-host (`10.10.10.20`) a la red del lab.
- [x] Primer stack con Docker Compose (Uptime Kuma).

---

## 2026-12-24

### Uptime Kuma: primer servicio con Docker Compose

- Levanté **Uptime Kuma 2** en docker-host con un `compose.yaml` en `/opt/stacks/uptime-kuma/`
  (puerto `3001`, datos en un volumen `./data`, base de datos SQLite).
- Creé 3 monitores que revisan cada minuto: **Proxmox** (HTTPS, ignorando el certificado autofirmado),
  **Router Tigo** (ping) e **Internet** (ping a `8.8.8.8`). Los tres en verde ✅.
- Configuré **alertas a Telegram** con un bot propio creado con @BotFather.
- **Problema:** el segundo *Test* de Telegram falló con `connect ECONNREFUSED ::1:80`. Uptime Kuma intentaba
  conectarse a sí mismo porque el campo "URL del servidor" quedó vacío o inválido. Lo resolví escribiendo
  `https://api.telegram.org` en ese campo.
- **Lección aprendida:** un mensaje de error se lee por partes: `ECONNREFUSED` (nadie respondió), `::1` (localhost),
  `:80` (HTTP). Así se ve que el problema era el destino y no Telegram.

Detalle completo en [docker-compose/uptime-kuma](../docker-compose/uptime-kuma/README.md).

### Decisión: plan de monitoreo

Uptime Kuma solo responde "¿está arriba o caído?". Para CPU, RAM, ancho de banda y tráfico se necesitan otras
herramientas. Plan: aprenderlas **una a la vez y documentadas**: Zabbix (principal) → Grafana → Prometheus →
LibreNMS → ntopng.

### MikroTik hEX S: red del lab

Configuré el hEX S con la red del lab **`10.10.10.0/24`**: bridge LAN (`ether2`–`ether5`, `sfp1`), servidor DHCP
(pool `.100`–`.199`, lease 1 día), DNS, WAN por DHCP en `ether1`, NAT y firewall básico.
Detalle y configuración en [mikrotik/](../mikrotik/README.md).

- **Decisión:** descarté la red `172.17.22.0/24` porque está dentro de `172.17.0.0/16`, la red por defecto de Docker
  (`docker0`); los clientes de esa red podrían no llegar a algunos contenedores.
- **Problema 1:** el router traía un bridge de fábrica que incluía `ether1` (WAN), y el firewall y el NAT no podían
  usar ese puerto. Lo eliminé y dejé `ether1` sola.
- **Problema 2:** mi PC no recibía IP del router por la **Conexión compartida** de Windows. La desactivé.
- **Problema 3:** la PC recibió IP pero sin gateway, porque la pidió antes de crear la pieza *Network* del DHCP.
  Se resolvió con `ipconfig /release` y `/renew`.
- **Verificado:** la PC recibe `10.10.10.199`, gateway y DNS `10.10.10.1`, y hace ping al router.

### Migración de Proxmox a la red del lab

- Preparé la nueva red de Proxmox **sin aplicarla**: respaldos (`interfaces.bak-tigo`, `hosts.bak-tigo`), y en
  `/etc/network/interfaces` y `/etc/hosts` cambié `192.168.0.200` por **`10.10.10.10`** (gateway `10.10.10.1`).
- `reboot` y, mientras reiniciaba, cambié los cables: router del ISP → `ether1` del hEX S, y servidor → puerto LAN
  del hEX S.
- El hEX S recibió IP del router del ISP por `ether1` ✅ y Proxmox quedó en `10.10.10.10` ✅.

### Problema: el router tenía Internet, pero la red del lab no

```routeros
ping 8.8.8.8                          # responde: la WAN funciona
ping 8.8.8.8 src-address=10.10.10.1   # timeout: la LAN no sale
```

- **Causa:** la limpieza anterior no se había aplicado completa. `ether1` seguía dentro del bridge de fábrica
  `bridgeLocal`, y la regla de NAT con `out-interface=ether1` estaba **inválida** (flag `I`).
- **Solución:** con `/interface bridge port print` vi el estado real, eliminé `bridgeLocal`, moví el DHCP client a
  `ether1` y recreé la regla de NAT. En la LAN dejé solo `ether3` y `ether4`.
- **Lección:** una regla creada sobre una interfaz que estaba dentro de un bridge no se reactiva sola. Quitar
  `out-interface` del NAT "funcionaba", pero enmascara todo el tráfico; lo correcto era arreglar la interfaz.

### Acceso desde el WiFi de la casa: port forwarding

Desde el WiFi de la casa no se ve la red `10.10.10.0/24`. Creé una regla **dst-nat** en el hEX S: lo que llega a
su IP WAN en el puerto `8006` (solo desde `192.168.0.0/24`) se reenvía a Proxmox `10.10.10.10:8006`.
Ahora entro a Proxmox desde la laptop o el celular con `https://<IP-WAN-del-hEX>:8006`.
Decisión en [ADR 0002](decisiones/0002-acceso-al-lab-desde-la-casa.md).

### Revisión final con `/export`

Al comparar la configuración final con lo planeado vi que **faltan las reglas de firewall**, el *Allow Remote
Requests* del DNS, el lease de 1 día y desactivar los puertos sin uso. Quedan como pendientes de seguridad.

### Seguridad del hEX S

- Le puse **contraseña** al usuario `admin` (no tenía).
- Apliqué el **firewall** (`input` solo desde la LAN; `forward` bloquea lo nuevo desde la WAN excepto el port
  forwarding).
- **Sorpresa:** aun con el firewall seguía entrando a Winbox desde el WiFi. Era porque entraba **por MAC**:
  MAC-Winbox trabaja en capa 2 y el firewall de IP no lo ve. Creé la lista de interfaces `LAN` (`DHCPbridge`) y
  limité a ella el MAC-server, el MAC-Winbox y el descubrimiento de vecinos.
- La sesión que ya tenía abierta siguió viva; la prueba real fue cerrar Winbox y volver a entrar.
- **Resultado:** desde el WiFi el router ya no aparece ni deja entrar; **solo por cable** ✅.
- Lo hice sin Safe Mode y salió bien, pero para la próxima: Safe Mode siempre al tocar firewall o accesos.

### docker-host con IP fija `10.10.10.20`

- Tras la migración, docker-host tomó `10.10.10.198` del pool DHCP del hEX S (lo vi en Proxmox → VM 100 → Summary).
- Respaldo `interfaces.bak-dhcp` y en `/etc/network/interfaces` cambié `ens18` de `dhcp` a `static`:

```
auto ens18
iface ens18 inet static
    address 10.10.10.20/24
    gateway 10.10.10.1
```

- Puse el DNS a mano en `/etc/resolv.conf` (`10.10.10.1` y `1.1.1.1` de respaldo) y reinicié.
- Uptime Kuma arrancó solo tras el reinicio (`restart: unless-stopped`) ✅.

### Problema: había Internet pero no resolvía nombres

```bash
ping -c 3 10.10.10.1   # OK: red local
ping -c 3 1.1.1.1      # OK: Internet por IP
ping -c 3 google.com   # Temporary failure in name resolution
```

- **Diagnóstico por capas:** red local ✅ → Internet por IP ✅ → DNS ❌. El problema era solo el DNS.
- **Causa:** `/etc/resolv.conf` estaba vacío y decía `# Generated by dhcpcd`. Al apagar, la tarjeta todavía estaba
  en modo DHCP: **dhcpcd** liberó la IP `.198` y regeneró el archivo sin DNS, borrando lo que yo había escrito
  (la hora del archivo coincidía con el reinicio).
- **Solución:** volver a escribirlo:

```bash
printf "nameserver 10.10.10.1\nnameserver 1.1.1.1\n" | sudo tee /etc/resolv.conf
```

- **Verificado:** después de otro reinicio el archivo se mantiene y `ping google.com` responde ✅.

**Lecciones aprendidas:**
- Pasar de DHCP a IP fija no es solo cambiar la IP: **el DHCP también entregaba el gateway y el DNS**, y ahora hay
  que configurarlos a mano.
- Si un archivo dice *"Generated by…"*, lo administra un programa y puede sobrescribir los cambios manuales.
- Diagnosticar por capas (local → Internet por IP → nombres) dice exactamente dónde está la falla.
- La prueba real de un cambio de red es **reiniciar** y comprobar que se mantiene.

### Uptime Kuma en la red nueva

- El monitor de **Proxmox** quedó en rojo después de la migración: apuntaba a la IP vieja. Lo cambié a
  `https://10.10.10.10:8006` y volvió a verde.
- Kuma usa las **IPs reales del lab**: docker-host y Proxmox están en la misma red, así que no pasa por el port
  forwarding.
- Agregué un **port forwarding** para Kuma en el hEX S: `3001` → `10.10.10.20:3001`, solo desde la red de la casa.
  Probado desde el celular con `http://<IP-WAN-del-hEX>:3001` ✅.

```routeros
/ip firewall nat add chain=dstnat in-interface=ether1 src-address=192.168.0.0/24 protocol=tcp \
    dst-port=3001 action=dst-nat to-addresses=10.10.10.20 to-ports=3001 comment="Acceso Kuma desde la red Tigo"
```

### Zabbix 8.0 en su propio LXC

Guía completa: [`zabbix/README.md`](../zabbix/README.md).

- Decidí instalar Zabbix en un **LXC propio** (CT 101, `10.10.10.60`) y no en Docker: un monitor no debe vivir dentro
  de lo que monitorea. Versión **8.0 LTS**, que tiene paquetes oficiales para Debian 13.
- Fue mi primer LXC. Problemas típicos de plantilla mínima: SSH no deja entrar como root (entré con `pct enter 101`
  y creé mi usuario con `sudo`), y faltaban los **locales** (el asistente web daba error con `en_US`).
- Stack: Zabbix Server + **PostgreSQL** + Nginx + PHP 8.4. Web en `http://10.10.10.60:8080`.

### Primera alerta: una falsa alarma de memoria

- Zabbix marcaba el LXC al **93 %** de memoria, pero `free -h` mostraba ~9 %.
- Comparé `free -h` con `zabbix_agentd -t 'vm.memory.size[total]'`: el agente veía **~54 GB** (la RAM de todo el
  servidor), no los 4 GB del contenedor.
- **Causa:** el agente toma el total del kernel (`sysinfo()`), que no está virtualizado en un LXC; el disponible
  sí sale de `/proc/meminfo`, que LXCFS ajusta al contenedor.
- **Solución:** mi primer **UserParameter** (`lxc.memory.pused`, lee `/proc/meminfo`), con item y trigger propios,
  y desactivé el trigger de la plantilla **solo en este host**.

### Hosts agregados a Zabbix

| Host | Cómo | Qué hice en el equipo |
|---|---|---|
| MikroTik hEX S | SNMP v2c | Community de solo lectura, permitida solo para `10.10.10.60` |
| docker-host | Agente 2 + plantilla Docker | Instalé el agente y lo agregué al grupo `docker` |
| Uptime Kuma | Web scenario (sin agente) | Nada: Zabbix abre la web como un usuario |

- **SNMP:** el primer `snmpwalk` falló por dos cosas: Debian no trae los MIB (usé el OID numérico
  `1.3.6.1.2.1.1`) y SNMP no estaba activado (*Enabled*). Después respondió `RouterOS RB760iGS`.
- **docker-host vs. Uptime Kuma:** docker-host dice si el **contenedor** está vivo; el host "Uptime Kuma" dice si
  el **servicio** responde. Un contenedor puede estar corriendo con la web colgada, por eso uso los dos.
- **Trigger de Kuma:** `last(/Uptime Kuma/web.test.fail[Web de Uptime Kuma])<>0` → problema si algún paso falla.

**Lecciones:** diagnosticar con evidencia, no adivinando; en un contenedor no todo está virtualizado; en las
plantillas se desactiva por host en lugar de borrar; siempre hay dos lados (el equipo se deja preguntar y Zabbix
sabe a quién preguntar).

### Pendientes

- [x] Configurar el MikroTik hEX S con la red del lab `10.10.10.0/24`.
- [x] Conectar el cable del ISP a `ether1` y verificar Internet a través del hEX S.
- [x] Mover Proxmox a `10.10.10.10`.
- [x] Firewall del hEX S y administración solo por cable.
- [x] docker-host con IP fija `10.10.10.20`.
- [ ] hEX S: DNS para clientes, lease de 1 día, puertos sin uso, usuario propio en lugar de `admin`.
- [x] Port forwarding de Uptime Kuma (`3001`) y monitor de Proxmox con la IP nueva.
- [x] Monitor del MikroTik (ping `10.10.10.1`) en Uptime Kuma.
- [x] Zabbix: servidor, MikroTik (SNMP), docker-host (Agente 2) y Uptime Kuma (Web scenario).
- [ ] Zabbix: agente en Proxmox y alertas a Telegram.
- [ ] ADR 0003: por qué Zabbix en un LXC propio.

## 2026-12-25

### Jellyfin: un "Netflix" propio

Guía completa: [`jellyfin/README.md`](../jellyfin/README.md).

- Instalé Jellyfin en un **LXC propio** (CT 102, `10.10.10.61`) y no en Docker: lee las películas del pool ZFS
  directamente y, si alguna vez convierte video, no le quita CPU a los demás servicios.
- Las películas están en el dataset `tank/media` del host. Las conecté al LXC con un **bind mount de solo lectura**
  (`pct set 102 -mp0 /tank/media,mp=/media,ro=1`): Jellyfin puede reproducir, pero no borrar.
- Dentro del LXC las carpetas aparecían como `nobody:nogroup`. Es el **UID mapping** de los contenedores
  unprivileged: el root del host no existe dentro del contenedor. Como los permisos dejan leer a todos, no hubo que
  cambiar nada.
- `ping` falló como usuario normal (`Operation not permitted`): el binario perdió la capability `cap_net_raw`.
  Se arregló con `setcap`, sin usar root.
- Instalé con el script oficial **verificando su SHA-256** antes de ejecutarlo. Comprobé que `ffmpeg` funciona en la
  CPU sin AVX (Jellyfin 10.11 solo pide SSE4.1).
- Desactivé **trickplay** y la extracción de capítulos: en un servidor sin GPU dejarían la CPU al 100 % por horas.

### Nombres de carpetas: lo que más me costó

- Un episodio de prueba apareció en **Películas** y sin portada: faltaba la carpeta `Season 01` (y la primera vez
  la escribí `Season01`, sin espacio).
- Una película apareció con el título y la portada de **otra**: la puse dentro de una carpeta de género y Jellyfin
  tomó el nombre de esa carpeta como título.
- **Lección:** para Jellyfin, el nombre de la carpeta y del archivo es la información. Cada película en
  `Nombre (Año)/`, cada serie en `Serie (Año)/Season 01/Serie S01E01.mkv`. Los géneros los agrupa Jellyfin solo.

### En la TV

- Port forwarding `8096` → `10.10.10.61` en el hEX S, solo desde la red de la casa.
- App **Jellyfin for Android TV** en el Chromecast con Google TV: funciona ✅.
- Creé usuarios para la familia y agregué Jellyfin a **Uptime Kuma**.
- Formato elegido para no transcodificar: **H.264 + AAC/AC3 + subtítulos SRT** (*Direct Play*).

### Arranque automático

- Activé *Start at boot* en la VM 100 y los LXC 101 y 102, con orden: docker-host → Zabbix → Jellyfin.
- Verifiqué que los servicios internos estén `enabled` (Zabbix, PostgreSQL, Nginx, PHP y Jellyfin).

### IP WAN del hEX S

- No tengo acceso a la administración del router de Tigo para reservar la IP del hEX S. Lo desconecté de la
  corriente y el hEX S volvió con la misma IP. Queda como riesgo conocido: si cambia, hay que actualizar las apps.

### NetBox: IPAM y fuente de la verdad

Guía completa: [`docker-compose/netbox/README.md`](../docker-compose/netbox/README.md).

- Instalé **NetBox 4.7** con `netbox-docker` en docker-host (`http://10.10.10.20:8000`). Comparte IP con Uptime
  Kuma: la IP es del equipo y cada servicio usa su propio puerto.
- **Antes del primer arranque** cambié las contraseñas de fábrica (públicas en GitHub) por aleatorias con `openssl`,
  cuidando que cada par (NetBox ↔ PostgreSQL/Redis) coincidiera, y lo verifiqué sin imprimirlas.
- El primer arranque quedó `unhealthy`: las migraciones tardaron más de 5 minutos en esta CPU. No era un error;
  terminó solo y repetí `docker compose up -d`.
- Creí que NetBox tardaba 6 s por respuesta, pero ese número del log era el **tamaño** (6 KB). `docker inspect`
  mostró ~0,1 s. **Lección:** verificar qué significa un número antes de sacar conclusiones.
- Cargué la red **en orden de dependencias**: sitio → prefijos → rangos → IPs → fabricantes/roles/modelos →
  dispositivos → bridges → clúster y VMs → cables. Casi todo con importaciones CSV/YAML.
- El pool DHCP quedó marcado como **poblado**: NetBox no deja crear IPs fijas dentro. `10.10.10.0/24` al 42,9 %.
- Pendiente: asignar cada IP a su interfaz, asociar `server` al clúster y corregir la etiqueta de `ether2`.

### Pendientes

- [x] Jellyfin en LXC con bind mount de solo lectura, port forwarding, usuarios y monitor en Kuma.
- [x] Arranque automático de la VM y los LXC.
- [ ] Respaldo del CT 102 hacia `tank/backups`.
- [ ] Fijar la IP WAN del hEX S (sin acceso al router del ISP).
- [ ] Zabbix: agente en Proxmox y alertas a Telegram.
- [x] NetBox instalado con IPAM, equipos, VMs y cables.
- [ ] NetBox: asignar IPs a interfaces, servicios, plataformas, port forwarding, monitor y respaldo.
- [ ] ADR 0003 (Zabbix en LXC) y ADR 0004 (Jellyfin en LXC).

## 2026-12-26

### NetBox: arranque automático y revisión final

- Tras un reinicio NetBox no volvió (`docker compose ps` vacío), aunque Uptime Kuma sí. Los servicios de
  `netbox-docker` no tienen política de reinicio. Agregué `restart: unless-stopped` a los 5 en el override y lo
  probé con `sudo reboot`: volvió solo ✅.
- Completé la revisión: `server` en el clúster `pve-casa`, etiquetas de puertos corregidas y cada IP en su interfaz.
- Encontré dos errores de carga: `192.168.0.1` estaba en el hEX S (es del router del ISP) y ninguna IP principal se
  había guardado. Las IPs principales se eligieron desde cada dispositivo/VM.
- **Lección:** un IPAM vale lo que valen sus datos. Revisar después de cargar evita que un error se convierta en un
  choque de IPs el día que se automatice algo desde NetBox.

### Respaldos automáticos

- Tarea de respaldo en Proxmox: VM 100 y CT 101/102 → storage `backups` (`tank/backups`), lunes a viernes 00:00,
  modo snapshot, ZSTD, **Repetir perdidos** (el servidor no está encendido 24/7).
- La retención decía "Fallback from storage config" (guardar todo → llenaría la cuota de 1 TB). Corregida a
  7 diarios + 4 semanales. Guía: [proxmox/04-respaldos.md](proxmox/04-respaldos.md).
- MikroTik: Identity, NTP y credenciales nuevas configurados. Uptime Kuma ya monitorea todos los servicios.

### Zabbix: alertas a Telegram

- Tipo de medio Telegram con el mismo bot de Kuma; `api_parse_mode` vacío; medio del usuario con el chat ID
  (Warning o más); acción "Report problems to Zabbix administrators" activada.
- El *Test* manual pedía valores de ejemplo (`event_source=0`, `event_value=1`…) porque las macros no se reemplazan.
- Prueba real: `docker stop uptime-kuma` → llegó **Problem** (High) y, al arrancarlo, **Resolved** en 1 min.
  Zabbix y Kuma se vigilan entre sí.
- La hora del mensaje salía en UTC: la zona horaria del LXC se cambió a `America/Costa_Rica`.
- **Lección:** revisar las capturas antes de compartirlas; un token visible se regenera con `/revoke`.

### Pendientes

- [ ] NetBox: servicios, plataformas, `TIME_ZONE`, port forwarding `8000` y respaldo (`pg_dump`).
- [ ] Respaldos: primera ejecución (`TASK OK`) y prueba de restauración.
- [ ] Zabbix: agente en Proxmox. Después: Grafana.
- [ ] ADR 0003 (Zabbix en LXC) y ADR 0004 (Jellyfin en LXC).

## 2026-12-27

### Zabbix: Proxmox, SMART y el propio Zabbix

- **Agente 2 en Proxmox** (`Hostname=server`), probado con `zabbix_get` (`agent.ping` = 1) antes de crear el host.
  La plantilla Linux descubrió discos, `/tank/*` e interfaces (incluidas las `fwbr/tap` que crea el firewall de
  Proxmox por cada VM).
- **SMART** con la plantilla de Agente 2: permiso de sudo **solo** para `smartctl` (mínimo privilegio). 4 discos a
  30-35 °C, autoprueba *passed*, 0 sectores reasignados.
- **Hallazgo:** el SSD (Proxmox y VMs, sin redundancia) tiene **~18 % de vida** y ~73 TB escritos. Estimación: entre
  5 meses y 2 años según cuánto se escriba; a ritmo promedio, ~11 meses. **Decisión:** comprar un SSD nuevo en 1-2
  meses y mantener los respaldos al día.
- El host **"Zabbix server" había sido borrado**: recreado con la guía (plantillas, item de memoria real, triggers).
- Los 2 items *Not supported* de Proxmox se resolvieron solos.
- Guía de Zabbix ampliada: qué es un trigger, estados, severidades y dependencias.

### Respaldos

- La tarea programada **nunca se había ejecutado**. Respaldo manual del CT 102: 30 s, 546 MB, sin apagar Jellyfin y
  sin las películas (bind mount excluido).

### Pendientes

- [ ] Respaldos: **Run now** de la tarea completa y prueba de restauración (prioridad por el SSD).
- [ ] Comprar SSD nuevo (1-2 meses) y medir escritura diaria: `Host_Writes_GiB` hoy = 70 215.
- [ ] Zabbix: item de SSD_Life_Left con trigger, filtrar interfaces `fw*`/`tap*`, ADR 0003.
- [ ] Grafana conectado a Zabbix.

## 2026-12-28

### Grafana conectado a Zabbix

- **Grafana** en docker-host (`/opt/stacks/grafana`, puerto 3000), con volumen y `restart: unless-stopped`.
  Guía: [`docker-compose/grafana`](../docker-compose/grafana/README.md).
- **Usuario de solo lectura en Zabbix** para Grafana: rol con la API limitada a `*.get` (Allow list), grupo con
  permiso **Read** sobre los hosts y **token de API**.
- **Dos errores, una lección:** Grafana decía *"Could not connect to given url"*. `curl` desde la VM y desde el
  contenedor demostró que la red estaba bien; `docker logs` mostró la causa real: `No permissions to call
  "hostgroup.get"`. El rol estaba en **Deny list** (prohibía justo lo necesario) y el usuario no estaba en ningún
  grupo. Corregido → *Zabbix API version 8.0.1* ✅.
- **Dashboard "Homelab"**: temperatura de discos, CPU de todos los equipos, tráfico de Internet (ether1 del hEX S),
  espacio usado de ZFS y problemas activos. Se ve el arranque del servidor a las 09:07: discos de ~22 °C a 28-35 °C.

### Prometheus

- **node_exporter** (paquete de Debian) en Proxmox y docker-host; **Prometheus** en docker-host
  (`/opt/stacks/prometheus`, puerto 9090), scrape cada 30 s y retención de 15 días para cuidar el SSD.
  Guía: [`docker-compose/prometheus`](../docker-compose/prometheus/README.md).
- **pve-exporter** con usuario `prometheus@pve` (rol PVEAuditor, solo lectura) y token: métricas de cada VM, LXC y
  storage. 4 targets en UP.
- En Grafana: fuente Prometheus y dashboards de la comunidad **1860** (Node Exporter Full) y **10347** (Proxmox via
  Prometheus).
- Errores aprendidos: Docker crea una **carpeta** si el archivo a montar no existe; con `chmod 600` el contenedor no
  podía leer `pve.yml`.
- Comparación con Zabbix: Prometheus es más rápido de sumar equipos y dashboards; Zabbix sigue como principal por
  alertas y SNMP.

### Respaldos

- El primer respaldo programado (lunes 00:00) se perdió: el servidor estaba apagado. Hay que verificar si
  *Repetir perdidos* lo ejecutó al encender.

### Pendientes

- [ ] Respaldos: verificar `/tank/backups/dump/`, Run now si falta, prueba de restauración.
- [ ] Grafana: exportar el dashboard a JSON en el repo, monitor en Uptime Kuma.
- [ ] Prometheus: monitor en Kuma; opcional Alertmanager y snmp_exporter.
- [ ] Siguiente herramienta de la Fase 2: LibreNMS (comparar con Zabbix).
