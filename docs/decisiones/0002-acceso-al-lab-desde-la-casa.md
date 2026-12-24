# ADR 0002 – Acceso al lab desde la red de la casa con port forwarding

- **Fecha:** 2026-12-24
- **Estado:** Aceptada

## Contexto

El homelab vive en su propia red (`10.10.10.0/24`) detrás del MikroTik hEX S, que a su vez está detrás del router
del ISP (red de la casa `192.168.0.0/24`). El aislamiento es intencional, pero se necesita entrar a Proxmox y a
los servicios desde la laptop o el celular conectados al WiFi de la casa.

Desde la red de la casa, `10.10.10.0/24` no es alcanzable: los equipos no tienen ruta hacia ella y el router del
ISP tampoco. El único equipo del lab visible es el hEX S, por su IP WAN.

## Opciones consideradas

| Opción | Ventajas | Desventajas |
|---|---|---|
| **A. Ruta estática en cada equipo** (`10.10.10.0/24` vía la IP WAN del hEX S) + regla de firewall | Se usan las IPs reales del lab; enseña enrutamiento | Hay que configurarla equipo por equipo; **no funciona en el celular**; abre toda la red del lab |
| B. Ruta estática en el router del ISP | Un solo cambio para toda la casa | El router residencial del ISP no lo permite |
| **C. Port forwarding (dst-nat) en el hEX S** | Funciona en cualquier equipo sin configurarlo (incluido el celular); **solo se exponen los puertos elegidos** | Una regla por servicio; se entra por `IP-WAN:puerto` y no por la IP real |
| D. VPN (Tailscale) | Funciona dentro y fuera de la casa, incluso con CGNAT | Requiere instalar un LXC y clientes; planeado para la Fase 6 |

## Decisión

Usar **port forwarding (dst-nat)** en el hEX S, aceptando solo conexiones que vienen de la red de la casa
(`src-address=192.168.0.0/24`) y solo para los puertos necesarios. Primera regla: Proxmox (`8006` →
`10.10.10.10:8006`).

## Consecuencias

- ✅ Laptop y celular entran a Proxmox con `https://<IP-WAN-del-hEX>:8006`, sin configuración extra.
- ✅ Menor exposición que una ruta: solo los puertos con regla son accesibles desde la casa.
- ✅ La regla del firewall que bloquea la WAN usa `connection-nat-state=!dstnat`, así que el tráfico con port
  forwarding pasa y el resto se bloquea.
- ⚠️ La IP WAN del hEX S la asigna el router del ISP por DHCP y puede cambiar: conviene fijarla.
- ⚠️ Cada servicio nuevo necesita su regla. Cuando exista un reverse proxy, bastará con reenviar `80`/`443`
  y entrar a los servicios por nombre.
- 🔜 Tailscale (opción D) se agregará después para el acceso desde fuera de la casa; no reemplaza esta decisión
  dentro de la casa.
