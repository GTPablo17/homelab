# Zabbix – monitoreo principal del homelab

- **Fecha:** 2026-12-24
- **Estado:** En producción (servidor, MikroTik, docker-host y Uptime Kuma monitoreados) con **alertas a Telegram**.
  Pendiente: agente en Proxmox.
- **Versión:** Zabbix **8.0 LTS** (soporte completo hasta 2029)
- **Dónde:** LXC propio en Proxmox (CT 101, `10.10.10.60`), web en `http://10.10.10.60:8080`

![Hosts monitoreados en Zabbix](../docs/img/zabbix-hosts.png)

## Objetivo

Uptime Kuma responde *"¿está arriba o caído?"*. Zabbix responde *"¿cómo está por dentro?"*: CPU, RAM, discos,
tráfico por puerto, contenedores, y alerta cuando algo se sale de lo normal.

| | Uptime Kuma | Zabbix |
|---|---|---|
| Pregunta | ¿Responde? | ¿Cómo está? |
| Cómo obtiene datos | Ping / HTTP desde fuera | Agentes, SNMP, HTTP |
| Uso típico | Homelab, servicios web | Empresas, NOC |

## Arquitectura

```
                         ┌──────────── LXC 101 "zabbix" (10.10.10.60) ────────────┐
                         │  Zabbix Server ── PostgreSQL        Nginx + PHP (web)   │
                         └───────┬──────────────────┬──────────────────┬───────────┘
              agente (10050/tcp) │                  │ SNMP (161/udp)   │ HTTP
                                 ▼                  ▼                  ▼
                       docker-host (.20)     MikroTik hEX S (.1)   Uptime Kuma (:3001)
                       Agente 2 + Docker     community solo lectura  Web scenario
```

| Pieza | Qué hace |
|---|---|
| **Zabbix Server** | El cerebro: recoge datos, evalúa reglas y dispara alertas |
| **PostgreSQL** | Guarda todo el historial |
| **Frontend** (Nginx + PHP) | La web para ver y configurar |
| **Agente / Agente 2** | Programa en cada servidor que reporta sus métricas |
| **SNMP** | Protocolo estándar para equipos de red: no se instala nada en el router |

### Conceptos clave

| Concepto | Qué es | Ejemplo |
|---|---|---|
| **Host** | Un equipo o servicio monitoreado | `MikroTik hEX S` |
| **Item** | Un dato que se mide cada cierto tiempo | CPU del MikroTik cada 1 min |
| **Trigger** | La regla que define un problema | CPU > 90 % durante 5 min |
| **Template** | Paquete listo de items, triggers y gráficos | `Linux by Zabbix agent` |
| **Discovery (LLD)** | Descubre solo lo que hay que medir | Interfaces del router, contenedores |
| **Macro** | Variable reutilizable (puede ser secreta) | `{$SNMP_COMMUNITY}` |

## 1. LXC

| Parámetro | Valor | Motivo |
|---|---|---|
| CT ID / Hostname | `101` / `zabbix` | |
| Plantilla | `debian-13-standard` | Zabbix 8.0 tiene paquetes oficiales para Debian 13 |
| Tipo | Unprivileged | Más seguro |
| CPU / RAM / Swap | 2 cores / 4 GB / 512 MB | Servidor + PostgreSQL + web |
| Disco | 20 GB en `local-lvm` (SSD) | |
| Red | `10.10.10.60/24`, gateway `10.10.10.1` | IP fija desde Proxmox, en el rango "futuras VMs/LXC" |
| Opciones | Start at boot = Yes | |

**¿Por qué un LXC propio y no Docker en docker-host?** Un monitor no debe vivir dentro de lo que monitorea: si
docker-host se cae, Zabbix tiene que poder detectarlo. Además, la instalación con paquetes oficiales es la que se
usa en empresas.

**Acceso:** SSH de Debian no permite `root` con contraseña. Se entra desde Proxmox con `pct enter 101` y se creó un
usuario propio con `sudo` (`adduser` + `usermod -aG sudo`).

## 2. Instalación (Zabbix 8.0 + PostgreSQL + Nginx)

Comandos de la página oficial (zabbix.com/download), más lo que una plantilla LXC no trae:

```bash
# Herramientas y base de datos (la plantilla LXC es mínima)
sudo apt install -y wget postgresql

# Repositorio oficial de Zabbix 8.0 para Debian 13
cd /tmp
wget https://repo.zabbix.com/zabbix/8.0/release/debian/pool/main/z/zabbix-release/zabbix-release_latest_8.0+debian13_all.deb
sudo dpkg -i zabbix-release_latest_8.0+debian13_all.deb
sudo apt update
sudo apt install -y zabbix-server-pgsql zabbix-frontend-php php8.4-pgsql zabbix-nginx-conf zabbix-sql-scripts zabbix-agent

# Base de datos: usuario, base y tablas
sudo -u postgres createuser --pwprompt zabbix
sudo -u postgres createdb -O zabbix zabbix
zcat /usr/share/zabbix/sql-scripts/postgresql/server.sql.gz | sudo -u zabbix psql zabbix
```

Configuración:

| Archivo | Cambio |
|---|---|
| `/etc/zabbix/zabbix_server.conf` | `DBPassword=<contraseña de la base>` (quitar el `#`) |
| `/etc/zabbix/nginx.conf` | `listen 8080;` y `server_name 10.10.10.60;` (quitar los `#`) |

```bash
sudo nginx -t                                   # revisar la configuración antes de aplicarla
sudo systemctl restart zabbix-server zabbix-agent nginx php8.4-fpm
sudo systemctl enable zabbix-server zabbix-agent nginx php8.4-fpm
```

Asistente web en `http://10.10.10.60:8080`: PostgreSQL en `localhost`, zona horaria **America/Costa_Rica**.
Login inicial `Admin` / `zabbix` → **cambiar la contraseña de inmediato**.

## 3. Hosts monitoreados

| Host | Grupo | Cómo | Plantillas | Qué hubo que hacer en el equipo |
|---|---|---|---|---|
| Zabbix server | Zabbix servers | Agente (`127.0.0.1`) | Linux by Zabbix agent, Zabbix server health | Nada (viene instalado) + UserParameter de memoria |
| MikroTik hEX S | Homelab | **SNMP v2c** (`10.10.10.1:161`) | Plantilla MikroTik por SNMP | Activar SNMP con community de solo lectura |
| docker-host | Homelab | **Agente 2** (`10.10.10.20:10050`) | Linux by Zabbix agent, **Docker by Zabbix agent 2** | Instalar Agente 2 y darle acceso a Docker |
| Uptime Kuma | Servicios | **Web scenario** (sin agente) | — | Nada |
| Proxmox | Homelab | Agente (`10.10.10.10:10050`) | Linux by Zabbix agent | *Pendiente* |

**Regla general:** siempre hay dos lados. El equipo tiene que **dejarse preguntar** (agente o SNMP) y Zabbix tiene
que **saber a quién preguntar** (host con su interfaz).

### 3.1 MikroTik por SNMP

En el router no se instala software: se activa SNMP y se limita quién puede preguntar.

```routeros
/snmp community add name=<community> addresses=10.10.10.60/32 read-access=yes write-access=no
/snmp community set [find default=yes] addresses=127.0.0.1/32   # neutralizar la community "public"
/snmp set enabled=yes contact=homelab location="Rack casa"
```

- `addresses=10.10.10.60/32`: solo Zabbix puede consultar. `write-access=no`: Zabbix lee, nunca cambia nada.
- La community es como una contraseña: no se sube al repo.
- No hizo falta tocar el firewall: la regla `input` ya acepta lo que viene de la LAN (SNMP = UDP 161).

Prueba desde el LXC de Zabbix (`sudo apt install snmp`):

```bash
snmpwalk -v2c -c <community> 10.10.10.1 1.3.6.1.2.1.1
# iso.3.6.1.2.1.1.1.0 = STRING: "RouterOS RB760iGS"
```

En Zabbix: interfaz **SNMP** `10.10.10.1:161`, versión SNMPv2, community `{$SNMP_COMMUNITY}`, y la macro con el valor
real definida en el host como **Secret text**. La plantilla descubre sola las interfaces (`ether1`, `ether3`,
`ether4`, `DHCPbridge`) con su tráfico, errores y estado, además de CPU, memoria y temperatura.

![Tráfico de ether1 (WAN) del MikroTik por SNMP](../docs/img/zabbix-mikrotik-ether1.png)

### 3.2 docker-host con Agente 2

El **Agente 2** (escrito en Go) trae un plugin de Docker que el agente clásico no tiene.

```bash
sudo apt install -y zabbix-agent2      # con el mismo repositorio de Zabbix 8.0
sudo sed -i 's/^Server=127.0.0.1/Server=10.10.10.60/; s/^ServerActive=127.0.0.1/ServerActive=10.10.10.60/; s/^Hostname=Zabbix server/Hostname=docker-host/' /etc/zabbix/zabbix_agent2.conf
sudo usermod -aG docker zabbix         # el agente necesita leer Docker
sudo systemctl restart zabbix-agent2 && sudo systemctl enable zabbix-agent2
sudo -u zabbix docker ps               # prueba: el usuario zabbix ve los contenedores
```

| Línea del agente | Significado |
|---|---|
| `Server=10.10.10.60` | Solo el Zabbix server puede hacerle preguntas (checks pasivos) |
| `ServerActive=10.10.10.60` | A quién le envía datos por iniciativa propia (checks activos) |
| `Hostname=docker-host` | Cómo se presenta: debe ser **igual** al *Host name* en la web |

⚠️ El grupo `docker` equivale a root. Se acepta porque el agente solo responde a `10.10.10.60`.

La plantilla **Docker by Zabbix agent 2** descubre cada contenedor (`uptime-kuma` y los futuros) con su estado,
CPU, memoria y reinicios: cada servicio nuevo aparece solo.

![Métricas del contenedor uptime-kuma descubiertas por el Agente 2](../docs/img/zabbix-docker-uptime-kuma.jpg)

### 3.3 Uptime Kuma: un host por servicio con Web scenario

docker-host ya dice si el **contenedor** está vivo. Pero un contenedor puede estar "corriendo" con la web colgada.
Por eso Kuma tiene además su propio host, que lo revisa **como un usuario**:

| | docker-host (Agente 2) | Host "Uptime Kuma" (Web scenario) |
|---|---|---|
| Pregunta | ¿El contenedor está vivo y sano? | ¿El servicio responde al usuario? |
| Detecta | Contenedor detenido, mucha RAM, reinicios | Web caída, error 500, lentitud |
| Instalar algo | Sí (agente) | No |

Host `Uptime Kuma` (grupo `Servicios`, sin interfaz) → **Web** → escenario:

| Campo | Valor |
|---|---|
| Name | `Web de Uptime Kuma` |
| Update interval / Attempts | `1m` / `3` |
| Step | `Página de inicio` → `http://10.10.10.20:3001` |
| Follow redirects | ✅ (Kuma redirige `/` → `/dashboard`) |
| Required status codes | `200` |

El escenario crea items solos: `web.test.fail` (0 = OK, o el número del paso que falló), `web.test.time`
(tiempo de respuesta), `web.test.rspcode` (código HTTP) y `web.test.in` (velocidad de descarga).

![Web scenario de Uptime Kuma: código 200, tiempo de respuesta y velocidad](../docs/img/zabbix-web-uptime-kuma.jpg)

## 4. Triggers y sus funciones

Un trigger es una **expresión** que, si da verdadero, abre un problema (y cuando vuelve a falso, lo resuelve).
Formato: `función(/host/clave,periodo) operador valor`.

| Función | Qué devuelve | Uso típico |
|---|---|---|
| `last()` | El último valor | Estados: "¿falló la web?", "¿está caído el puerto?" |
| `min(…,5m)` | El mínimo en el periodo | "Siempre por encima de X durante 5 min": evita alertas por un pico |
| `max(…,5m)` | El máximo en el periodo | "Siempre por debajo de X" (ej. espacio libre) |
| `avg(…,15m)` | El promedio | Tendencias: "la CPU promedio está alta" |
| `nodata(…,5m)` | 1 si no llegaron datos | Detectar que un agente dejó de reportar |
| `change()` | Diferencia con el valor anterior | Detectar reinicios o cambios de versión |

Triggers propios creados:

| Host | Nombre | Expresión | Severidad | Cómo se lee |
|---|---|---|---|---|
| Uptime Kuma | Uptime Kuma no responde | `last(/Uptime Kuma/web.test.fail[Web de Uptime Kuma])<>0` | High | "Si el último resultado no es 0 (algún paso falló)" |
| Zabbix server | Memoria alta en el LXC (>90% por 5m) | `min(/Zabbix server/lxc.memory.pused,5m)>90` | Average | "Si durante 5 minutos seguidos la memoria nunca bajó de 90 %" |

**Severidades:** Not classified → Information → Warning → Average → High → Disaster. Sirven para decidir qué
alerta despierta a alguien y cuál solo queda registrada.

## 5. Alertas a Telegram

Zabbix detecta el problema; falta que **avise**. Se reutiliza el bot de Telegram que ya usa Uptime Kuma
("HomeLab Alertas"), así todas las alertas del homelab llegan al mismo chat.

### Cómo funciona: tres piezas

```
Trigger (problema) ──► Acción ──► Tipo de medio "Telegram" (bot) ──► Medio del usuario (chat ID) ──► 📱
                      cuándo y         cómo se envía                     a dónde llega
                      a quién
```

| Pieza | Dónde | Responde a… |
|---|---|---|
| **Tipo de medio** (*Media type*) | Alerts → Media types | ¿**Cómo** se envía? (el bot y su token) |
| **Medio del usuario** (*User media*) | Users → Users → usuario → Media | ¿**A dónde** llega? (el chat ID) |
| **Acción** (*Trigger action*) | Alerts → Actions → Trigger actions | ¿**Cuándo** y a **quién** se avisa? |

Si falta cualquiera de las tres, **no llega nada y Zabbix no muestra error**: por eso se configuran en orden y se
prueba cada una.

### 5.1 Requisitos

- Un bot creado con **@BotFather** (`/newbot`), que entrega el **token**.
- El **chat ID** a donde enviar (se obtiene escribiéndole al bot y consultando `getUpdates`, o con @userinfobot).
- Salida a Internet desde el LXC de Zabbix hacia `api.telegram.org` (HTTPS) y DNS funcionando.

> El token y el chat ID son **secretos**: se escriben directo en Zabbix y no van al repo ni en capturas.
> Si un token se expone, se regenera con `/revoke` en @BotFather y se actualiza en todos los lugares que lo usan
> (aquí, en Zabbix y en Uptime Kuma).

### 5.2 Tipo de medio (el bot)

Zabbix ya trae el tipo de medio **Telegram** (un *webhook*: un script que llama a la API de Telegram).
**Alerts → Media types → Telegram**:

| Parámetro | Valor | Por qué |
|---|---|---|
| `api_token` | Token del bot | Credencial para hablar con la API de Telegram |
| `api_parse_mode` | *vacío* | Venía con el texto de ejemplo `<PLACE PARSE MODE>`, que Telegram rechaza. Vacío = texto plano (lo más seguro); `HTML` o `markdown` si se quieren formatos |
| `api_chat_id` | `{ALERT.SENDTO}` (sin tocar) | Macro: Zabbix la reemplaza por el chat ID **del usuario** que recibe la alerta. Así un mismo bot sirve para varias personas |
| Enabled | ✅ | Viene desactivado |

### 5.3 Probar el bot (antes de seguir)

En **Media types**, botón **Test** de la fila Telegram. En la prueba **no hay una alerta real**, así que las macros
(`{ALERT.SENDTO}`, `{EVENT.SOURCE}`…) no se reemplazan solas y el script las rechaza. Hay que escribir valores de
ejemplo:

| Campo | Valor de prueba | Significado |
|---|---|---|
| `api_chat_id` | el chat ID | Destino |
| `alert_subject` / `alert_message` | `Prueba desde Zabbix` / `Hola, el bot de Zabbix funciona` | Texto |
| `event_source` | `0` | El evento viene de un trigger |
| `event_value` | `1` | Es un problema (0 = resuelto) |
| `event_severity` / `event_nseverity` | `Warning` / `2` | Severidad en texto y en número |
| `event_update_status` | `0` | No es una actualización del evento |
| `event_update_severity` / `event_update_nseverity` | `Warning` / `2` | |
| `event_tags` | `[]` | Sin etiquetas (lista JSON vacía) |

Si el mensaje llega, quedan probados a la vez el **token**, el **chat ID**, la **salida a Internet** y el **DNS**
del LXC.

### 5.4 Medio del usuario (a dónde llega)

**Users → Users → usuario → Media → Add**:

| Campo | Valor | Por qué |
|---|---|---|
| Type | Telegram | |
| Send to | chat ID | Es lo que reemplaza a `{ALERT.SENDTO}` |
| When active | `1-7,00:00-24:00` | Todos los días, a toda hora |
| Use if severity | Warning, Average, High, Disaster | Sin *Not classified* ni *Information*: solo lo que vale la pena leer |

**Add** y después **Update** (si no, no se guarda). El usuario debe estar en el grupo **Zabbix administrators**.

### 5.5 Acción (cuándo avisar)

**Alerts → Actions → Trigger actions → "Report problems to Zabbix administrators"**: viene creada pero
**desactivada**; se activa. Envía un mensaje al grupo *Zabbix administrators* cuando se abre un problema y otro
cuando se resuelve (*Recovery operations*).

### 5.6 Prueba real

Se provoca un problema de verdad apagando Uptime Kuma (lo vigila el Web scenario de la sección 3.3):

```bash
docker stop uptime-kuma    # en docker-host → a los ~1-3 min llega "Problem: Uptime Kuma no responde"
docker start uptime-kuma   # → llega "Resolved in 1m 0s: Uptime Kuma no responde"
```

![Alerta y resolución de Zabbix en Telegram](../docs/img/zabbix-telegram-alerta.png)

Resultado: **Zabbix y Uptime Kuma se vigilan entre sí**. Si cae Kuma, avisa Zabbix (como en esta prueba, en la que
Kuma no podía avisar de sí mismo); si cae el LXC de Zabbix, avisa Kuma.

## Problemas encontrados

| Problema | Causa | Solución |
|---|---|---|
| "Connection error" en el campo *Node* al crear el LXC | Sesión web vieja tras los cambios de IP | Recargar (`Ctrl+F5`) y volver a iniciar sesión |
| `Permission denied` al entrar por SSH como root al LXC | Debian bloquea root con contraseña por SSH | `pct enter 101` desde Proxmox y usuario propio con `sudo` |
| Asistente web: *Locale for language "en_US" is not found* | La plantilla LXC no trae idiomas generados | Activar `en_US.UTF-8` y `es_ES.UTF-8` en `/etc/locale.gen`, `locale-gen`, reiniciar `php8.4-fpm` |
| Login rechazado | Usuario con mayúscula (`Admin`) y autocompletado del gestor de contraseñas | Escribir a mano `Admin` / `zabbix` |
| Alerta falsa *High memory utilization* (93 %) en el LXC, con `free` mostrando ~9 % | El agente toma el **total** con `sysinfo()` (RAM del host, ~54 GB) y el **disponible** de `/proc/meminfo` (virtualizado por LXCFS, ~3.7 GB) | UserParameter propio que lee solo `/proc/meminfo` ([`lxc-memory.conf`](lxc-memory.conf)), item y trigger propios, y desactivar el trigger de la plantilla **solo en este host** |
| `snmpwalk … system`: *Unknown Object Identifier* | Debian no trae los MIB (diccionarios de nombres) por licencia | Usar el OID numérico `1.3.6.1.2.1.1`; Zabbix no necesita los MIB |
| `snmpwalk` con *Timeout* | SNMP creado pero sin activar (*Enabled* desmarcado) | Marcar *Enabled* en *IP → SNMP* |
| Test de Telegram: *Incorrect "event_source" parameter given: {EVENT.SOURCE}. Must be 0-4* | En la prueba manual las macros no se reemplazan y el script valida los campos | Escribir valores de ejemplo (tabla de la sección 5.3) |
| La alerta de Telegram mostraba 03:17 en lugar de 21:17 | La zona horaria se puso solo en la web (PHP); el **servidor** usa la del sistema del LXC, que estaba en UTC | `sudo timedatectl set-timezone America/Costa_Rica` y `sudo systemctl restart zabbix-server` |

**Lecciones:**
- Diagnosticar con evidencia: comparar `free -h` con `zabbix_agentd -t 'vm.memory.size[total]'` confirmó la causa.
- Un contenedor comparte el kernel del host: no todas las fuentes de información están virtualizadas.
- En plantillas, **desactivar por host** en lugar de borrar: la plantilla sigue sirviendo para los demás equipos.
- SNMP v2c con community incorrecta no responde nada (no da pistas): un *Timeout* también puede ser la community.
- Las alertas se prueban **de punta a punta** provocando un problema real: el *Test* solo prueba el bot, no la acción.
- Revisar las capturas antes de compartirlas: los tokens se ven en los formularios.

## Próximos pasos

- Agente en **Proxmox** (`10.10.10.10`) y plantilla de ZFS.
- Plantillas de mensaje en español (*Media types → Telegram → Message templates*).
- Corregir nombres técnicos de hosts (`Host name` igual al `Hostname=` del agente; usar *Visible name* para mostrar).
- Módulo **Services** (árbol de dependencias y SLA).
- SNMP v3 (con autenticación y cifrado) en lugar de v2c.
- Fase 3: alertas → n8n → resumen con IA → Telegram.
