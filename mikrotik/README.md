# MikroTik hEX S – router del homelab

- **Fecha:** 2026-12-24
- **Estado:** Funcionando (LAN, DHCP, WAN, NAT y port forwarding verificados). Firewall y
  administración solo por cable aplicados. Quedan ajustes menores (ver [Pendientes de seguridad](#pendientes-de-seguridad))
- **Equipo:** MikroTik hEX S (RB760iGS), RouterOS 6.49.17
- **Configuración actual:** [`hex-s.rsc`](hex-s.rsc) (tomada de `/export` el 2026-12-24, sin datos sensibles)

## Objetivo

Separar el homelab de la red de la casa: el hEX S queda detrás del router del ISP y crea una red propia
(`10.10.10.0/24`) para Proxmox, las VMs y los servicios.

## Topología

```
        RED DE LA CASA (192.168.0.0/24)            │          RED DEL LAB (10.10.10.0/24)
                                                   │
Internet ── Router ISP (WiFi) ── [ether1: IP WAN] hEX S [10.10.10.1] ── ether3 ── Proxmox (10.10.10.10)
                                                   │                ── ether4 ── PC de administración (DHCP)
```

El router está **en las dos redes**: hacia la casa tiene una IP del router del ISP (por DHCP) y hacia el lab
tiene `10.10.10.1`.

| Puerto | Rol | Configuración |
|---|---|---|
| `ether1` | WAN | DHCP client (recibe IP del router del ISP) |
| `ether3` | LAN | Bridge `DHCPbridge` → Proxmox |
| `ether4` | LAN | Bridge `DHCPbridge` → PC de administración |
| `ether2`, `ether5`, `sfp1` | Sin uso | Fuera del bridge, sin IP. Pendiente: desactivarlos |

## Plan de direccionamiento

| Rango / IP | Uso |
|---|---|
| `10.10.10.1` | Router hEX S (gateway y DNS de la LAN) |
| `10.10.10.2` – `.9` | Reservado (switches, AP) |
| `10.10.10.10` | Proxmox |
| `10.10.10.20` | docker-host |
| `10.10.10.30` | AdGuard Home (futuro) |
| `10.10.10.100` – `.199` | Pool DHCP |

## Pasos

### 1. LAN (bridge e IP)

Un **bridge** une varios puertos físicos en una sola red, como un switch. La IP se asigna al bridge, no a cada puerto.

```routeros
/interface bridge add name=DHCPbridge
/interface bridge port add bridge=DHCPbridge interface=ether3
/interface bridge port add bridge=DHCPbridge interface=ether4
/ip address add address=10.10.10.1/24 interface=DHCPbridge
```

### 2. Servidor DHCP

El DHCP de MikroTik tiene 3 piezas:

| Pieza | Responde | Valor |
|---|---|---|
| **Pool** | ¿Qué IPs reparto? | `10.10.10.100-10.10.10.199` |
| **Server** | ¿Dónde escucho? | `DHCPbridge` (lease por defecto, 10 min; pendiente: 1 día) |
| **Network** | ¿Qué más le digo al cliente? | Gateway `10.10.10.1`, DNS `10.10.10.1` |

Sin la pieza **Network**, el cliente recibe IP pero **sin gateway ni DNS**: ve la LAN, pero no sale a Internet.

### 3. DNS

El router usa `1.1.1.1` y `8.8.8.8`, y el DHCP les entrega `10.10.10.1` como DNS a los clientes: cuando exista
AdGuard, basta cambiar ese valor en el DHCP para que toda la red lo use.

⚠️ Para que el router responda las consultas de los clientes falta activar **Allow Remote Requests**. Hacerlo
**después** del firewall, para que el DNS no quede abierto hacia la WAN.

### 4. WAN

DHCP client en `ether1` con **Use Peer DNS = no** (el DNS del ISP no resolvía bien). *Add Default Route* queda en
su valor por defecto (`yes`): crea la ruta por defecto hacia Internet.

### 5. NAT

- **NAT (masquerade) con `out-interface=ether1`:** los equipos del lab salen a Internet con la IP WAN del router.
  Se limita a `ether1` para enmascarar solo lo que va hacia Internet y no el tráfico entre redes internas.

### 6. Port forwarding: entrar al lab desde la red de la casa

Desde el WiFi de la casa, la laptop o el celular **no ven la red `10.10.10.0/24`**: solo conocen su propia red
(`192.168.0.0/24`), y el router del ISP tampoco sabe dónde está el lab. El único equipo del lab que ven es el
hEX S, por su IP WAN.

Una regla **dst-nat** hace que el router reenvíe un puerto de su IP WAN hacia un equipo del lab:

```
Celular (WiFi) → https://<IP-WAN-del-hEX>:8006 → hEX S (dst-nat) → 10.10.10.10:8006 (Proxmox)
```

```routeros
/ip firewall nat add chain=dstnat in-interface=ether1 src-address=192.168.0.0/24 protocol=tcp \
    dst-port=8006 action=dst-nat to-addresses=10.10.10.10 to-ports=8006 comment="Acceso Proxmox desde la red Tigo"
```

**Analogía:** la IP WAN es la dirección del edificio (lo único visible desde la calle), `10.10.10.10` es el número
de oficina, el puerto `8006` es la extensión y la regla dst-nat es la recepcionista que transfiere la llamada.
Es lo mismo que pasa entre la casa e Internet: desde fuera solo se ve la IP pública.

| Desde dónde | Cómo se entra a Proxmox |
|---|---|
| PC por cable al hEX S | `https://10.10.10.10:8006` (dentro del lab) |
| Laptop / celular por WiFi de la casa | `https://<IP-WAN-del-hEX>:8006` (port forwarding) |
| Fuera de la casa (futuro) | Tailscale |

| Servicio | Puerto | Destino | Estado |
|---|---|---|---|
| Proxmox web | `8006` | `10.10.10.10` | ✅ |
| Uptime Kuma | `3001` | `10.10.10.20` | ✅ |
| Jellyfin | `8096` | `10.10.10.61` | ✅ (TV y celular) |

Solo se acepta desde la red de la casa (`192.168.0.0/24`) y solo el puerto elegido.

Decisión documentada en [ADR 0002](../docs/decisiones/0002-acceso-al-lab-desde-la-casa.md).

## Seguridad

### Firewall

```routeros
/ip firewall filter
add chain=input action=accept connection-state=established,related,untracked comment="aceptar respuestas"
add chain=input action=drop connection-state=invalid comment="descartar invalidos"
add chain=input action=accept protocol=icmp comment="permitir ping"
add chain=input action=accept in-interface=DHCPbridge comment="permitir gestion y DNS desde la LAN"
add chain=input action=drop comment="bloquear todo lo demas hacia el router"
add chain=forward action=accept connection-state=established,related,untracked comment="aceptar respuestas"
add chain=forward action=drop connection-state=invalid comment="descartar invalidos"
add chain=forward action=drop connection-state=new connection-nat-state=!dstnat in-interface=ether1 comment="bloquear conexiones nuevas desde WAN"
```

- `input` = tráfico hacia el router mismo; `forward` = tráfico que pasa a través del router.
- `connection-nat-state=!dstnat`: bloquea lo nuevo que entra por `ether1` **excepto** lo que tiene port forwarding.
  Por eso Proxmox sigue accesible desde el WiFi de la casa.

### Administración solo por cable

El router tiene 3 "puertas" de administración, y cada una se cierra por separado:

| Puerta | Cómo se entra | Qué la cierra |
|---|---|---|
| Por **IP** | Winbox o web a la IP del router | Firewall `input`: solo acepta desde `DHCPbridge` |
| Por **MAC** | Winbox → *Neighbors* → MAC | `/tool mac-server` y `mac-winbox` con `allowed-interface-list=LAN` |
| **Descubrimiento** | El router aparece en *Neighbors* | `/ip neighbor discovery-settings` con `discover-interface-list=LAN` |

```routeros
/interface list add name=LAN
/interface list member add list=LAN interface=DHCPbridge
/tool mac-server set allowed-interface-list=LAN
/tool mac-server mac-winbox set allowed-interface-list=LAN
/ip neighbor discovery-settings set discover-interface-list=LAN
```

**¿Por qué el firewall no bastaba?** MAC-Winbox funciona en **capa 2** (Ethernet), antes de IP, así que las reglas
de `/ip firewall` no lo ven. Desde el WiFi de la casa (misma red física que `ether1`) se podía entrar al router por
MAC aunque existiera el firewall.

Resultado: el router solo se administra conectado **por cable** a `ether3`/`ether4`. Desde el WiFi de la casa no
aparece en *Neighbors* ni acepta conexiones, pero Proxmox sigue accesible por port forwarding.

### Pendientes de seguridad

| # | Pendiente | Estado |
|---|---|---|
| 1 | Firewall | ✅ Aplicado |
| 2 | Contraseña de `admin` | ✅ Aplicada |
| 3 | Administración solo desde la LAN (MAC y descubrimiento) | ✅ Aplicado y probado |
| 4 | DNS con **Allow Remote Requests** (para usar `10.10.10.1` como DNS) | Por confirmar |
| 5 | Lease del DHCP en 1 día | Por confirmar |
| 6 | Desactivar `ether2`, `ether5`, `sfp1` | Por confirmar |
| 7 | Usuario propio (grupo `full`) y desactivar `admin` | Pendiente (recomendado: los ataques prueban siempre `admin`) |

## Monitoreo con SNMP (Zabbix)

SNMP permite que Zabbix lea CPU, memoria, temperatura y tráfico por puerto **sin instalar nada** en el router.

```routeros
/snmp community add name=<community> addresses=10.10.10.60/32 read-access=yes write-access=no
/snmp community set [find default=yes] addresses=127.0.0.1/32
/snmp set enabled=yes contact=homelab location="Rack casa"
```

| Ajuste | Por qué |
|---|---|
| `addresses=10.10.10.60/32` | Solo el servidor Zabbix puede consultar |
| `write-access=no` | Zabbix lee, nunca cambia la configuración |
| Community `public` limitada a `127.0.0.1` | Es el nombre que todos prueban; la de fábrica no se puede borrar |
| Firewall sin cambios | La regla `input` ya acepta la LAN (SNMP = UDP 161) |

Prueba desde Zabbix: `snmpwalk -v2c -c <community> 10.10.10.1 1.3.6.1.2.1.1` → `"RouterOS RB760iGS"`.
Detalles en la [guía de Zabbix](../zabbix/README.md#31-mikrotik-por-snmp).

## Verificación

- [x] La PC de administración recibe IP del pool (`10.10.10.199`), gateway `10.10.10.1` y DNS `10.10.10.1`.
- [x] `ping 10.10.10.1` responde (< 1 ms).
- [x] `/ip dhcp-server network print` muestra la red con gateway y DNS.
- [x] WAN en estado `bound` con IP del router del ISP.
- [x] `ping 8.8.8.8 src-address=10.10.10.1` responde: el NAT funciona para la red del lab.
- [x] Proxmox (`10.10.10.10`, en `ether3`) accesible desde el WiFi de la casa por port forwarding.
- [x] Desde el WiFi de la casa el router no aparece en *Neighbors* y no acepta Winbox por MAC ni por IP.
- [x] Por cable (`ether4`) el router aparece y acepta la conexión.

## Problemas encontrados

| Problema | Causa | Solución |
|---|---|---|
| Avisos `in/out-interface matcher not possible when interface (ether1) is slave` en el firewall y el NAT | El router traía un bridge de fábrica (`bridgeLocal`) que incluía `ether1`. Un puerto dentro de un bridge no se puede usar en reglas por nombre | Se eliminó `bridgeLocal` y se dejó `ether1` sola como WAN; en la LAN quedaron solo `ether3` y `ether4` |
| El DHCP client estaba en `bridgeLocal` y no en `ether1` | Configuración de fábrica | Se borró y se creó uno nuevo en `ether1` |
| La red del lab no salía a Internet, aunque el router sí (`ping 8.8.8.8` OK, `ping 8.8.8.8 src-address=10.10.10.1` sin respuesta) | La primera limpieza no se había aplicado completa: `ether1` seguía en `bridgeLocal`, y la regla de NAT con `out-interface=ether1` estaba **inválida** (flag `I`) | Se verificó con `/interface bridge port print`, se eliminó de verdad `bridgeLocal` y se **recreó** la regla de NAT con `out-interface=ether1` |
| Desde el WiFi de la casa se entraba al router por MAC-Winbox, y `admin` no tenía contraseña | MAC-Winbox trabaja en capa 2 y no lo filtra el firewall de IP; el WiFi y `ether1` están en la misma red física | Contraseña en `admin`; MAC-server, MAC-Winbox y descubrimiento limitados a la lista `LAN` |
| La PC no recibía IP del router (tenía `192.168.137.1` y `192.168.100.50`) | **Conexión compartida (ICS)** de Windows activa en el WiFi, y una IP de respaldo en "Configuración alternativa" | Se desactivó el uso compartido; el adaptador quedó en DHCP |
| La PC recibió IP pero sin puerta de enlace | Obtuvo la IP antes de crear la pieza **Network** del DHCP; el préstamo dura 1 día y Windows no volvió a preguntar | `ipconfig /release` + `ipconfig /renew` |

**Lecciones:**
- Revisar con `/export` la configuración de fábrica antes de construir encima: "en blanco" no siempre lo está.
- Comparar el `/export` final con lo planeado: así aparecieron el firewall y los ajustes que faltaban.
- Leer los avisos del propio router: el `#` del export señalaba exactamente el problema.
- Después de cambiar el DHCP, los clientes que ya tenían IP no se enteran hasta que renuevan.
- Una regla creada sobre una interfaz que estaba dentro de un bridge queda **inválida** y no se reactiva sola:
  hay que recrearla. Quitar `out-interface` del NAT "funciona", pero enmascara todo el tráfico (también entre
  redes internas o VLANs futuras); la solución correcta es arreglar la interfaz.
- Probar con `src-address` separa "el router tiene Internet" de "la red del lab tiene Internet".
- El firewall de IP no cubre todo: el acceso por MAC (capa 2) se limita aparte.
- Las reglas nuevas afectan a las conexiones **nuevas**: la sesión de Winbox ya abierta siguió viva; la prueba real
  es cerrar y volver a conectar.
- Usar **Safe Mode** al tocar firewall o accesos: si una regla corta la conexión, el router la deshace.

## Respaldo

```routeros
/export file=hex-s-backup
```

Genera `hex-s-backup.rsc` en *Files*. Antes de subir un export a GitHub hay que quitar el número de serie,
el `software id` y las direcciones MAC.

## Próximos pasos

- Completar los [pendientes de seguridad](#pendientes-de-seguridad) restantes.
- Fijar la IP WAN del hEX S. No hay acceso a la administración del router del ISP para hacer una reserva DHCP;
  por ahora el hEX S recibe siempre la misma IP, incluso tras desconectar el router del ISP. Si cambiara, habría
  que usar la IP nueva en las apps (o poner una IP fija en `ether1` fuera del rango DHCP del ISP).
- Cambiar la contraseña de `admin` o crear un usuario propio y desactivar `admin`.
- Configurar NTP (zona horaria ya configurada; falta sincronizar la hora).
- Actualizar a RouterOS 7 (con respaldo previo).
- Cambiar la *Identity* (`MikroTik`) por un nombre propio del equipo.
- SNMP v3 en lugar de v2c.
