# NetBox – IPAM y "fuente de la verdad" del homelab

- **Fecha:** 2026-12-25
- **Estado:** En uso. IPAM completo, equipos, VMs/LXC y cables cargados; cada IP asignada a su interfaz, con su IP
  principal. Arranca solo tras un reinicio.
- **Versión:** NetBox **4.7** (imagen `netboxcommunity/netbox:v4.7-5.1.2`, proyecto oficial `netbox-docker`)
- **Dónde:** VM `docker-host`, web en `http://10.10.10.20:8000`

![Prefijos con su utilización](../../docs/img/netbox-prefijos.jpg)

## Objetivo

Hasta ahora el plan de IPs vivía en una tabla de texto y en la memoria. NetBox lo convierte en un sistema:

| Pregunta | Dónde lo responde NetBox |
|---|---|
| ¿Qué IP le doy al próximo LXC? | Prefijo → **Direcciones IP**: muestra los huecos libres ("IP disponibles") |
| ¿Esta IP choca con el DHCP? | El pool DHCP está marcado como **poblado**: NetBox no deja crear IPs dentro |
| ¿Qué equipo está en `ether3`? | Dispositivo → **Interfaces**: cada puerto muestra su cable y a qué se conecta |
| ¿Cuántos recursos usa cada VM? | **Máquinas virtuales**: CPU, RAM y disco |
| ¿Quién cambió qué y cuándo? | **Registro de cambios** (como el historial de Git) |

**IPAM** (*IP Address Management*) es la parte de direcciones. **DCIM** (*Data Center Infrastructure Management*) es
la parte física: sitios, equipos, puertos y cables. NetBox hace las dos y es el estándar en ISPs y centros de datos.

Además, es la base de la **Fase 3**: Ansible puede leer su inventario desde NetBox (*inventario dinámico*).

## Arquitectura

```
docker-host (10.10.10.20)
└── /opt/stacks/netbox   (git clone de netbox-docker)
    ├── netbox          :8000 → 8080   web y API
    ├── netbox-worker                  tareas en segundo plano (importaciones, scripts)
    ├── postgres                       base de datos (volumen netbox_netbox-postgres)
    ├── redis                          cola de tareas      (valkey)
    └── redis-cache                    caché               (valkey)
```

| Decisión | Por qué |
|---|---|
| Docker en `docker-host` y no un LXC propio | Es una app web liviana. Si se cae, no se cae nada más (a diferencia de Zabbix o Jellyfin) |
| Misma IP que Uptime Kuma (`.20`) | La IP es del **equipo** (docker-host), no del servicio. Cada servicio usa su **puerto**: Kuma `3001`, NetBox `8000`. Más adelante: reverse proxy con nombres (`netbox.lab`) |
| `git clone` y no un solo `compose.yaml` | Son 5 servicios y varios archivos de configuración. Con Git se actualiza con `git pull` |

## 1. Instalación

En docker-host:

```bash
sudo apt install -y git
cd /opt/stacks
git clone -b release https://github.com/netbox-community/netbox-docker.git netbox
cd netbox
cp docker-compose.override.yml.example docker-compose.override.yml
```

- **`-b release`:** la rama estable.
- **`docker-compose.override.yml`:** los ajustes propios. "Pisa" la configuración base sin modificarla, así una
  actualización no borra los cambios. Trae el puerto `8000:8080` (8000 en docker-host → 8080 dentro del contenedor).

## 2. Cambiar las contraseñas ANTES del primer arranque

**Por qué antes:** los archivos `env/*.env` traen contraseñas de ejemplo, **públicas en GitHub**. Y PostgreSQL guarda
su contraseña **la primera vez** que crea la base de datos: cambiarla después es mucho más difícil.

Las contraseñas van **en pares** (el servicio y NetBox, que se conecta a él) y deben coincidir:

| Contraseña | En `env/netbox.env` | Y en |
|---|---|---|
| Base de datos | `DB_PASSWORD` | `env/postgres.env` → `POSTGRES_PASSWORD` |
| Redis | `REDIS_PASSWORD` | `env/redis.env` → `REDIS_PASSWORD` |
| Redis-cache | `REDIS_CACHE_PASSWORD` | `env/redis-cache.env` → `REDIS_PASSWORD` |
| `SECRET_KEY` | solo `netbox.env` | Firma las sesiones (cookies de login) |
| `API_TOKEN_PEPPER_1` | solo `netbox.env` | Se mezcla con los tokens de la API antes de guardarlos |

```bash
DB=$(openssl rand -hex 16); RD=$(openssl rand -hex 16); RC=$(openssl rand -hex 16)
SK=$(openssl rand -hex 32); PP=$(openssl rand -hex 32)
sed -i "s|^DB_PASSWORD=.*|DB_PASSWORD=$DB|; s|^REDIS_PASSWORD=.*|REDIS_PASSWORD=$RD|; s|^REDIS_CACHE_PASSWORD=.*|REDIS_CACHE_PASSWORD=$RC|; s|^SECRET_KEY=.*|SECRET_KEY='$SK'|; s|^API_TOKEN_PEPPER_1=.*|API_TOKEN_PEPPER_1='$PP'|" env/netbox.env
sed -i "s|^POSTGRES_PASSWORD=.*|POSTGRES_PASSWORD=$DB|" env/postgres.env
sed -i "s|^REDIS_PASSWORD=.*|REDIS_PASSWORD=$RD|" env/redis.env
sed -i "s|^REDIS_PASSWORD=.*|REDIS_PASSWORD=$RC|" env/redis-cache.env
unset DB RD RC SK PP
chmod 600 env/*.env
```

- Cada contraseña se genera **una vez** en una variable y se escribe en los dos archivos del par.
- Nadie las ve ni hace falta anotarlas: son para que los servicios hablen entre sí.

Verificación **sin imprimir las contraseñas**:

```bash
v(){ grep "^$2=" "$1" | cut -d= -f2-; }
[ "$(v env/netbox.env DB_PASSWORD)" = "$(v env/postgres.env POSTGRES_PASSWORD)" ] && echo "DB OK"
[ "$(v env/netbox.env REDIS_PASSWORD)" = "$(v env/redis.env REDIS_PASSWORD)" ] && echo "REDIS OK"
[ "$(v env/netbox.env REDIS_CACHE_PASSWORD)" = "$(v env/redis-cache.env REDIS_PASSWORD)" ] && echo "REDIS-CACHE OK"
```

> 🔒 Los archivos `env/*.env` reales **no se suben** a este repositorio.

## 3. Primer arranque

En el primer arranque NetBox crea todas las tablas (*migraciones*). Por defecto Docker espera 90 s antes de evaluar la
salud del contenedor; en un Xeon de 2010 no alcanza. En `docker-compose.override.yml`:

```yaml
services:
  netbox:
    ports:
      - "8000:8080"
    healthcheck:
      start_period: 300s
      timeout: 15s
```

```bash
docker compose pull
docker compose up -d
docker compose ps        # los 5 contenedores deben quedar (healthy)
docker compose exec netbox /opt/netbox/netbox/manage.py createsuperuser
```

## 3.1 Arranque automático

Los contenedores de `netbox-docker` **no traen política de reinicio**: tras reiniciar docker-host, NetBox quedó
apagado (`docker compose ps` vacío) mientras Uptime Kuma sí volvía. Se agregó `restart: unless-stopped` a los 5
servicios en el override (respaldo previo en `docker-compose.override.yml.bak`):

```yaml
services:
  netbox:
    ports:
      - "8000:8080"
    restart: unless-stopped
    healthcheck:
      start_period: 300s
      timeout: 15s
  netbox-worker:
    restart: unless-stopped
  postgres:
    restart: unless-stopped
  redis:
    restart: unless-stopped
  redis-cache:
    restart: unless-stopped
```

```bash
docker compose up -d     # recrea los contenedores con la política nueva (los datos están en volúmenes)
docker inspect -f '{{.Name}} → {{.HostConfig.RestartPolicy.Name}}' $(docker compose ps -q)
sudo reboot              # prueba real: NetBox volvió solo ✅
```

Cadena completa de arranque: Mac Pro → Proxmox (`onboot`) → docker-host → servicio Docker (`enabled`) →
contenedores con `restart: unless-stopped`. Si falta un eslabón, el servicio no vuelve solo.

## 4. Cargar la red: el orden importa

En NetBox los objetos **dependen unos de otros**: no se puede crear un equipo sin su modelo, ni un modelo sin su
fabricante, ni un cable sin los puertos que une. Por eso se carga **de lo general a lo particular**:

```
Sitio ──► Prefijos ──► Rangos ──► IPs
  │
  └──► Fabricantes ─► Modelos (con puertos) ─► Dispositivos ─► Interfaces virtuales ─► Cables
  │                   Roles ────────────────┘                         │
  └──► Tipo de clúster ─► Clúster ─► VMs ─► Interfaces de VM          │
                                                 └──── asignar cada IP a su interfaz ◄┘
```

Se usaron **importaciones CSV/YAML** (ícono ⬆ junto a cada menú): es como se migra una planilla real a NetBox, y
evita errores de tipeo. Antes de pegar, la tabla **"Opciones de campo"** de cada página muestra qué columnas espera.

### 4.1 Sitio (*Organización → Sitios*)

`Casa`. **Por qué primero:** todo lo demás (redes, equipos, clúster) "vive" en un sitio.

### 4.2 Prefijos (*IPAM → Prefijos*)

| Prefijo | Alcance | Descripción |
|---|---|---|
| `10.10.10.0/24` | Sitio `Casa` | Red del lab (detrás del hEX S) |
| `192.168.0.0/24` | Sitio `Casa` | Red de la casa (router del ISP) |

**Por qué antes que las IPs:** el prefijo es el "contenedor"; NetBox ubica cada IP en su prefijo por la máscara.
VRF vacío = tabla de rutas global. "Es una piscina" (*pool*) sin marcar: en una red normal la `.0` y la `.255` no son
utilizables.

### 4.3 Rangos (*IPAM → Intervalos de IP*)

| Rango | Estado | Marca poblada | Marca utilizada | Uso |
|---|---|---|---|---|
| `10.10.10.100–199` | Activo | ✅ | ✅ | Pool DHCP del hEX S |
| `10.10.10.60–99` | Reservado | ❌ | ❌ | Futuras VMs y LXC |
| `10.10.10.2–9` | Reservado | ❌ | ❌ | Switches y AP |

**Por qué "poblada" en el DHCP:** esas IPs las reparte el MikroTik, no se registran una por una, pero no están libres.
Marcado así, NetBox **impide crear una IP fija dentro del pool**: evita el choque entre un servidor y un equipo que
recibe esa misma IP por DHCP. Los rangos que administro yo van sin marcar, porque ahí sí registro IPs.

### 4.4 IPs (*IPAM → Direcciones IP → Importar*)

```csv
address,status,dns_name,description
10.10.10.1/24,active,hex-s,Gateway del lab (MikroTik hEX S)
10.10.10.10/24,active,proxmox,Proxmox VE (host)
10.10.10.20/24,active,docker-host,VM 100 - Uptime Kuma y NetBox
10.10.10.60/24,active,zabbix,CT 101 - Zabbix
10.10.10.61/24,active,jellyfin,CT 102 - Jellyfin
10.10.10.11/24,reserved,pbs,Proxmox Backup Server (futuro)
10.10.10.30/24,reserved,adguard,AdGuard Home (futuro)
10.10.10.40/24,reserved,ansible,Ansible / Semaphore (futuro)
10.10.10.50/24,reserved,pnetlab,PNETLab (futuro)
192.168.0.1/24,active,router-tigo,Router del ISP (gateway de la casa)
<IP-WAN-del-hEX>/24,dhcp,hex-s-wan,WAN del hEX S (DHCP del ISP)
```

- La máscara `/24` es obligatoria: con `/32` NetBox la trataría como una IP suelta, fuera de su red.
- Las IPs **futuras** van como `reserved`: así NetBox no las ofrece para otra cosa.

![IPs del lab con los huecos disponibles](../../docs/img/netbox-ips-lab.jpg)

### 4.5 Catálogo: fabricantes, roles y modelos

**Por qué antes de los equipos:** un dispositivo necesita un **rol** y un **tipo** (modelo), y el tipo necesita un
**fabricante**. NetBox lo exige: sin rol, ni siquiera deja abrir el formulario de dispositivos.

```csv
name,slug
MikroTik,mikrotik
Apple,apple
Genérico,generico
```

```csv
name,slug,color
Router,router,2196f3
Servidor,servidor,4caf50
```

Tipos de dispositivo en YAML (`---` separa un modelo de otro). El **tipo** es el modelo con sus puertos; al crear el
**dispositivo**, NetBox copia esos puertos automáticamente:

```yaml
manufacturer: MikroTik
model: hEX S
slug: hex-s
part_number: RB760iGS
u_height: 0
interfaces:
  - {name: ether1, type: 1000base-t}
  - {name: ether2, type: 1000base-t}
  - {name: ether3, type: 1000base-t}
  - {name: ether4, type: 1000base-t}
  - {name: ether5, type: 1000base-t}
  - {name: sfp1, type: 1000base-x-sfp}
---
manufacturer: Apple
model: Mac Pro 5,1
slug: mac-pro-5-1
u_height: 0
interfaces:
  - {name: nic0, type: 1000base-t}
  - {name: nic1, type: 1000base-t}
---
manufacturer: Genérico
model: Router del ISP
slug: router-del-isp
u_height: 0
interfaces:
  - {name: LAN, type: 1000base-t}
```

### 4.6 Dispositivos e interfaces virtuales

```csv
name,role,manufacturer,device_type,site,status,description
hex-s,Router,MikroTik,hEX S,Casa,active,Router del lab (RouterOS 6.49)
server,Servidor,Apple,"Mac Pro 5,1",Casa,active,Proxmox VE 9 - 54 GB RAM
router-tigo,Router,Genérico,Router del ISP,Casa,active,Router del ISP (WiFi de la casa)
```

`"Mac Pro 5,1"` va entre comillas porque contiene una coma.

Las IPs de la LAN no están en un puerto físico sino en un **bridge**, así que se crean como interfaces virtuales:

```csv
device,name,type,description
hex-s,DHCPbridge,bridge,LAN del lab (ether3 + ether4)
server,vmbr0,bridge,Bridge de Proxmox sobre nic0
```

### 4.7 Virtualización

- Tipo de clúster `Proxmox VE` → clúster `pve-casa` (alcance: sitio `Casa`).
- VMs y LXC (memoria y disco en **MB**):

```csv
name,status,cluster,vcpus,memory,disk,description
docker-host,active,pve-casa,4,12288,65536,VM 100 - Debian 13 + Docker
zabbix,active,pve-casa,2,4096,20480,CT 101 (LXC) - Zabbix 8.0
jellyfin,active,pve-casa,4,4096,16384,CT 102 (LXC) - Jellyfin
```

```csv
virtual_machine,name
docker-host,ens18
zabbix,eth0
jellyfin,eth0
```

![VMs y LXC en el clúster pve-casa](../../docs/img/netbox-vms.jpg)

### 4.8 Cables (*Conexiones → Cables*)

**Por qué al final:** un cable une dos interfaces, así que ambos equipos y sus puertos deben existir antes.

```csv
side_a_device,side_a_type,side_a_name,side_b_device,side_b_type,side_b_name,status,label
hex-s,dcim.interface,ether1,router-tigo,dcim.interface,LAN,connected,WAN
hex-s,dcim.interface,ether3,server,dcim.interface,nic0,connected,Proxmox
```

![Interfaces del hEX S con sus cables](../../docs/img/netbox-hex-s-interfaces.jpg)

### 4.9 Asignar cada IP a su interfaz

Último paso, porque necesita que existan las IPs **y** las interfaces. En cada IP: **Editar → Asignación** →
dispositivo o VM → interfaz. Después, la **IP principal** (la de gestión, la que usará Ansible para conectarse) se
eligió editando cada **dispositivo / VM** → campo **IPv4 principal**: la casilla "Haga que esta sea la IP principal"
del formulario de IPs no guardó el cambio en esta versión.

| IP | Asignar a | Interfaz | IP principal |
|---|---|---|---|
| `10.10.10.1` | `hex-s` | `DHCPbridge` | ✅ |
| `<IP-WAN-del-hEX>` | `hex-s` | `ether1` | ❌ |
| `10.10.10.10` | `server` | `vmbr0` | ✅ |
| `192.168.0.1` | `router-tigo` | `LAN` | ✅ |
| `10.10.10.20` | VM `docker-host` | `ens18` | ✅ |
| `10.10.10.60` | VM `zabbix` | `eth0` | ✅ |
| `10.10.10.61` | VM `jellyfin` | `eth0` | ✅ |

## Estado actual y pendientes

Revisión del 2026-12-25:

| Qué | Estado |
|---|---|
| Sitio, 2 prefijos, 3 rangos, 11 IPs | ✅ `10.10.10.0/24` al 42,9 % de utilización |
| 3 fabricantes, 2 roles, 3 modelos | ✅ |
| 3 dispositivos, bridges `DHCPbridge` y `vmbr0` | ✅ |
| Clúster `pve-casa`: 1 dispositivo (`server`) y 3 VMs/LXC | ✅ |
| 2 cables (WAN y Proxmox), etiquetas de puertos coherentes | ✅ |
| 7 IPs asignadas a su interfaz, IP principal en los 6 equipos/VMs | ✅ |
| Arranque automático (`restart: unless-stopped`) | ✅ Probado con reinicio |

![Dispositivos con su IP principal](../../docs/img/netbox-dispositivos.jpg)

Revisión (2026-12-26): además de completar lo pendiente, se corrigieron dos errores de carga:
- `192.168.0.1` (el router del ISP) estaba asignada a `ether1` del **hEX S**. Se movió a `router-tigo › LAN`.
  Si NetBox se usara para configurar equipos, le habría puesto al MikroTik la IP del router de la casa.
- La etiqueta de `ether2` decía "Mac Pro", pero el servidor está en `ether3` (como muestra el cable).

Próximos pasos:
- Servicios (*IPAM → Servicios de aplicaciones*): qué corre en cada puerto (3001, 8000, 8080, 8096, 8006).
- Plataformas: RouterOS 6, Proxmox VE 9, Debian 13.
- `TIME_ZONE=America/Costa_Rica` en `env/netbox.env` (hoy registra en UTC).
- Port forwarding `8000`, monitor en Uptime Kuma y respaldo de la base de datos (`pg_dump`).
- Fase 3: Ansible con inventario dinámico desde NetBox.

## Problemas encontrados

| Problema | Causa | Solución |
|---|---|---|
| `dependency failed to start: container netbox-netbox-1 is unhealthy` y el worker no arrancó | Las migraciones del primer arranque tardaron más que el `start_period` de 5 minutos | Esperar a que terminen (`docker compose logs -f netbox`) y repetir `docker compose up -d`. `unhealthy` no es definitivo: Docker sigue revisando y pasa a `healthy` solo |
| Parecía que cada respuesta tardaba ~6 s | Se leyó mal el log: el número tras el `200` es el **tamaño** de la respuesta (~6 KB), no el tiempo | `docker inspect --format '{{json .State.Health.Log}}'` mostró la duración real: ~0,1 s y `ExitCode 0` |
| Importar roles dio errores de `role`, `device_type`, `site`… | El CSV se pegó en la importación de **Dispositivos** | Usar *Funciones del dispositivo → Importar*; confirmar con la tabla "Opciones de campo" |
| No se encontraban "IP Ranges" ni "Cables" | Traducción literal (*Intervalos de IP*) y menú propio (*Conexiones*) | Buscar por el menú correcto o con la búsqueda de arriba |
| Tras reiniciar, NetBox no cargaba y `docker compose ps` salía vacío | Los servicios de `netbox-docker` no tienen `restart:` | `restart: unless-stopped` en el override y prueba con `reboot` |
| La IP principal no quedaba guardada | La casilla del formulario de IP no aplicó el cambio | Elegir la **IPv4 principal** editando el dispositivo o la VM |

**Lecciones:**
- Cambiar los secretos **antes** de crear la base de datos; después es mucho más difícil.
- No suponer qué significa un número de un log: verificarlo con otra fuente.
- En NetBox el orden de carga sigue las dependencias: primero lo que otros necesitan.
- Un IPAM no solo lista IPs: evita choques (rango poblado) y muestra el espacio libre.
