# 02 – VM docker-host: creación e instalación de Debian 13

- **Fecha:** 2026-12-23
- **Estado:** Completado

## Objetivo

Crear la máquina virtual **docker-host**, donde correrán en contenedores Docker la mayoría de los servicios web
del homelab: n8n, Jellyfin, Uptime Kuma, Grafana/Prometheus y el reverse proxy.

## Contexto

- Proxmox VE 9.3.1 en una Mac Pro con 54 GB de RAM.
- El servidor ya está conectado **por cable** (`vmbr0` = `192.168.0.200/24`), así que la VM tiene red desde la instalación.
- ISO usada: `debian-13.8.0-amd64-netinst.iso` (verificada con SHA-256).
- Se eligió una **VM** y no un LXC para Docker porque Proxmox no recomienda Docker dentro de LXC:
  puede fallar tras actualizaciones y depende de ajustes de seguridad del host.

## Paso 1: crear la VM

En Proxmox: **Create VM**.

| Pestaña | Campo | Valor | Por qué |
|---|---|---|---|
| General | VM ID / Name | `100` / `docker-host` | |
| General | Start at boot | ✅ | La VM arranca sola si el servidor se reinicia |
| OS | ISO image | `debian-13.8.0-amd64-netinst.iso` | Instalador mínimo de Debian 13 |
| OS | Type / Version | Linux / `7.x - 2.6 Kernel` | La opción más reciente en Proxmox 9.3 |
| System | Machine | `q35` | Chipset moderno con PCIe (i440fx imita hardware antiguo) |
| System | SCSI Controller | `VirtIO SCSI single` | Controlador de disco optimizado para VMs |
| System | Qemu Agent | ✅ | Proxmox puede ver la IP de la VM y apagarla correctamente |
| Disks | Storage / Size | `local-lvm` / `64 GB` | SSD; las imágenes de Docker ocupan bastante |
| Disks | Discard + SSD emulation | ✅ | Al borrar archivos, el espacio se libera de verdad en el SSD |
| Disks | IO thread | ✅ | Mejor rendimiento de disco |
| CPU | Sockets / Cores | `1` / `4` | Suficiente para varios contenedores |
| CPU | Type | `x86-64-v2-AES` (por defecto) | Compatible con los Xeon Westmere del Mac Pro |
| Memory | Memory / Minimum | `12288` MiB (12 GB) | Ballooning y KSM activados |
| Network | Bridge / Model | `vmbr0` / `VirtIO` | Red del servidor; driver de red optimizado |

**Resultado:** VM 100 creada con 4 CPUs, 12 GiB de RAM y disco de 64 GiB.

## Paso 2: instalar Debian 13

**Start** → **Console** → **Install** (instalador de texto).

| Pantalla | Elección | Por qué |
|---|---|---|
| Red | DHCP automático | La IP fija se asigna después |
| Hostname | `docker-host` | |
| Root password | **Vacía** | Debian desactiva el login de root y el usuario administra con `sudo` (cada acción queda registrada a su nombre) |
| Usuario | Usuario personal con contraseña segura | |
| Particionado | Guiado, disco completo, todo en una partición | Suficiente para una VM de servicios |
| Software | Solo **SSH server** y **standard system utilities** | Un servidor no necesita escritorio gráfico: solo gastaría RAM y disco |
| GRUB | Instalar en `/dev/sda` | Cargador de arranque |

## Verificación

- [x] La VM arranca en modo texto y permite iniciar sesión con el usuario creado.
- [x] `ip -br a` muestra una IP de la red `192.168.0.0/24` en `ens18` (asignada por DHCP).
- [x] `ping -c 3 google.com` responde.
- [x] `sudo apt update` funciona y el sistema está al día (`sudo apt full-upgrade`).
- [x] No hay escritorio instalado: `dpkg -l | grep -E "gnome-shell|gdm3|xserver-xorg-core"` no devuelve nada.
- [x] Arranque en modo servidor: `sudo systemctl set-default multi-user.target`.
- [x] `qemu-guest-agent` instalado y activo; Proxmox muestra la IP de la VM en *Summary*.

## Problemas encontrados

- El instalador volvió al **menú principal** en el paso "Configure the package manager". No era un error grave:
  se eligió ese paso otra vez con *Continue* y se configuró el mirror `deb.debian.org`.
- `systemctl get-default` mostró `graphical.target` aunque no había escritorio: en Debian es el valor por defecto.
  La prueba correcta es buscar los paquetes del escritorio con `dpkg -l`.
- Al crear la VM, la memoria quedó por error en `122288` MiB (~119 GB, más que la RAM física).
  Se corrigió a `12288` antes de confirmar. **Lección:** revisar el resumen (*Confirm*) antes de crear.

## Próximos pasos

- Asignar una IP fija a la VM (`10.10.10.20` en la red del lab).
- Instalar Docker y Docker Compose → [03 – Docker](03-docker.md).
