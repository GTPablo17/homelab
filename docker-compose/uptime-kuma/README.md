# Uptime Kuma

Monitor de disponibilidad del homelab: revisa cada minuto si los servicios responden y envía una **alerta a Telegram**
cuando uno se cae (y otra cuando se recupera).

![Panel de Uptime Kuma con los 3 monitores en verde](../../docs/img/uptime-kuma-dashboard.jpg)

| Dato | Valor |
|---|---|
| Host | VM `docker-host` |
| Ruta en el servidor | `/opt/stacks/uptime-kuma/` |
| Imagen | `louislam/uptime-kuma:2` |
| Puerto | `3001` → `http://<IP-de-docker-host>:3001` |
| Base de datos | SQLite (dentro de `./data`) |
| Notificaciones | Telegram (bot propio) |

## Instalación

El archivo [`compose.yaml`](compose.yaml) explica cada línea con comentarios.

```bash
sudo mkdir -p /opt/stacks/uptime-kuma
sudo chown -R $USER:$USER /opt/stacks       # el usuario es dueño de la carpeta, sin usar sudo en cada cambio
cd /opt/stacks/uptime-kuma
nano compose.yaml                           # pegar el contenido de compose.yaml
docker compose up -d                        # levantar en segundo plano
docker compose ps                           # estado: Up (healthy)
docker compose logs --tail 20               # últimos registros
```

Primer ingreso por navegador: elegir **SQLite** como base de datos y crear el usuario administrador.

## Monitores configurados

| Monitor | Tipo | Destino | Intervalo | Reintentos | Respuesta promedio |
|---|---|---|---|---|---|
| Proxmox | HTTP(s) | `https://<IP-de-proxmox>:8006` | 60 s | 3 | ~35 ms |
| Router Tigo | Ping | Gateway de la red de la casa | 60 s | 3 | ~2.6 ms |
| Internet | Ping | `8.8.8.8` (DNS de Google) | 60 s | 3 | ~56 ms |

- **Proxmox:** se activó **"Ignorar errores TLS/SSL"** porque Proxmox usa un certificado autofirmado;
  sin esa opción el monitor aparecería siempre caído. Código esperado: `200-299`.
- **Reintentos = 3:** el servicio solo se marca CAÍDO si falla 3 veces seguidas. Evita falsas alarmas por un
  paquete perdido.

### Cómo leer los 3 monitores juntos

| Proxmox | Router | Internet | Diagnóstico |
|---|---|---|---|
| 🔴 | 🟢 | 🟢 | Problema del **servidor** |
| 🟢 | 🟢 | 🔴 | Problema del **ISP**: se cayó Internet |
| 🔴 | 🔴 | 🔴 | Problema de la **red local** (router apagado, cable, corte de luz) |

## Notificaciones por Telegram

1. En Telegram, crear un bot con **@BotFather** → `/newbot` → nombre y username (debe terminar en `bot`).
   BotFather entrega el **token** del bot.
2. Abrir el bot nuevo y enviarle un mensaje (sin esto el bot no puede escribirle al usuario).
3. Obtener el **ID de chat** abriendo en el navegador:
   ```
   https://api.telegram.org/bot<TOKEN>/getUpdates
   ```
   y copiando el número de `"chat":{"id": ... }`.
4. En Uptime Kuma: **Configurar notificación** → tipo **Telegram**, token (sin la palabra `bot` adelante), ID de chat,
   **URL del servidor** `https://api.telegram.org`, y activar **"Habilitado por defecto"** y
   **"Aplicar en todos los monitores existentes"**.
5. **Test** → llega un mensaje al celular → **Guardar**.

> 🔒 El token del bot es una contraseña: **no se sube al repositorio**. Si se filtra, se revoca con `/revoke` en BotFather.

## Problemas encontrados

| Problema | Causa | Solución |
|---|---|---|
| No se podía pegar el `compose.yaml` en la consola de Proxmox | La consola noVNC no tiene portapapeles | Conectarse por SSH desde PowerShell |
| El 2.º *Test* de Telegram falló con `connect ECONNREFUSED ::1:80` | El campo "URL del servidor" quedó con un valor vacío/inválido, y Uptime Kuma intentó conectarse a sí mismo (`::1` = localhost en IPv6, puerto 80) | Escribir explícitamente `https://api.telegram.org` en "URL del servidor" |

**Lección:** leer el mensaje de error por partes. `ECONNREFUSED` = nadie respondió; `::1` = la propia máquina;
`:80` = HTTP. El problema no era Telegram sino el destino de la conexión.

## Mantenimiento

```bash
cd /opt/stacks/uptime-kuma
docker compose pull && docker compose up -d   # actualizar a la última versión 2.x
```

**Respaldo:** todo el estado (monitores, usuarios, historial) está en `./data`. Detener el contenedor y copiar esa carpeta.

## Próximos pasos

- Actualizar las IPs de los monitores cuando el lab pase a la red `10.10.10.0/24` (MikroTik hEX S).
- Agregar monitores para cada servicio nuevo (AdGuard, n8n, Jellyfin…).
- Página de estado pública interna (*Páginas de estado*).
