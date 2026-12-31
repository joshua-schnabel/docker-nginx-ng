#!/bin/bash
set -Eeo pipefail

# Set secure umask for created files (e.g., keys 640/600)
umask 027

# Set important directory and file variables
L_SITESENABLED_DIR="/application/data/sites-enabled/"
L_DHFILE="/application/data/dhparams/dhparam4096.dh"

# TLS mode: off, custom, acme
L_TLS_MODE="${TLS_MODE:-off}"
L_FORCE_TLS="${FORCE_TLS:-false}"
L_MAIL="${ACME_MAIL:-false}"
L_ACME_SERVER="${ACME_SERVER:-letsencrypt}"
L_ECC="${ACME_ECC:-true}"
L_KEYLENGTH="${ACME_KEYLENGTH:-ec-384}"
L_OUTPUT_FORMAT="${OUTPUT_FORMAT:-human}"
L_ACME_DEBUG="${ACME_DEBUG:-false}"  # Enable acme.sh debug output when true
L_ACME_CA_BUNDLE="${ACME_CA_BUNDLE:-}"  # Optional custom CA bundle file path for acme.sh
L_ACME_FORCE="${ACME_FORCE:-false}"  # Force one ACME issuance per container start when true
L_MAINTENANCE_INTERVAL="${MAINTENANCE_INTERVAL:-43200}"  # Seconds between certificate and log checks

# Organisation in the subject of the self-signed certificates created here. Only a
# certificate that carries it may be replaced by another self-signed one.
L_PLACEHOLDER_ORG="docker-nginx placeholder"

L_COMMAND=("$@")

# Logging function with timestamps (moved up for early use)
log() {
    local level="$1"
    local custom_icon="$2"
    shift 2
    local message="$*"
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    if [ "$L_OUTPUT_FORMAT" = "json" ]; then
        echo "{\"timestamp\":\"$timestamp\",\"level\":\"$level\",\"message\":\"$message\"}"
    else
        # Human readable format with icons
        local icon=""
        case "$level" in
            "INFO") icon="ℹ️" ;;
            "WARN") icon="⚠️" ;;
            "ERROR") icon="❌" ;;
            "SUCCESS") icon="✅" ;;
            *) icon="📝" ;;
        esac
        
        # Add custom icon if provided (in addition to standard icon)
        if [ -n "$custom_icon" ]; then
            icon="$icon $custom_icon"
        fi
        
        echo "[$timestamp] $icon $message"
    fi
}

# Input validation
if [[ ! "$L_TLS_MODE" =~ ^(off|custom|acme)$ ]]; then
    log "ERROR" "🔧" "Invalid TLS_MODE: $L_TLS_MODE. Must be: off, custom, or acme" >&2
    exit 1
fi

if [[ ! "$L_FORCE_TLS" =~ ^(true|false)$ ]]; then
    log "ERROR" "🔧" "Invalid FORCE_TLS: $L_FORCE_TLS. Must be: true or false" >&2
    exit 1
fi

if [[ ! "$L_OUTPUT_FORMAT" =~ ^(human|json)$ ]]; then
    log "ERROR" "🔧" "Invalid OUTPUT_FORMAT: $L_OUTPUT_FORMAT. Must be: human or json" >&2
    exit 1
fi

if [[ ! "$L_ECC" =~ ^(true|false)$ ]]; then
    log "ERROR" "🔧" "Invalid ACME_ECC: $L_ECC. Must be: true or false" >&2
    exit 1
fi

if [[ ! "$L_KEYLENGTH" =~ ^(ec-256|ec-384|3072|4096)$ ]]; then
    log "ERROR" "🔧" "Invalid ACME_KEYLENGTH: $L_KEYLENGTH. Must be: ec-256, ec-384, 3072, or 4096" >&2
    exit 1
fi

if [[ ! "$L_ACME_DEBUG" =~ ^(true|false)$ ]]; then
    log "ERROR" "🔧" "Invalid ACME_DEBUG: $L_ACME_DEBUG. Must be: true or false" >&2
    exit 1
fi

if [[ ! "$L_ACME_FORCE" =~ ^(true|false)$ ]]; then
    log "ERROR" "🔧" "Invalid ACME_FORCE: $L_ACME_FORCE. Must be: true or false" >&2
    exit 1
fi

if [[ ! "$L_MAINTENANCE_INTERVAL" =~ ^[1-9][0-9]*$ ]]; then
    log "ERROR" "🔧" "Invalid MAINTENANCE_INTERVAL: $L_MAINTENANCE_INTERVAL. Must be a number of seconds" >&2
    exit 1
fi

# Validate optional CA bundle path if provided (must exist and be a regular file)
if [ -n "$L_ACME_CA_BUNDLE" ]; then
    if [ ! -f "$L_ACME_CA_BUNDLE" ]; then
        log "ERROR" "🔧" "ACME_CA_BUNDLE file not found: $L_ACME_CA_BUNDLE" >&2
        exit 1
    fi
fi

# ACME specific validation
if [ "$L_TLS_MODE" = "acme" ] && { [ -z "$L_MAIL" ] || [ "$L_MAIL" = "false" ]; }; then
    log "ERROR" "🔧" "ACME_MAIL is required when TLS_MODE=acme" >&2
    exit 1
fi

### Get nginx version from system and changelog
# https://stackoverflow.com/questions/50729099/bash-nginx-version-check-cut
command="nginx -v"
containerv="${IMAGE_VERSION:-unknown}"
nginxv=$( ${command} 2>&1 )
nginxlocal=$(echo $nginxv | grep -o '[0-9.]*$' || echo "unknown")
### End version check

if [ "$L_OUTPUT_FORMAT" = "human" ]; then
    cat <<'EOF'
              _            
             (_)           
  _ __   __ _ _ _ __ __  __
 | '_ \ / _` | | '_ \\ \/ /
 | | | | (_| | | | | |>  < 
 |_| |_|\__, |_|_| |_/_/\_\
         __/ |             
        |___/  in Docker            

EOF
fi

log "INFO" "📋" "Nginx version: ${nginxlocal} | Container version: ${containerv}"

log "INFO" "🔧" "TLS_MODE: $L_TLS_MODE | FORCE_TLS: $L_FORCE_TLS | ACME_DEBUG: $L_ACME_DEBUG | ACME_FORCE: $L_ACME_FORCE"
if [ -n "$L_ACME_CA_BUNDLE" ]; then
    log "INFO" "🔧" "ACME_CA_BUNDLE: $L_ACME_CA_BUNDLE"
fi

# Function: Copy configuration files
copy_nginx_configs() {
    mkdir -p "$L_SITESENABLED_DIR"
    # Only copy configs if sites-enabled directory is empty
    if [ -z "$(ls -A $L_SITESENABLED_DIR)" ]; then
        log "INFO" "📁" "$L_SITESENABLED_DIR is empty, copying default configuration..."
        case "$L_TLS_MODE" in
            off)
                log "INFO" "📝" "Copying default.conf to $L_SITESENABLED_DIR (TLS off)"
                if cp /application/defaults/sites-enabled/default.conf "$L_SITESENABLED_DIR"; then
                    log "SUCCESS" "📝" "Default configuration copied successfully"
                else
                    log "ERROR" "📝" "Failed to copy default.conf"
                    exit 1
                fi
                ;;
            custom|acme)
                log "INFO" "📝" "Copying default-ssl.conf to $L_SITESENABLED_DIR (TLS custom/acme)"
                if cp /application/defaults/sites-enabled-ssl/default-ssl.conf "$L_SITESENABLED_DIR"; then
                    log "SUCCESS" "📝" "SSL configuration copied successfully"
                else
                    log "ERROR" "📝" "Failed to copy default-ssl.conf"
                    exit 1
                fi
                ;;
        esac
        # If L_FORCE_TLS is true, copy redirect config (overrides previous config)
        if [ "$L_FORCE_TLS" = "true" ]; then
            log "INFO" "🔁" "FORCE_TLS is active, copying default-redirect.conf to $L_SITESENABLED_DIR"
            if cp /application/defaults/sites-enabled-redirect/default-redirect.conf "$L_SITESENABLED_DIR"; then
                log "SUCCESS" "🔁" "Redirect configuration copied successfully"
            else
                log "ERROR" "🔁" "Failed to copy default-redirect.conf"
                exit 1
            fi
        fi
        log "SUCCESS" "🔁" "Configuration files copied successfully"
    fi
}

# Function: Generate DH parameters
generate_dh_params() {
    if [ "$L_TLS_MODE" = "custom" ] || [ "$L_TLS_MODE" = "acme" ]; then
        if [ ! -f "$L_DHFILE" ]; then
            log "INFO" "🧮" "DH parameters missing, generating 4096-bit parameters (this may take a while)..."
            # Create directory with secure permissions
            mkdir -p "$(dirname "$L_DHFILE")"
            chmod 700 "$(dirname "$L_DHFILE")"
            
            # Generate DH params with progress suppressed, capture errors
            if openssl dhparam -dsaparam -out "$L_DHFILE" 4096 2>/application/tmp/dhparam_error.log >/dev/null; then
                chmod 644 "$L_DHFILE"
                log "SUCCESS" "🧮" "DH parameters generated successfully"
            else
                log "ERROR" "🧮" "Failed to generate DH parameters"
                if [ -f /application/tmp/dhparam_error.log ] && [ -s /application/tmp/dhparam_error.log ]; then
                    log "ERROR" "🧮" "OpenSSL error: $(cat /application/tmp/dhparam_error.log)"
                fi
                exit 1
            fi
        else
            log "INFO" "🧮" "DH parameters already exist"
        fi
    fi
}

# Function: Collect domains from nginx configs
collect_domains() {
    DOMAIN_GROUPS=()
    declare -A seen_domains
    
    for conf in "$L_SITESENABLED_DIR"*.conf; do
        if [ -f "$conf" ]; then
            # Check if SSL is enabled in this config
            ssl_enabled=false
            if grep -q "listen.*443.*ssl" "$conf" || grep -q "ssl_certificate" "$conf"; then
                ssl_enabled=true
            fi
            
            # Only collect domains if SSL is enabled
            if [ "$ssl_enabled" = true ]; then
                while read -r line; do
                    # Extract everything after 'server_name' up to the semicolon
                    domains=$(echo "$line" | sed -n 's/^\s*server_name\s\+\([^;]*\);.*/\1/p')
                    if [ -n "$domains" ]; then
                        # Deduplicate by creating a normalized key
                        normalized_key=$(echo "$domains" | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/[[:space:]]*$//')
                        if [ -z "${seen_domains[$normalized_key]}" ]; then
                            seen_domains[$normalized_key]=1
                            DOMAIN_GROUPS+=("$domains")
                        fi
                    fi
                done < "$conf"
            fi
        fi
    done
    
    # Log found domains for debugging
    if [ ${#DOMAIN_GROUPS[@]} -eq 0 ]; then
        log "WARN" "🔍" "No SSL-enabled domains found in nginx configurations"
    else
        log "INFO" "🔍" "Found ${#DOMAIN_GROUPS[@]} unique SSL-enabled domain group(s): ${DOMAIN_GROUPS[*]}"
    fi
}

# Function: Name of the certificate files for a domain group (without extension)
cert_base() {
    echo "/application/data/certs/$(echo "$1" | tr ' ' '_' | tr '*' 'w')"
}

# Function: Create self-signed certificates where none exist
#
# A certificate somebody put here is never overwritten, however little time it has
# left: its private key would be lost with it. Only our own placeholder is renewed.
generate_ssl_certificates() {
    if [ "$L_TLS_MODE" = "off" ]; then
        return
    fi
    mkdir -p /application/data/certs
    chmod 750 /application/data/certs

    for group in "${DOMAIN_GROUPS[@]}"; do
        local base cert_file key_file
        base=$(cert_base "$group")
        cert_file="$base.pem"
        key_file="$base.key"

        if [ -f "$cert_file" ] && [ -f "$key_file" ]; then
            if openssl x509 -checkend $((30*24*3600)) -noout -in "$cert_file" >/dev/null 2>&1; then
                log "INFO" "🔐" "Certificate for $group is valid"
                continue
            fi
            if ! openssl x509 -noout -subject -in "$cert_file" 2>/dev/null | grep -F "$L_PLACEHOLDER_ORG" >/dev/null; then
                log "WARN" "🔐" "Certificate for $group is unreadable or expires within 30 days, keeping it: $cert_file"
                continue
            fi
        elif [ -e "$cert_file" ] || [ -e "$key_file" ]; then
            log "ERROR" "🔐" "Only one of $cert_file and $key_file exists, refusing to overwrite it"
            exit 1
        fi

        log "INFO" "🔐" "Generating self-signed certificate for: $group"
        local san
        san=$(printf 'DNS:%s,' $group)
        if openssl req -x509 -newkey rsa:4096 -keyout "$key_file" -out "$cert_file" -days 365 -nodes \
            -subj "/O=$L_PLACEHOLDER_ORG/CN=${group%% *}" -addext "subjectAltName=${san%,}" \
            2>/application/tmp/cert_error.log >/dev/null; then
            chmod 600 "$key_file"
            chmod 640 "$cert_file"
            cp "$cert_file" "$base.fullchain.pem"
            chmod 640 "$base.fullchain.pem"
            log "SUCCESS" "🔐" "Self-signed certificate for $group created"
        else
            log "ERROR" "🔐" "OpenSSL certificate generation failed for $group: $(cat /application/tmp/cert_error.log)"
            exit 1
        fi
    done
    log "SUCCESS" "🔐" "Certificate check completed"
}

# Function: Prepare ACME before nginx starts (CA store, challenge locations)
prepare_acme() {
    if [ "$L_TLS_MODE" = "acme" ]; then
        # Prepare (hash) CA directory (concise, openssl only)
        CA_STORE_DIR="/application/data/certs/acmesh/ca"
        mkdir -p "$CA_STORE_DIR"
        # acme.sh ignores a CA bundle once it is given a CA directory, so the bundle's
        # certificates join the directory, one per file as rehash wants them
        rm -f "$CA_STORE_DIR"/bundle-*.pem
        if [ -n "$L_ACME_CA_BUNDLE" ]; then
            awk -v dir="$CA_STORE_DIR" '
                /-----BEGIN CERTIFICATE-----/ { n++; inside = 1 }
                inside { print > (dir "/bundle-" n ".pem") }
                /-----END CERTIFICATE-----/ { inside = 0 }' "$L_ACME_CA_BUNDLE"
        fi
        if ! openssl rehash "$CA_STORE_DIR" >/dev/null 2>/application/tmp/ca_rehash_error.log; then
            if [ -s /application/tmp/ca_rehash_error.log ]; then
                log "WARN" "🔧" "CA store rehash failed (continuing): $(head -c 160 /application/tmp/ca_rehash_error.log)"
            else
                log "WARN" "🔧" "CA store rehash failed (continuing)"
            fi
        else
            log "INFO" "🔧" "CA store hashed: $CA_STORE_DIR"
        fi
        
        # Check and add location block in all configs
        for conf in "$L_SITESENABLED_DIR"*.conf; do
            if [ -f "$conf" ]; then
                server_name=$(grep -m1 'server_name' "$conf" | awk '{print $2}' | sed 's/;//' | tr -cd '[:alnum:].-')
                # Only add ACME location block if the challenge path is not already present
                if ! grep -qF '/.well-known/acme-challenge/' "$conf"; then
                    # Define location block in variable
                    LOCATION_BLOCK=$(cat <<EOF

    location ^~ /.well-known/acme-challenge/ {
        alias /application/data/webroot/$server_name/.well-known/acme-challenge/;
        try_files \$uri =404;
    }

EOF
)
                    # Insert the content after the server_name line
                    echo "$LOCATION_BLOCK" | sed -i "/server_name/r /dev/stdin" "$conf"
                    log "INFO" "🛠️" "Added ACME challenge location block to $conf"
                fi
            fi
        done
    fi
}

# Function: True if the ACME certificate at $1 has to be requested
acme_needs_cert() {
    local cert="$1.pem"
    [ -f "$cert" ] || return 0
    openssl x509 -checkend $((20*24*3600)) -noout -in "$cert" >/dev/null 2>&1 || return 0
    # Self-signed: subject and issuer are the same
    [ "$(openssl x509 -in "$cert" -noout -subject | cut -d= -f2-)" = "$(openssl x509 -in "$cert" -noout -issuer | cut -d= -f2-)" ]
}

# Function: Request or renew the certificates that need it. nginx has to be running,
# it answers the challenges. $1 = true forces it. A failure is logged and leaves the
# certificate that is in place.
issue_acme_certificates() {
    local force="$1" changed=false
    local common=(--home /usr/share/acme.sh --config-home /application/data/certs/acmesh/config
                  --cert-home /application/data/certs/acmesh/certs)
    [ "$L_ACME_DEBUG" = "true" ] && common+=(--debug 2)
    local key_args=(--keylength "$L_KEYLENGTH")
    if [ "$L_ECC" = "false" ] && [[ "$L_KEYLENGTH" == ec-* ]]; then
        log "WARN" "🛡️" "RSA mode selected but ECC keylength specified, using default RSA 4096"
        key_args=(--keylength 4096)
    fi
    # Without --ecc, --install-cert looks for the RSA certificate
    local ecc_args=()
    [[ "${key_args[1]}" == ec-* ]] && ecc_args=(--ecc)

    for group in "${DOMAIN_GROUPS[@]}"; do
        local base webroot domains=() d status
        base=$(cert_base "$group")
        webroot="/application/data/webroot/${group%% *}"

        if [ "$force" != "true" ] && ! acme_needs_cert "$base"; then
            # Up to 1.3 <name>.pem held the certificate alone; complete its chain
            if [ -f "$base.fullchain.pem" ] && ! cmp -s "$base.pem" "$base.fullchain.pem" \
                && [ "$(openssl x509 -in "$base.pem")" = "$(openssl x509 -in "$base.fullchain.pem")" ]; then
                cp "$base.fullchain.pem" "$base.pem"
                changed=true
            fi
            log "INFO" "🛡️" "ACME certificate for $group is valid"
            continue
        fi
        set -f
        for d in $group; do domains+=(-d "$d"); done
        set +f
        mkdir -p "$webroot/.well-known/acme-challenge/"

        local args=(--issue --webroot "$webroot" "${domains[@]}" --server "$L_ACME_SERVER"
                    --accountemail "$L_MAIL" --ca-path /application/data/certs/acmesh/ca "${key_args[@]}")
        [ "$force" = "true" ] && args+=(--force)

        log "INFO" "🛡️" "Starting acme.sh for: $group (Server: $L_ACME_SERVER, KeyLength: ${key_args[1]})"
        status=0
        acme.sh "${common[@]}" "${args[@]}" || status=$?
        # 2 = acme.sh already holds a certificate that is not due; it is installed below
        if [ "$status" -ne 0 ] && [ "$status" -ne 2 ]; then
            log "ERROR" "🛡️" "acme.sh failed for $group (exit code $status), next attempt in ${L_MAINTENANCE_INTERVAL}s"
            continue
        fi

        # <name>.pem gets the full chain: it is what the server blocks reference, and a
        # certificate without its intermediates is rejected by many clients.
        if acme.sh "${common[@]}" --install-cert -d "${group%% *}" "${ecc_args[@]}" \
            --key-file "$base.key" --fullchain-file "$base.fullchain.pem" \
            && cp "$base.fullchain.pem" "$base.pem"; then
            chmod 600 "$base.key"
            chmod 640 "$base.pem" "$base.fullchain.pem"
            changed=true
            log "SUCCESS" "🛡️" "ACME certificate for $group installed"
        else
            log "ERROR" "🛡️" "Could not install the ACME certificate for $group"
        fi
    done

    if [ "$changed" = "true" ]; then
        nginx -s reload && log "SUCCESS" "🌐" "nginx reloaded with the new certificates"
    fi
}

# Function: Certificates and log rotation, for as long as the container runs.
#
# Not crond: busybox's crond changes to the crontab's user for every job, which only
# root can do, so in this image it never ran one.
maintenance_loop() {
    set +e
    local force="$L_ACME_FORCE" i
    for ((i = 0; i < 60; i++)); do
        curl -fs -o /dev/null http://127.0.0.1:4444/health && break
        sleep 1
    done
    while true; do
        if [ "$L_TLS_MODE" = "acme" ]; then
            issue_acme_certificates "$force"
            force=false
        fi
        # Rotates once a day, whatever the interval; its state is kept with the logs
        /usr/sbin/logrotate --state /application/data/logs/.logrotate.status /etc/logrotate.conf \
            || log "WARN" "📜" "Log rotation failed"
        sleep "$L_MAINTENANCE_INTERVAL"
    done
}

check_directory() {
    local dir="$1"
    local description="${2:-$dir}"
    local require_write="${3:-false}"    # boolean: true = require write permissions
    local create_if_missing="${4:-false}" # only allowed/used if require_write=true

    # Ensure existence (create only when allowed)
    if [ ! -e "$dir" ]; then
        if [ "$create_if_missing" = "true" ]; then
            if ! mkdir -p "$dir" 2>/dev/null; then
                log "ERROR" "📂" "Failed to create $description - aborting"
                exit 1
            fi
        else
            log "ERROR" "📂" "$description does not exist (creation disabled) - aborting"
            exit 1
        fi
    fi

    # Must be a directory
    if [ ! -d "$dir" ]; then
        log "ERROR" "📂" "$description exists but is not a directory - aborting"
        exit 1
    fi

    # Recursive permission checks for directory tree
    if [ "$require_write" = "true" ]; then
        # need write + execute on all directories to allow creating files/dirs
        while IFS= read -r -d '' subdir; do
            if [ ! -w "$subdir" ] || [ ! -x "$subdir" ]; then
                log "ERROR" "📂" "No write/exec permissions for $description (problem at $subdir) - aborting"
                exit 1
            fi
        done < <(find "$dir" -type d -print0 2>/dev/null)
    else
        # need read + execute on all directories to allow listing/traversal
        while IFS= read -r -d '' subdir; do
            if [ ! -r "$subdir" ] || [ ! -x "$subdir" ]; then
                log "ERROR" "📂" "No read/exec permissions for $description (problem at $subdir) - aborting"
                exit 1
            fi
        done < <(find "$dir" -type d -print0 2>/dev/null)
    fi
}

# Function: Check file permissions and create if needed
check_file() {
    local file="$1"
    local description="${2:-$file}"
    
    if [ -f "$file" ] && [ ! -w "$file" ]; then
        log "ERROR" "📄" "No write permissions for $description - aborting"
        exit 1
    fi
}

# Copy the contents of a directory to a destination (creates destination if needed).
# On error, logs a message and exits with a non-zero status.
copy_directory() {
    local src="$1"
    local dst="$2"
    local description="${3:-$dst}"
    local no_overwrite="${4:-false}"  # when true, do not overwrite existing files (merge only)

    if [ -z "$src" ] || [ -z "$dst" ]; then
        log "ERROR" "📁" "copy_directory: Source and destination must be provided" >&2
        exit 1
    fi

    if [ ! -d "$src" ]; then
        log "ERROR" "📁" "Source directory not found: $src" >&2
        exit 1
    fi

    # Collect stderr temporarily
    mkdir -p /application/tmp 2>/dev/null || true
    local errlog="/application/tmp/copy_error.log"
    : > "$errlog"

    # Create destination directory (if not present)
    if ! mkdir -p "$dst" 2>"$errlog"; then
        log "ERROR" "📁" "Could not create target directory $description: $dst" >&2
        [ -s "$errlog" ] && log "ERROR" "📁" "Error details: $(cat "$errlog")" >&2
        exit 1
    fi

    # Merge mode: copy without overwriting existing files; Replace mode: wipe destination content first
    if [ "$no_overwrite" = "true" ]; then
        # 1) Create all directories so empty folders are preserved
        if ! find "$src" -type d -print0 2>>"$errlog" | while IFS= read -r -d '' d; do
            rel="${d#$src/}"
            [ -z "$rel" ] && continue
            mkdir -p "$dst/$rel" 2>>"$errlog" || exit 1
        done; then
            log "ERROR" "📁" "Error creating directory structure in $dst from $src" >&2
            [ -s "$errlog" ] && log "ERROR" "📁" "Error details: $(cat "$errlog")" >&2
            exit 1
        fi

        # 2) Copy only missing files and symlinks, preserve attributes
        if ! find "$src" \( -type f -o -type l \) -print0 2>>"$errlog" | while IFS= read -r -d '' f; do
            rel="${f#$src/}"
            dest="$dst/$rel"
            if [ ! -e "$dest" ]; then
                mkdir -p "$(dirname "$dest")" 2>>"$errlog" || exit 1
                cp -a "$f" "$dest" 2>>"$errlog" || exit 1
            fi
        done; then
            log "ERROR" "📁" "Error merging files from $src to $dst" >&2
            [ -s "$errlog" ] && log "ERROR" "📁" "Error details: $(cat "$errlog")" >&2
            exit 1
        fi
        log "SUCCESS" "📁" "Merged defaults without overwriting: $src -> $dst"
    else
        # Replace mode: remove existing contents safely, then copy fresh
        # Safety guard: refuse to operate on root
        if [ "$dst" = "/" ] || [ -z "$dst" ]; then
            log "ERROR" "📁" "Refusing to wipe destination '$dst' (unsafe)" >&2
            exit 1
        fi
        if ! find "$dst" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>"$errlog"; then
            log "ERROR" "📁" "Failed to clear destination directory: $dst" >&2
            [ -s "$errlog" ] && log "ERROR" "📁" "Error details: $(cat "$errlog")" >&2
            exit 1
        fi
        if cp -a "$src/." "$dst/" 2>"$errlog"; then
            log "SUCCESS" "📁" "Replaced contents: $src -> $dst"
        else
            log "ERROR" "📁" "Error copying from $src to $dst" >&2
            [ -s "$errlog" ] && log "ERROR" "📁" "Error details: $(cat "$errlog")" >&2
            exit 1
        fi
    fi
}

# Function: Setup log files and directories
setup_environment() {
    log "INFO" "📂" "Preparing writable runtime directories..."

    check_directory "/application/data" "Data directory /application/data" true true

    # Merge defaults into /application/data but keep any existing user data intact
    copy_directory "/application/data-fs" "/application/data" "Default data files" true
    
    # Base: temporary and runtime directories under /application
    check_directory "/application/tmp" "Runtime directory /application/tmp" true true
    check_directory "/application/run" "Runtime directory /application/run" true true

    # Nginx runtime subdirectories (matching nginx.conf temp paths)
    for d in nginx client_body_temp proxy_temp fastcgi_temp uwsgi_temp scgi_temp; do
        check_directory "/application/run/$d" "Nginx runtime subdirectory /application/run/$d" true true
    done

    # Data directories
    check_directory "/application/data/certs" "Certificates directory /application/data/certs" true false
    check_directory "/application/data/dhparams" "DH parameters directory /application/data/dhparams" true true
    check_directory "/application/data/locations" "Locations directory /application/data/locations" false true
    check_directory "/application/data/logs" "Logs directory /application/data/logs" true true
    check_directory "/application/data/passwords" "Passwords directory /application/data/passwords" false
    check_directory "/application/data/sites-enabled" "Sites enabled directory /application/data/sites-enabled" true true
    check_directory "/application/data/streams" "Streams directory /application/data/streams" false
    check_directory "/application/data/webdav" "WebDAV directory /application/data/webdav" true true
    check_directory "/application/data/webroot" "Webroot directory /application/data/webroot" false

    # ACME configuration directories (mounted via volume)
    check_directory "/application/data/certs/acmesh/config" "ACME config directory /application/data/certs/acmesh/config" true true
    check_directory "/application/data/certs/acmesh/certs" "ACME certs directory /application/data/certs/acmesh/certs" true true

    # PID file (new path under /application/run)
    check_file "/application/run/nginx.pid" "nginx PID file /application/run/nginx.pid"

    log "SUCCESS" "📂" "Runtime directories ready"
}

# Function: Start services
start_services() {
    if [ ${#L_COMMAND[@]} -eq 0 ]; then
        L_COMMAND=(nginx -g "daemon off;")
    fi
    if [ "${L_COMMAND[0]}" = "nginx" ]; then
        maintenance_loop &
    fi

    # exec: the command becomes PID 1 and receives the signal of `docker stop`
    log "INFO" "➡️" "Starting with command: ${L_COMMAND[*]}"
    export OPENSSL_CONF=/etc/nginx/openssl.conf
    exec "${L_COMMAND[@]}" 2>&1
}

# ============================================================================
# MAIN EXECUTION FLOW
# ============================================================================
# Setup environment (log files, directories)
setup_environment

# Copy nginx configuration files
copy_nginx_configs

# Generate DH parameters
generate_dh_params

# Collect domains from nginx configs
collect_domains

# Generate SSL certificates
generate_ssl_certificates

# Prepare ACME (certificates are requested once nginx runs)
prepare_acme

# Start nginx and the maintenance loop
start_services

