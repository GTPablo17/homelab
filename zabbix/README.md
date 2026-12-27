# Zabbix – monitoreo principal del homelab

- **Fecha:** 2026-12-24
- **Estado:** En producción: 5 hosts (Zabbix, Proxmox con SMART, MikroTik, docker-host y Uptime Kuma) con
  **alertas a Telegram**.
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
| Zabbix server | Zabbix servers | Agente (`127.0.0.1`) | Linux by Zabbix agent, Zabbix server health | Nada (viene instalado) + UserParameter de memoria ([3.6](#36-host-zabbix-server-el-propio-monitor)) |
| MikroTik hEX S | Homelab | **SNMP v2c** (`10.10.10.1:161`) | Plantilla MikroTik por SNMP | Activar SNMP con community de solo lectura |
| docker-host | Homelab | **Agente 2** (`10.10.10.20:10050`) | Linux by Zabbix agent, **Docker by Zabbix agent 2** | Instalar Agente 2 y darle acceso a Docker |
| Uptime Kuma | Servicios | **Web scenario** (sin agente) | — | Nada |
| Proxmox (server) | Homelab | **Agente 2** (`10.10.10.10:10050`) | Linux by Zabbix agent, **SMART by Zabbix agent 2** | Instalar Agente 2 y permitirle `smartctl` con sudo ([3.4](#34-proxmox-con-agente-2) y [3.5](#35-salud-de-los-discos-con-smart)) |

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

### 3.4 Proxmox con Agente 2

Proxmox VE 9 está basado en **Debian 13**, así que sirve el mismo repositorio oficial de Zabbix 8.0. Se usa el
**Agente 2** porque trae el plugin de **SMART** (salud de discos).

```bash
cd /tmp
wget https://repo.zabbix.com/zabbix/8.0/release/debian/pool/main/z/zabbix-release/zabbix-release_latest_8.0+debian13_all.deb
dpkg -i zabbix-release_latest_8.0+debian13_all.deb
apt update && apt install -y zabbix-agent2
sed -i 's/^Server=127.0.0.1/Server=10.10.10.60/; s/^ServerActive=127.0.0.1/ServerActive=10.10.10.60/; s/^Hostname=Zabbix server/Hostname=server/' /etc/zabbix/zabbix_agent2.conf
systemctl restart zabbix-agent2 && systemctl enable zabbix-agent2
```

`Hostname=server` es el nombre del nodo de Proxmox y el mismo que tiene en NetBox: un equipo se llama igual en todas
las herramientas.

Prueba desde el LXC de Zabbix, **antes** de crear el host en la web (`sudo apt install zabbix-get`):

```bash
zabbix_get -s 10.10.10.10 -k agent.ping       # 1
zabbix_get -s 10.10.10.10 -k system.uptime    # segundos encendido
```

Host en la web: Host name `server`, Visible name `Proxmox (server)`, grupo `Homelab` (elegido con **Select**: escribir
el nombre a mano creaba un grupo nuevo, marcado *(new)*), interfaz Agent `10.10.10.10:10050`, plantilla
**Linux by Zabbix agent**.

La plantilla descubrió sola los discos, los sistemas de archivos (`/`, `/tank`, `/tank/backups`, `/tank/media`) y
las interfaces. Entre las interfaces aparecen `fwbr…`, `fwln…`, `fwpr…` y `tap…`: Proxmox las crea por cada VM/CT con
la casilla *Firewall* activada en su tarjeta de red. No son físicas; las importantes son `vmbr0` y `nic0`.

### 3.5 Salud de los discos con SMART

SMART es el "diario de salud" interno de cada disco. Con discos de 6 y 13 años, es lo más útil que puede vigilar
Zabbix en el servidor: avisa **antes** de que un disco falle.

| Atributo | Qué mide | Señal de alarma |
|---|---|---|
| Reallocated sectors | Sectores dañados que el disco reemplazó | Que empiece a **subir** |
| Pending sectors | Sectores dudosos, pendientes de revisión | Distinto de 0 |
| Temperature | Temperatura | > 45-50 °C |
| Power on hours | Horas encendido | Edad del disco |
| SSD life left (SSD) | Vida útil restante | < 10-20 % |

**Permiso mínimo.** El agente corre como el usuario `zabbix`, sin privilegios, pero leer SMART necesita root. En vez
de darle root completo, se le permite **un solo comando**:

```bash
apt install -y sudo        # Proxmox no siempre lo trae
echo 'zabbix ALL=(ALL) NOPASSWD: /usr/sbin/smartctl' > /etc/sudoers.d/zabbix-smartctl
chmod 440 /etc/sudoers.d/zabbix-smartctl
visudo -c                  # "parsed OK": un error en sudoers puede romper sudo
sudo -u zabbix sudo -n /usr/sbin/smartctl --scan   # prueba: lista /dev/sda … /dev/sdd
systemctl restart zabbix-agent2
```

Esto es el **principio de mínimo privilegio**: el permiso exacto que hace falta, nada más.

Prueba desde Zabbix: `zabbix_get -s 10.10.10.10 -k smart.disk.discovery` devuelve los 4 discos (SSD `sda` y los WD
Green `sdb`, `sdc`, `sdd`). La salida incluye los **números de serie**: no van al repo ni en capturas.

Luego se agrega la plantilla **SMART by Zabbix agent 2** al host: ~59 items para los 4 discos.

![Temperaturas de los 4 discos por SMART](../docs/img/zabbix-smart-temperaturas.png)

**Resultado (2026-12-27):** temperaturas de 30 a 35 °C, autoprueba *passed* y 0 sectores reasignados en todos.

**Hallazgo: el SSD está desgastado.** La plantilla no incluye el atributo de desgaste de Kingston, así que se leyó a
mano:

```bash
smartctl -A /dev/sda | grep -Ei 'life|wear|writes|reads'
# 231 SSD_Life_Left    … VALUE 018 … RAW 82     → ~18 % de vida restante
# 241 Host_Writes_GiB  … RAW 70215              → ~73 TB escritos en total
```

| Dato | Valor |
|---|---|
| Vida restante (SSD_Life_Left) | ~18 % |
| Escrito en total | 70 215 GiB en 36 136 h (~4 años) → ~47 GiB/día de promedio |
| Vida total estimada | 70 215 / 0,82 ≈ 85 600 GiB → quedan ~15 400 GiB |
| Tiempo restante estimado | a 47 GiB/día ≈ **11 meses**; a 100 GiB/día ≈ 5 meses; a 20 GiB/día ≈ 2 años |

El SSD guarda Proxmox, la VM y los LXC, y es el **único disco sin redundancia**. Decisión: respaldos al día y
**reemplazo planificado en 1-2 meses**. La cifra de vida es una garantía conservadora del fabricante, no la fecha de
falla, pero no conviene apostar a ella. Para afinar la estimación, se compara `Host_Writes_GiB` dentro de una semana
y se obtiene la escritura real del homelab por día.

### 3.6 Host "Zabbix server": el propio monitor

El 2026-12-27 se detectó que el host **"Zabbix server" había sido borrado**: el agente del LXC seguía funcionando,
pero nadie lo consultaba. Se recreó en minutos gracias a esta guía:

1. Host name `Zabbix server` (igual que `Hostname=` en `/etc/zabbix/zabbix_agentd.conf`), interfaz `127.0.0.1:10050`,
   plantillas **Linux by Zabbix agent** y **Zabbix server health** (vigila al proceso de Zabbix: colas, caché,
   procesos ocupados).
2. Item propio `lxc.memory.pused` (Zabbix agent, **Numeric (float)**, `%`, cada `1m`). Con *Numeric (unsigned)* el
   test mostraba *"Result converted to Numeric (unsigned)"* y guardaba 9 en vez de 9.04.
3. Trigger propio de memoria (sección 4) y el de la plantilla, *High memory utilization*, **deshabilitado** en este
   host. Alcanzó a dispararse con el falso 93 % antes de deshabilitarlo.

## 4. Triggers y sus funciones

### ¿Qué es un trigger?

Un **item** solo guarda números (la CPU, la memoria, la temperatura). Un **trigger** es la **regla** que decide cuándo
esos números son un **problema**. Es una expresión que Zabbix evalúa cada vez que llega un dato nuevo:

- Si da **verdadero** → el trigger pasa a **PROBLEM** y se abre un *problema* (y se dispara la acción: Telegram).
- Cuando vuelve a **falso** → pasa a **OK**, el problema se cierra solo y llega el mensaje *Resolved*.

```
item (dato)  ──►  trigger (regla)  ──►  problema  ──►  acción (Telegram)
memoria 93 %      ¿> 90 % por 5 min?     PROBLEM         "Problem: …"
memoria 40 %                             OK              "Resolved: …"
```

| Concepto | Qué es | Ejemplo en este homelab |
|---|---|---|
| **Expresión** | La condición | `min(/Zabbix server/lxc.memory.pused,5m)>90` |
| **Severidad** | Qué tan grave es | *High* si Kuma no responde; *Average* para la memoria |
| **Estado** | OK o PROBLEM | Se ve en *Data collection → Hosts → Triggers* |
| **Dependencia** | No avisar de un problema si otro más grave ya lo explica | *High memory utilization* depende de *Lack of available memory* |
| **Trigger de plantilla** | Viene con la plantilla y se aplica a todos sus hosts | *High memory utilization* (Linux by Zabbix agent) |
| **Trigger propio** | Creado a mano en un host | *Uptime Kuma no responde* |
| **Deshabilitado** | Existe pero no se evalúa ni avisa | El de memoria de la plantilla, solo en el LXC |

Formato de la expresión: `función(/host/clave,periodo) operador valor`.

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
alerta despierta a alguien y cuál solo queda registrada. Aquí, Telegram recibe de **Warning** para arriba.

**Por qué `min(…,5m)` y no `last()` para la memoria:** con `last()`, un pico de un segundo ya abre un problema y llega
un Telegram; con `min(…,5m)` solo avisa si **durante 5 minutos seguidos** estuvo alto. Menos falsas alarmas: si un
sistema avisa por todo, se termina ignorando.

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
| El host "Zabbix server" no aparecía en la lista | Se había **borrado** (el agente seguía activo) | Recrearlo con esta guía (sección 3.6) |
| El item de memoria guardaba 9 en vez de 9.04 | *Type of information* en Numeric (unsigned) | Cambiarlo a **Numeric (float)** |
| 2 items *Not supported* en Proxmox recién creado | Fallaron en la primera consulta | Se resolvieron solos; revisar con el filtro *State → Not supported* |
| La alerta de Telegram mostraba 03:17 en lugar de 21:17 | La zona horaria se puso solo en la web (PHP); el **servidor** usa la del sistema del LXC, que estaba en UTC | `sudo timedatectl set-timezone America/Costa_Rica` y `sudo systemctl restart zabbix-server` |

**Lecciones:**
- Diagnosticar con evidencia: comparar `free -h` con `zabbix_agentd -t 'vm.memory.size[total]'` confirmó la causa.
- Un contenedor comparte el kernel del host: no todas las fuentes de información están virtualizadas.
- En plantillas, **desactivar por host** en lugar de borrar: la plantilla sigue sirviendo para los demás equipos.
- SNMP v2c con community incorrecta no responde nada (no da pistas): un *Timeout* también puede ser la community.
- Las alertas se prueban **de punta a punta** provocando un problema real: el *Test* solo prueba el bot, no la acción.
- Revisar las capturas antes de compartirlas: los tokens se ven en los formularios.
- Tener la configuración **documentada** convirtió un host borrado en un arreglo de minutos.
- El monitoreo sirve para **anticiparse**: SMART mostró que el SSD está gastado antes de que falle.

## Próximos pasos

- Item propio para **SSD_Life_Left** del SSD, con trigger por debajo de 10 %.
- Filtrar las interfaces `fw*` y `tap*` de Proxmox (macro del host) para reducir ruido.
- Plantilla de ZFS (estado del pool `tank`).
- Plantillas de mensaje en español (*Media types → Telegram → Message templates*).
- Corregir nombres técnicos de hosts (`Host name` igual al `Hostname=` del agente; usar *Visible name* para mostrar).
- Módulo **Services** (árbol de dependencias y SLA).
- SNMP v3 (con autenticación y cifrado) en lugar de v2c.
- Fase 3: alertas → n8n → resumen con IA → Telegram.
