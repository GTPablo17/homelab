# Prometheus – métricas "como código"

- **Fecha:** 2026-12-28
- **Estado:** En uso. 4 targets en UP; dashboards 1860 (Node Exporter Full) y 10347 (Proxmox via Prometheus) en Grafana.
- **Dónde:** contenedores en docker-host, `http://10.10.10.20:9090`
- **Archivos:** [`compose.yaml`](compose.yaml), [`prometheus.yml`](prometheus.yml), [`pve.yml.example`](pve.yml.example)

![Proxmox via Prometheus en Grafana](../../docs/img/prometheus-pve-dashboard.jpg)

## Objetivo

Aprender la otra gran forma de monitorear, la más usada en contenedores, Kubernetes y nube, y **compararla con Zabbix**
usando el mismo laboratorio.

## Conceptos

| Concepto | Qué es |
|---|---|
| **Pull / scrape** | Prometheus **va a buscar** las métricas a cada equipo cada X segundos. En Zabbix normalmente el agente las manda |
| **Exporter** | Programa que publica métricas en una página web de texto (`http://equipo:9100/metrics`) |
| **Target** | Cada dirección que Prometheus consulta |
| **Job** | Un grupo de targets del mismo tipo (`node`, `pve`) |
| **Etiquetas (labels)** | Notas pegadas a cada dato (`job`, `instance`) para filtrar y agrupar |
| **PromQL** | El lenguaje de consultas |
| **TSDB** | La base de datos de series de tiempo donde guarda todo |

Una métrica es texto plano: nombre, etiquetas y valor, siempre en **unidades base** (bytes, segundos):

```
node_load1{instance="10.10.10.10:9100", job="node"}  1.65
node_memory_MemAvailable_bytes{...}                    4.87e+10   # ≈ 45 GiB
```

## Arquitectura

```
Proxmox  :9100 (node_exporter)  ──┐
docker-host :9100 (node_exporter)─┼──◄ scrape cada 30 s ── Prometheus (:9090) ──► Grafana
pve-exporter ──API :8006──► Proxmox┘        (docker-host)
```

## Decisiones

| Decisión | Motivo |
|---|---|
| Prometheus en docker-host | Igual que Grafana: es una herramienta de visualización y aprendizaje. Las alertas siguen en Zabbix |
| `scrape_interval: 30s` y retención `15d` | Prometheus escribe en disco constantemente y docker-host vive en el **SSD gastado** (≈18 % de vida). Menos datos = menos escrituras |
| node_exporter por **paquete de Debian**, no en contenedor | `apt install` y listo; como servicio del sistema ve el host completo sin montajes especiales |
| node_exporter sin contraseña | El lab está aislado detrás del hEX S y el 9100 no se publica hacia la red de la casa. En empresa: firewall o TLS |
| pve-exporter **sin `ports:`** | Solo Prometheus le habla, por la red interna del stack (`pve-exporter:9221`). Puerto no publicado = más seguro |
| Usuario `prometheus@pve` con rol **PVEAuditor** | Mínimo privilegio: ve todo, no cambia nada |

## 1. node_exporter

En Proxmox (`root@server`) y en docker-host (`sudo`):

```bash
apt install prometheus-node-exporter
systemctl status prometheus-node-exporter --no-pager     # active (running)
curl -s http://localhost:9100/metrics | grep -E '^node_(load1|memory_MemAvailable_bytes)'
```

En Proxmox el log muestra `msg=zfs`: también exporta métricas del pool ZFS.

## 2. Prometheus

```bash
sudo mkdir -p /opt/stacks/prometheus
sudo chown pablo:pablo /opt/stacks/prometheus
cd /opt/stacks/prometheus
nano prometheus.yml       # ver prometheus.yml
nano compose.yaml         # ver compose.yaml
docker exec prometheus promtool check config /etc/prometheus/prometheus.yml   # tras levantarlo: SUCCESS
docker compose up -d
```

**Ojo con `command:`** en el compose: **reemplaza** todos los parámetros por defecto de la imagen. Por eso se repiten
`--config.file` y `--storage.tsdb.path` además de la retención.

Verificación: `http://10.10.10.20:9090` → **Status → Target health** → todos en **UP**.

## 3. pve-exporter (VMs, LXC y storages)

El node_exporter ve a Proxmox como un Linux más. El pve-exporter pregunta a la **API de Proxmox** y trae lo que solo
Proxmox sabe: estado, CPU, RAM y disco de **cada VM y LXC**, y los **storages**.

### 3.1 Usuario y token de solo lectura (en Proxmox)

```bash
pveum user add prometheus@pve --comment "Prometheus pve-exporter (solo lectura)"
pveum acl modify / --users prometheus@pve --roles PVEAuditor
pveum user token add prometheus@pve monitoring --privsep 0
```

| Comando | Qué hace |
|---|---|
| `user add prometheus@pve` | Usuario del "reino" `pve`, interno de Proxmox (no es un usuario de Linux) |
| `acl modify / … PVEAuditor` | Rol de solo lectura sobre todo el servidor (`/`) |
| `token add … --privsep 0` | Token que hereda los permisos del usuario. El `value` se muestra **una sola vez** |

El token de Proxmox **no es** el de Zabbix: cada sistema da el suyo y cada uno sirve solo para su API.

### 3.2 Configuración

`pve.yml` en `/opt/stacks/prometheus`, con el formato de [`pve.yml.example`](pve.yml.example) (`token_name` es solo
`monitoring`; el usuario va en `user`). **Crearlo antes de `docker compose up`** y con permisos `644` (ver *Problemas*).

### 3.3 Job en Prometheus: el patrón "multi-target"

Un solo pve-exporter puede consultar **varios** Proxmox. Prometheus le pregunta al exporter (`pve-exporter:9221`) y le
pasa **cuál** revisar (`?target=10.10.10.10`). Eso lo hace el bloque `relabel_configs` de [`prometheus.yml`](prometheus.yml).
El mismo patrón se usa con snmp_exporter y blackbox_exporter.

```bash
docker compose up -d
docker compose restart prometheus     # relee prometheus.yml
docker compose logs pve-exporter --tail 20
```

## 4. Grafana

- **Fuente de datos:** Connections → Data sources → Prometheus → URL `http://10.10.10.20:9090` → *Save & test*.
  Se usa la IP de docker-host porque Grafana está en **otro stack** de Compose (otra red de Docker): dentro del
  contenedor de Grafana, `localhost` es el propio Grafana.
- **Dashboards de la comunidad:** Dashboards → New → Import → número → el botón **Load de al lado del número**:
  - **1860** *Node Exporter Full*: CPU, RAM, discos, red y ZFS de cada equipo. El selector **Nodename** (una etiqueta)
    cambia de equipo sin tocar los paneles.
  - **10347** *Proxmox via Prometheus*: cada VM/LXC por separado.

![Node Exporter Full con Proxmox](../../docs/img/prometheus-node-exporter-full.jpg)

**Lo que se aprende mirándolos:**
- Proxmox: 24 CPU lógicas (hilos), 55 GiB de RAM con ~17 % en uso (incluye la caché ZFS), swap sin usar.
- Las interfaces `fwbr/fwln/fwpr/tap` son los puentes del firewall de Proxmox, una por VM/LXC (el mismo "ruido" que se
  vio en Zabbix). En docker-host, `br-…` es una red por stack y `veth…` una por contenedor.
- **docker-host: 24 % de RAM visto desde adentro, 51 % visto desde Proxmox.** El hipervisor cuenta la memoria que la
  VM ya tocó, incluida la caché de Linux del invitado. En los LXC el dato coincide porque comparten el kernel.
- Al importar, los paneles salen vacíos o en *N/A* durante los primeros minutos: Prometheus aún no tiene historia.

## PromQL básico

| Consulta | Qué muestra |
|---|---|
| `up` | 1 = el target responde, 0 = caído |
| `node_load1{instance="10.10.10.10:9100"}` | Carga solo de Proxmox (filtro por etiqueta entre `{ }`) |
| `node_memory_MemAvailable_bytes / 1024^3` | RAM libre en GiB |
| `100 - (avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100)` | % de CPU por equipo: 100 menos el tiempo *idle* de los últimos 5 min |
| `pve_up` | Estado de nodo, VMs, LXC y storages |

## Zabbix vs. Prometheus

| | Zabbix | Prometheus |
|---|---|---|
| Instalar en el equipo | Agente + configurar `Hostname`, `Server` | `apt install prometheus-node-exporter`, sin configurar nada |
| Agregar un equipo | Host, grupo, plantilla, interfaz (clics en la web) | **Una línea** en `prometheus.yml` (versionable en Git) |
| Dashboard | Armado panel por panel | Importado de la comunidad en segundos |
| Ver otro equipo | Otro panel u otro filtro | Cambiar una variable (etiquetas) |
| Alertas a Telegram | Listas y funcionando | Requiere otra pieza: **Alertmanager** |
| SNMP (MikroTik) | Nativo | Requiere **snmp_exporter** |
| Fuerte en | Redes, servidores clásicos, NOC | Contenedores, Kubernetes, aplicaciones |

**Conclusión del lab:** Zabbix sigue como principal (alertas y red). Prometheus suma métricas detalladas de Linux y
Proxmox y una forma de trabajar "como código". En empresas grandes es común ver los dos.

## Problemas encontrados

| Problema | Causa | Solución |
|---|---|---|
| `cd /opt/stacks/prometheus: No such file`, `docker: command not found` | Comandos corridos en **Proxmox** (`root@server`), no en docker-host | Mirar el prompt: `root@server` = Proxmox, `pablo@docker-host` = la VM |
| `IsADirectoryError: '/etc/prometheus/pve.yml'` | `pve.yml` no existía al hacer `up`: **Docker crea una carpeta** con ese nombre y la monta | `docker compose rm -sf pve-exporter`, `sudo rmdir pve.yml`, crear el archivo, `up -d` |
| Target `pve` DOWN: `lookup pve-exporter … no such host` | El contenedor se caía y reiniciaba en bucle: sin contenedor, el DNS de Docker no conoce el nombre | Ver `docker compose ps -a` y los logs del exporter |
| `PermissionError: Permission denied: '/etc/prometheus/pve.yml'` | Con `chmod 600` solo `pablo` lee el archivo; el contenedor usa otro usuario | `chmod 644`. Aceptable: docker-host tiene un solo usuario y el token es de solo lectura |
| Import: *"Need a dashboard JSON model"* | Se pulsó el **Load de abajo** (el del cuadro JSON) | Usar el **Load al lado del número** |

**Lecciones:**
- Crear los archivos de configuración **antes** de `docker compose up`.
- Contenedores del mismo stack se encuentran por nombre; de stacks distintos, por la IP del host.
- Leer los logs del contenedor: el target DOWN decía "no such host", pero la causa real estaba en el log del exporter.

## Mejoras futuras

- Secretos: en producción no se deja `pve.yml` legible para todos. Opciones: `chown` al UID del contenedor
  (`docker compose run --rm --entrypoint id pve-exporter`), Docker secrets o un gestor de secretos (Vault).
- Alertmanager para probar alertas al estilo Prometheus (y compararlas con las de Zabbix).
- Fijar versiones de las imágenes.
- snmp_exporter para el MikroTik, y blackbox_exporter para chequeos HTTP/ping.
- Monitor de Prometheus en Uptime Kuma.
