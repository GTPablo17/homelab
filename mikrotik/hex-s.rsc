# =============================================================================
# MikroTik hEX S (RB760iGS) - RouterOS 6.49
# Router del homelab: red del lab 10.10.10.0/24 detrás del router del ISP
#
# ether1        -> WAN (router del ISP, recibe IP por DHCP)
# ether2-5,sfp1 -> LAN (bridge "DHCPbridge", 10.10.10.0/24)
#
# Sin datos sensibles: número de serie, MAC y contraseñas NO se incluyen.
# Aplicar en un equipo limpio: pegar en Winbox -> New Terminal.
# =============================================================================

# --- LAN: bridge con los puertos ether2-5 y sfp1 ---
/interface bridge
add name=DHCPbridge comment="LAN del homelab"
/interface bridge port
add bridge=DHCPbridge interface=ether2 comment="Proxmox"
add bridge=DHCPbridge interface=ether3 comment="PC de administracion"
add bridge=DHCPbridge interface=ether4
add bridge=DHCPbridge interface=ether5
add bridge=DHCPbridge interface=sfp1

# --- IP del router en la LAN (gateway de la red del lab) ---
/ip address
add address=10.10.10.1/24 interface=DHCPbridge comment="Gateway del lab"

# --- WAN: pedir IP al router del ISP ---
# use-peer-dns=no: se usan DNS propios, no el del ISP
# add-default-route=yes: crea la ruta por defecto hacia Internet
/ip dhcp-client
add interface=ether1 disabled=no use-peer-dns=no add-default-route=yes comment="WAN"

# --- DHCP para la LAN ---
# .2 - .99   : reservado para IPs fijas (Proxmox .10, docker-host .20, ...)
# .100 - .199: pool DHCP
/ip pool
add name=poolDHCP ranges=10.10.10.100-10.10.10.199
/ip dhcp-server
add name=dhcp-lab interface=DHCPbridge address-pool=poolDHCP lease-time=1d disabled=no
/ip dhcp-server network
add address=10.10.10.0/24 gateway=10.10.10.1 dns-server=10.10.10.1 comment="Datos que reciben los clientes"

# --- DNS: el router resuelve nombres para la LAN ---
# Más adelante el DNS de la LAN será AdGuard Home (10.10.10.30)
/ip dns
set servers=1.1.1.1,8.8.8.8 allow-remote-requests=yes

# --- Firewall ---
# input   = tráfico hacia el router mismo (Winbox, DNS, ping)
# forward = tráfico que pasa a través del router
# El orden importa: se evalúa de arriba hacia abajo; los drop van al final.
/ip firewall filter
add chain=input action=accept connection-state=established,related,untracked comment="aceptar respuestas"
add chain=input action=drop connection-state=invalid comment="descartar invalidos"
add chain=input action=accept protocol=icmp comment="permitir ping"
add chain=input action=accept in-interface=DHCPbridge comment="permitir gestion y DNS desde la LAN"
add chain=input action=drop comment="bloquear todo lo demas hacia el router (incluye DNS desde WAN)"
add chain=forward action=accept connection-state=established,related,untracked comment="aceptar respuestas"
add chain=forward action=drop connection-state=invalid comment="descartar invalidos"
add chain=forward action=drop connection-state=new connection-nat-state=!dstnat in-interface=ether1 comment="bloquear conexiones nuevas desde WAN"

# --- NAT: la LAN sale a Internet con la IP WAN del router ---
/ip firewall nat
add chain=srcnat action=masquerade out-interface=ether1 comment="NAT LAN -> WAN"
