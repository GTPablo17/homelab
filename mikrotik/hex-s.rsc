# =============================================================================
# MikroTik hEX S (RB760iGS) - RouterOS 6.49.17
# Router del homelab: red del lab 10.10.10.0/24 detrás del router del ISP
#
# ether1         -> WAN (router del ISP, recibe IP por DHCP)
# ether3, ether4 -> LAN (bridge "DHCPbridge", 10.10.10.0/24)
# ether2, ether5, sfp1 -> sin uso
#
# Configuración del 2026-12-24 (base: /export + cambios de seguridad aplicados ese día).
# Sin datos sensibles: número de serie, software id, MAC y contraseñas NO se incluyen.
# Pendientes de seguridad: ver la sección "Pendientes" al final y el README.
# =============================================================================

# --- LAN: bridge con los puertos ether3 y ether4 ---
/interface bridge
add name=DHCPbridge
/interface bridge port
add bridge=DHCPbridge interface=ether3 comment="Proxmox"
add bridge=DHCPbridge interface=ether4 comment="PC de administracion"

# --- Lista de interfaces LAN (se usa para limitar la administración) ---
/interface list
add name=LAN
/interface list member
add list=LAN interface=DHCPbridge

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

# --- Firewall ---
# input   = tráfico hacia el router mismo (Winbox, DNS, ping)
# forward = tráfico que pasa a través del router
# El orden importa: se evalúa de arriba hacia abajo; los drop van al final.
/ip firewall filter
add chain=input action=accept connection-state=established,related,untracked comment="aceptar respuestas"
add chain=input action=drop connection-state=invalid comment="descartar invalidos"
add chain=input action=accept protocol=icmp comment="permitir ping"
add chain=input action=accept in-interface=DHCPbridge comment="permitir gestion y DNS desde la LAN"
add chain=input action=drop comment="bloquear todo lo demas hacia el router"
add chain=forward action=accept connection-state=established,related,untracked comment="aceptar respuestas"
add chain=forward action=drop connection-state=invalid comment="descartar invalidos"
# !dstnat: lo que tenga port forwarding (dst-nat) SI puede entrar desde la WAN
add chain=forward action=drop connection-state=new connection-nat-state=!dstnat in-interface=ether1 comment="bloquear conexiones nuevas desde WAN"

# --- NAT ---
/ip firewall nat
# src-nat: la LAN sale a Internet con la IP WAN del router
add action=masquerade chain=srcnat comment="NAT LAN 10.10.10.0/24" out-interface=ether1
# dst-nat (port forwarding): desde la red de la casa se entra a Proxmox por https://<IP-WAN>:8006
add action=dst-nat chain=dstnat comment="Acceso Proxmox desde la red Tigo" dst-port=8006 \
    in-interface=ether1 protocol=tcp src-address=192.168.0.0/24 to-addresses=10.10.10.10 \
    to-ports=8006
# dst-nat: Uptime Kuma desde la red de la casa por http://<IP-WAN>:3001
add action=dst-nat chain=dstnat comment="Acceso Kuma desde la red Tigo" dst-port=3001 \
    in-interface=ether1 protocol=tcp src-address=192.168.0.0/24 to-addresses=10.10.10.20 \
    to-ports=3001
# dst-nat: Jellyfin desde la red de la casa (TV y celular) por http://<IP-WAN>:8096
add action=dst-nat chain=dstnat comment="Acceso Jellyfin desde la red Tigo" dst-port=8096 \
    in-interface=ether1 protocol=tcp src-address=192.168.0.0/24 to-addresses=10.10.10.61 \
    to-ports=8096

# --- Administración solo desde la LAN (capa 2) ---
# El firewall de IP no filtra MAC-Winbox: se limita aparte.
/tool mac-server
set allowed-interface-list=LAN
/tool mac-server mac-winbox
set allowed-interface-list=LAN
/ip neighbor discovery-settings
set discover-interface-list=LAN

# --- SNMP: monitoreo desde Zabbix (10.10.10.60), solo lectura ---
# <community> es secreta: el valor real NO va al repositorio.
/snmp community
add name=<community> addresses=10.10.10.60/32 read-access=yes write-access=no
# La community "public" de fábrica no se puede borrar: se limita al propio router
set [find default=yes] addresses=127.0.0.1/32
/snmp
set enabled=yes contact=homelab location="Rack casa"

# --- Reloj ---
/system clock
set time-zone-name=America/Costa_Rica

# =============================================================================
# PENDIENTES (verificar con /export)
# =============================================================================
# 1. DNS: allow-remote-requests=yes (para que los clientes usen 10.10.10.1 como DNS).
# 2. DHCP: lease-time=1d (hoy en el valor por defecto, 10 min).
# 3. Desactivar puertos sin uso: /interface disable ether2,ether5,sfp1
# 4. Usuario propio con grupo full y desactivar "admin".
# Hecho: contraseña de admin, firewall, administración solo desde la LAN.
