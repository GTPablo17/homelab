## 2026-12-20

Instalacion de Proxmox
Version: `Virtual Environment 9.3.1`

## 2026-12-21

**Problema 1:** la actualización falló por DNS
Al hacer Refresh en Updates salió: `Temporary failure resolving 'deb.debian.org'`.

**Comandos utilizados para diagnostico:**

```
ip -br a
ip r
cat /etc/resolv.conf
ping 8.8.8.8       #respondio correcto
ping google.com    #Fallo
```

El DNS configurado era `192.168.0.1` (router del ISP)

**Solución:** DNS `1.1.1.1` y `8.8.8.8` en System → DNS.
