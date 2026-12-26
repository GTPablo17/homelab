# Jellyfin – servidor multimedia del homelab

- **Fecha:** 2026-12-25
- **Estado:** En uso: películas y series en la TV (Google TV) y el celular, con usuarios para la familia.
- **Versión:** Jellyfin 10.11 (repositorio oficial), `jellyfin-ffmpeg` 8.1
- **Dónde:** LXC propio en Proxmox (CT 102, `10.10.10.61`), web en `http://10.10.10.61:8096`
- **Multimedia:** dataset ZFS `tank/media` (RAIDZ1), montado **de solo lectura** dentro del LXC

## Objetivo

Un "Netflix" propio: Jellyfin organiza películas y series con portadas, sinopsis y subtítulos, y las reproduce en el
navegador, el celular y la TV. Es libre y gratis, sin cuentas en la nube.

Reto del hardware: el Mac Pro **no tiene GPU** y su CPU (Xeon Westmere) **no tiene AVX**. Convertir video en tiempo
real (transcodificar) por CPU es caro, así que el diseño busca que **el servidor no convierta nada** (*Direct Play*).

## Arquitectura

```
 Proxmox (host)                                     LXC 102 "jellyfin" (10.10.10.61)
 /tank/media/  (ZFS, RAIDZ1, 5 TB) ── bind mount ──► /media/   (solo lectura, ro=1)
   ├─ peliculas/                                       │
   └─ series/                                          ▼
                                                   Jellyfin :8096 ◄── port forwarding ── TV / celular
                                                   /var/lib/jellyfin (metadatos, usuarios)   (WiFi de la casa)
```

| Pieza | Dónde vive | Qué guarda |
|---|---|---|
| Archivos de video | `tank/media` en el host (pool de HDD) | Las películas y series |
| Jellyfin + metadatos | Disco del LXC en `local-lvm` (SSD) | Usuarios, progreso, portadas, base de datos |

## ¿Por qué un LXC propio y no Docker en docker-host?

| | Docker en docker-host | **LXC propio (elegido)** |
|---|---|---|
| Acceso a las películas | Compartir la carpeta con la VM (virtiofs): una capa más | **Bind mount**: el LXC lee el disco del host directamente |
| CPU | Compite con los demás contenedores dentro de los 4 cores de la VM | Recursos propios; si alguna vez transcodifica, no afecta a Kuma ni al resto |
| Aislamiento | Un fallo puede afectar a los otros servicios | Separado, como Zabbix |

## 1. Crear el LXC

| Parámetro | Valor |
|---|---|
| CT ID / Hostname | `102` / `jellyfin` |
| Unprivileged | ✅ |
| Plantilla | `debian-13-standard_13.6-1_amd64.tar.zst` |
| Disco | `local-lvm`, 16 GB (solo sistema y metadatos: **las películas no van aquí**) |
| CPU / RAM / Swap | 4 cores / 4096 MB / 512 MB |
| Red | `10.10.10.61/24`, gateway `10.10.10.1` |
| Arranque | *Start at boot* = Yes, orden 3 |

Primer ingreso: SSH no deja entrar como `root` con contraseña, así que desde Proxmox:

```bash
pct enter 102
apt update && apt install -y sudo
adduser pablo && usermod -aG sudo pablo
```

### Problema: `ping` como usuario normal

```
ping: socket: Operation not permitted
ping: => missing cap_net_raw+p capability or setuid?
```

La red estaba bien; el programa `ping` perdió su *capability* al crear el LXC unprivileged. Solución:

```bash
sudo setcap cap_net_raw+p /bin/ping
```

> **Capabilities:** Linux divide los poderes de root en permisos pequeños. A `ping` se le da solo `cap_net_raw`
> (enviar paquetes ICMP), no root completo: **mínimo privilegio**.

## 2. Montar las películas (bind mount)

En el host Proxmox:

```bash
zfs list tank/media                                   # dataset existente, montado en /tank/media
mkdir -p /tank/media/peliculas /tank/media/series
pct shutdown 102
pct set 102 -mp0 /tank/media,mp=/media,ro=1
pct start 102
pct exec 102 -- ls -la /media
```

| Parte | Significado |
|---|---|
| `-mp0` | Primer *mount point* extra del contenedor |
| `/tank/media` | Carpeta del host |
| `mp=/media` | Dónde aparece dentro del LXC |
| `ro=1` | **Solo lectura**: Jellyfin puede reproducir, pero nunca borrar ni modificar los archivos |

### ¿Por qué los archivos aparecen como `nobody:nogroup`? (UID mapping)

En un LXC **unprivileged**, Proxmox desplaza los números de usuario para que el root del contenedor no sea el root
del servidor:

| Dentro del LXC | En el host |
|---|---|
| `root` (UID 0) | UID 100000 (sin privilegios) |
| `pablo` (UID 1000) | UID 101000 |

Las carpetas pertenecen al root **real** del host (UID 0), que no tiene equivalente dentro del contenedor, por eso
se ven como `nobody`. No es un problema: los permisos `rwxr-xr-x` / `rw-r--r--` permiten **leer** a cualquiera, y eso
es todo lo que Jellyfin necesita. Si alguien escapara del contenedor, en el host sería un usuario sin permisos.

## 3. Instalar Jellyfin

El script oficial soporta Debian 13 (*trixie*). Jellyfin 10.11 exige **SSE4.1** (el Xeon Westmere tiene SSE4.2) y
**no exige AVX**.

```bash
sudo timedatectl set-timezone America/Costa_Rica
sudo apt install -y curl
cd /tmp
curl -s https://repo.jellyfin.org/install-debuntu.sh -O
curl -s https://repo.jellyfin.org/install-debuntu.sh.sha256sum -O
sha256sum -c install-debuntu.sh.sha256sum            # debe decir: install-debuntu.sh: OK
sudo bash install-debuntu.sh
```

> Nunca `curl … | sudo bash`: primero se descarga, se **verifica la huella SHA-256** y solo entonces se ejecuta.

Verificar que `ffmpeg` funciona en esta CPU (si necesitara AVX, terminaría con `Illegal instruction`):

```bash
/usr/lib/jellyfin-ffmpeg/ffmpeg -version | head -1
# ffmpeg version 8.1.3-Jellyfin ...
```

## 4. Configuración inicial

| Paso del asistente | Valor |
|---|---|
| Idioma | Español |
| Bibliotecas | **Películas** → `/media/peliculas` · **Series** → `/media/series` (rutas **dentro** del LXC) |
| Trickplay y extracción de capítulos | ❌ Desactivados: recorren cada video entero con ffmpeg y dejan la CPU al 100 % durante horas |
| Conexiones remotas | ✅ Permitidas (para Jellyfin, la red de la casa es "remota") |
| UPnP | ❌ Desactivado: abriría puertos sin preguntar |

Después:
- **Redes LAN:** `10.10.10.0/24, 192.168.0.0/24`, para que los equipos de la casa se traten como locales.
- **Usuarios:** uno por persona (cada uno con su propio progreso y "Seguir viendo"), sin permisos de administrador.

## 5. Cómo nombrar las películas y series

Jellyfin identifica el contenido **por el nombre de la carpeta y del archivo**.

```
/tank/media/peliculas/
└── Nombre de la pelicula (Año)/
    ├── Nombre de la pelicula (Año).mkv
    └── Nombre de la pelicula (Año).es.srt          ← subtítulo opcional

/tank/media/series/
└── Nombre de la serie (Año)/
    └── Season 01/
        ├── Nombre de la serie S01E01.mkv
        └── Nombre de la serie S01E02.mkv
```

- El **año** evita confusiones entre películas o series con el mismo nombre.
- **`Season 01`** con espacio, y episodios con **`S01E01`**.
- Sin `:` en los nombres (Windows no los permite).

**Géneros:** no hace falta crear carpetas por género. Jellyfin descarga los géneros de cada película y las agrupa en
la pestaña **Géneros**; una película puede estar en varios a la vez. Para secciones separadas (por ejemplo,
*Infantiles*), se crea **otra carpeta y otra biblioteca**; para sagas, **Colecciones**.

## 6. Subir archivos

Por **SFTP con WinSCP** (instalado con `winget install --id WinSCP.WinSCP -e`) a Proxmox (`10.10.10.10`), en
`/tank/media/...`. SFTP usa la misma conexión cifrada que SSH: no hay que instalar nada en el servidor.
Las subidas van al **host**, porque el LXC solo tiene permiso de lectura.

## 7. Direct Play: que el servidor no convierta nada

MKV y MP4 son solo la "caja": lo que decide si hay conversión es **lo que va dentro**.

| Dentro del archivo | ¿Direct Play? |
|---|---|
| Video **H.264** | ✅ Casi cualquier dispositivo |
| Video **H.265 / HEVC** | ⚠️ Muchas TV sí, varios navegadores no |
| Audio **AAC**, **AC3 (Dolby Digital)** | ✅ Normalmente sí |
| Audio **DTS**, TrueHD | ⚠️ Convierte solo el audio (liviano) |
| Subtítulos **SRT** | ✅ |
| Subtítulos **PGS** o **ASS** con estilos | ❌ Pueden obligar a "quemar" el texto en el video (lo más pesado) |

Comprobación: durante la reproducción, **⚙️ → Información de reproducción** → *Método de reproducción* debe decir
**Direct Play / Reproducción directa**.

## 8. Ver en la TV y el celular

La TV y el celular están en el WiFi de la casa (`192.168.0.0/24`) y no ven la red del lab. Igual que con Proxmox y
Uptime Kuma, se usa un **port forwarding** en el [MikroTik](../mikrotik/README.md):

```routeros
/ip firewall nat add chain=dstnat in-interface=ether1 src-address=192.168.0.0/24 protocol=tcp \
    dst-port=8096 action=dst-nat to-addresses=10.10.10.61 to-ports=8096 comment="Acceso Jellyfin desde la red Tigo"
```

| Dispositivo | Cómo |
|---|---|
| Celular | App oficial **Jellyfin** → servidor `http://<IP-WAN-del-hEX>:8096` |
| TV con Google TV (Chromecast) | App **Jellyfin for Android TV** desde Google Play → mismo servidor |
| Transmitir desde el celular | Botón *Cast* en la app → elegir la TV |

La app en la TV es mejor que transmitir: la TV reproduce el archivo directamente y el celular queda libre.

## 9. Arranque automático y monitoreo

```bash
pct set 102 -onboot 1 -startup order=3      # en Proxmox: encender el LXC al arrancar el servidor
systemctl is-enabled jellyfin               # dentro del LXC: enabled
```

Monitor en [Uptime Kuma](../docker-compose/uptime-kuma/README.md) con alerta a Telegram.

## Problemas encontrados

| Problema | Causa | Solución |
|---|---|---|
| `ping: Operation not permitted` como usuario normal | El binario `ping` perdió la capability `cap_net_raw` en el LXC unprivileged | `sudo setcap cap_net_raw+p /bin/ping` |
| Un episodio de una serie apareció en **Películas**, sin portada | El archivo estaba directo en la carpeta de la serie, sin `Season 01`, y la carpeta se llamaba `Season01` (sin espacio) | Estructura `Serie (Año)/Season 01/Serie S01E01.mkv` y volver a escanear |
| Una película apareció con el título y la portada de **otra** película | Se puso dentro de una carpeta de género (`Historicas/`), y Jellyfin tomó el nombre de la carpeta como título | Cada película en su propia carpeta `Nombre (Año)/`; los géneros los maneja Jellyfin |

**Lecciones:**
- En un LXC unprivileged, los UID cambian y algunas capabilities se pierden: es por seguridad, no un error.
- Montar los datos de **solo lectura** protege los archivos aunque falle la aplicación.
- El nombre de carpetas y archivos es la "base de datos" de Jellyfin: un nombre mal puesto = contenido mal identificado.
- Elegir bien los formatos vale más que una GPU: con H.264 + AAC/AC3 + SRT el servidor casi no trabaja.

## Pendientes y próximos pasos

- [ ] Respaldo del CT 102 (configuración, usuarios, progreso) con *vzdump* hacia `tank/backups`.
- [ ] Fijar la IP WAN del hEX S: sin acceso al router del ISP; por ahora conserva la misma IP tras reiniciarlo.
- [ ] Carpeta compartida (Samba) para subir archivos desde el explorador de Windows.
- [ ] Acceso fuera de la casa con Tailscale.
