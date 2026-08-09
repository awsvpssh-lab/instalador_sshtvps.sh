#!/bin/bash
set -euo pipefail

# =========================================================
# INSTALADOR UNIVERSAL V6.7: BOT TELEGRAM SSHTVPS SSH 💎
# =========================================================
# - FIX: IP Fija e Imborrable (Deteccion Automatica)
# - FIX: Info Personalizada con Soporte Markdown (Copiable)
# - Mantiene: V3.3 Fixes, Broadcast, Alias, y Unicode Escapes
# =========================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1" >&2; }

if [ "$EUID" -ne 0 ]; then
  log_error "Por favor, ejecuta este script como root"
  exit 1
fi

PROJECT_DIR="/opt/depwise_bot"
ENV_FILE="$PROJECT_DIR/.env"

# Cargar configuración previa si existe
if [ -f "$ENV_FILE" ]; then
    source "$ENV_FILE"
    log_info "Se detectó una configuración previa."
elif [ -f "$PROJECT_DIR/sshtvps_bot.py" ]; then
    # Migración: Extraer de la versión anterior si no hay .env
    OLD_TOKEN=$(grep "TOKEN =" "$PROJECT_DIR/sshtvps_bot.py" | cut -d"'" -f2)
    OLD_ADMIN=$(grep "SUPER_ADMIN = int" "$PROJECT_DIR/depwise_bot.py" | grep -o '[0-9]\+')
    log_info "Migrando datos de versión anterior..."
fi

echo -e "${GREEN}=================================================="
echo -e "       CONFIGURACION BOT SSHTVPS V6.7"
echo -e "==================================================${NC}"

read -p "Introduce el TOKEN [${OLD_TOKEN:-}]: " BOT_TOKEN
BOT_TOKEN=${BOT_TOKEN:-${OLD_TOKEN:-}}

read -p "Introduce tu Chat ID [${OLD_ADMIN:-}]: " ADMIN_ID
ADMIN_ID=${ADMIN_ID:-${OLD_ADMIN:-}}

if [ -z "$BOT_TOKEN" ] || [ -z "$ADMIN_ID" ]; then
    log_error "Error: Datos incompletos."
    exit 1
fi

# Guardar para futuras actualizaciones
mkdir -p "$PROJECT_DIR"
echo "OLD_TOKEN=\"$BOT_TOKEN\"" > "$ENV_FILE"
echo "OLD_ADMIN=\"$ADMIN_ID\"" >> "$ENV_FILE"
chmod 600 "$ENV_FILE"

log_info "Instalando dependencias (Core + Build Tools)..."
log_info "Instalando dependencias (Core + Build Tools)..."
apt update && apt install -y python3 python3-pip curl python3-requests file net-tools lsof cmake make gcc g++ git jq
pip3 install pytelegrambotapi --break-system-packages --upgrade 2>/dev/null || pip3 install pytelegrambotapi --upgrade
# Cargar modulo owner para iptables
modprobe xt_owner 2>/dev/null || true

cd $PROJECT_DIR

# Verificación de herramientas
if ! command -v python3 &> /dev/null; then
    log_error "Python3 no se instaló correctamente."
    exit 1
fi

# ---------------------------------------------------------
# 1. Script Gestor SSH
# ---------------------------------------------------------
# ---------------------------------------------------------
# 1. Script Gestor SSH (Generacion Modular)
# ---------------------------------------------------------
echo "#!/bin/bash" > ssh_manager.sh
echo "set -euo pipefail" >> ssh_manager.sh

# --- BLOQUE COMUN ---
cat << 'ENDFUNC' >> ssh_manager.sh

crear_user() { 
    # Desactivar strict mode temporalmente para manejar errores manualmente
    set +e
    
    local USER=$1
    local PASS=$2
    local DAYS=$3
    local LIMIT_CONN=$4
    local LIMIT_GB=$5
    
    if [ -z "$USER" ] || [ -z "$PASS" ] || [ -z "$DAYS" ]; then
        echo "ERROR: Faltan argumentos (User: $USER, Days: $DAYS)"
        set -e
        return 1
    fi

    # Calcular fecha expiracion
    local EXP_DATE=$(date -d "+$DAYS days" +%Y-%m-%d)
    if [ $? -ne 0 ]; then
        echo "ERROR: Fallo al calcular fecha (date command)"
        set -e
        return 1
    fi
    
    # Check existencia
    if id "$USER" &>/dev/null; then 
        echo "ERROR: El usuario $USER ya existe."
        set -e
        return 1
    fi
    
    # Crear usuario
    # Capturamos stderr para ver por que falla
    local ADD_OUT
    ADD_OUT=$(useradd -m -s /bin/bash -e "$EXP_DATE" "$USER" 2>&1)
    local ADD_RET=$?
    
    if [ $ADD_RET -ne 0 ]; then
        echo "ERROR: useradd fallo ($ADD_RET): $ADD_OUT"
        set -e
        return 1
    fi
    
    # Asignar password
    echo "$USER:$PASS" | chpasswd
    if [ $? -ne 0 ]; then
        echo "ERROR: chpasswd fallo. Eliminando usuario..."
        userdel -f -r "$USER"
        set -e
        return 1
    fi
    
    # Verificar exito final
    if id "$USER" &>/dev/null; then
        # APLICAR LIMITES
        # 1. Max Logins (limits.conf)
        if [ ! -z "$LIMIT_CONN" ]; then
            echo "$USER hard maxlogins $LIMIT_CONN" >> /etc/security/limits.conf
        fi
        
        # 2. Quota GB (iptables owner match)
        if [ ! -z "$LIMIT_GB" ]; then
            # Regla para contar trafico de salida (Descarga del cliente)
            # Primero borramos si existe basura
            iptables -D OUTPUT -m owner --uid-owner "$USER" -j ACCEPT 2>/dev/null || true
            iptables -I OUTPUT -m owner --uid-owner "$USER" -j ACCEPT
            
            # Guardamos el limite en un archivo para referencia futura
            mkdir -p /etc/ssh_limits
            echo "$LIMIT_GB" > "/etc/ssh_limits/$USER.limit"
        fi
        
        echo "SUCCESS: $USER|$PASS|$EXP_DATE"
    else
        echo "ERROR: Fallo desconocido al verificar usuario creado"
    fi
    
    # Reactivar strict mode
    set -e
}
eliminar_user() {
    local USER=$1
    if id "$USER" &>/dev/null; then 
        userdel -f -r "$USER"
        # Limpiar Limites
        sed -i "/^$USER hard maxlogins/d" /etc/security/limits.conf
        iptables -D OUTPUT -m owner --uid-owner "$USER" -j ACCEPT 2>/dev/null || true
        rm -f "/etc/ssh_limits/$USER.limit"
        echo "SUCCESS"
    else 
        echo "ERROR"
    fi
}
check_consumo() {
    # Evitar crash por set -e
    set +e
    local USER=$1
    
    # Obtener UID numerico
    # Obtener UID numerico
    # FIX: Renombrar variable local UID -> USER_ID (UID es readonly en Bash)
    local USER_ID=$(id -u "$USER" 2>/dev/null)
    if [ -z "$USER_ID" ]; then echo "0|Infinito"; set -e; return; fi
    
    # ESTRATEGIA: Bash Puro con RegEx "Fin de Linea" (Fail-Safe)
    # Tu captura muestra: "... owner UID match 1002"
    # El UID esta AL FINAL. Los paquetes (colision) estan AL PRINCIPIO.
    # Buscamos: palabra "owner" ...cualquier cosa... y luego UID o USER al final.
    # Regex: owner.* (UID|USER) [espacios opcionales] final
    
    local BYTES=$(iptables -nvx -L OUTPUT | grep -E "owner.*\b($USER_ID|$USER)\s*$" | awk '{print $2}' | head -n 1 || true)
    
    # Si falla o vacio es 0
    if [[ -z "$BYTES" || ! "$BYTES" =~ ^[0-9]+$ ]]; then 
        BYTES="0"
    fi
    
    # INTENTO 2: Fallback a iptables-save si el anterior fallo (0)
    if [ "$BYTES" == "0" ]; then
         local RAW=$(iptables-save -c | grep -E "owner.*$USER_ID\b" || true)
         if [[ "$RAW" == *":"* ]]; then
             # Format [pkts:bytes]
             BYTES=$(echo "$RAW" | awk -F':' '{print $2}' | awk -F']' '{print $1}' | head -n 1)
         fi
    fi
    
    # Convertir a GB
    if [ -z "$BYTES" ]; then BYTES="0"; fi
    local GB=$(awk "BEGIN {printf \"%.6f\", $BYTES/1024/1024/1024}")
    
    # Leer Limite
    local LIMIT="Infinito"
    if [ -f "/etc/ssh_limits/$USER.limit" ]; then
        LIMIT=$(cat "/etc/ssh_limits/$USER.limit")
    fi
    
    # Debug flag si sigue siendo 0 y hay proceso
    local DEBUG=""
    if [ "$BYTES" == "0" ] && ps -u "$USER" &>/dev/null; then
         DEBUG=" (Proc: Active)"
    fi
    
    echo "$GB|$LIMIT$DEBUG"
    set -e
}
reset_consumo() {
    local USER=$1
    iptables -Z OUTPUT
    # Nota: iptables -Z resetea TODO o Spec. Si usamos -L con usuario no resetea solo ese counter facilmente
    # Workaround: Recrear regla
    iptables -D OUTPUT -m owner --uid-owner "$USER" -j ACCEPT 2>/dev/null
    iptables -I OUTPUT -m owner --uid-owner "$USER" -j ACCEPT
    iptables -I OUTPUT -m owner --uid-owner "$USER" -j ACCEPT
    echo "RESET_OK"
}

sync_iptables() {
    # Asegurar que todos los usuarios con limite definido tengan su regla iptables
    # Esto corrige reglas perdidas por reinicio o usuarios creados antes del parche
    
    mkdir -p /etc/ssh_limits
    for f in /etc/ssh_limits/*.limit; do
        if [ ! -f "$f" ]; then continue; fi
        
        local USER=$(basename "$f" .limit)
        local UID=$(id -u "$USER" 2>/dev/null)
        
        if [ -z "$UID" ]; then
            # Usuario ya no existe en sistema, borrar limite
            rm -f "$f"
            continue
        fi
        
        # Verificar si existe regla con grep flexible
        if ! iptables -S OUTPUT | grep -qE "owner (UID match|--uid-owner) $UID"; then
            # No existe, agregar
            iptables -I OUTPUT -m owner --uid-owner "$USER" -j ACCEPT
        fi
    done
}

check_and_kill_excess() {
    # Iterar sobre usuarios que tienen limite en limits.conf
    # Formato limits.conf: usuario hard maxlogins N
    if [ ! -f /etc/security/limits.conf ]; then return; fi
    
    grep "hard maxlogins" /etc/security/limits.conf | while read line; do
        # Limpiar linea
        if [[ "$line" == \#* ]]; then continue; fi
        
        USER=$(echo "$line" | awk '{print $1}')
        LIMIT=$(echo "$line" | awk '{print $4}')
        
        if [ -z "$USER" ] || [ -z "$LIMIT" ]; then continue; fi
        
        # Contar procesos SSHD y Dropbear del usuario
        # Usamos pgrep -u usuario y filtramos por nombre exacto o CMD
        # Dropbear suele correr como root pero forkear como usuario? No siempre.
        # Mejor usar ps aux.
        
        # PIDs de este usuario que sean sshd o dropbear
        PIDS=$(ps -u "$USER" -o pid,comm | grep -E "sshd|dropbear" | awk '{print $1}' | sort -n || true)
        
        # Contar lineas
        COUNT=$(echo "$PIDS" | wc -w)
        
        if [ "$COUNT" -gt "$LIMIT" ]; then
            # Calcular cuantos sobran
            EXCESS=$((COUNT - LIMIT))
            
            # Matar los mas nuevos (PIDs mas altos, que estan al final por sort -n)
            # tac invierte, head coge los primeros
            
            TO_KILL=$(echo "$PIDS" | tr ' ' '\n' | tac | head -n "$EXCESS")
            
            for pid in $TO_KILL; do
                kill -9 "$pid"
            done
            # echo "Killed $EXCESS proc for $USER" # Silencioso para cron/loop
        fi
    done
}
listar_users() {
    echo "USERS_LIST:"
    cut -d: -f1,7 /etc/passwd | grep "/bin/bash" | cut -d: -f1 | while read user; do
        exp=$(LC_ALL=C chage -l "$user" | grep "Account expires" | cut -d: -f2)
        if [[ "$exp" != *"never"* ]]; then echo "- $user (Vence:$exp)"; fi
    done
}
contar_conexiones() {
    echo "ONLINE_LIST:"
    ps aux | grep sshd | grep -v root | grep -v grep | awk '{print $1}' | sort | uniq -c | while read count user; do
        echo "- $user: $count conectado(s)"
    done
}

modificar_password() {
    local USER=$1
    local PASS=$2
    if [ -z "$USER" ] || [ -z "$PASS" ]; then echo "ERROR: Args missing"; return 1; fi
    
    echo "$USER:$PASS" | chpasswd
    if [ $? -eq 0 ]; then echo "PASS_UPDATED"; else echo "ERROR"; fi
}

renovar_user() {
   local USER=$1
   local DAYS=$2
   if [ -z "$USER" ] || [ -z "$DAYS" ]; then echo "ERROR: Args missing"; return 1; fi
   
   local EXP_DATE=$(date -d "+$DAYS days" +%Y-%m-%d)
   usermod -e "$EXP_DATE" "$USER"
   local RET=$?
   
   # FIX: Desbloquear cuenta y resetear consumo al renovar
   # Importante para usuarios bloqueados por limite de datos
   passwd -u "$USER" 2>/dev/null
   iptables -D OUTPUT -m owner --uid-owner "$USER" -j ACCEPT 2>/dev/null || true
   iptables -I OUTPUT -m owner --uid-owner "$USER" -j ACCEPT
   
   if [ $RET -eq 0 ]; then echo "USER_RENEWED|$EXP_DATE"; else echo "ERROR"; fi
}
ENDFUNC

# --- BLOQUE SLOWDNS ---
cat << 'ENDFUNC' >> ssh_manager.sh
instalar_slowdns() {
    local DOMAIN="$1"
    local PORT="$2"
    local LOG="/tmp/slowdns_install.log"
    echo "Iniciando instalacion limpia..." > "$LOG"
    
    # 1. Detectar Arquitectura
    echo "Detectando arquitectura..." >> "$LOG"
    local ARCH_RAW=$(uname -m)
    local ARCH=""
    case "$ARCH_RAW" in
        x86_64) ARCH="amd64" ;;
        aarch64|arm64) ARCH="arm64" ;;
        armv7l|armv6l) ARCH="arm" ;;
        i386|i686) ARCH="386" ;;
        *) ARCH="amd64" ;; # Default
    esac
    
    # 2. Asegurar binario
    IS_BIN() { [ -f "/usr/bin/slowdns-server" ] && file "/usr/bin/slowdns-server" | grep -q "ELF"; }
    
    if ! IS_BIN; then
        echo "Descargando binario para $ARCH..." >> "$LOG"
        rm -f /usr/bin/slowdns-server
        
        local BIN_NAME="dnstt-server-linux-$ARCH"
        local MIRRORS=(
            "https://dnstt.network/$BIN_NAME"
            "https://github.com/bugfloyd/dnstt-deploy/raw/main/bin/$BIN_NAME"
            "https://raw.githubusercontent.com/Dan3651/scripts/main/slowdns-server"
        )
        
        for url in "${MIRRORS[@]}"; do
            echo "Probando fuente: $url" >> "$LOG"
            curl -L -k -s -f -o /usr/bin/slowdns-server "$url"
            if IS_BIN; then 
                echo "¡Binario verificado correctamente!" >> "$LOG"
                break
            else
                rm -f /usr/bin/slowdns-server
            fi
        done
        
        chmod +x /usr/bin/slowdns-server
    fi
    
    if ! IS_BIN; then
        local ERR="No se pudo obtener un binario compatible para $ARCH."
        echo "ERROR: $ERR" >> "$LOG"
        echo "$ERR"
        return 1
    fi
    
    # 3. Generar Claves
    echo "Generando certificados locales..." >> "$LOG"
    mkdir -p /etc/slowdns
    [ ! -s "/etc/slowdns/server.pub" ] && rm -f /etc/slowdns/server*
    
    if [ ! -f "/etc/slowdns/server.pub" ]; then
        /usr/bin/slowdns-server -gen-key -privkey-file /etc/slowdns/server.key -pubkey-file /etc/slowdns/server.pub > /tmp/slowdns_gen.log 2>&1
        if [ $? -ne 0 ]; then
            local BIN_ERR=$(cat /tmp/slowdns_gen.log)
            local ERR="Fallo al ejecutar binario ($BIN_ERR)"
            echo "ERROR: $ERR" >> "$LOG"
            echo "$ERR"
            return 1
        fi
    fi
    
    if [ -f "/etc/slowdns/server.pub" ]; then
        echo "Configurando Red y Servicio..." >> "$LOG"
        
        iptables -t nat -D PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null || true
        iptables -t nat -A PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300
        
        # Systemd con ECHO
        echo "[Unit]" > /etc/systemd/system/slowdns.service
        echo "Description=SlowDNS Depwise Service" >> /etc/systemd/system/slowdns.service
        echo "After=network.target" >> /etc/systemd/system/slowdns.service
        echo "[Service]" >> /etc/systemd/system/slowdns.service
        echo "Type=simple" >> /etc/systemd/system/slowdns.service
        echo "User=root" >> /etc/systemd/system/slowdns.service
        echo "WorkingDirectory=/etc/slowdns" >> /etc/systemd/system/slowdns.service
        echo "ExecStart=/usr/bin/slowdns-server -udp :5300 -privkey-file /etc/slowdns/server.key $DOMAIN 127.0.0.1:$PORT" >> /etc/systemd/system/slowdns.service
        echo "Restart=always" >> /etc/systemd/system/slowdns.service
        echo "RestartSec=3" >> /etc/systemd/system/slowdns.service
        echo "[Install]" >> /etc/systemd/system/slowdns.service
        echo "WantedBy=multi-user.target" >> /etc/systemd/system/slowdns.service
        
        systemctl daemon-reload
        systemctl enable slowdns > /dev/null 2>&1
        systemctl restart slowdns > /dev/null 2>&1
        
        echo "Instalacion finalizada con exito." >> "$LOG"
        local PUB_KEY=$(cat /etc/slowdns/server.pub)
        echo "SLOWDNS_SUCCESS: $PUB_KEY|$DOMAIN|$PORT"
    else
        local ERR="Error critico en la clave publica."
        echo "ERROR: $ERR" >> "$LOG"
        echo "$ERR"
        return 1
    fi
}
eliminar_slowdns() {
    systemctl stop slowdns > /dev/null 2>&1
    systemctl disable slowdns > /dev/null 2>&1
    rm -f /etc/systemd/system/slowdns.service
    systemctl daemon-reload
    while iptables -t nat -D PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null; do :; done
    rm -rf /etc/slowdns
    rm -f /tmp/slowdns_install.log
    rm -f /tmp/slowdns_gen.log
    echo "SLOWDNS_REMOVED"
}
ENDFUNC

# --- BLOQUE PROXYDT ---
cat << 'ENDFUNC' >> ssh_manager.sh
instalar_proxydt() {
    echo "Iniciando instalación de ProxyCracked (No Token)..." > /tmp/proxydt_install.log
    
    # helper para instalar libssl1.1 si falta
    install_legacy_libs() {
        if ! ldconfig -p | grep -q libssl.so.1.1; then
            echo "Detectada falta de libssl.so.1.1, instalando..." >> /tmp/proxydt_install.log
            local LIB_URL=""
            local ARCH=$(uname -m)
            
            if [[ "$ARCH" == "aarch64" || "$ARCH" == "arm"* ]]; then
                 LIB_URL="http://ports.ubuntu.com/pool/main/o/openssl/libssl1.1_1.1.1f-1ubuntu2.23_arm64.deb"
            else
                 # AMD64 Default
                 LIB_URL="http://security.ubuntu.com/ubuntu/pool/main/o/openssl/libssl1.1_1.1.1f-1ubuntu2.24_amd64.deb"
            fi
            
            wget -q "$LIB_URL" -O /tmp/libssl1.1.deb
            dpkg -i /tmp/libssl1.1.deb >> /tmp/proxydt_install.log 2>&1
            rm -f /tmp/libssl1.1.deb
        else
             echo "libssl.so.1.1 encontrada." >> /tmp/proxydt_install.log
        fi
    }
    
    # Instalar Dependencias Legacy
    install_legacy_libs

    # Detectar arquitectura
    local ARCH=$(uname -m)
    local BIN_NAME="proxydt"
    echo "Arquitectura detectada: $ARCH" >> /tmp/proxydt_install.log
    
    # Lista de Miras (Mirrors) - ACTUALIZADO CON ENLACES PROVISTOS POR USUARIO (COMMIT: 928bb1af...)
    declare -a MIRRORS=(
        "https://raw.githubusercontent.com/Depwisescript/PROXY-DT/928bb1af4211b874361bc65c210189a5922ccaa8/DT%201.2.3/x86/proxy"
        "https://raw.githubusercontent.com/Depwisescript/PROXY-DT/928bb1af4211b874361bc65c210189a5922ccaa8/DT%201.2.3/proxydt"
    )

    # Si es ARM, usar el binario arm64 específico del commit provisto
    if [[ "$ARCH" == "aarch64" || "$ARCH" == "arm"* ]]; then
        MIRRORS=("https://raw.githubusercontenAWS-VPS/PROXY-DT/928bb1af4211b874361bc65c210189a5922ccaa8/DT%201.2.3/arm64/proxy" "${MIRRORS[@]}")
    fi

    # Check existing binary (DESACTIVADO PARA FORZAR ACTUALIZACIÓN)
    # if [ -f "/usr/bin/proxydt" ] && [ -x "/usr/bin/proxydt" ]; then
    #     echo "Binario detectado. Saltando descarga..." >> /tmp/proxydt_install.log
    #     echo "PROXYDT_SUCCESS|Existente"
    #     rm -f /tmp/proxydt_install.log /tmp/libssl1.1.deb
    #     return 0
    # fi

    echo "Eliminando versiones previas..." >> /tmp/proxydt_install.log
    rm -f /usr/bin/proxydt /usr/bin/proxy
    
    local SUCCESS=false
    for URL in "${MIRRORS[@]}"; do
        echo "Intentando descargar de: $URL" >> /tmp/proxydt_install.log
        if curl -L -s -f -o /usr/bin/proxydt "$URL"; then
            chmod +x /usr/bin/proxydt
            # Crear symlink 'proxy' para compatibilidad con manual
            ln -sf /usr/bin/proxydt /usr/bin/proxy
            SUCCESS=true
            echo "Descarga exitosa desde: $URL" >> /tmp/proxydt_install.log
            break
        fi
    done
    
    if [ "$SUCCESS" = true ]; then
        echo "PROXYDT_SUCCESS|Cracked-NoToken"
    else
        echo "ERROR: Falló la descarga desde todos los espejos."
        return 1
    fi
}

abrir_puerto_proxydt() {
    local PORT=$1
    local TOKEN=$2 # Ignorado en version cracked
    local OPTIONS=$3
    local SERVICE_NAME="proxydt-$PORT"
    local SERVICE_FILE="/etc/systemd/system/$SERVICE_NAME.service"

    # Verificar si el puerto ya está en uso (lsof + ss para redundancia)
    if lsof -n -P -i :$PORT -sTCP:LISTEN -t >/dev/null || ss -lptn "sport = :$PORT" | grep -q ":$PORT"; then
        echo "ERROR: El puerto $PORT ya está ocupado."
        return 1
    fi

    echo "[Unit]" > "$SERVICE_FILE"
    echo "Description=ProxyDT (Cracked) on port $PORT" >> "$SERVICE_FILE"
    echo "After=network.target" >> "$SERVICE_FILE"
