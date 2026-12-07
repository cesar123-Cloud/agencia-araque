#!/usr/bin/env bash
# =====================================================================
# alta-cliente.sh <nombre>
# Da de alta un cliente de hosting en la agencia:
#   cuenta LDAP + carpeta web + registro DNS + sitio de Apache.
# Uso: sudo alta-cliente.sh <nombre>
# No contiene ninguna contrasena de administracion: habla con LDAP
# como root del sistema por el socket local (ldapi + SASL EXTERNAL).
# =====================================================================
set -euo pipefail

# ---------- Datos del proyecto ----------
DOMINIO="agenciaaraque.lan"
BASE="dc=agenciaaraque,dc=lan"
OU_CLIENTES="ou=clientes,${BASE}"
GRUPO_DN="cn=clientes,ou=grupos,${BASE}"
GID_CLIENTES=5000
UID_MINIMO=10000
HOSTING="/srv/hosting"
ZONA="/etc/bind/db.${DOMINIO}"
SITIOS="/etc/apache2/sites-available"
LDAP_OPC=(-Q -Y EXTERNAL -H ldapi:///)

# ---------- Estado para deshacer si algo falla ----------
HECHO_LDAP=0; HECHO_GRUPO=0; HECHO_DIR=0; HECHO_DNS=0; HECHO_WEB=0; TERMINADO=0

error() { echo "ERROR: $*" >&2; exit 1; }

deshacer() {
    [[ $TERMINADO -eq 1 ]] && return
    # Si fallo una validacion no se habia tocado nada: no hay que deshacer
    (( HECHO_LDAP + HECHO_GRUPO + HECHO_DIR + HECHO_DNS + HECHO_WEB == 0 )) && return
    echo "Deshaciendo los cambios..." >&2
    if [[ $HECHO_WEB -eq 1 ]]; then
        a2dissite -q "${NOMBRE}.conf" >/dev/null 2>&1 || true
        rm -f "${SITIOS}/${NOMBRE}.conf"
        systemctl reload apache2 || true
    fi
    if [[ $HECHO_DNS -eq 1 ]]; then
        cp -p "${ZONA}.bak" "$ZONA" && rm -f "${ZONA}.bak"
        rndc reload "$DOMINIO" >/dev/null 2>&1 || systemctl reload named || true
    fi
    [[ $HECHO_DIR -eq 1 ]] && rm -rf "${HOSTING:?}/${NOMBRE}"
    if [[ $HECHO_GRUPO -eq 1 ]]; then
        printf 'dn: %s\nchangetype: modify\ndelete: memberUid\nmemberUid: %s\n' \
            "$GRUPO_DN" "$NOMBRE" | ldapmodify "${LDAP_OPC[@]}" >/dev/null 2>&1 || true
    fi
    if [[ $HECHO_LDAP -eq 1 ]]; then
        ldapdelete "${LDAP_OPC[@]}" "uid=${NOMBRE},${OU_CLIENTES}" >/dev/null 2>&1 || true
    fi
    echo "No se ha dejado ningun resto." >&2
}
trap deshacer EXIT

# ---------- 1. Validaciones (antes de tocar nada) ----------
[[ $EUID -eq 0 ]] || error "Hay que ejecutarlo con sudo."
[[ $# -eq 1 ]]    || error "Uso: $0 <nombre>"
NOMBRE="$1"

# Minusculas, numeros y guiones; empieza por letra; no acaba en guion; 2-20 caracteres
[[ "$NOMBRE" =~ ^[a-z][a-z0-9-]{0,18}[a-z0-9]$ ]] \
    || error "Nombre no valido: solo minusculas, numeros y guiones, empezar por letra, 2-20 caracteres."

case "$NOMBRE" in
    srv|ns1|ftp|www|mail|admin|root|proftpd|clientes|localhost)
        error "El nombre '$NOMBRE' esta reservado." ;;
esac

ldapsearch "${LDAP_OPC[@]}" -LLL -b "$OU_CLIENTES" "(uid=${NOMBRE})" dn | grep -q '^dn:' \
    && error "El cliente '$NOMBRE' ya existe en LDAP."
getent passwd "$NOMBRE" >/dev/null && error "Ya existe un usuario del sistema llamado '$NOMBRE'."
grep -qE "^${NOMBRE}[[:space:]]" "$ZONA" && error "'$NOMBRE' ya existe en la zona DNS."
[[ -e "${HOSTING}/${NOMBRE}" ]]     && error "La carpeta ${HOSTING}/${NOMBRE} ya existe."
[[ -e "${SITIOS}/${NOMBRE}.conf" ]] && error "El sitio de Apache ${NOMBRE}.conf ya existe."

# ---------- 2. Siguiente UID libre y contrasena aleatoria ----------
ULTIMO=$(ldapsearch "${LDAP_OPC[@]}" -LLL -b "$OU_CLIENTES" "(objectClass=posixAccount)" uidNumber \
         | awk '/^uidNumber:/ {print $2}' | sort -n | tail -n 1)
NUEVO_UID=$(( ${ULTIMO:-$((UID_MINIMO - 1))} + 1 ))
(( NUEVO_UID < UID_MINIMO )) && NUEVO_UID=$UID_MINIMO
while getent passwd "$NUEVO_UID" >/dev/null; do NUEVO_UID=$((NUEVO_UID + 1)); done

PASS=$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | cut -c1-14)
HASH=$(slappasswd -s "$PASS")

# ---------- 3. Entrada LDAP (inetOrgPerson + posixAccount, sin consola) ----------
ldapadd "${LDAP_OPC[@]}" >/dev/null <<EOF
dn: uid=${NOMBRE},${OU_CLIENTES}
objectClass: inetOrgPerson
objectClass: posixAccount
uid: ${NOMBRE}
cn: ${NOMBRE}
sn: ${NOMBRE}
uidNumber: ${NUEVO_UID}
gidNumber: ${GID_CLIENTES}
homeDirectory: ${HOSTING}/${NOMBRE}
loginShell: /usr/sbin/nologin
userPassword: ${HASH}
EOF
HECHO_LDAP=1

printf 'dn: %s\nchangetype: modify\nadd: memberUid\nmemberUid: %s\n' "$GRUPO_DN" "$NOMBRE" \
    | ldapmodify "${LDAP_OPC[@]}" >/dev/null
HECHO_GRUPO=1

# ---------- 4. Carpeta web con pagina inicial ----------
# Carpeta personal: el cliente escribe, Apache (www-data) entra, los demas clientes NO.
install -d -o "$NUEVO_UID" -g www-data -m 0750 "${HOSTING}/${NOMBRE}"
HECHO_DIR=1
# public_html con setgid (2): lo que se suba hereda el grupo www-data
install -d -o "$NUEVO_UID" -g www-data -m 2750 "${HOSTING}/${NOMBRE}/public_html"
cat > "${HOSTING}/${NOMBRE}/public_html/index.html" <<EOF
<!DOCTYPE html>
<html lang="es">
<head><meta charset="utf-8"><title>${NOMBRE}.${DOMINIO}</title></head>
<body>
  <h1>Bienvenido a ${NOMBRE}.${DOMINIO}</h1>
  <p>Web alojada por Agencia Araque. Sube tu contenido por FTPS.</p>
</body>
</html>
EOF
chown "$NUEVO_UID":www-data "${HOSTING}/${NOMBRE}/public_html/index.html"
chmod 0640 "${HOSTING}/${NOMBRE}/public_html/index.html"

# ---------- 5. Registro DNS: copia, serial, validar, recargar o restaurar ----------
cp -p "$ZONA" "${ZONA}.bak"
HECHO_DNS=1
printf '%-8s IN  CNAME   srv\n' "$NOMBRE" >> "$ZONA"

SERIAL_ACTUAL=$(awk '/; serial/ {print $1; exit}' "$ZONA")
SERIAL_HOY="$(date +%Y%m%d)01"
if (( SERIAL_ACTUAL >= SERIAL_HOY )); then
    SERIAL_NUEVO=$((SERIAL_ACTUAL + 1))
else
    SERIAL_NUEVO=$SERIAL_HOY
fi
sed -i "s/\b${SERIAL_ACTUAL}\b/${SERIAL_NUEVO}/" "$ZONA"

if ! named-checkzone -q "$DOMINIO" "$ZONA"; then
    cp -p "${ZONA}.bak" "$ZONA"
    error "La zona no es valida; se ha restaurado la copia."
fi
rndc reload "$DOMINIO" >/dev/null 2>&1 || systemctl reload named

# ---------- 6. Sitio de Apache ----------
cat > "${SITIOS}/${NOMBRE}.conf" <<EOF
<VirtualHost *:80>
    ServerName ${NOMBRE}.${DOMINIO}
    DocumentRoot ${HOSTING}/${NOMBRE}/public_html

    <Directory ${HOSTING}/${NOMBRE}/public_html>
        Options -Indexes +SymLinksIfOwnerMatch
        AllowOverride None
        Require all granted
    </Directory>

    ErrorLog \${APACHE_LOG_DIR}/${NOMBRE}-error.log
    CustomLog \${APACHE_LOG_DIR}/${NOMBRE}-access.log combined
</VirtualHost>
EOF
HECHO_WEB=1
a2ensite -q "${NOMBRE}.conf" >/dev/null
apache2ctl -t >/dev/null 2>&1 || error "La configuracion de Apache no es valida."
systemctl reload apache2

# ---------- 7. Todo correcto: datos de acceso ----------
TERMINADO=1
rm -f "${ZONA}.bak"
cat <<EOF

=========================================================
 Cliente dado de alta: ${NOMBRE}
---------------------------------------------------------
 Web:        http://${NOMBRE}.${DOMINIO}
 FTPS:       ftp.${DOMINIO}  (puerto 21, TLS explicito)
 Usuario:    ${NOMBRE}
 Contrasena: ${PASS}
 UID / GID:  ${NUEVO_UID} / ${GID_CLIENTES}
 Carpeta:    ${HOSTING}/${NOMBRE}/public_html
=========================================================
 Guarda la contrasena: no se vuelve a mostrar.
EOF
