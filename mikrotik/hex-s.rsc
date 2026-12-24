# =============================================================================
# MikroTik hEX S (RB760iGS) - RouterOS 6.49.17
# Router del homelab: red del lab 10.10.10.0/24 detrás del router del ISP
#
# ether1         -> WAN (router del ISP, recibe IP por DHCP)
# ether3, ether4 -> LAN (bridge "DHCPbridge", 10.10.10.0/24)
# ether2, ether5, sfp1 -> sin uso
#
# Configuración tal como quedó el 2026-12-24 (tomada de /export).
# Sin datos sensibles: número de serie, software id, MAC y contraseñas NO se incluyen.
# Pendientes de seguridad: ver la sección "Pendientes" al final y el README.
# =============================================================================

# --- LAN: bridge con los puertos ether3 y ether4 ---
/interface bridge
add name=DHCPbridge
/interface bridge port
add bridge=DHCPbridge interface=ether3 comment="Proxmox"
add bridge=DHCPbridge interface=ether4 comment="PC de administracion"

# --- IP del router en la LAN (gateway de la red del lab) ---
/ip address
add address=10.10.10.1/24 interface=DHCPbridge network=10.10.10.0

# --- WAN: pedir IP al router del ISP ---
# use-peer-dns=no: se usan DNS propios, no el del ISP
/ip dhcp-client
add disabled=no interface=ether1 use-peer-dns=no

# --- DHCP para la LAN ---
# .2 - .99   : reservado para IPs fijas (Proxmox .10, docker-host .20, ...)
# .100 - .199: pool DHCP
/ip pool
add name=poolDHCP ranges=10.10.10.100-10.10.10.199
/ip dhcp-server
add address-pool=poolDHCP disabled=no interface=DHCPbridge name=dhcp-lab
/ip dhcp-server network
add address=10.10.10.0/24 dns-server=10.10.10.1 gateway=10.10.10.1

# --- DNS del router ---
/ip dns
set servers=1.1.1.1,8.8.8.8

# --- NAT ---
/ip firewall nat
# src-nat: la LAN sale a Internet con la IP WAN del router
add action=masquerade chain=srcnat comment="NAT LAN 10.10.10.0/24" out-interface=ether1
# dst-nat (port forwarding): desde la red de la casa se entra a Proxmox por https://<IP-WAN>:8006
add action=dst-nat chain=dstnat comment="Acceso Proxmox desde la red Tigo" dst-port=8006 \
    in-interface=ether1 protocol=tcp src-address=192.168.0.0/24 to-addresses=10.10.10.10 \
    to-ports=8006

# --- Reloj ---
/system clock
set time-zone-name=America/Costa_Rica

# =============================================================================
# PENDIENTES (todavía NO aplicados en el router)
# =============================================================================
# 1. Firewall: hoy no hay reglas en /ip firewall filter (el router está sin protección).
# 2. DNS: falta allow-remote-requests=yes (los clientes no pueden usar 10.10.10.1 como DNS).
#    Al activarlo, el firewall del punto 1 es obligatorio para no exponer el DNS hacia la WAN.
# 3. DHCP: lease-time en el valor por defecto (10 min); se planeó 1 día.
# 4. Puertos sin uso (ether2, ether5, sfp1) todavía activos; se planeó desactivarlos.
# 5. Contraseña de admin / usuario propio.
