# Alojamiento web para una agencia — agenciaaraque.lan

Este es mi proyecto de alojamiento web para una agencia. He montado un servidor
con DNS, un directorio LDAP, FTP seguro y Apache, y un script que da de alta a un
cliente nuevo con una sola orden: le crea su nombre, su cuenta, su carpeta y su web.

Lo he hecho paso a paso en dos máquinas virtuales de VirtualBox, ayudándome de
Claude (IA) para entender cada paso y de la documentación oficial (sobre todo la
de `mod_ldap` de ProFTPD). Todos los comandos los he ejecutado y comprobado yo.

## Mis datos del proyecto

| Elemento | Valor |
|---|---|
| Dominio | `agenciaaraque.lan` |
| Base LDAP | `dc=agenciaaraque,dc=lan` |
| Red | `192.168.50.0/24` (Red NAT de VirtualBox, sin DHCP) |
| Servidor `srv` / `ns1` | `192.168.50.10` (Ubuntu Server 26.04.1 LTS) |
| Alias `ftp` y `www` | apuntan a `srv` (CNAME) |
| Cliente | `192.168.50.20`, con `srv` como DNS |
| Unidades organizativas | `ou=clientes`, `ou=grupos`, `ou=servicios` |
| Grupo de clientes | `cn=clientes`, GID 5000 |
| Carpeta de cada cliente | `/srv/hosting/<cliente>/public_html` |
| Puertos pasivos del FTP | 30000-30100 |

## Qué hay en cada carpeta

```
dns/        la configuración de BIND y mis dos zonas (directa e inversa)
ldap/       los permisos (ACL), las OU con el grupo, y la cuenta de servicio de ejemplo
proftpd/    mi proftpd.conf, la regla que añadí a AppArmor y cómo hice el certificado
apache/     el ServerName, los cambios de seguridad y la plantilla de cada sitio
scripts/    alta-cliente.sh
docs/       la memoria y las capturas
```

## Puertos que abrí en el cortafuegos (ufw)

Dejé todo cerrado y abrí solo lo que necesita cada servicio, y casi todo solo
para mi red interna:

| Puerto | Servicio | Lo abrí para |
|---|---|---|
| 22/tcp | SSH (para administrar) | cualquiera |
| 53 | DNS | 192.168.50.0/24 |
| 21/tcp | FTP (control, con TLS explícito) | 192.168.50.0/24 |
| 30000-30100/tcp | FTP (datos en modo pasivo) | 192.168.50.0/24 |
| 80/tcp | Webs de los clientes | 192.168.50.0/24 |
| 389/tcp | LDAP | **no lo abrí**: LDAP solo escucha en 127.0.0.1 |

LDAP no lo abrí nunca porque ProFTPD está en la misma máquina, así que nadie de
fuera necesita llegar al directorio.

## Cómo se usa el script

```bash
sudo alta-cliente.sh <nombre>
```

El script no lleva ninguna contraseña de administrador escrita. Se conecta a LDAP
como root por el socket local (`ldapi:///` con SASL EXTERNAL), y eso lo permití
con una regla en las ACL. Si algo falla a mitad, deshace lo que había hecho y no
deja restos.

Lo probé dando de alta a `panaderia` (UID 10000) y `floristeria` (UID 10001), y
comprobé que rechaza un alta repetida, un nombre no válido (`Pepe_1`) y un
nombre reservado (`www`).

## Problemas que me encontré

- **VirtualBox iba muy lento ("native API")** porque Windows usa Hyper-V. Lo
  investigué con `msinfo32` y `bcdedit`, y al final lo solucioné poniendo las
  máquinas con 1 CPU.
- **Escribí `/svr/hosting` en vez de `/srv/hosting`** al crear el volumen LVM.
  Lo vi porque `mount` no lo encontraba en `/etc/fstab`, y lo corregí.
- **ProFTPD no podía leer su clave privada ni entrar en las carpetas de los
  clientes por AppArmor.** Miré los mensajes `apparmor="DENIED"` y añadí solo lo
  necesario en `/etc/apparmor.d/local/proftpd`, sin desactivar AppArmor.
- **El cliente con escritorio no arrancaba el entorno gráfico.** Lo monté con
  Ubuntu Server e hice las pruebas con `curl`, `w3m`, `lftp` y `tcpdump`, y la
  captura la abrí en Wireshark en Windows.

## Contraseñas y claves

En este repositorio **no hay contraseñas reales ni claves privadas**. En
`proftpd.conf` puse `CAMBIAR_PASSWORD` en lugar de la contraseña de
`cn=proftpd`, y la clave privada del certificado se genera en el servidor (lo
explico en `proftpd/tls-notas.txt`). El `.gitignore` impide subir claves por
error.
