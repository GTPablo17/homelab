# Uptime Kuma

Monitor de disponibilidad del homelab: revisa cada cierto tiempo si los servicios responden y avisa cuando uno se cae.

- **Host:** VM `docker-host`
- **Ruta en el servidor:** `/opt/stacks/uptime-kuma/`
- **Puerto:** `3001`
- **Base de datos:** SQLite (dentro de `./data`)

## Uso

```bash
cd /opt/stacks/uptime-kuma
docker compose up -d          # levantar
docker compose ps             # estado
docker compose logs --tail 20 # últimos registros
docker compose pull && docker compose up -d   # actualizar a la última versión 2.x
```

## Monitores configurados

| Nombre | Tipo | Destino | Nota |
|---|---|---|---|
| Proxmox | HTTP(s) | `https://<IP-de-proxmox>:8006` | Ignora errores TLS (certificado autofirmado) |
| Router ISP | Ping | gateway de la red | |
| Internet | Ping | `1.1.1.1` | Si cae este y no el router, el problema es del ISP |

## Respaldo

Todo el estado está en `./data`. Para respaldar: detener el contenedor y copiar esa carpeta.
