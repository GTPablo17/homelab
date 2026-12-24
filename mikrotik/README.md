# MikroTik hEX S – router del homelab

- **Fecha:** 2026-12-24
- **Estado:** Configurado (LAN y DHCP verificados; WAN pendiente de conectar)
- **Equipo:** MikroTik hEX S (RB760iGS), RouterOS 6.49
- **Configuración completa:** [`hex-s.rsc`](hex-s.rsc)

## Objetivo

Separar el homelab de la red de la casa: el hEX S queda detrás del router del ISP y crea una red propia
(`10.10.10.0/24`) para Proxmox, las VMs y los servicios.

## Topología

```
Internet ── Router ISP (WiFi casa, 192.168.0.0/24) ── ether1 [hEX S] ether2 ── Proxmox (10.10.10.10)
                                                              ether3 ── PC de administración (DHCP)
                                                              ether4-5, sfp1 ── libres
```

| Puerto | Rol | Configuración |
|---|---|---|
| `ether1` | WAN | DHCP client (recibe IP del router del ISP) |
| `ether2`–`ether5`, `sfp1` | LAN | Bridge `DHCPbridge`, red `10.10.10.0/24` |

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
/interface bridge port add bridge=DHCPbridge interface=ether2   # repetir con ether3, ether4, ether5, sfp1
/ip address add address=10.10.10.1/24 interface=DHCPbridge
```

### 2. Servidor DHCP

El DHCP de MikroTik tiene 3 piezas:

| Pieza | Responde | Valor |
|---|---|---|
| **Pool** | ¿Qué IPs reparto? | `10.10.10.100-10.10.10.199` |
| **Server** | ¿Dónde escucho? | `DHCPbridge`, lease de 1 día |
| **Network** | ¿Qué más le digo al cliente? | Gateway `10.10.10.1`, DNS `10.10.10.1` |

Sin la pieza **Network**, el cliente recibe IP pero **sin gateway ni DNS**: ve la LAN, pero no sale a Internet.

### 3. DNS

El router reenvía las consultas a `1.1.1.1` y `8.8.8.8` (**Allow Remote Requests** activado). Los clientes usan
`10.10.10.1` como DNS: cuando exista AdGuard, basta cambiar ese valor en el DHCP para que toda la red lo use.

### 4. WAN

DHCP client en `ether1` con **Use Peer DNS = no** (el DNS del ISP no resolvía bien) y **Add Default Route = yes**
(crea la ruta por defecto hacia Internet).

### 5. NAT y firewall

- **NAT (masquerade):** los equipos del lab salen a Internet con la IP WAN del router.
- **Firewall `input`** (tráfico hacia el router): solo se permite la gestión y el DNS desde la LAN. Esto evita que el
  DNS del router quede abierto hacia la WAN.
- **Firewall `forward`** (tráfico que pasa por el router): la LAN sale libremente; desde la WAN solo entran
  respuestas a conexiones iniciadas desde dentro.
- Antes de aplicar reglas de firewall se activó **Safe Mode** en Winbox: si una regla corta el acceso, el router
  deshace los cambios automáticamente.

## Verificación

- [x] La PC conectada en `ether3` recibe IP del pool (`10.10.10.199`), gateway `10.10.10.1` y DNS `10.10.10.1`.
- [x] `ping 10.10.10.1` responde (< 1 ms).
- [x] `/ip dhcp-server network print` muestra la red con gateway y DNS.
- [ ] WAN en estado `bound` con IP del router del ISP (pendiente: conectar el cable del ISP a `ether1`).
- [ ] Un equipo del lab navega por Internet a través del hEX S.

## Problemas encontrados

| Problema | Causa | Solución |
|---|---|---|
| Avisos `in/out-interface matcher not possible when interface (ether1) is slave` en el firewall y el NAT | El router traía un bridge de fábrica (`bridgeLocal`) que incluía `ether1`. Un puerto dentro de un bridge no se puede usar en reglas por nombre | Se eliminó `bridgeLocal`, se movieron `ether2`, `ether5` y `sfp1` al bridge de la LAN y se dejó `ether1` sola como WAN |
| El DHCP client estaba en `bridgeLocal` y no en `ether1` | Configuración de fábrica | Se borró y se creó uno nuevo en `ether1` |
| La PC no recibía IP del router (tenía `192.168.137.1` y `192.168.100.50`) | **Conexión compartida (ICS)** de Windows activa en el WiFi, y una IP de respaldo en "Configuración alternativa" | Se desactivó el uso compartido; el adaptador quedó en DHCP |
| La PC recibió IP pero sin puerta de enlace | Obtuvo la IP antes de crear la pieza **Network** del DHCP; el préstamo dura 1 día y Windows no volvió a preguntar | `ipconfig /release` + `ipconfig /renew` |

**Lecciones:**
- Revisar con `/export` la configuración de fábrica antes de construir encima: "en blanco" no siempre lo está.
- Leer los avisos del propio router: el `#` del export señalaba exactamente el problema.
- Después de cambiar el DHCP, los clientes que ya tenían IP no se enteran hasta que renuevan.

## Respaldo

```routeros
/export file=hex-s-backup
```

Genera `hex-s-backup.rsc` en *Files*. Antes de subir un export a GitHub hay que quitar el número de serie,
el `software id` y las direcciones MAC.

## Próximos pasos

- Conectar el cable del ISP a `ether1` y verificar la WAN y el NAT.
- Mover Proxmox (`10.10.10.10`) y docker-host (`10.10.10.20`) a esta red.
- Cambiar la contraseña de `admin` o crear un usuario propio y desactivar `admin`.
- Configurar NTP (el reloj del router está en 1970).
- Actualizar a RouterOS 7 (con respaldo previo).
- Activar SNMP para monitorear el router con Zabbix.
