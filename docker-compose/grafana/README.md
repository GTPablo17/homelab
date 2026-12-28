# Grafana – dashboards del homelab

- **Fecha:** 2026-12-28
- **Estado:** En uso. Conectado a Zabbix con un usuario de solo lectura; dashboard "Homelab" con 5 paneles.
- **Dónde:** contenedor en docker-host, `http://10.10.10.20:3000`
- **Archivos:** [`compose.yaml`](compose.yaml)

![Dashboard Homelab en Grafana](../../docs/img/grafana-dashboard-homelab.jpg)

## Objetivo

Zabbix ya **mide y alerta**, pero sus gráficos son básicos. Grafana es la herramienta estándar para **mostrar** datos
en dashboards claros (pantallas de NOC, presentaciones). Aquí no recolecta nada por su cuenta: lee lo que Zabbix ya
guarda.

```
Equipos (Proxmox, MikroTik, docker-host…)
        │  agentes / SNMP
        ▼
     Zabbix  ── mide, guarda el historial y ALERTA (Telegram)
        │  API (usuario de solo lectura + token)
        ▼
     Grafana ── solo MUESTRA: dashboards
```

| | Zabbix | Grafana |
|---|---|---|
| Recolecta datos | Sí (agentes, SNMP, HTTP) | No: los pide a otras fuentes |
| Alerta | Sí (triggers → Telegram) | Puede, pero aquí no se usa |
| Dashboards | Básicos | Su especialidad |
| Fuentes | Solo lo suyo | Zabbix, Prometheus, bases de datos… a la vez |

## Decisiones

| Decisión | Motivo |
|---|---|
| **Docker en docker-host**, no un LXC propio | Zabbix no podía vivir dentro de lo que vigila, porque si docker-host cae tiene que **avisar**. Grafana solo **muestra**: si docker-host cae se pierden los gráficos un rato, pero Zabbix sigue alertando. Riesgo aceptable, y en Docker se instala y actualiza en un minuto |
| Imagen `latest` | Práctico en un homelab. En producción se fijaría la versión |
| Volumen `grafana-data` | Dashboards, usuarios y plugins sobreviven a recrear el contenedor |
| `restart: unless-stopped` | NetBox no volvió tras un reinicio por no tenerlo |
| Usuario propio de Zabbix con **solo lectura** y **token** | Mínimo privilegio: si se filtra el token, solo se puede leer. Se revoca sin tocar al administrador |

## 1. Levantar Grafana

En docker-host:

```bash
sudo mkdir -p /opt/stacks/grafana
sudo chown pablo:pablo /opt/stacks/grafana
cd /opt/stacks/grafana
nano compose.yaml          # contenido: ver compose.yaml
docker compose up -d
docker compose ps          # grafana → Up, 0.0.0.0:3000->3000/tcp
```

Primer acceso en `http://10.10.10.20:3000` con `admin` / `admin`: Grafana **obliga a cambiar la contraseña**.

## 2. Usuario de solo lectura en Zabbix

Grafana pide datos a la **API** de Zabbix. En vez de usar el administrador, se le crea un usuario propio. Todo esto
se hace en **Zabbix** (no en Grafana: el que **entrega** los datos decide quién puede leerlos).

En Zabbix hay **dos capas de permisos**, y hacen falta las dos:

| Capa | Decide… | Dónde |
|---|---|---|
| **Rol** | **Qué acciones** puede hacer (qué métodos de la API) | Users → User roles |
| **Grupo de usuarios** | **Sobre qué hosts** | Users → User groups → Host permissions |

### 2.1 Rol: solo métodos de lectura

**Users → User roles → Create user role**:

| Campo | Valor | Por qué |
|---|---|---|
| Name | `Grafana API (solo lectura)` | |
| User type | User | El tipo más limitado |
| Access to API → Enabled | ✅ | Grafana usa la API |
| API methods | **Allow list** con `*.get` | Solo los métodos que **leen** (`hostgroup.get`, `item.get`, `history.get`…). Nada que cree, cambie o borre |

> **Allow list** = "solo esto sí". **Deny list** = "todo menos esto". Un clic equivocado invierte la seguridad
> (ver *Problemas*).

### 2.2 Grupo: lectura sobre los hosts

**Users → User groups → Create user group**: `Grafana (solo lectura)` → **Host permissions** → todos los grupos de
hosts (`Home-lab`, `Zabbix servers`, `Servicios`) con **Read**.

### 2.3 Usuario

**Users → Users → Create user**: username `grafana`, pestaña **User → Groups:** `Grafana (solo lectura)`, pestaña
**Permissions → Role:** `Grafana API (solo lectura)`.

Comprobación: en la pestaña **Permissions** del usuario deben aparecer los grupos de hosts con **Read**. Si dice
*All groups → None*, el usuario no está en el grupo.

### 2.4 Token de API

**Users → API tokens → Create API token**: name `grafana`, user `grafana`. El token se muestra **una sola vez**: se
guarda en el gestor de contraseñas. Es un secreto: no va al repo ni en capturas.

## 3. Conectar Grafana con Zabbix

### 3.1 Plugin

**Administration → Plugins and data → Plugins → Zabbix** (de Alexander Zobnin) → **Install** → **Enable**. Es un
plugin de tipo *app*: además de instalarlo hay que activarlo para que aparezca como fuente de datos. Versión
instalada: 6.13.0.

### 3.2 Fuente de datos

**Connections → Data sources → Add new data source → Zabbix**:

| Campo | Valor | Por qué |
|---|---|---|
| URL | `http://10.10.10.60:8080/api_jsonrpc.php` | La dirección de la **API**, no la página web |
| Authentication methods | No Authentication | Es la autenticación HTTP genérica de Grafana: no se usa |
| Zabbix Connection → Auth type | **API token** | Sin usuario ni contraseña: solo el token |

**Save & test** → ✅ *Zabbix API version 8.0.1*.

## 4. Dashboard "Homelab"

**Dashboards → New → New dashboard → Add visualization → Zabbix**. En las consultas, un texto entre barras `/…/` es
una **expresión regular**: trae todos los items que coincidan.

| Panel | Query type | Group / Host | Item | Visualización | Unidad |
|---|---|---|---|---|---|
| Temperatura de discos | Metrics | `Home-lab` / `Proxmox (server)` | `/Temperature/` | Time series | Celsius (°C) |
| CPU | Metrics | `/.*/` / `/.*/` | `/CPU utilization/` | Gauge | Percent (0-100) |
| Tráfico de Internet (MikroTik) | Metrics | `Home-lab` / `MikroTik hEX S` | `/ether1.*Bits/` | Time series | bits/sec (SI) |
| Espacio usado | Metrics | `Home-lab` / `Proxmox (server)` | `/Space: Used, in %/` | Bar gauge (umbrales 80 / 90) | Percent (0-100) |
| Problemas activos | **Problems** | `/.*/` / `/.*/` | — | Zabbix Problems | — |

**Distribución:** Grafana divide el ancho en **24 columnas**. Dos paneles por fila = 12 columnas cada uno (se ajusta
arrastrando la esquina inferior derecha del panel; se mueve arrastrando el título). Problemas activos ocupa las 24.

**Lo que ya cuenta el dashboard:**
- El servidor se encendió a las 09:07: los discos arrancaron a ~22 °C y se estabilizaron en 28-35 °C.
- `/tank` aparece casi en 0 %: los datos están en los datasets hijos (`/tank/media`, `/tank/backups`), que ZFS cuenta
  por separado.
- "No problems": ningún trigger en estado PROBLEM.

## Problemas encontrados

| Problema | Causa | Solución |
|---|---|---|
| Al principio se buscó el paso de usuarios en Grafana (*Teams*) | Los dos programas tienen menú *Users* | El usuario de solo lectura se crea en **Zabbix** |
| *Save & test*: **"Could not connect to given url"** | Mensaje genérico de la interfaz | Probar la red (abajo) y leer el **log** de Grafana |
| Log: `No permissions to call "hostgroup.get"` | El rol quedó en **Deny list** con `history.get`, `hostgroup.get` e `item.get`: prohibía justo lo necesario | Cambiar a **Allow list** con `*.get` |
| El usuario `grafana` no veía ningún host | No estaba en ningún grupo (*All groups → None*) | Agregarlo al grupo `Grafana (solo lectura)` |
| Aviso *"This query matches 812 items"* | Campo *Item* vacío: trae todos los items de todos los hosts | Filtrar siempre (`/CPU utilization/`) |
| El grupo se llama `Home-lab`, no `Homelab` | Nombre real en Zabbix | Elegir los grupos con **Select** en vez de escribirlos |

**Diagnóstico de "Could not connect", por capas:**

```bash
# 1) ¿docker-host llega a la API? (esta consulta no necesita token)
curl -s -X POST -H 'Content-Type: application/json-rpc' \
  -d '{"jsonrpc":"2.0","method":"apiinfo.version","params":{},"id":1}' \
  http://10.10.10.60:8080/api_jsonrpc.php
# → {"jsonrpc":"2.0","result":"8.0.1","id":1}

# 2) ¿Llega el contenedor? (tiene su propia red)
docker exec grafana wget -qO- --header='Content-Type: application/json-rpc' \
  --post-data='{"jsonrpc":"2.0","method":"apiinfo.version","params":{},"id":1}' \
  http://10.10.10.60:8080/api_jsonrpc.php

# 3) Si la red está bien: ¿qué dice Grafana de verdad?
docker logs grafana --since 3m 2>&1 | grep -i -E 'zabbix|error' | tail -20
```

**Lecciones:**
- El mensaje de la interfaz era genérico; el **log** decía la causa exacta. Siempre revisar los logs.
- Diagnosticar por capas: red de la VM → red del contenedor → aplicación.
- Permisos en dos capas (rol + grupo) y mínimo privilegio: el usuario de Grafana solo puede leer.

## Próximos pasos

- Exportar el dashboard como JSON y guardarlo en el repo (*Dashboard → Export → Export as JSON*): **dashboards como
  código**.
- Acortar los nombres de las series (*Functions → Alias → setAliasByRegex*).
- Panel con la vida restante del SSD cuando exista el item en Zabbix.
- Prometheus como segunda fuente de datos y comparar.
- Monitor de Grafana en Uptime Kuma.
