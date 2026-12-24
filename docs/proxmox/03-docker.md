# 03 – Docker en la VM docker-host

- **Fecha:** 2026-12-23
- **Estado:** Completado

## Objetivo

Instalar **Docker Engine** y **Docker Compose** en la VM `docker-host` para correr ahí los servicios web del homelab
(Uptime Kuma, n8n, Jellyfin, Grafana, reverse proxy) como contenedores.

## Contexto

- VM `docker-host` con Debian 13 "trixie" (ver [02 – VM docker-host](02-vm-docker-host.md)).
- Administración por **SSH** desde Windows (`ssh usuario@IP-de-la-VM`): la consola noVNC de Proxmox no permite pegar texto.
- Se usa el **repositorio oficial de Docker** y no el paquete `docker.io` de Debian, porque el oficial trae versiones
  más recientes y el plugin `docker compose` (v2).

### Conceptos clave

| Pieza | Qué es |
|---|---|
| Cliente (`docker`) | El comando que se escribe; envía órdenes al daemon |
| Daemon (`dockerd`) | Servicio en segundo plano que construye y ejecuta los contenedores |
| Imagen | Plantilla de solo lectura (la "receta") |
| Contenedor | Una imagen en ejecución (el "plato servido") |
| Registry | Almacén de imágenes; por defecto Docker Hub |

## Pasos

### 1. Llave GPG del repositorio

```bash
sudo apt install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
```

**¿Por qué?** La llave permite que `apt` verifique que los paquetes realmente vienen de Docker y no fueron alterados.

### 2. Agregar el repositorio (formato deb822)

```bash
sudo tee /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: $(. /etc/os-release && echo "$VERSION_CODENAME")
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
EOF
```

`$VERSION_CODENAME` toma el nombre de la versión de Debian (`trixie`) automáticamente.

### 3. Instalar Docker y Compose

```bash
sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

### 4. Usar Docker sin `sudo`

```bash
sudo usermod -aG docker $USER
exit   # cerrar sesión y volver a entrar para que el grupo se aplique
```

> ⚠️ Pertenecer al grupo `docker` equivale a tener permisos de root en la VM. Solo se agrega al usuario administrador.

## Verificación

```bash
docker --version          # Docker version 29.10.2
docker compose version    # Docker Compose version v5.8.1
docker run hello-world    # "Hello from Docker!"
```

- [x] `docker --version` y `docker compose version` responden.
- [x] `docker run hello-world` descarga la imagen desde Docker Hub y muestra "Hello from Docker!".

## Problemas encontrados

- **No se podía pegar comandos en la consola de Proxmox (noVNC).** Solución: conectarse por SSH desde PowerShell;
  ahí se puede pegar con clic derecho o Ctrl+V.

## Próximos pasos

- Asignar IP fija a `docker-host` (pasará a `10.10.10.20` en la red del lab detrás del MikroTik hEX S).
- Primer stack con Docker Compose: Uptime Kuma, con su `compose.yaml` en la carpeta `docker-compose/` del repo.
